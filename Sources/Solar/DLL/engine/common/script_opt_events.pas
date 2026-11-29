unit script_opt_events;
{$mode delphi}{$H+}
{ SolEngine-local event fan-out: one SolHook subscriber per event, regardless
  of the number of point optimizations. No optimization algorithms here. }
interface
uses gh_types;
function ScriptOptOnReload(Callback:TSolEventProc):Boolean;
function ScriptOptOnReport(Callback:TSolEventProc):Boolean;
implementation
uses sol_engine;
const MaxClients=32;
type TCallbacks=array[0..MaxClients-1]of TSolEventProc;
var Reloaders,Reporters:TCallbacks;ReloadCount,ReportCount:Integer;
procedure Reload(A,B:PtrUInt);cdecl;
var I:Integer;
begin for I:=0 to ReloadCount-1 do Reloaders[I](A,B);end;
procedure Report(A,B:PtrUInt);cdecl;
var I:Integer;
begin for I:=0 to ReportCount-1 do Reporters[I](A,B);end;
function Add(var Clients:TCallbacks;var Count:Integer;Callback,Dispatcher:TSolEventProc;
 const Event:AnsiString):Boolean;
var I:Integer;
begin
 Result:=False;if not Assigned(Callback)then Exit;
 for I:=0 to Count-1 do if @Clients[I]=@Callback then Exit(True);
 if Count=MaxClients then Exit;
 if(Count=0)and not GeOn(Event,Dispatcher)then Exit;
 Clients[Count]:=Callback;Inc(Count);Result:=True;
end;
function ScriptOptOnReload(Callback:TSolEventProc):Boolean;
begin Result:=Add(Reloaders,ReloadCount,Callback,@Reload,EV_LANG_RELOADED);end;
function ScriptOptOnReport(Callback:TSolEventProc):Boolean;
begin Result:=Add(Reporters,ReportCount,Callback,@Report,EV_DAY_END);end;
end.
