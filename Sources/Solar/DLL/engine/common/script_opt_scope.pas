unit script_opt_scope;
{$mode delphi}{$H+}{$INLINE ON}
interface
type
 TOptFeature=(optCopyFast,optCopy,optSort,optCreate,optLink,optBinding,optLogic);
 TOptEvent=(optCompared,optDifferent,optOptimized,optSkipped,optError,optBranchA,optBranchB);
 TOptCounts=record Compared,Different,Optimized,Skipped,Errors,BranchA,BranchB:LongInt;end;
 TOptScopeCounts=array[TOptFeature]of TOptCounts;
 TOptState=record Installed,Disabled:Boolean;end;
const OptScopeMarker:PWideChar='__sol_script_opt_test';
      OptScopeErrors:PWideChar='opt_errors';
var ActiveScopes:LongInt; { engine-internal; public so FPC can inline the guard }
function OptFeatureName(Feature:TOptFeature):AnsiString;
function OptScopeBegin:Boolean;
function OptScopeActive:Boolean;
procedure OptScopeEnd(out Counts:TOptScopeCounts);
procedure RecordActive(Feature:TOptFeature;Event:TOptEvent);
procedure OptRecord(Feature:TOptFeature;Event:TOptEvent);inline;
implementation
uses Windows;
threadvar Active:Boolean;Current:TOptScopeCounts;
function OptFeatureName(Feature:TOptFeature):AnsiString;
const Names:array[TOptFeature]of AnsiString=('CopyFromFast','CopyFrom','ArraySort',
 'ArrayCreate','LinkAllLookup','ShipBinding','ScalarLogic');
begin Result:=Names[Feature];end;
function OptScopeBegin:Boolean;
begin
 Result:=not Active;if not Result then Exit;
 FillChar(Current,SizeOf(Current),0);Active:=True;InterlockedIncrement(ActiveScopes);
end;
function OptScopeActive:Boolean;
begin Result:=False;if ActiveScopes<>0 then Result:=Active;end;
procedure OptScopeEnd(out Counts:TOptScopeCounts);
begin
 Counts:=Current;
 if Active then begin Active:=False;InterlockedDecrement(ActiveScopes);end;
end;
procedure RecordActive(Feature:TOptFeature;Event:TOptEvent);
var Error:DWORD;
begin
 Error:=GetLastError;
 try
  if not Active then Exit;
  case Event of
  optCompared:Inc(Current[Feature].Compared);
  optDifferent:Inc(Current[Feature].Different);
  optOptimized:Inc(Current[Feature].Optimized);
  optSkipped:Inc(Current[Feature].Skipped);
  optError:Inc(Current[Feature].Errors);
  optBranchA:Inc(Current[Feature].BranchA);
  optBranchB:Inc(Current[Feature].BranchB);
  end;
 finally SetLastError(Error);end;
end;
procedure OptRecord(Feature:TOptFeature;Event:TOptEvent);inline;
begin
 { This guard can be inlined: the TLS access stays in the cold helper. }
 if ActiveScopes<>0 then RecordActive(Feature,Event);
end;
end.
