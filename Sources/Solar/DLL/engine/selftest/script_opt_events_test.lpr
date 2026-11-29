program script_opt_events_test;
{$mode delphi}{$H+}
uses SysUtils,gh_types,sol_engine,script_opt_events;
var Fake:TSolHookApi;DispatchReload,DispatchReport:TSolEventProc;
 Subscriptions,A,B:Integer;
function Subscribe(Name:PAnsiChar;Callback:TSolEventProc;Owner:PAnsiChar):LongInt;cdecl;
begin
 Inc(Subscriptions);if AnsiString(Name)=EV_LANG_RELOADED then DispatchReload:=Callback
 else if AnsiString(Name)=EV_DAY_END then DispatchReport:=Callback else Halt(2);
 Result:=1;
end;
procedure First(X,Y:PtrUInt);cdecl;
begin Inc(A);end;
procedure Second(X,Y:PtrUInt);cdecl;
begin Inc(B);end;
begin
 FillChar(Fake,SizeOf(Fake),0);Fake.Size:=SizeOf(Fake);Fake.Version:=2;
 Fake.Subscribe:=@Subscribe;GeAttach(@Fake);
 if not(ScriptOptOnReload(@First)and ScriptOptOnReload(@First)and ScriptOptOnReload(@Second))then Halt(3);
 if not(ScriptOptOnReport(@First)and ScriptOptOnReport(@First))then Halt(4);
 if Subscriptions<>2 then Halt(5);
 DispatchReload(0,0);if(A<>1)or(B<>1)then Halt(6);
 DispatchReport(0,0);if(A<>2)or(B<>1)then Halt(7);
 Writeln('PASS script event fan-out, one subscription and idempotent callbacks');
end.
