program profile_logic_test;
{$mode objfpc}{$H+}
uses profile_logic;
var S:TProfileStack;F:TProfileFrame;E,O:Int64;I:LongInt;
procedure Check(B:Boolean;const Name:string);
begin if not B then begin WriteLn('FAIL ',Name);Halt(1);end;end;
begin
  FillChar(S,SizeOf(S),0);
  Check(PushFrame(S,1000,10,1,0,nil,nil,nil),'outer push');
  Check(PushFrame(S,900,20,2,0,nil,nil,nil),'recursive push');
  Check(not StaleFrame(S,800),'deeper call is live');
  Check(PopFrame(S,50,F,E,O) and (E=30) and (O=30),'child timing');
  Check(PopFrame(S,80,F,E,O) and (E=70) and (O=40),'exclusive removes child once');
  Check(not PopFrame(S,90,F,E,O),'empty pop');
  PushFrame(S,1000,0,1,0,nil,nil,nil);
  Check(StaleFrame(S,1000),'exception followed by same stack position');
  Check(StaleFrame(S,1100),'exception unwound to caller');
  S.Depth:=0;
  for I:=0 to PROFILE_DEPTH-1 do Check(PushFrame(S,2000-I,0,I,0,nil,nil,nil),'bounded recursion');
  Check(not PushFrame(S,1,0,1,0,nil,nil,nil),'overflow refuses write');
  Check(OwnTicks(3,8)=0,'negative own clamped');
  WriteLn('PASS recursive/exclusive accounting, stale exception frames, depth bounds');
end.
