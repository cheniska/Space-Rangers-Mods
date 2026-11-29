unit script_array_sort;
{$mode delphi}{$H+}{$pointermath on}
{$INLINE ON}
interface
uses script_opt_scope;
function ScriptArraySort_State:TOptState;
function ScriptArraySort_Install:Boolean;
{$IFDEF GE_TESTHOOKS}
function ScriptArraySort_SelfTest:LongInt;
{$ENDIF}
implementation
uses Windows,SysUtils,gh_types,gh_client,sol_engine,sol_lang,script_opt_events,script_sort_logic;
function GetModuleHandleExW(Flags:DWORD;Name:PWideChar;var Module:HMODULE):BOOL;stdcall;
 external 'kernel32' name 'GetModuleHandleExW';
type TSortFn=procedure(Args:PPointer;Last:Integer;Code:Pointer);register;
var Original:Pointer;Root:Pointer;Valid,Disabled:Boolean;CachedMode:Integer;
  Compared,Different,Optimized,Skipped:LongInt;
{$IFDEF GE_TESTHOOKS}
  TestMode:Integer=-1;
{$ENDIF}
procedure Reloaded(A,B:PtrUInt);cdecl;
begin Valid:=False;end;
function Mode:Integer;
var Current:Pointer;
begin
{$IFDEF GE_TESTHOOKS}
  if TestMode>=0 then Exit(TestMode);
{$ENDIF}
  Current:=LangRoot;
  if not Valid or(Current<>Root)then begin
    Root:=Current;CachedMode:=LangGetInt('DLLSettings.ScriptOptimizations.ArraySort',0);
    Valid:=True;
  end;
  Result:=CachedMode;
end;
procedure SortHook(Args:PPointer;Last:Integer;Code:Pointer);register;
var Plan:TSortPlan;M:Integer;Planned:Boolean;Error:DWORD;N:Integer;
begin
  Error:=GetLastError;Planned:=False;M:=0;
  try
    if not Disabled then begin
      M:=Mode;
      if M in[1,2]then Planned:=BuildSortPlan(Args,Last,M=2,Plan);
    end;
  except
    Disabled:=True;OptRecord(optSort,optError);GeLog('ScriptOptimizations ArraySort planning failed; original');
  end;
  SetLastError(Error);
  if not Planned then begin
    if M in[1,2]then InterlockedIncrement(Skipped);OptRecord(optSort,optSkipped);
    TSortFn(Original)(Args,Last,Code);Exit;
  end;
  if M=1 then begin ApplySortPlan(Plan);InterlockedIncrement(Optimized);OptRecord(optSort,optOptimized);Exit;end;
  { Only native code mutates the arrays in mode 2. Exceptions propagate intact. }
  TSortFn(Original)(Args,Last,Code);Error:=GetLastError;
  try
    N:=CompareSortPlan(Plan);InterlockedIncrement(Compared);OptRecord(optSort,optCompared);
    if N<>0 then begin
      InterlockedIncrement(Different);OptRecord(optSort,optDifferent);Disabled:=True;
      GeLog('ScriptOptimizations ArraySort differs; original retained, disabled');
    end;
  finally SetLastError(Error);end;
end;
procedure Report(A,B:PtrUInt);cdecl;
begin
  if(Compared+Different+Skipped=0)or((Mode<>2)and not Disabled)then Exit;
  GeLog('ScriptOptimizations ArraySort compared='+IntToStr(Compared)+
    ' different='+IntToStr(Different)+' optimized='+IntToStr(Optimized)+
    ' skipped='+IntToStr(Skipped));
end;
function ScriptArraySort_Install:Boolean;
var Module:HMODULE;
begin
  if Original<>nil then Exit(True);
  Result:=False;
  if not GeSymsOk(['ScriptOpt.ArraySort'])then Exit;
  if not GetModuleHandleExW(1 or 4,PWideChar(@SortHook),Module)then Exit;
  Result:=SolHookEntryAuto(Api,'ScriptOpt.ArraySort','SolScriptOptimizations',
    GeSym('ScriptOpt.ArraySort'),'',@SortHook,@Original)=GH_OK;
  if Result then begin ScriptOptOnReload(@Reloaded);ScriptOptOnReport(@Report);end;
end;
function ScriptArraySort_State:TOptState;
begin Result.Installed:=(Original<>nil);Result.Disabled:=Disabled;end;
{$IFDEF GE_TESTHOOKS}
{$I script_array_sort_test.inc}
{$ENDIF}
end.
