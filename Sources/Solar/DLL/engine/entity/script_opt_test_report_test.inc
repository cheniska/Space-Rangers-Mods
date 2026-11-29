var FixtureMarker,FixtureErrors,FixtureRun:array[0..55]of Byte;
function FixtureFind(Values:Pointer;Name:PWideChar):Pointer;register;
begin
 Result:=nil;
 if Name=OptScopeMarker then Result:=@FixtureMarker
 else if Name=OptScopeErrors then Result:=@FixtureErrors
 else if WideString(Name)='opt_run_id'then Result:=@FixtureRun;
end;
function ScriptOptTestReport_SelfTest:LongInt;
type TRun=procedure(Code,Process:Pointer);register;
var Code,Unmarked:array[0..39]of Byte;Values:array[0..15]of Byte;OldFind:TFind;
 Counts:TOptScopeCounts;R,Nested:TSolScriptSnapshot;Before:Integer;
 procedure Require(B:Boolean;Code:Integer);
 begin if not B then raise Exception.Create(IntToStr(Code));end;
begin
 Result:=0;TestEnabled:=True;FillChar(R,SizeOf(R),0);
 if not Ready then SolEventRaiseIfAny(Api,SolEventId(Api,ScriptCompileBeginEvent),PtrUInt(@R),0);
 if not Ready then begin TestEnabled:=False;Exit(1);end;
 OldFind:=FindCell;FindCell:=@FixtureFind;
 FillChar(Code,SizeOf(Code),0);FillChar(Values,SizeOf(Values),0);
 PPointer(@Code[CodeLocals])^:=@Values;
 FillChar(FixtureMarker,SizeOf(FixtureMarker),0);FixtureMarker[CellKind]:=1;PInteger(@FixtureMarker[CellInt])^:=1;
 FillChar(FixtureErrors,SizeOf(FixtureErrors),0);FixtureErrors[CellKind]:=1;
 FillChar(FixtureRun,SizeOf(FixtureRun),0);FixtureRun[CellKind]:=1;PInteger(@FixtureRun[CellInt])^:=1;
 try
  try
   Before:=NextSession;
   { The real retail Run + shared gateway must pair BEGIN/END by their frame.
     Empty native code is valid, but must never be accepted as testing 7 paths. }
   TRun(Pointer(GeSym('ScriptRuntime.TCodeEC.Run')))(@Code,nil);
   Require(not OptScopeActive,10);Require(NextSession=Before+1,11);
   FillChar(R,SizeOf(R),0);R.Eax:=PtrUInt(@Code);R.SavedEsp:=1000;R.ReturnAddress:=2000;
   BeginRun(PtrUInt(@R),0);Require(OptScopeActive,20);
   OptRecord(optCopyFast,optCompared);
   Nested:=R;Nested.SavedEsp:=900;
   EndRun(PtrUInt(@Nested),0);Require(OptScopeActive,21);
   BeginRun(PtrUInt(@Nested),0);Require(NextSession=Before+2,22);
   EndRun(PtrUInt(@R),0);Require(not OptScopeActive,23);
   { A previous run without END becomes ABORTED, never a cumulative PASS. }
   BeginRun(PtrUInt(@R),0);OptRecord(optCopyFast,optCompared);
   BeginRun(PtrUInt(@R),0);OptScopeEnd(Counts);
   Require(Counts[optCopyFast].Compared=0,30);SessionCode:=nil;
   BeginRun(PtrUInt(@R),0);FillChar(Unmarked,SizeOf(Unmarked),0);
   Nested:=R;Nested.Eax:=PtrUInt(@Unmarked);
   BeginRun(PtrUInt(@Nested),0);Require(not OptScopeActive,31);
   Require(SessionCode=nil,32);
  except on E:Exception do begin Result:=StrToIntDef(E.Message,999);
   GeLog('ScriptOptTestReport self-test failed '+E.Message);end;end;
 finally
  if OptScopeActive then OptScopeEnd(Counts);
  SessionCode:=nil;FindCell:=OldFind;TestEnabled:=False;
 end;
end;
