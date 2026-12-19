{ One current visit per protected ship. Never set player.TruceShip directly.
  A one-to-one truce is not the source of truth for multiple paying ships. }
function Payee(t,collector,st:Pointer;amount:LongInt):Pointer;
var a:Pointer;
begin
  Result:=nil;
  if not rbEnabled or (amount<=0) or not ClanWarrior(collector) or
    not Civil(t) or not PirateSpace(st) or (ptrAt(t,rStar)<>st) or
    (ptrAt(collector,rStar)<>st) or Covered(t,st) or (b(st,rBattle)<>0) then Exit;
  a:=AuthorityHere(st);
  if (a=nil) or (b(a,rSilent)<>0) or (b(t,rSilent)<>0) or
    (num(a,rCash)<0) or (num(a,rCash)>100000000-amount) or Threatens(t,a) then Exit;
  if RebuildInfo(t,rbPassKey,True)<>nil then Result:=a
end;

procedure GrantPass(t,a,st:Pointer;amount:LongInt);
var l,g:Pointer;e:PInfo;i,n:LongInt;
begin
  e:=RebuildInfo(t,rbPassKey,False);if e=nil then Exit;
  e^.planet:=1;e^.points:=num(st,rId);e^.updated:=num(a,rId);
  l:=StarShips(st);n:=0;
  if l<>nil then for i:=0 to LCount(l)-1 do begin
    g:=LGet(l,i);
    if not ClanWarrior(g) or (ptrAt(g,rStar)<>st) then Continue;
    Inc(n);
    if not ClearShip(g) then Continue;
    ClearPursuit(g,t);
    if ptrAt(t,rEnemy)=g then ClearPursuit(t,g)
  end;
  if rbTrace then GeLog('Rebuild: pass star='+IntToStr(e^.points)+' ship='+IntToStr(num(t,rId))+
    ' authority='+IntToStr(e^.updated)+' fee='+IntToStr(amount)+' warriors='+IntToStr(n))
end;

function RebuildRansom(s,t:Pointer;amount:LongInt):Boolean;
var a,st:Pointer;
begin
  Result:=False;
  if not rbEnabled or rbSolar or not ClanWarrior(s) or not ClearShip(s) or
     not Civil(t) or (amount<=0) or (amount>num(t,rCash)) then Exit;
  st:=ptrAt(s,rStar);
  if Covered(t,st) then Exit(True);
  a:=Payee(t,s,st,amount);if a=nil then Exit;
  TRaidSet(fnMoney)(t,num(t,rCash)-amount);
  TRaidSet(fnMoney)(a,num(a,rCash)+amount);
  GrantPass(t,a,st,amount);
  Result:=True
end;
