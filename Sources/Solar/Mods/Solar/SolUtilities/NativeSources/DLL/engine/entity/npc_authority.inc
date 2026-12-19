{ Included by npc_raids.inc. Store ids only. No pointers survive a turn. }
const
  rbRoleKey='SR2RebuildPirateRole';
  rbPassKey='SR2RebuildPass';
var
  rbEnabled,rbTrace,rbSolar,rbReserve:Boolean;
  rbInterval,rbRecovery:LongInt; rbHunt:Boolean;
  rbAlloc,rbAdd,rbPlayer,rbNormal:Pointer;

function RebuildTracing:Boolean;
begin Result:=rbEnabled and rbTrace end;
function RebuildReserve:Boolean;
begin Result:=rbEnabled and rbReserve end;
procedure RebuildReload;
var mode:LongInt;
begin
  rbEnabled:=False;
  if not raidReady or (LangGetInt('SR2Rebuild.Pirates.Authority',0)<>1) then Exit;
  if (LangGetStr('ShipInfo.AddInfo.CustomInfos.SR2RebuildPirateRole.Description')=nil) or
     (LangGetStr('ShipInfo.AddInfo.CustomInfos.SR2RebuildPass.Description')=nil) then Exit;
  rbAlloc:=Pointer(GeSym('ScriptRuntime.Requests.GetMem'));
  rbAdd:=Pointer(GeSym('F_TListAdd'));
  rbPlayer:=Pointer(GeSym('F_Player'));
  rbNormal:=Pointer(GeSym('F_TShip_InNormalSpace'));
  if (rbAlloc=nil) or (rbAdd=nil) or (rbPlayer=nil) or (rbNormal=nil) then Exit;
  mode:=LangGetInt('SR2Rebuild.Pirates.ClanRobberyMode',0);
  rbSolar:=raidOn and raidGuard and (mode<>1);
  rbInterval:=EnsureRange(LangGetInt('SR2Rebuild.Pirates.AppointmentDays',30),1,360);
  rbTrace:=LangGetInt('SR2Rebuild.Pirates.Trace',0)=1;
  rbHunt:=(LangGetInt('SR2Rebuild.Pirates.Punisher',0)=1) and
    (GeSym('F_TShip_GetHullIntegrityPercent')<>0) and (GeSym('F_TShip_GetFuelLimitedJumpRange')<>0) and
    (GeSym('F_OrderApproach')<>0);
  rbRecovery:=EnsureRange(LangGetInt('SR2Rebuild.Pirates.EmptyGarrisonMultiplier',1),1,10);
  rbReserve:=LangGetInt('SR2Rebuild.Pirates.AuthorityReserve',0)=1;
  { Civil also runs without the optional SolNPC.Behavior module. }
  playerFn:=PtrUInt(rbPlayer);
  rbEnabled:=True;
  GeLog('Rebuild: authority on solar='+IntToStr(Ord(rbSolar)))
end;

function RebuildInfo(s:Pointer; const key:WideString; create:Boolean):PInfo;
var l:Pointer; i:LongInt; e:PInfo;
begin
  Result:=nil;
  if s=nil then Exit;
  l:=ptrAt(s,$390);if l=nil then Exit;
  for i:=0 to LCount(l)-1 do begin
    e:=PInfo(LGet(l,i));
    if (e<>nil) and (e^.deleted=0) and (e^.name=key) then Exit(e)
  end;
  if not create then Exit;
  Result:=TAlloc(rbAlloc)(SizeOf(TInfo));if Result=nil then Exit;
  FillChar(Result^,SizeOf(TInfo),0);
  Result^.name:=key;Result^.descr:='NoShow';Result^.initialized:=1;
  TAdd(rbAdd)(l,Result)
end;

function ClanWarrior(s:Pointer):Boolean;inline;
begin
  Result:=(s<>nil) and (b(s,rKind)=3) and (b(s,rOwner)=7) and
    (b(s,rVariant) in [1..3]) and (b(s,rDestroyed)=0)
end;

function RebuildAuthority(s:Pointer):Boolean;
var e:PInfo;
begin
  Result:=False;
  if not rbEnabled or not ClanWarrior(s) then Exit;
  e:=RebuildInfo(s,rbRoleKey,False);
  Result:=(e<>nil) and (e^.planet=2) and PirateSpace(ptrAt(s,rStar)) and
    (e^.points=num(ptrAt(s,rStar),rId))
end;

function AuthorityHere(st:Pointer):Pointer;
var l,g:Pointer;i:LongInt;e:PInfo;
begin
  Result:=nil;
  if not rbEnabled or not PirateSpace(st) then Exit;
  l:=StarShips(st);if l=nil then Exit;
  for i:=0 to LCount(l)-1 do begin
    g:=LGet(l,i);
    if not ClanWarrior(g) or not ClearShip(g) or (ptrAt(g,rStar)<>st) then Continue;
    e:=RebuildInfo(g,rbRoleKey,False);
    if (e<>nil) and (e^.planet=2) and (e^.points=num(st,rId)) and
       (TNormal(rbNormal)(g)<>0) then Exit(g)
  end
end;

procedure EndPass(s:Pointer;e:PInfo);
var stars,st,l,g:Pointer;i,j:LongInt;
begin
  e^.planet:=0;
  if rbTrace then GeLog('Rebuild: expired star='+IntToStr(e^.points)+' ship='+IntToStr(num(s,rId)));
  if s<>TPlayerFn(rbPlayer)() then Exit;
  { Clear only links to this player in the contracted system. }
  stars:=GalStars(PPointer(GeSym('P_Galaxy'))^);
  if stars=nil then Exit;
  for i:=0 to LCount(stars)-1 do begin
    st:=LGet(stars,i);
    if num(st,rId)<>e^.points then Continue;
    l:=StarShips(st);if l=nil then Exit;
    for j:=0 to LCount(l)-1 do begin
      g:=LGet(l,j);
      if not ClanWarrior(g) then Continue;
      if ptrAt(g,rTruce)=s then PPointer(PtrUInt(g)+rTruce)^:=nil;
      if ptrAt(s,rTruce)=g then PPointer(PtrUInt(s)+rTruce)^:=nil
    end;
    Break
  end
end;

procedure RebuildTransit(s:Pointer);
var e:PInfo;st:Pointer;
begin
  if not rbEnabled or (s=nil) then Exit;
  e:=RebuildInfo(s,rbPassKey,False);
  if (e=nil) or (e^.planet=0) then Exit;
  st:=ptrAt(s,rStar);
  if (st=nil) or (b(s,rHyper)<>0) or not PirateSpace(st) or
     (num(st,rId)<>e^.points) then EndPass(s,e)
end;

function Covered(t,st:Pointer):Boolean;
var e:PInfo;
begin
  Result:=False;
  if not rbEnabled or (t=nil) or (st=nil) or (ptrAt(t,rStar)<>st) or (b(t,rHyper)<>0) then Exit;
  e:=RebuildInfo(t,rbPassKey,False);
  Result:=(e<>nil) and (e^.planet=1) and (e^.points=num(st,rId))
end;

{$I npc_punisher.inc}
{$I npc_fleet.inc}
procedure RebuildCensus(gal:Pointer;turn:LongInt);
var stars,st,l,g:Pointer;i,j,ns,ng,na,nw,ne,nh,vis:LongInt;
begin
  stars:=GalStars(gal);if stars=nil then Exit;
  ns:=0;ng:=0;na:=0;nw:=0;ne:=0;vis:=0;
  for i:=0 to LCount(stars)-1 do begin
    st:=LGet(stars,i);
    if not PirateSpace(st) then Continue;
    Inc(ns);nh:=0;l:=StarShips(st);if l=nil then Continue;
    for j:=0 to LCount(l)-1 do begin
      g:=LGet(l,j);
      if (g=nil) or (b(g,rDestroyed)<>0) then Continue;
      if (b(g,rKind)=2) and (not AtHome(g,st)) then Inc(vis);
      if (b(g,rKind)<>3) or (b(g,rOwner)<>7) then Continue;
      if not ClanWarrior(g) then begin Inc(nw);Continue end;
      if RebuildAuthority(g) then Inc(na)
      else begin Inc(ng);if AtHome(g,st) then Inc(nh) end
    end;
    if nh=0 then Inc(ne)
  end;
  GeLog('Rebuild: census day='+IntToStr(turn)+' stars='+IntToStr(ns)+' regular='+IntToStr(ng)+
    ' authority='+IntToStr(na)+' wanderers='+IntToStr(nw)+' empty='+IntToStr(ne)+' guests='+IntToStr(vis))
end;

procedure RebuildDay(gal:Pointer);
var cons,stars,l,st,c,g,best,pl:Pointer;
    i,j,k,turn,n:LongInt; e:PInfo;assigned:Boolean;
begin
  if not rbEnabled or (gal=nil) then Exit;
  pl:=TPlayerFn(rbPlayer)();RebuildTransit(pl);
  turn:=num(gal,$4C);
  PunisherDay(gal,pl,turn);
  if rbTrace and ((turn mod 15)=0) then begin RebuildCensus(gal,turn);FleetCensus(gal,turn) end;
  { A departing Dominion must not take its sector's commander away.
    Check only the systems with an outbound Dominion between appointments. }
  cons:=GalCons(gal);if cons=nil then Exit;
  for i:=0 to LCount(cons)-1 do begin
    c:=LGet(cons,i);stars:=ConStars(c);if stars=nil then Continue;
    assigned:=False;best:=nil;
    for j:=0 to LCount(stars)-1 do begin
      st:=LGet(stars,j);
      if (turn mod rbInterval)<>0 then begin
        if not PirateSpace(st) or (ptrAt(st,$DC)=nil) or
           (ptrAt(ptrAt(st,$DC),$558)=nil) then Continue
      end;
      l:=StarShips(st);if l=nil then Continue;
      for k:=0 to LCount(l)-1 do begin
        g:=LGet(l,k);
        if not ClanWarrior(g) or (ptrAt(g,rStar)<>st) then Continue;
        e:=RebuildInfo(g,rbRoleKey,False);
        if (e<>nil) and (e^.planet<>0) then begin
          if e^.planet=2 then begin
            if (e^.points<>num(st,rId)) or (b(st,rFaction)<>2) or assigned then begin
              if (turn mod rbInterval)=0 then begin
                e^.planet:=0;
                if rbTrace then GeLog('Rebuild: retired ship='+IntToStr(num(g,rId)))
              end
            end else begin
              assigned:=True;
              if ClearShip(g) and (b(g,rOrder)=2) and (ptrAt(st,$DC)<>nil) and
                 (ptrAt(g,rTarget)=ptrAt(st,$DC)) and (ptrAt(ptrAt(st,$DC),$558)<>nil) then
                TRaidSet(fnOrder)(g,0)
            end
          end;
          Continue
        end;
        if ((turn mod rbInterval)<>0) or not PirateSpace(st) then Continue;
        if not ClearShip(g) or not AtHome(g,st) or (b(g,rRank)>6) or
           (b(st,rBattle)<>0) or (b(g,rSilent)<>0) or (TNormal(rbNormal)(g)=0) or
           ((pl<>nil) and ((ptrAt(pl,rQuestKill)=g) or (ptrAt(pl,rQuestDefend)=g))) then Continue;
        if (best=nil) or (b(g,rRank)>b(best,rRank)) or
           ((b(g,rRank)=b(best,rRank)) and (num(g,rId)<num(best,rId))) then best:=g
      end
    end;
    if assigned or (best=nil) then Continue;
    e:=RebuildInfo(best,rbRoleKey,True);if e=nil then Continue;
    st:=ptrAt(best,rStar);n:=num(st,rId);
    e^.planet:=2;e^.points:=n;e^.updated:=num(c,rId);
    PByte(PtrUInt(best)+rRank)^:=6;
    PCardinal(PtrUInt(best)+$50C)^:=0;
    if rbTrace then GeLog('Rebuild: appointment turn='+IntToStr(turn)+' star='+IntToStr(n)+
      ' sector='+IntToStr(e^.updated)+' ship='+IntToStr(num(best,rId)))
  end
end;
