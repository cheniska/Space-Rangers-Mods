{ Mobile clan guard. No new ship class. Role.points is the assigned system ID,
  role.updated is the last strategic order day. Never retain object pointers. }
function RebuildPunisher(s:Pointer):Boolean;
var e:PInfo;
begin
  Result:=False;
  if not rbEnabled or not rbHunt or not ClanWarrior(s) then Exit;
  e:=RebuildInfo(s,rbRoleKey,False);
  Result:=(e<>nil) and (e^.planet=1)
end;

function RebuildRecovery:LongInt;
begin
  if rbEnabled then Result:=rbRecovery else Result:=1
end;

{ aScript.IsStarProtectedByScript, fields shared by retail and autoplay. }
function ProtectedStar(gal,st:Pointer):Boolean;
var scripts,bindings,x:Pointer;i,j:LongInt;
begin
  Result:=True;
  if b(st,$D8)<>0 then Exit;
  scripts:=ptrAt(gal,$150);if scripts=nil then Exit;
  for i:=0 to LCount(scripts)-1 do begin
    x:=LGet(scripts,i);if x=nil then Continue;
    bindings:=ptrAt(x,$10);if bindings=nil then Continue;
    for j:=0 to LCount(bindings)-1 do begin
      x:=LGet(bindings,j);
      if (x<>nil) and (b(x,$0D)<>0) and (ptrAt(x,$1C)=st) then Exit
    end
  end;
  Result:=False
end;

function FreeWarrior(g,pl:Pointer):Boolean;
begin
  Result:=ClearShip(g) and (b(g,rSilent)=0) and (TNormal(rbNormal)(g)<>0) and
    ((pl=nil) or ((ptrAt(pl,rQuestKill)<>g) and (ptrAt(pl,rQuestDefend)<>g)))
end;

function HasClanForce(st:Pointer):Boolean;
var l,g:Pointer;i:LongInt;
begin
  Result:=False;l:=StarShips(st);if l=nil then Exit;
  for i:=0 to LCount(l)-1 do begin
    g:=LGet(l,i);
    if ClanWarrior(g) and (TNormal(rbNormal)(g)<>0) then Exit(True)
  end
end;

procedure RoutePunisher(gal,g,pl:Pointer;turn:LongInt);
var s:nd_core.TShip;st,dst,target:nd_core.TStar;
    e:PInfo;i,dist,reach,priority,score,top,reason:LongInt;
    retreat,local,ready:Boolean;
begin
  if rbTrace and ((turn mod 30)=0) then GeLog('Rebuild: patrol day='+IntToStr(turn)+
    ' ship='+IntToStr(num(g,rId))+' free='+IntToStr(Ord(FreeWarrior(g,pl)))+
    ' order='+IntToStr(b(g,rOrder))+' armed='+IntToStr(b(g,rArmed))+
    ' enemy='+IntToStr(Ord(ptrAt(g,rEnemy)<>nil))+' fear='+IntToStr(b(g,rFear)));
  if not FreeWarrior(g,pl) or (b(g,rOrder)>1) then Exit;
  s:=nd_core.TShip(g);st:=s.CurrentStar;
  if (st=nil) or (StarTagP(st)^<>nil) or (StarHostileTagP(st)^<>nil) then Exit;
  e:=RebuildInfo(g,rbRoleKey,False);
  if (ptrAt(g,rHull)=nil) or (num(ptrAt(g,rHull),rWeight)<=0) then Exit;
  retreat:=(b(g,rFear)<>0) or (s.GetHullIntegrityPercent<40);
  local:=PirateSpace(st);
  if not retreat and ((st.Battle<>0) or (ptrAt(g,rEnemy)<>nil)) then Exit;
  if retreat and local and (st.Battle=0) then Exit;
  if rbTrace and (turn mod 30=0) then GeLog('Rebuild: route ship='+IntToStr(num(g,rId))+
    ' protected='+IntToStr(Ord(ProtectedStar(gal,st)))+' nokling='+IntToStr(b(st,$D8))+
    ' age='+IntToStr(turn-e^.updated)+' cached='+IntToStr(num(g,$C8))+
    ' jump='+IntToStr(s.GetFuelLimitedJumpRange));
  if (turn-e^.updated<5) or ProtectedStar(gal,st) then Exit;
  reach:=s.GetFuelLimitedJumpRange;if reach<=0 then Exit;
  target:=nil;top:=0;reason:=0;
  ready:=local and not retreat and (turn-e^.updated>=30) and
    (b(g,rArmed)<>0) and (s.GetHullIntegrityPercent>=80);
  if rbTrace and (turn mod 30=0) then GeLog('Rebuild: reach ship='+IntToStr(num(g,rId))+
    ' range='+IntToStr(reach)+' ready='+IntToStr(Ord(ready))+' stars='+IntToStr(Length(st.StarDistances)));
  for i:=0 to High(st.StarDistances) do begin
    dist:=st.StarDistances[i]._p0;
    if dist>reach then Break;
    dst:=st.StarDistances[i].Star;
    if (dst=nil) or (dst=st) or (StarTagP(dst)^<>nil) or (StarHostileTagP(dst)^<>nil) then Continue;
    priority:=0;
    if PirateSpace(dst) then begin
      if retreat then begin if dst.Battle=0 then priority:=5 end
      else if dst.Battle<>0 then begin if b(g,rArmed)>0 then priority:=4 end
      else if not local then priority:=3
      else if ready and (turn-e^.updated>=60) then begin
        if num(dst,rId)=e^.points then priority:=1
        else if (num(st,rId)=e^.points) and (dist*2<=reach) then priority:=1
      end
    end else if ready and (dst.ControlFaction=0) and (dst.Battle<>0) and
        (dist*2<=reach) and ((pl=nil) or (ptrAt(pl,rStar)<>Pointer(dst))) then begin
      { Support an existing clan assault, never start an invasion. }
      if HasClanForce(dst) then priority:=2
    end;
    score:=priority*10000-dist;
    if (priority=0) or (score<=top) or ProtectedStar(gal,dst) then Continue;
    target:=dst;top:=score;reason:=priority
  end;
  if target=nil then Exit;
  nd_core.OrderJump(s,target,True);
  if (s.Order=3) and (s.OrderTarget=Pointer(target)) then begin
    e^.updated:=turn;
    if rbTrace then GeLog('Rebuild: sortie day='+IntToStr(turn)+' ship='+IntToStr(num(g,rId))+
      ' src='+IntToStr(num(st,rId))+' dst='+IntToStr(num(target,rId))+' reason='+IntToStr(reason))
  end
end;

procedure PunisherDay(gal,pl:Pointer;turn:LongInt);
var stars,st,l,g,best:Pointer;i,j,n,guards:LongInt;e:PInfo;busy:array of Boolean;
    appoint:Boolean;
begin
  if not rbHunt then Exit;
  appoint:=(turn mod rbInterval)=0;
  if not appoint and ((turn mod 5)<>0) then Exit;
  stars:=GalStars(gal);if stars=nil then Exit;
  if appoint then SetLength(busy,LCount(stars));
  for i:=0 to LCount(stars)-1 do begin
    st:=LGet(stars,i);l:=StarShips(st);if l=nil then Continue;
    for j:=0 to LCount(l)-1 do begin
      g:=LGet(l,j);
      if not RebuildPunisher(g) then Continue;
      if appoint then begin
        e:=RebuildInfo(g,rbRoleKey,False);
        for n:=0 to High(busy) do
          if num(LGet(stars,n),rId)=e^.points then begin busy[n]:=True;Break end
      end;
      if ptrAt(g,rStar)=st then RoutePunisher(gal,g,pl,turn)
    end
  end;
  if not appoint then Exit;
  for i:=0 to High(busy) do begin
    st:=LGet(stars,i);
    if busy[i] or not PirateSpace(st) or (b(st,rBattle)<>0) or ProtectedStar(gal,st) then Continue;
    l:=StarShips(st);if l=nil then Continue;
    best:=nil;
    for j:=0 to LCount(l)-1 do begin
      g:=LGet(l,j);
      if not ClanWarrior(g) or not AtHome(g,st) or not FreeWarrior(g,pl) or
        RebuildAuthority(g) or RebuildPunisher(g) or (b(g,rRank)>4) or (b(g,rOrder)>1) then Continue;
      { Do not turn the last local soldier of a planet into a mobile unit. }
      guards:=0;
      for n:=0 to LCount(l)-1 do
        if ClanWarrior(LGet(l,n)) and (ptrAt(LGet(l,n),rHome)=ptrAt(g,rHome)) and
          not RebuildAuthority(LGet(l,n)) and not RebuildPunisher(LGet(l,n)) and
          FreeWarrior(LGet(l,n),pl) then Inc(guards);
      if guards<2 then Continue;
      if (best=nil) or (b(g,rRank)>b(best,rRank)) or
        ((b(g,rRank)=b(best,rRank)) and (num(g,rId)<num(best,rId))) then best:=g
    end;
    if best=nil then Continue;
    e:=RebuildInfo(best,rbRoleKey,True);if e=nil then Continue;
    e^.planet:=1;e^.points:=num(st,rId);e^.updated:=turn;
    PByte(PtrUInt(best)+rRank)^:=5;PCardinal(PtrUInt(best)+$50C)^:=0;
    if rbTrace then GeLog('Rebuild: punisher day='+IntToStr(turn)+' star='+IntToStr(e^.points)+' ship='+IntToStr(num(best,rId)))
  end
end;
