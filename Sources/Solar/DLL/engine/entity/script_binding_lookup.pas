unit script_binding_lookup;
{$mode delphi}{$H+}{$pointermath on}
{$INLINE ON}
interface
uses script_opt_scope;
function ScriptBindingLookup_State:TOptState;
function ScriptBindingLookup_Install:Boolean;
{$IFDEF GE_TESTHOOKS}
function ScriptBindingLookup_SelfTest:LongInt;
{$ENDIF}
implementation
uses Windows,SysUtils,gh_types,gh_client,sol_engine,sol_lang,script_opt_events;
const PlayerBindings=$58C;ShipBinding=$3CC;BindingScript=4;ListData=4;ListCount=8;
type TLookup=function(Ship,Script:Pointer):Pointer;register;
 TIsClass=function(Obj,ClassRef:Pointer):Boolean;register;
var Original,ClassCell,IsClass:Pointer;Root:Pointer;Valid,Disabled:Boolean;
 CachedMode:Integer;Compared,Different,Optimized,Skipped:LongInt;
{$IFDEF GE_TESTHOOKS}
 TestMode:Integer=-1;
{$ENDIF}
function Field(P:Pointer;Offset:Integer):Pointer;inline;
begin Result:=PPointer(PByte(P)+Offset)^;end;
function PinModule(Flags:DWORD;Name:PWideChar;var Module:HMODULE):BOOL;stdcall;
 external 'kernel32' name 'GetModuleHandleExW';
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
  CachedMode:=LangGetInt('DLLSettings.ScriptOptimizations.ShipBinding',0);Valid:=True;end;
 Result:=CachedMode;
end;
function Predict(Ship,Script:Pointer;out Found:Pointer):Boolean;
var List,Data,Item:Pointer;N,I:Integer;
begin
 Result:=False;Found:=nil;if Ship=nil then Exit;
 if not TIsClass(IsClass)(Ship,PPointer(ClassCell)^)then begin
  Found:=Field(Ship,ShipBinding);Exit(True);
 end;
 List:=Field(Ship,PlayerBindings);if List=nil then Exit;
 N:=PInteger(PByte(List)+ListCount)^;if N>4000000 then Exit;
 Data:=Field(List,ListData);if(N>0)and(Data=nil)then Exit;
 for I:=0 to N-1 do begin
  Item:=PPointer(PByte(Data)+I*4)^;if Item=nil then Exit;
  if Field(Item,BindingScript)=Script then begin Found:=Item;Exit(True);end;
 end;
 Result:=True;
end;
function Lookup(Ship,Script:Pointer):Pointer;register;
var Predicted:Pointer;M:Integer;Planned:Boolean;Error:DWORD;
begin
 Error:=GetLastError;Planned:=False;M:=0;
 try
  if not Disabled then begin M:=Mode;
   if M in[1,2]then Planned:=Predict(Ship,Script,Predicted);end;
 except Disabled:=True;OptRecord(optBinding,optError);
  GeLog('ScriptOptimizations ScriptBindingLookup planning exception; disabled, original');end;
 SetLastError(Error);
 if not Planned then begin
  if M in[1,2]then InterlockedIncrement(Skipped);OptRecord(optBinding,optSkipped);
  Exit(TLookup(Original)(Ship,Script));
 end;
 if M=1 then begin InterlockedIncrement(Optimized);OptRecord(optBinding,optOptimized);Exit(Predicted);end;
 Result:=TLookup(Original)(Ship,Script);Error:=GetLastError;
 try
  InterlockedIncrement(Compared);OptRecord(optBinding,optCompared);
  if Result<>Predicted then begin InterlockedIncrement(Different);OptRecord(optBinding,optDifferent);Disabled:=True;
   GeLog('ScriptOptimizations ShipBinding differs; original retained, disabled');end;
 finally SetLastError(Error);end;
end;
procedure Report(A,B:PtrUInt);cdecl;
begin
 if(Compared+Different+Skipped=0)or((Mode<>2)and not Disabled)then Exit;
 GeLog('ScriptOptimizations ShipBinding compared='+IntToStr(Compared)+
  ' different='+IntToStr(Different)+' optimized='+IntToStr(Optimized)+' skipped='+IntToStr(Skipped));
end;
function ScriptBindingLookup_Install:Boolean;
var Module:HMODULE;
begin
 if Original<>nil then Exit(True);Result:=False;
 if not GeSymsOk(['ScriptOpt.ShipBinding','ScriptOpt.TPlayerClassCell','F_IsClass'])then Exit;
 ClassCell:=Pointer(GeSym('ScriptOpt.TPlayerClassCell'));IsClass:=Pointer(GeSym('F_IsClass'));
 if not PinModule(1 or 4,PWideChar(@Lookup),Module)then Exit;
 Result:=SolHookEntryAuto(Api,'ScriptOpt.ShipBinding','SolScriptOptimizations',
  GeSym('ScriptOpt.ShipBinding'),'',@Lookup,@Original)=GH_OK;
 if Result then begin ScriptOptOnReload(@Reloaded);ScriptOptOnReport(@Report);end;
end;
function ScriptBindingLookup_State:TOptState;
begin Result.Installed:=(Original<>nil);Result.Disabled:=Disabled;end;
{$IFDEF GE_TESTHOOKS}
{$I script_binding_lookup_test.inc}
{$ENDIF}
end.
