unit script_opt_test_report;
{$mode delphi}{$H+}{$pointermath on}
interface
function ScriptOptTestReport_Install:Boolean;
{$IFDEF GE_TESTHOOKS}
function ScriptOptTestReport_SelfTest:LongInt;
{$ENDIF}
implementation
uses Windows,SysUtils,gh_types,gh_client,sol_engine,sol_lang,sol_script_gateway,script_opt_scope,
 script_opt_events,
 script_optimizations,script_array_sort,script_array_bulk,script_link_cache,
 script_binding_lookup,script_scalar_logic;
const CodeLocals=24;CellKind=8;CellInt=12;
type TFind=function(Values:Pointer;Name:PWideChar):Pointer;register;
var FindCell:TFind;Ready,ConfigValid,CachedEnabled:Boolean;CachedRoot:Pointer;NextSession:LongInt;
{$IFDEF GE_TESTHOOKS}
 TestEnabled:Boolean;
{$ENDIF}
threadvar SessionStack,SessionReturn:LongWord;SessionId:LongInt;SessionCode:Pointer;
function Enabled:Boolean;
var Root:Pointer;
begin
{$IFDEF GE_TESTHOOKS}
 if TestEnabled then Exit(True);
{$ENDIF}
 Root:=LangRoot;
 if not ConfigValid or(Root<>CachedRoot)then begin
  CachedRoot:=Root;CachedEnabled:=LangGetInt('DLLSettings.ScriptOptimizations.TestReport',0)=1;
  ConfigValid:=True;
 end;
 Result:=CachedEnabled;
end;
function Local(Code:Pointer;Name:PWideChar):Pointer;
var Values:Pointer;
begin
 Result:=nil;if Code=nil then Exit;
 Values:=PPointer(PByte(Code)+CodeLocals)^;
 if Values<>nil then Result:=FindCell(Values,Name);
end;
function ReadInt(Code:Pointer;Name:PWideChar;Default:Integer):Integer;
var Cell:Pointer;
begin
 Result:=Default;Cell:=Local(Code,Name);
 if(Cell<>nil)and(PByte(PByte(Cell)+CellKind)^=1)then Result:=PInteger(PByte(Cell)+CellInt)^;
end;
function State(F:TOptFeature):TOptState;
begin
 case F of
  optCopyFast,optCopy:Result:=ScriptOptimizations_State;
  optSort:Result:=ScriptArraySort_State;
  optCreate:Result:=ScriptArrayBulk_State;
  optLink:Result:=ScriptLinkCache_State;
  optBinding:Result:=ScriptBindingLookup_State;
  optLogic:Result:=ScriptScalarLogic_State;
 end;
end;
function HookFaulted(F:TOptFeature):Boolean;
var Names:array[0..1]of PAnsiChar;I,H:Integer;
begin
 Result:=False;if(Api=nil)or not Assigned(Api^.Hits)then Exit;
 Names[0]:=nil;Names[1]:=nil;
 case F of
  optCopyFast:begin Names[0]:='ScriptOpt.CopyFast.Begin';Names[1]:='ScriptOpt.CopyFast.End';end;
  optCopy:begin Names[0]:='ScriptOpt.Copy.Begin';Names[1]:='ScriptOpt.Copy.End';end;
  optSort:Names[0]:='ScriptOpt.ArraySort';
  optCreate:Names[0]:='ScriptOpt.ArrayCreate';
  optLink:Names[0]:='ScriptOpt.LinkLookup';
  optBinding:Names[0]:='ScriptOpt.ShipBinding';
  optLogic:begin Names[0]:='ScriptOpt.ScalarAnd';Names[1]:='ScriptOpt.ScalarOr';end;
 end;
 for I:=0 to 1 do if Names[I]<>nil then begin
  H:=Api^.Hits(Names[I]);if(H<0)and(H<>-1)then Exit(True);
 end;
end;
procedure BeginRun(A,B:PtrUInt);cdecl;
var R:PSolScriptSnapshot;Discard:TOptScopeCounts;Error:DWORD;
begin
 Error:=GetLastError;
 try
  try
   if not Ready then Exit;
   R:=PSolScriptSnapshot(A);if R=nil then Exit;
   if OptScopeActive then begin
    if R^.SavedEsp<SessionStack then Exit; { nested code is part of its outer session }
    OptScopeEnd(Discard);
    SessionCode:=nil;
    GeLog('SO_OPT_REPORT ABORTED session='+IntToStr(SessionId)+' reason=previous_run_did_not_return');
   end;
   if not Enabled then Exit;
   if Local(Pointer(R^.Eax),OptScopeMarker)=nil then Exit;
   if not OptScopeBegin then Exit;
   SessionStack:=R^.SavedEsp;SessionReturn:=R^.ReturnAddress;SessionCode:=Pointer(R^.Eax);
   SessionId:=InterlockedIncrement(NextSession);
   GeLog('SO_OPT_REPORT BEGIN session='+IntToStr(SessionId)+' thread='+IntToStr(GetCurrentThreadId));
  except
   if OptScopeActive then OptScopeEnd(Discard);
   GeLog('SO_OPT_REPORT ERROR begin; no acceptance');
  end;
 finally SetLastError(Error);end;
end;
procedure EndRun(A,B:PtrUInt);cdecl;
var R:PSolScriptSnapshot;Counts:TOptScopeCounts;F:TOptFeature;S:TOptState;
 Errors,Run,Marker,Passed,M:Integer;Status,Total,Detail:AnsiString;Failed:Boolean;Error:DWORD;
begin
 Error:=GetLastError;
 try
  try
   if not Ready or not OptScopeActive then Exit;
   R:=PSolScriptSnapshot(A);if(R=nil)or(R^.SavedEsp<>SessionStack)or(R^.ReturnAddress<>SessionReturn)then Exit;
   OptScopeEnd(Counts);
   Errors:=ReadInt(SessionCode,OptScopeErrors,-1);
   Marker:=ReadInt(SessionCode,OptScopeMarker,-1);
   Run:=ReadInt(SessionCode,'opt_run_id',-1);Passed:=0;Failed:=Errors>0;
   for F:=Low(F)to High(F)do begin
    S:=State(F);M:=LangGetInt('DLLSettings.ScriptOptimizations.'+WideString(OptFeatureName(F)),0);
    if S.Disabled or HookFaulted(F)or(Counts[F].Different<>0)or(Counts[F].Errors<>0)then begin
     Status:='FAIL';Failed:=True;
    end else if M=0 then Status:='ORIGINAL'
    else if not S.Installed then Status:='NOT_INSTALLED'
    else if Counts[F].Compared=0 then begin
     if Counts[F].Optimized>0 then Status:='NOT_COMPARED'else Status:='NOT_RUN';
    end else if(F=optLogic)and((Counts[F].BranchA=0)or(Counts[F].BranchB=0))then Status:='NOT_RUN'
    else begin Status:='PASS';Inc(Passed);end;
    Detail:='';
    if F=optLogic then Detail:=' and_compared='+IntToStr(Counts[F].BranchA)+' or_compared='+IntToStr(Counts[F].BranchB);
    GeLog('SO_OPT_REPORT session='+IntToStr(SessionId)+' feature='+OptFeatureName(F)+
     ' mode='+IntToStr(M)+' status='+Status+' compared='+IntToStr(Counts[F].Compared)+
     ' different='+IntToStr(Counts[F].Different)+' optimized='+IntToStr(Counts[F].Optimized)+
     ' skipped='+IntToStr(Counts[F].Skipped)+' errors='+IntToStr(Counts[F].Errors)+Detail);
   end;
   if Failed then Total:='FAIL'
   else if(Errors=0)and(Marker=1)and(Passed=7)then Total:='PASS'
   else Total:='INCOMPLETE';
   GeLog('SO_OPT_REPORT END session='+IntToStr(SessionId)+' run='+IntToStr(Run)+
    ' marker='+IntToStr(Marker)+' script_errors='+IntToStr(Errors)+' native_pass='+IntToStr(Passed)+'/7 status='+Total);
   SessionCode:=nil;
  except
   if OptScopeActive then OptScopeEnd(Counts);
   SessionCode:=nil;GeLog('SO_OPT_REPORT ERROR end; no acceptance');
  end;
 finally SetLastError(Error);end;
end;
function InstallNow:Boolean;
begin
 if Ready then Exit(True);Result:=False;
 if not GeSymsOk(['ScriptRuntime.TVarArrayEC.GetVarNE'])then Exit;
 FindCell:=TFind(Pointer(GeSym('ScriptRuntime.TVarArrayEC.GetVarNE')));
 if not EnsureScriptRunGateway then Exit;
 if not GeOn(ScriptRunBeginEvent,@BeginRun)then Exit;
 if not GeOn(ScriptRunEndEvent,@EndRun)then Exit;
 Ready:=True;Result:=True;
end;
procedure Prepare(A,B:PtrUInt);cdecl;
begin
 if Ready then Exit;ConfigValid:=False;
 if Enabled then InstallNow;
end;
procedure Reloaded(A,B:PtrUInt);cdecl;
begin ConfigValid:=False;end;
function ScriptOptTestReport_Install:Boolean;
begin
 Result:=False;if not EnsureScriptCompileGateway then Exit;
 Result:=GeOn(EV_MAP_FRAME,@Prepare)and GeOn(EV_NEWGAME_THREAD,@Prepare)and
  GeOn(EV_SCRIPT_REGISTRY_CHANGED,@Prepare)and GeOn(ScriptCompileBeginEvent,@Prepare)and
  ScriptOptOnReport(@Prepare)and ScriptOptOnReload(@Reloaded);
end;
{$IFDEF GE_TESTHOOKS}
{$I script_opt_test_report_test.inc}
{$ENDIF}
end.
