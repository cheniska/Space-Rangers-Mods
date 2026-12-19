unit npc_behavior;
{ SolNPC. Event-driven decisions. No daily global ship scan or game RNG. }
{$mode objfpc}{$H+}{$B-}{$R-}{$Q-}
interface
uses SysUtils;
procedure RebuildReload;
procedure RebuildDay(gal:Pointer);
procedure RebuildTransit(s:Pointer);
function RebuildAuthority(s:Pointer):Boolean;
function RebuildRansom(s,t:Pointer;amount:LongInt):Boolean;
function RebuildPunisher(s:Pointer):Boolean;
function RebuildRecovery:LongInt;
function RebuildActive:Boolean;
function RebuildReserve:Boolean;
function RebuildTracing:Boolean;
function RaidInstall:Boolean;
procedure RaidReload;
procedure RaidTransit(s:Pointer);
procedure RaidVisitCheck(t:Pointer);
function RaidPlayerCandidate(t,pl:Pointer):Boolean;
procedure RaidPlayerHit(t,pl:Pointer);
var raceEnabled,raidOn:Boolean;
type
  TPersonality = record aggression, enterprise, law, patience: LongInt; end;
procedure RadioTrade(s,p:Pointer; reason,good:LongInt);
procedure BehaviorReload(percent: LongInt; ready: Boolean);
function Personality(s: Pointer; out t: TPersonality): Boolean;
function Reputation(p,s: Pointer; base: LongInt): LongInt;
procedure ReputationEvent(p,s: Pointer; delta: LongInt; supply: Boolean);
procedure OnDeath(victim,killer: Pointer);
procedure OnEnemy(s: Pointer);
function RiskFactor(p,s: Pointer): LongInt;
function WillTrade(s,p: Pointer; good,risk: LongInt; const t: TPersonality): Boolean;
function NewsBonus(s,p: Pointer; const t: TPersonality; goodMask: Byte; out key: LongInt; out relief:Boolean): LongInt;
procedure ClaimNews(s,p: Pointer; key: LongInt);
function RoleScore(s,p: Pointer; const t: TPersonality; score: Int64): Int64;
procedure BehaviorLog(const msg: AnsiString);
procedure TradeTerritory(s:Pointer; action,good,qty:LongInt);
var behaviorEnabled, detailedBehavior: Boolean;
    arrestPenalty: LongInt;
implementation
uses nd_core, Math, gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, gg_types, npc_transport_diag_logic;
type
  TPlayerFn=function:Pointer; register;
  TAlloc = function(n: LongInt): Pointer; register;
  TAdd = function(list,item: Pointer): LongInt; register;
  TChance = function(s,target: Pointer): Double; register;
  TNormal = function(s: Pointer): Byte; register;
  PInfo = ^TInfo;
  TInfo = packed record
    name,descr: WideString;
    planet,points,updated: LongInt;
    data: array[0..2] of WideString;
    code: Pointer;
    status,initialized,deleted,pad: Byte;
  end;
const
  roles: array[0..2] of WideString = ('Trader','Liner','Diplomat');
  eventGoods: array[6..17] of Byte = (4,4,6,6,2,0,0,1,3,3,5,5);
var
  profile: array[0..2] of TPersonality;
  readPct: array[0..2] of LongInt;
  transportDelta:array[0..4] of TPersonality;
  trial,spread,decay,cooldown,pirateReward,crime,limit,age,bonus,threshold: LongInt;
  repOn,combatOn,newsOn,trace: Boolean;
  galaxyCell,allocFn,addFn,chanceFn,normalFn: PtrUInt;
  channel: PLogChannel;
  territoryOn:Boolean;
  territoryMin,minLot,quietDays,memoryDays,reliefPct,reliefCost:LongInt;
  playerFn,postFn:PtrUInt;
function ptrAt(p:Pointer; o:PtrUInt):Pointer; inline;
begin Result:=PPointer(PtrUInt(p)+o)^ end;
function num(p:Pointer; o:PtrUInt):LongInt; inline;
begin Result:=PLongInt(PtrUInt(p)+o)^ end;
function b(p:Pointer; o:PtrUInt):Byte; inline;
begin Result:=PByte(PtrUInt(p)+o)^ end;
function atIndex(l:Pointer;i:LongInt):Pointer; inline;
begin Result:=ptrAt(ptrAt(l,4),i*4) end;
function today: LongInt;
begin Result:=num(PPointer(galaxyCell)^,$4C) end;
function mix(x:LongWord):LongWord; inline;
begin
  x:=(x xor (x shr 16))*$7FEB352D;
  x:=(x xor (x shr 15))*$846CA68B;
  Result:=x xor (x shr 16)
end;
procedure BehaviorLog(const msg: AnsiString);
begin if trace then LogAt(channel,LV_INFO,'NPC_AI '+msg) end;
type TPostBubble = function(kind:Byte; turn:LongInt; text,key:Pointer):Pointer; register;
function LocalPlanet(p:Pointer):Boolean; forward;
{$I npc_radio.inc}
procedure BehaviorReload(percent: LongInt; ready: Boolean);
var i:LongInt; prefix:WideString;
  function cfg(const k:WideString; d,hi:LongInt):LongInt;
  begin Result:=EnsureRange(LangGetInt('SolNPC.Behavior.'+k,d),0,hi) end;
begin
  raidOn:=False;raceEnabled:=False;radioOn:=False; RadioClear;
  behaviorEnabled:=False; detailedBehavior:=False; territoryOn:=False;
  repOn:=False; newsOn:=False; combatOn:=False; trace:=False;
  if not ready or (cfg('Enable',0,1)=0) then Exit;
  galaxyCell:=GeSym('P_Galaxy');
  allocFn:=GeSym('ScriptRuntime.Requests.GetMem'); addFn:=GeSym('F_TListAdd');
  chanceFn:=GeSym('TShip.ChanceToWin'); normalFn:=GeSym('F_TShip_InNormalSpace');
  if galaxyCell=0 then Exit;
  channel:=LogChannel('SolNPC');
  trace:=LangGetInt('SolNPC.Log.Enable',0)=1;
  detailedBehavior:=trace and (LangGetInt('SolNPC.Log.TraceModulo',16)=1);
  if detailedBehavior then BehaviorLog('detail version=2');
  trial:=percent;
  spread:=cfg('Spread',35,50);
  for i:=0 to 2 do begin
    prefix:=roles[i]+'.';
    profile[i].aggression:=cfg(prefix+'Aggression',40,100);
    profile[i].enterprise:=cfg(prefix+'Enterprise',50,100);
    profile[i].law:=cfg(prefix+'Law',60,100);
    profile[i].patience:=cfg(prefix+'Patience',50,100);
    readPct[i]:=cfg(prefix+'NewsPercent',0,100);
  end;
  decay:=Max(1,cfg('DecayDays',60,3600));
  cooldown:=cfg('SupplyDays',30,3600);
  pirateReward:=cfg('PirateReward',5,5);
  crime:=cfg('CivilianPenalty',15,30);
  arrestPenalty:=cfg('ArrestPenalty',7,30);
  limit:=cfg('NewsLimit',2,10); age:=cfg('NewsDays',30,90);
  bonus:=cfg('NewsBonusPercent',20,100);
  threshold:=cfg('AttackMin',65,100);
  repOn:=(allocFn<>0) and (addFn<>0) and (cfg('Reputation',0,1)=1) and
    (LangGetStr('ShipInfo.AddInfo.CustomInfos.SolNPCRep.Description')<>nil);
  combatOn:=(chanceFn<>0) and (normalFn<>0) and (cfg('Combat',0,1)=1);
  newsOn:=repOn and (GeSym('F_Player')<>0) and (cfg('News',0,1)=1);
  playerFn:=GeSym('F_Player'); postFn:=GeSym('F_nd_post_bubble');
  territoryOn:=repOn and (playerFn<>0) and (postFn<>0) and (cfg('Territory.Enable',0,1)=1);
  territoryMin:=cfg('Territory.Aggression',65,100);
  minLot:=Max(1,cfg('Territory.MinQuantity',10,10000));
  quietDays:=Max(1,cfg('Territory.CooldownDays',30,365));
  memoryDays:=cfg('Territory.MemoryDays',30,365);
  reliefPct:=cfg('ReliefInterestPercent',200,500);
  reliefCost:=cfg('ReliefMaxSacrificePercent',35,75);
  radioRange:=GeSym('F_TShip_GetRadarRange');
  radioGap:=Max(1,cfg('Radio.GapDays',5,365));
  radioRepeat:=Max(1,cfg('Radio.RepeatDays',30,365));
  radioAge:=Max(1,cfg('Radio.MemoryDays',5,30));
  radioOn:=(cfg('Radio.Enable',0,1)=1) and (radioRange<>0) and
    (postFn<>0) and (normalFn<>0) and (playerFn<>0);
  if radioOn then BehaviorLog('radio enabled');
  behaviorEnabled:=True;
  BehaviorLog('enabled rep='+IntToStr(Ord(repOn))+' news='+IntToStr(Ord(newsOn))+' combat='+IntToStr(Ord(combatOn)))
end;
function Eligible(s:Pointer):Boolean; inline;
begin
  Result:=(s<>nil) and (b(s,$10) in [2,3]) and (b(s,$11)<=4) and
    (ptrAt(s,$3CC)=nil) and (b(s,$44C)=0) and (b(s,$4B0)<>9) and
    NpcTrialShip(LongWord(num(s,4)),trial)
end;
function Personality(s: Pointer; out t: TPersonality): Boolean;
var seed: LongWord;
  function trait(v,salt: LongInt):LongInt;
  begin Result:=EnsureRange(v+LongInt(mix(seed xor LongWord(salt)) mod LongWord(2*spread+1))-spread,0,100) end;
begin
  Result:=behaviorEnabled and Eligible(s) and (b(s,$10)=2) and (b(s,$510)<=2);
  if not Result then Exit;
  seed:=LongWord(num(s,$E0));
  t:=profile[b(s,$510)];
  t.aggression:=trait(t.aggression,11); t.enterprise:=trait(t.enterprise,23);
  t.law:=trait(t.law,37); t.patience:=trait(t.patience,53);
  if raceEnabled and (b(s,$408)<=4) then with transportDelta[b(s,$408)] do begin
    t.aggression:=EnsureRange(t.aggression+aggression,0,100);
    t.enterprise:=EnsureRange(t.enterprise+enterprise,0,100);
    t.law:=EnsureRange(t.law+law,0,100);
    t.patience:=EnsureRange(t.patience+patience,0,100)
  end
end;
{ Hidden stock CustomShipInfo. Native allocation, BSTR fields, no action code.
  Positive keys identify planets, negative keys are news claims on the player. }
function Info(s:Pointer; key:LongInt; create:Boolean):PInfo;
var l:Pointer; i:LongInt; entry:PInfo;
begin
  Result:=nil; l:=ptrAt(s,$390);
  if l=nil then Exit;
  for i:=0 to num(l,8)-1 do begin
    entry:=PInfo(atIndex(l,i));
    if (entry<>nil) and (entry^.deleted=0) and (entry^.planet=key) and
       (entry^.name='SolNPCRep') then Exit(entry)
  end;
  if not create then Exit;
  Result:=TAlloc(Pointer(allocFn))(SizeOf(TInfo));
  if Result=nil then Exit;
  FillChar(Result^,SizeOf(TInfo),0);
  Result^.name:='SolNPCRep'; Result^.descr:='NoShow'; Result^.planet:=key;
  Result^.initialized:=1; Result^.updated:=today;
  TAdd(Pointer(addFn))(l,Result)
end;
{$I npc_raids.inc}
function LocalPlanet(p:Pointer):Boolean;
var star:Pointer;
begin
  Result:=False;
  if (p=nil) or (b(p,$74)>4) or (PlanetTagP(p)^<>nil) then Exit;
  star:=ptrAt(p,$18);
  Result:=(star<>nil) and (StarTagP(star)^=nil)
end;
{ Last home trading session, cooldowns and a temporary detour. Keep these
  keys out of the player news slot pool. No borrowed pointers in a save. }
const
  homeMarket = -2147483647;
  lastChallenge = -2147483646;
  detour = -2147483645;
procedure TradeTerritory(s:Pointer; action,good,qty:LongInt);
var resident,player,p,star,l,raw:Pointer; me,them:TPersonality;
    i,flag,day:LongInt; market,sent,received:PInfo; msg,verb:WideString;
    human,yields:Boolean;
begin
  if not territoryOn or (s=nil) or (good<0) or (good>7) or
     not (action in [47,48]) or (qty<minLot) then Exit;
  player:=TPlayerFn(Pointer(playerFn))();
  human:=s=player; me.aggression:=-1;
  if not human and (not Personality(s,me) or (b(s,$510)<>0)) then Exit;
  p:=ptrAt(s,$1C);
  if not LocalPlanet(p) or (b(p,$75)=0) then Exit;
  star:=ptrAt(p,$18);
  if (star<>ptrAt(s,$24)) or (b(star,$48)<>0) then Exit;
  day:=today;
  flag:=1 shl (good+8*(action-47));
  if not human and (ptrAt(s,$2C)=p) then begin
    if me.aggression>=territoryMin then begin
      market:=Info(s,homeMarket,True);
      if market=nil then Exit;
      if day<>market^.updated then market^.points:=0;
      market^.points:=market^.points or flag;
      market^.updated:=day
    end;
    Exit
  end;
  received:=Info(s,detour,False);
  if (received<>nil) and (day-received^.updated<quietDays) then Exit;
  l:=ptrAt(star,$2C);
  if l=nil then Exit;
  for i:=0 to num(l,8)-1 do begin
    resident:=atIndex(l,i);
    if (resident=nil) or (resident=s) or (b(resident,$10)<>2) or
      (ptrAt(resident,$2C)<>p) or (b(resident,$510)<>0) or
      (b(resident,$460)<>0) or (b(resident,$3B4)<>0) or (num(resident,$39C)<>0) or
      (ptrAt(resident,$3F4)<>nil) or not Personality(resident,them) or
      (them.aggression<territoryMin) then Continue;
    market:=Info(resident,homeMarket,False);
    if (market=nil) or (day-market^.updated>memoryDays) or
       ((market^.points and flag)=0) then Continue;
    sent:=Info(resident,lastChallenge,False);
    if (sent<>nil) and (day-sent^.updated<quietDays) then Continue;
    yields:=not human and (me.aggression<50);
    if human then begin
      if action=47 then verb:='Buy' else verb:='Sell';
      raw:=LangGetStr('SolNPC.Behavior.Territory.'+verb);
      if raw=nil then Exit;
      msg:=WideString(PWideChar(raw));
      msg:=WideStringReplace(msg,'<Name>',PWideString(PtrUInt(resident)+8)^,[rfReplaceAll]);
      msg:=WideStringReplace(msg,'<Planet>',PWideString(PtrUInt(p)+$14)^,[rfReplaceAll]);
      raw:=LangGetStr('SolNPC.Behavior.Territory.G'+WideString(IntToStr(good)));
      if raw=nil then Exit;
      msg:=WideStringReplace(msg,'<Good>',WideString(PWideChar(raw)),[rfReplaceAll]);
      if (msg='') or (TPostBubble(Pointer(postFn))(8,day,Pointer(msg),nil)=nil) then Exit
    end;
    sent:=Info(resident,lastChallenge,True);
    received:=Info(s,detour,True);
    if (sent=nil) or (received=nil) then Exit;
    sent^.updated:=day; received^.updated:=day;
    if yields then received^.points:=num(p,4) else received^.points:=0;
    if radioOn and not human then begin
      if action=47 then RadioRemember(s,p,resident,rtBuyDispute,good,0)
      else RadioRemember(s,p,resident,rtSellDispute,good,0)
    end;
    BehaviorLog('territory turn='+IntToStr(day)+' host='+IntToStr(num(resident,4))+
      ' rival='+IntToStr(num(s,4))+' planet='+IntToStr(num(p,4))+' good='+IntToStr(good)+
      ' action='+IntToStr(action)+' player='+IntToStr(Ord(human))+
      ' rival_aggression='+IntToStr(me.aggression)+' lot='+IntToStr(qty)+' market_age='+IntToStr(day-market^.updated)+
      ' yield='+IntToStr(Ord(yields))+' aggression='+IntToStr(them.aggression));
    Exit
  end
end;
function OffsetOf(entry:PInfo):LongInt;
var elapsed,v:LongInt;
begin
  if entry=nil then Exit(0);
  elapsed:=Max(0,today-entry^.updated) div decay;
  v:=ShortInt(entry^.points and 255);
  if v>0 then Result:=Max(0,v-elapsed) else Result:=Min(0,v+elapsed)
end;
function Reputation(p,s: Pointer; base: LongInt): LongInt;
begin
  Result:=base;
  if not repOn or (base=0) or not Eligible(s) or not LocalPlanet(p) then Exit;
  Result:=EnsureRange(base+OffsetOf(Info(s,num(p,4),False)),0,100)
end;
procedure ReputationEvent(p,s: Pointer; delta: LongInt; supply: Boolean);
var entry:PInfo; last,v:LongInt;
begin
  if not repOn or (delta=0) or not Eligible(s) or not LocalPlanet(p) then Exit;
  entry:=Info(s,num(p,4),True);
  if entry=nil then Exit;
  last:=LongWord(entry^.points) shr 8;
  if supply and (last>0) and (today-last<cooldown) then Exit;
  if supply then last:=today;
  v:=EnsureRange(OffsetOf(entry)+delta,-80,50);
  if detailedBehavior then BehaviorLog('rep_change turn='+IntToStr(today)+' ship='+IntToStr(num(s,4))+
    ' planet='+IntToStr(num(p,4))+' previous='+IntToStr(ShortInt(entry^.points and 255))+
    ' decayed='+IntToStr(OffsetOf(entry))+' elapsed='+IntToStr(today-entry^.updated)+
    ' delta='+IntToStr(delta)+' result='+IntToStr(v));
  entry^.updated:=today; entry^.points:=(last shl 8) or (v and 255);
  if trace then BehaviorLog('rep ship='+IntToStr(num(s,4))+' kind='+IntToStr(b(s,$10))+' planet='+IntToStr(num(p,4))+
    ' delta='+IntToStr(delta)+' total='+IntToStr(v)+' turn='+IntToStr(today))
end;
function RiskFactor(p,s: Pointer): LongInt;
begin
  Result:=100;
  if repOn and Eligible(s) and LocalPlanet(p) then
    Result:=EnsureRange(100-OffsetOf(Info(s,num(p,4),False)),80,150)
end;
procedure OnDeath(victim,killer: Pointer);
var star,l,p:Pointer; i,d:LongInt;
begin
  if radioOn then RadioKill(killer,victim);
  if detailedBehavior and (victim<>nil) and (b(victim,$10) in [2,3]) then begin
    d:=-1;
    if killer<>nil then d:=num(killer,4);
    BehaviorLog('death turn='+IntToStr(today)+' victim='+IntToStr(num(victim,4))+
      ' kind='+IntToStr(b(victim,$10))+' killer='+IntToStr(d))
  end;
  if not repOn or (victim=nil) or (b(victim,$11)>4) or (killer=victim) or not Eligible(killer) or
    (ptrAt(victim,$3CC)<>nil) then Exit;
  star:=ptrAt(victim,$24);
  if (star=nil) or (ptrAt(killer,$24)<>star) then Exit;
  if (b(victim,$10)=3) and (b(killer,$10)=2) then d:=pirateReward
  else if (b(victim,$10)=2) and (b(victim,$11)<=4) then d:=-crime
  else Exit;
  l:=ptrAt(star,$24);
  if l=nil then Exit;
  for i:=0 to num(l,8)-1 do begin
    p:=atIndex(l,i);
    ReputationEvent(p,killer,d,False)
  end
end;
function WillTrade(s,p: Pointer; good,risk: LongInt; const t: TPersonality): Boolean;
var roll,accept:LongInt;
begin
  roll:=mix(LongWord(num(s,$E0)) xor (LongWord(num(p,4))*7919) xor (LongWord(good)*104729)) mod 100;
  accept:=EnsureRange(110-t.law-risk div 25,0,100);
  Result:=roll<accept
end;
function RoleScore(s,p: Pointer; const t: TPersonality; score: Int64): Int64;
var weight,rep,penalty: LongInt; star:Pointer; dispute:PInfo;
begin
  if score<=0 then Exit(score);
  star:=ptrAt(p,$18);
  weight:=100;
  if b(s,$510)=1 then begin
    if star=ptrAt(s,$24) then Inc(weight,15);
    if b(star,$48)<>0 then Dec(weight,35)
  end;
  if (b(s,$510)=2) and (b(p,$76)<>b(s,$408)) then Inc(weight,20);
  if b(star,$48)<>0 then Dec(weight,(100-t.aggression) div 3);
  rep:=0; penalty:=0;
  if repOn and LocalPlanet(p) then rep:=EnsureRange(OffsetOf(Info(s,num(p,4),False)),-20,10);
  Inc(weight,rep);
  if territoryOn and (b(s,$510)=0) then begin
    dispute:=Info(s,detour,False);
    if (dispute<>nil) and (dispute^.points=num(p,4)) and
       (today-dispute^.updated<quietDays) then penalty:=10
  end;
  Dec(weight,penalty);
  Result:=score*Max(10,weight) div 100;
  if detailedBehavior then BehaviorLog('weight turn='+IntToStr(today)+' ship='+IntToStr(num(s,4))+
    ' planet='+IntToStr(num(p,4))+' raw='+IntToStr(score)+' score='+IntToStr(Result)+
    ' weight='+IntToStr(weight)+' battle='+IntToStr(b(star,$48))+' local='+IntToStr(Ord(star=ptrAt(s,$24)))+
    ' foreign='+IntToStr(Ord(b(p,$76)<>b(s,$408)))+' rep='+IntToStr(rep)+' dispute='+IntToStr(penalty))
end;


function NewsClaim(key:LongInt; create:Boolean):PInfo;
var player,l:Pointer; i:LongInt; e,freeSlot:PInfo;
begin
  Result:=nil;
  player:=TPlayerFn(Pointer(GeSym('F_Player')))();
  if player=nil then Exit;
  l:=ptrAt(player,$390);
  if l=nil then Exit;
  freeSlot:=nil;
  for i:=0 to num(l,8)-1 do begin
    e:=PInfo(atIndex(l,i));
    if (e=nil) or (e^.deleted<>0) or (e^.planet>=0) or (e^.planet<=detour) or (e^.name<>'SolNPCRep') then Continue;
    if e^.planet=key then Exit(e);
    if today-e^.updated>age then freeSlot:=e
  end;
  if not create then Exit;
  if freeSlot=nil then Exit(Info(player,key,True));
  freeSlot^.planet:=key; freeSlot^.updated:=today; freeSlot^.points:=0;
  Result:=freeSlot
end;
function NewsBonus(s,p: Pointer; const t: TPersonality; goodMask: Byte; out key: LongInt; out relief:Boolean): LongInt;
var l,e:Pointer; i,k,g,id,dt,pct:LongInt; claim:PInfo; h:LongWord; shortage:Boolean;
begin
  key:=0; Result:=0; relief:=False;
  if not newsOn or (goodMask=0) or (limit=0) or not LocalPlanet(p) or
    ((PQWord(PtrUInt(p)+$F8)^ or PQWord(PtrUInt(p)+$100)^)=0) then Exit;
  if readPct[b(s,$510)]=0 then Exit;
  l:=ptrAt(PPointer(galaxyCell)^,$C0);
  if l=nil then Exit;
  for i:=num(l,8)-1 downto 0 do begin
    e:=atIndex(l,i);
    if e=nil then Continue;
    k:=b(e,8);
    if not (k in [6..17]) then Continue;
    dt:=today-num(e,4);
    if (dt<2) or (dt>age) then Continue;
    g:=eventGoods[k];
    if (goodMask and (1 shl g))=0 then Continue;
    shortage:=k in [7,9,12,15,17];
    if shortage then begin
      if (b(p,$F8+g)=0) or (num(s,$30+16*g)<=0) then Continue
    end else if (b(p,$100+g)=0) or (num(p,$78+16*g)<=0) or
      (num(s,$DC)<=0) or (num(s,$F0)<num(p,$80+16*g)) then Continue;
    pct:=NpcNewsChanceBp(readPct[b(s,$510)],t.aggression,t.enterprise,shortage);
    if shortage then pct:=Min(10000,pct*reliefPct div 100);
    id:=num(e,0);
    h:=mix(LongWord(num(s,$E0)) xor (LongWord(id)*7919));
    if dt<2+LongInt(h shr 30) then Continue;
    if (id<0) or (Pos(PWideString(PtrUInt(p)+$14)^,PWideString(PtrUInt(e)+12)^)=0) then Continue;
    if trace then BehaviorLog('news_match turn='+IntToStr(today)+' age='+IntToStr(dt)+' roll_bp='+IntToStr(h mod 10000)+' id='+IntToStr(id)+' ship='+IntToStr(num(s,4))+
      ' planet='+IntToStr(num(p,4))+' good='+IntToStr(g)+
      ' shortage='+IntToStr(Ord(shortage))+' chance_bp='+IntToStr(pct)+' aggression='+IntToStr(t.aggression)+
      ' enterprise='+IntToStr(t.enterprise)+' read='+IntToStr(Ord(LongInt(h mod 10000)<pct)));
    if LongInt(h mod 10000)>=pct then Continue;
    claim:=NewsClaim(-1-id,False);
    if (claim<>nil) and (claim^.points>=limit) then begin
      if detailedBehavior then BehaviorLog('news_limit turn='+IntToStr(today)+' id='+IntToStr(id)+' ship='+IntToStr(num(s,4)));
      Continue
    end;
    key:=-1-id;
    relief:=shortage;
    if shortage then Exit(reliefCost);
    Exit(bonus)
  end
end;
procedure ClaimNews(s,p: Pointer; key: LongInt);
var e:PInfo;
begin
  e:=NewsClaim(key,True);
  if e=nil then Exit;
  Inc(e^.points);
  BehaviorLog('news id='+IntToStr(-1-key)+' ship='+IntToStr(num(s,4))+
    ' planet='+IntToStr(num(p,4))+' count='+IntToStr(e^.points))
end;
procedure OnEnemy(s: Pointer);
var t:TPersonality; star,l,other,target,hull:Pointer; i:LongInt; ratio:Double;
begin
  if radioOn then RadioFlight(s);
  if not combatOn or not Personality(s,t) or (t.aggression<threshold) or
    (b(s,$3B4)<>0) or (ptrAt(s,$3F4)<>nil) or (ptrAt(s,$3F8)<>nil) or
    (b(s,$12D)=0) or (b(s,$460)<>0) or (TNormal(Pointer(normalFn))(s)=0) then Exit;
  hull:=ptrAt(s,$F8);
  if (hull=nil) or (num(hull,$60)<=0) or (num(hull,$60)<num(hull,$18)) then Exit;
  star:=ptrAt(s,$24);
  if (star=nil) or (b(star,$42)<>0) or (b(star,$48)<>0) or (StarTagP(star)^<>nil) then Exit;
  l:=ptrAt(star,$2C);
  if l=nil then Exit;
  for i:=0 to num(l,8)-1 do begin
    other:=atIndex(l,i);
    if (other=nil) or (b(other,$10)<>3) or (b(other,$11)>4) or
      (ptrAt(other,$3CC)<>nil) or (b(other,$499)<>0) or (b(other,$460)<>0) or
      (ptrAt(other,$3F8)=s) or (TNormal(Pointer(normalFn))(other)=0) then Continue;
    target:=ptrAt(other,$3F4);
    if (target=nil) or (b(target,$10)<>2) or (b(target,$11)>4) then Continue;
    if Sqr(PSingle(PtrUInt(s)+$14)^-PSingle(PtrUInt(other)+$14)^)+
       Sqr(PSingle(PtrUInt(s)+$18)^-PSingle(PtrUInt(other)+$18)^)>Sqr(350) then Continue;
    if raidOn and raidScanner then ratio:=Predict(s,other,False) else ratio:=TChance(Pointer(chanceFn))(s,other);
    if detailedBehavior then BehaviorLog('defense_check turn='+IntToStr(today)+' ship='+IntToStr(num(s,4))+
      ' pirate='+IntToStr(num(other,4))+' protected='+IntToStr(num(target,4))+
      ' aggression='+IntToStr(t.aggression)+' ratio100='+IntToStr(Round(ratio*100))+
      ' need100='+IntToStr(130+(100-t.aggression)*2));
    if ratio<1.3+(100-t.aggression)*0.02 then Continue;
    PPointer(PtrUInt(s)+$3F4)^:=other;
    if radioOn then RadioIntervene(s,other,target);
    BehaviorLog('defend turn='+IntToStr(today)+' ship='+IntToStr(num(s,4))+' pirate='+IntToStr(num(other,4))+
      ' ratio100='+IntToStr(Round(ratio*100)));
    Exit
  end
end;
end.