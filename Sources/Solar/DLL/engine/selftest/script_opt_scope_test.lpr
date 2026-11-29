program script_opt_scope_test;
{$mode delphi}{$H+}{$INLINE ON}
uses Classes,SysUtils,script_opt_scope;
type TWorker=class(TThread)
 protected procedure Execute;override;
 public Counts:TOptScopeCounts;Worked:Boolean;
 end;
var W:TWorker;Counts:TOptScopeCounts;Checks:Integer;
procedure Check(B:Boolean);
begin Inc(Checks);if not B then raise Exception.Create('scope check '+IntToStr(Checks));end;
procedure TWorker.Execute;
begin
 OptRecord(optCopyFast,optCompared); { another thread has a scope; this one does not }
 Worked:=OptScopeBegin;
 OptRecord(optCopy,optDifferent);OptRecord(optLogic,optBranchB);
 OptScopeEnd(Counts);
end;
begin
 SetHeapTraceOutput('out/script_opt_scope.heap.log');HaltOnNotReleased:=True;
 OptRecord(optCopyFast,optCompared);Check(OptScopeBegin);Check(not OptScopeBegin);
 OptRecord(optCopyFast,optCompared);OptRecord(optCopy,optSkipped);
 OptRecord(optLogic,optBranchA);
 W:=TWorker.Create(True);
 try
  W.Start;W.WaitFor;
  Check(W.Worked);Check(W.Counts[optCopy].Different=1);
  Check(W.Counts[optCopyFast].Compared=0);Check(W.Counts[optLogic].BranchB=1);
 finally W.Free;end;
 Check(OptScopeActive);OptScopeEnd(Counts);Check(not OptScopeActive);
 Check(Counts[optCopyFast].Compared=1);Check(Counts[optCopy].Compared=0);
 Check(Counts[optCopy].Skipped=1);Check(Counts[optCopy].Different=0);
 Check(Counts[optLogic].BranchA=1);Check(Counts[optLogic].BranchB=0);
 Check(OptScopeBegin);OptScopeEnd(Counts);Check(Counts[optCopyFast].Compared=0);
 Writeln('PASS diagnostic scope reset, independent features and thread isolation ',Checks);
end.
