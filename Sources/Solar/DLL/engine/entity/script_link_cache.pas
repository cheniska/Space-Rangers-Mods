unit script_link_cache;
{$mode delphi}{$H+}{$pointermath on}{$Q-}{$R-}
{$INLINE ON}
interface
uses script_opt_scope;
function ScriptLinkCache_State:TOptState;
function ScriptLinkCache_Install:Boolean;
{$IFDEF GE_TESTHOOKS}
function ScriptLinkCache_SelfTest:LongInt;
{$ENDIF}
implementation
uses Windows,SysUtils,gh_types,gh_client,sol_engine,sol_lang,script_opt_events,sol_script_gateway;
const Slots=128;ArrayCount=4;ArrayData=8;ArrayNames=12;
type TLink=procedure(Self,Scope:Pointer;OnlyUnlinked:Byte);register;
 TFind=function(Scope,Name:Pointer):Pointer;register;
 TSlot=record Name,Value:Pointer;Length:Integer;Used:Boolean;end;
 PFrame=^TFrame;
 TFrame=record Scope,Data,Names:Pointer;Count,Mode:Integer;Cache:array[0..Slots-1]of TSlot;end;
var OriginalLink,OriginalFind:Pointer;Root:Pointer;Valid,Ready,Disabled:Boolean;
 CachedMode:Integer;Hits,Misses,Compared,Different:LongInt;
 LookupInstallState:LongInt; { 0 pending, 1 installing, 2 installed, -1 failed }
 LookupSite,FindTarget:PtrUInt;
{$IFDEF GE_TESTHOOKS}
 TestMode:Integer=-1;
{$ENDIF}
threadvar Frame:PFrame;
function Field(P:Pointer;Offset:Integer):Pointer;inline;
begin Result:=PPointer(PByte(P)+Offset)^;end;
procedure Reloaded(A,B:PtrUInt);cdecl;
begin Valid:=False;end;
function Mode:Integer;
var Current:Pointer;
begin
{$IFDEF GE_TESTHOOKS}
 if TestMode>=0 then Exit(TestMode);
{$ENDIF}
 Current:=LangRoot;
 if not Valid or(Current<>Root)then begin Root:=Current;
  CachedMode:=LangGetInt('DLLSettings.ScriptOptimizations.LinkAllLookup',0);Valid:=True;end;
 Result:=CachedMode;
end;

function Lookup(Scope,Name:Pointer):Pointer;register;forward;

function EnsureLookupHook:Boolean;
var State:LongInt;
begin
 State:=InterlockedCompareExchange(LookupInstallState,1,0);
 if State<>0 then Exit(State=2);
 try
  if SolHookCallSite(Api,'ScriptOpt.LinkLookup','SolScriptOptimizations',
   LookupSite,FindTarget,@Lookup,@OriginalFind)<>GH_OK then Exit(False);
  InterlockedExchange(LookupInstallState,2);
  Result:=True;
 finally
  InterlockedCompareExchange(LookupInstallState,-1,1);
 end;
end;
function Lookup(Scope,Name:Pointer):Pointer;register;
var Hash:LongWord;Length,Index:Integer;C:PWideChar;Slot:^TSlot;Equal:Boolean;
begin
 if(Frame=nil)or Disabled or(Scope<>Frame^.Scope)then Exit(TFind(OriginalFind)(Scope,Name));
 if(PInteger(PByte(Scope)+ArrayCount)^<>Frame^.Count)or
  (Field(Scope,ArrayData)<>Frame^.Data)or(Field(Scope,ArrayNames)<>Frame^.Names)then
  Exit(TFind(OriginalFind)(Scope,Name));
 Hash:=2166136261;Length:=0;C:=Name;
 if C=nil then Hash:=0
 else while C[Length]<>#0 do begin
  if Length>=4096 then Exit(TFind(OriginalFind)(Scope,Name));
  Hash:=(Hash xor Ord(C[Length]))*16777619;Inc(Length);
 end;
 Index:=Hash and(Slots-1);Slot:=@Frame^.Cache[Index];Equal:=False;
 if Slot^.Used and(Slot^.Length=Length)then begin
  if (Slot^.Name=nil)or(Name=nil)then Equal:=Slot^.Name=Name
  else Equal:=CompareMem(Slot^.Name,Name,Length*2);
 end;
 if Equal then begin
  InterlockedIncrement(Hits);
  if Frame^.Mode=1 then begin OptRecord(optLink,optOptimized);Exit(Slot^.Value);end;
  Result:=TFind(OriginalFind)(Scope,Name);InterlockedIncrement(Compared);OptRecord(optLink,optCompared);
  if Result<>Slot^.Value then begin
   InterlockedIncrement(Different);OptRecord(optLink,optDifferent);Disabled:=True;
   GeLog('ScriptOptimizations LinkAllLookup differs; original retained, disabled');
  end;
  Exit;
 end;
 Result:=TFind(OriginalFind)(Scope,Name);InterlockedIncrement(Misses);
 Slot^.Name:=Name;Slot^.Value:=Result;Slot^.Length:=Length;Slot^.Used:=True;
end;
procedure Link(Self,Scope:Pointer;OnlyUnlinked:Byte);register;
var Current,Previous:PFrame;M:Integer;Error:DWORD;
begin
 if(Frame<>nil)or Disabled then begin TLink(OriginalLink)(Self,Scope,OnlyUnlinked);Exit;end;
 Error:=GetLastError;Current:=nil;
 try
  M:=Mode;
  if(M in[1,2])and(Scope<>nil)and((M=2)or(PInteger(PByte(Scope)+ArrayCount)^>=64))then begin
   New(Current);FillChar(Current^,SizeOf(Current^),0);
   Current^.Scope:=Scope;Current^.Data:=Field(Scope,ArrayData);Current^.Names:=Field(Scope,ArrayNames);
   Current^.Count:=PInteger(PByte(Scope)+ArrayCount)^;Current^.Mode:=M;
  end;
 except
  if Current<>nil then Dispose(Current);Current:=nil;
  OptRecord(optLink,optError);GeLog('ScriptOptimizations LinkAllLookup cache allocation failed; original');
 end;
 SetLastError(Error);
 Previous:=Frame;Frame:=Current;
 try TLink(OriginalLink)(Self,Scope,OnlyUnlinked);
 finally
  Error:=GetLastError;Frame:=Previous;if Current<>nil then Dispose(Current);
  SetLastError(Error);
 end;
end;
procedure SelectCall(A,B:PtrUInt);cdecl;
var Request:PSolScriptNativeCallRequest;Error:DWORD;
begin
 if not Ready or Disabled or(B<>ScriptNativeLinkAll)then Exit;
 Request:=PSolScriptNativeCallRequest(A);
 if(Request=nil)or(Request^.Size<>SizeOf(Request^))then Exit;
 { Never override the full engine's selection, or another implementation.
   A foreign gateway owner without a local original remains pass-through. }
 if Request^.Target<>OriginalLink then Exit;
 Error:=GetLastError;
 try
  if (Mode in [1,2]) and EnsureLookupHook then Request^.Target:=@Link;
 finally
  SetLastError(Error);
 end;
end;
procedure Report(A,B:PtrUInt);cdecl;
begin
 if(Compared+Different=0)or((Mode<>2)and not Disabled)then Exit;
 GeLog('ScriptOptimizations LinkAllLookup compared='+IntToStr(Compared)+
  ' different='+IntToStr(Different)+' hits='+IntToStr(Hits)+' misses='+IntToStr(Misses));
end;
function ScriptLinkCache_Install:Boolean;
begin
 if Ready then Exit(True);Result:=False;
 if not GeSymsOk(['ScriptOpt.LinkLookupCall','ScriptRuntime.TVarArrayEC.GetVarNE'])then Exit;
 if not EnsureScriptNativeCallGateways then Exit;
 OriginalLink:=ScriptNativeCallOriginal(ScriptNativeLinkAll);
 if OriginalLink=nil then begin GeLog('ScriptOptimizations LinkAllLookup: foreign gateway owner; original');Exit;end;
 LookupSite:=GeSym('ScriptOpt.LinkLookupCall');
 FindTarget:=GeSym('ScriptRuntime.TVarArrayEC.GetVarNE');
 if not GeOn(ScriptNativeCallSelectEvent,@SelectCall)then Exit;
 ScriptOptOnReload(@Reloaded);ScriptOptOnReport(@Report);Ready:=True;Result:=True;
end;
function ScriptLinkCache_State:TOptState;
begin Result.Installed:=LookupInstallState=2;Result.Disabled:=Disabled or(LookupInstallState<0);end;
{$IFDEF GE_TESTHOOKS}
{$I script_link_cache_test.inc}
{$ENDIF}
end.
