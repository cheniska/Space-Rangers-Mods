unit script_scalar_logic;
{$mode delphi}{$H+}{$pointermath on}
{$INLINE ON}
interface
uses script_opt_scope;
function ScriptScalarLogic_State:TOptState;
function ScriptScalarLogic_Install:Boolean;
{$IFDEF GE_TESTHOOKS}
function ScriptScalarLogic_SelfTest:LongInt;
{$ENDIF}
implementation
uses Windows,SysUtils,gh_types,gh_client,sol_engine,sol_lang,script_opt_events,sol_script_gateway;
const CellKind=8;CellInt=12;CellDword=16;CellSize=56;
type TBinary=procedure(Self,Left,Right:Pointer);register;
var Originals:array[0..1]of Pointer;Root:Pointer;Valid,Disabled,Ready:Boolean;
 CachedMode:Integer;Compared,Different,Optimized,Skipped:LongInt;
{$IFDEF GE_TESTHOOKS}
 TestMode:Integer=-1;
{$ENDIF}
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
  CachedMode:=LangGetInt('DLLSettings.ScriptOptimizations.ScalarLogic',0);Valid:=True;end;
 Result:=CachedMode;
end;
function Predict(Self,Left,Right:Pointer;Op:Integer;out Offset,Value:Integer):Boolean;
var K,R:Byte;A,B:Boolean;
begin
 Result:=False;
 if(Self=nil)or(Left=nil)or(Right=nil)then Exit;
 K:=PByte(PByte(Left)+CellKind)^;R:=PByte(PByte(Right)+CellKind)^;
 if not(K in[1,2])or(R>2)or(PByte(PByte(Self)+CellKind)^<>K)then Exit;
 if K=1 then Offset:=CellInt else Offset:=CellDword;
 A:=PLongWord(PByte(Left)+Offset)^<>0;
 case R of
  0:B:=False;1:B:=PLongWord(PByte(Right)+CellInt)^<>0;
  else B:=PLongWord(PByte(Right)+CellDword)^<>0;
 end;
 if Op=0 then Value:=Ord(A and B)else Value:=Ord(A or B);
 Result:=True;
end;
procedure Evaluate(Self,Left,Right:Pointer;Op:Integer);
var M,Offset,Value:Integer;Planned:Boolean;Expected:array[0..CellSize-1]of Byte;Error:DWORD;
begin
 if not Ready then begin TBinary(Originals[Op])(Self,Left,Right);Exit;end;
 Error:=GetLastError;Planned:=False;M:=0;
 try
  if not Disabled then begin M:=Mode;
   if M in[1,2]then Planned:=Predict(Self,Left,Right,Op,Offset,Value);end;
 except Disabled:=True;OptRecord(optLogic,optError);
  GeLog('ScriptOptimizations ScriptScalarLogic planning exception; disabled, original');end;
 SetLastError(Error);
 if not Planned then begin
  if M in[1,2]then InterlockedIncrement(Skipped);OptRecord(optLogic,optSkipped);
  TBinary(Originals[Op])(Self,Left,Right);Exit;
 end;
 if M=1 then begin
  PInteger(PByte(Self)+Offset)^:=Value;InterlockedIncrement(Optimized);OptRecord(optLogic,optOptimized);Exit;
 end;
 Move(Self^,Expected,CellSize);PInteger(@Expected[Offset])^:=Value;
 TBinary(Originals[Op])(Self,Left,Right);Error:=GetLastError;
 try
  InterlockedIncrement(Compared);OptRecord(optLogic,optCompared);
  if Op=0 then OptRecord(optLogic,optBranchA)else OptRecord(optLogic,optBranchB);
  if not CompareMem(Self,@Expected[0],CellSize)then begin
   InterlockedIncrement(Different);OptRecord(optLogic,optDifferent);Disabled:=True;
   GeLog('ScriptOptimizations ScalarLogic differs; original retained, disabled');
  end;
 finally SetLastError(Error);end;
end;
procedure AndHook(Self,Left,Right:Pointer);register;
begin Evaluate(Self,Left,Right,0);end;
procedure OrHook(Self,Left,Right:Pointer);register;
begin Evaluate(Self,Left,Right,1);end;
function InstallNow:Boolean;
var Module:HMODULE;
begin
 if Ready then Exit(True);Result:=False;
 if not GeSymsOk(['ScriptOpt.TVarEC.OAnd','ScriptOpt.TVarEC.OOr'])then Exit;
 if not PinModule(1 or 4,PWideChar(@AndHook),Module)then Exit;
 if SolHookEntryAuto(Api,'ScriptOpt.ScalarAnd','SolScriptOptimizations',
  GeSym('ScriptOpt.TVarEC.OAnd'),'',@AndHook,@Originals[0])<>GH_OK then Exit;
 if SolHookEntryAuto(Api,'ScriptOpt.ScalarOr','SolScriptOptimizations',
  GeSym('ScriptOpt.TVarEC.OOr'),'',@OrHook,@Originals[1])<>GH_OK then Exit;
 Ready:=True;Result:=True;
end;
procedure Prepare(A,B:PtrUInt);cdecl;
begin
 { Absent/OFF at startup never patches these hot scalar leaves. Read only
   after Lang exists; enabling later is supported at the next map frame. }
 if Ready then Exit;
 Valid:=False;
 if Mode in[1,2]then InstallNow;
end;
procedure Report(A,B:PtrUInt);cdecl;
begin
 if(Compared+Different+Skipped=0)or((Mode<>2)and not Disabled)then Exit;
 GeLog('ScriptOptimizations ScalarLogic compared='+IntToStr(Compared)+
  ' different='+IntToStr(Different)+' optimized='+IntToStr(Optimized)+' skipped='+IntToStr(Skipped));
end;
function ScriptScalarLogic_Install:Boolean;
begin
 { Compilation happens after the merged Lang is available on save loading;
   do not require a galaxy-map frame or a new-game event to enable this path.
   The callback is outside all benchmark intervals. }
 Result:=False;if not EnsureScriptCompileGateway then Exit;
 Result:=GeOn(EV_MAP_FRAME,@Prepare)and GeOn(EV_NEWGAME_THREAD,@Prepare)and
  GeOn(EV_SCRIPT_REGISTRY_CHANGED,@Prepare)and GeOn(ScriptCompileBeginEvent,@Prepare)and ScriptOptOnReload(@Reloaded)and
  ScriptOptOnReport(@Report)and ScriptOptOnReport(@Prepare);
end;
function ScriptScalarLogic_State:TOptState;
begin Result.Installed:=(Ready);Result.Disabled:=Disabled;end;
{$IFDEF GE_TESTHOOKS}
{$I script_scalar_logic_test.inc}
{$ENDIF}
end.
