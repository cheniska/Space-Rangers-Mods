{ SolNPC. 28.11.26 and SLAB. No persistent pointers or game RNG.
  Uses the existing TCustomShipInfo provider in npc_behavior. }
type
  TRaidTrait=record aggression,greed,discipline:LongInt end;
  TRaidDamage=function(s,src:Pointer;damage:LongInt;hitRange:Single;color:PCardinal;flags:LongInt):LongInt;register;
  TRaidFollow=procedure(s,t:Pointer;mode,absoluteOrder:LongInt);register;
  TRaidOne=procedure(s:Pointer);register;
  TRaidPair=function(s,t:Pointer):Byte;register;
  TRaidPay=function(s,p,response:Pointer;amount:LongInt):Byte;register;
  TRaidSet=procedure(s:Pointer;n:LongInt);register;
  TRaidArtifact=function(s:Pointer;kind:LongInt):LongInt;register;
  TRaidInt=function(s:Pointer):LongInt;register;
  TRaidTwo=function(s,w:Pointer):LongInt;register;
  TRaidSkill=function(s:Pointer;skill,ignore:LongInt):LongInt;register;
  TRaidDouble=function(s:Pointer):Double;register;
  TRaidObj=function(s:Pointer):Pointer;register;
const
  { TShip / TNormalShip / TPirate }
  rId=4; rName=8; rKind=$10; rOwner=$11; rX=$14; rY=$18; rStar=$24; rHome=$2C;
  rCargo=$30; rSpeed=$C4; rFree=$DC; rSeed=$E0; rCash=$F0; rHull=$F8;
  rScanner=$108; rDroid=$10C; rWeapons=$118; rCount=$12C; rArmed=$12D;
  rFear=$3B4; rScript=$3CC; rGroup=$3D0; rEnemy=$3F4; rTruce=$3F8;
  rPartner=$3FC; rRace=$408; rOrder=$428; rTarget=$430; rAbsolute=$43C;
  rAbducted=$445; rScriptOrder=$44C; rHyper=$459; rDestroyed=$460;
  rDisguise=$461; rRestricted=$499; rSilent=$49A; rStanding=$4B0;
  rRank=$508; rRole=$510; rVariant=$514;
  { THull, TRepairRobot, TWeapon, TWeaponInfo, TStar }
  rHp=$60; rWeight=$18; rRepair=$61; rWeaponTarget=$70; rAmmo=$78; rShot=$35;
  rQuestKill=$590; rQuestDefend=$594; { TPlayer }
  rMissileOwner=$3C;
  rFaction=$42; rBattle=$48; rAnalyzer=20;
  visitKey=-2147483644; incidentKey=-2147483643;
  rvPassed=1;rvDeclined=2;rvPaid=3;rvLocal=4;
  raidKey='SolNPC.Raid.';
var
  raidReady,raidTrace,raidGuard,raidScanner,raidRace,raidToll,raidDamage:Boolean;
  raidDelta:array[0..4] of TRaidTrait;
  raidBase,raidStep,raidSpread,raidFee,raidReserve,raidChance,raidError:LongInt;
  fnIsClass,fnMissile,origDamage,fnFollow:Pointer;
  origAssign,origChoose,origEngage,origIncidental,origDemand,origMoney:Pointer;
  fnScan,fnContact,fnFree,fnMoney,fnGear,fnArtifact,fnSkill,fnMin,fnMax,
  fnRange,fnDef,fnArmor,fnMulti,fnCount,fnShots,fnInfo,fnOrder,fnHook:Pointer;
  raidCalls:array[0..5] of Pointer;

function RaidCfg(k:WideString;v,lo,hi:LongInt):LongInt;
var raw:Pointer; parsed:LongInt;
begin
  { The stock parameter converter can discard a leading minus.
    Read the signed decimal explicitly for these bounded settings. }
  raw:=LangGetStr('SolNPC.Pirates.'+k);
  if (raw<>nil) and TryStrToInt(Trim(AnsiString(WideString(PWideChar(raw)))),parsed) then v:=parsed;
  Result:=EnsureRange(v,lo,hi)
end;

procedure RaidReload;
var i:LongInt; k:WideString;
begin
  raidOn:=False; raidRace:=False;
  if not raidReady or not behaviorEnabled or (allocFn=0) or (addFn=0) or
    (LangGetStr('ShipInfo.AddInfo.CustomInfos.SolNPCRep.Description')=nil) or
    (RaidCfg('Enable',0,0,1)=0) then Exit;
  raidDamage:=GeSym('TShip.ApplyDamage')<>0;
  raidTrace:=RaidCfg('Trace',0,0,1)=1;
  raidGuard:=RaidCfg('Protection',1,0,1)=1;
  raidToll:=RaidCfg('Toll',1,0,1)=1;
  raidScanner:=RaidCfg('Scan',1,0,1)=1;
  raidRace:=RaidCfg('RaceModifiers',1,0,1)=1;
  raidBase:=RaidCfg('DisciplineBase',20,0,100);
  raidStep:=RaidCfg('DisciplinePerRank',10,0,100);
  raidSpread:=RaidCfg('Spread',30,0,50);
  raidFee:=RaidCfg('FeePercent',3,0,10);
  raidReserve:=RaidCfg('Reserve',500,0,10000000);
  raidChance:=RaidCfg('OfferPercent',45,0,100);
  raidError:=RaidCfg('ScanErrorPercent',25,0,50);
  for i:=0 to 4 do begin
    k:='Race'+WideString(IntToStr(i))+'.';
    raidDelta[i].aggression:=RaidCfg(k+'Aggression',0,-50,50);
    raidDelta[i].greed:=RaidCfg(k+'Greed',0,-50,50);
    raidDelta[i].discipline:=RaidCfg(k+'Discipline',0,-50,50);
    transportDelta[i].aggression:=RaidCfg(k+'TransportAggression',0,-50,50);
    transportDelta[i].enterprise:=RaidCfg(k+'Enterprise',0,-50,50);
    transportDelta[i].law:=RaidCfg(k+'Law',0,-50,50);
    transportDelta[i].patience:=RaidCfg(k+'Patience',0,-50,50)
  end;
  raceEnabled:=raidRace;
  if raidTrace then for i:=0 to 4 do
    BehaviorLog('raid_race race='+IntToStr(i)+' aggression='+IntToStr(raidDelta[i].aggression)+
      ' greed='+IntToStr(raidDelta[i].greed)+' discipline='+IntToStr(raidDelta[i].discipline)+
      ' transport_aggression='+IntToStr(transportDelta[i].aggression)+' law='+IntToStr(transportDelta[i].law));
  raidOn:=True; BehaviorLog('raids enabled v=1')
end;

function RaidTraits(s:Pointer):TRaidTrait;
var d:TRaidTrait; seed:LongWord; race:Byte;
  function vary(salt,r:LongWord):LongInt;
  begin Result:=LongInt(mix(seed xor salt) mod (2*r+1))-LongInt(r) end;
begin
  seed:=LongWord(num(s,rSeed));race:=b(s,rRace); FillChar(d,SizeOf(d),0);
  if raidRace and (race<=4) then d:=raidDelta[race];
  Result.aggression:=EnsureRange(50+d.aggression+vary(83,raidSpread),0,100);
  Result.greed:=EnsureRange(50+d.greed+vary(97,raidSpread),0,100);
  Result.discipline:=EnsureRange(raidBase+Min(7,LongInt(b(s,rRank)))*raidStep+
    d.discipline+vary(109,raidSpread div 3),0,100)
end;

function ClearShip(s:Pointer):Boolean;inline;
begin
  Result:=(s<>nil) and (b(s,rKind) in [1,2,3]) and (ptrAt(s,rScript)=nil) and
    (ptrAt(s,rGroup)=nil) and (b(s,rScriptOrder)=0) and (b(s,rAbsolute)=0) and
    (b(s,rDestroyed)=0) and (b(s,rRestricted)=0) and (b(s,rDisguise)=0) and
    (b(s,rAbducted)=0) and (b(s,rStanding)<>9) and (ptrAt(s,rPartner)=nil)
end;
function Civil(t:Pointer):Boolean;
var pl:Pointer;
begin
  Result:=ClearShip(t) and (b(t,rKind)=2) and (b(t,rRole)<=2) and (b(t,rOwner)<=4);
  if not Result then Exit;
  pl:=TPlayerFn(Pointer(playerFn))();
  Result:=(pl=nil) or ((ptrAt(pl,rQuestKill)<>t) and (ptrAt(pl,rQuestDefend)<>t))
end;
function Freebooter(s:Pointer):Boolean;inline;
begin Result:=ClearShip(s) and (b(s,rKind)=3) and (b(s,rOwner)<=4) and (b(s,rVariant)=0) end;
function Clan(s:Pointer):Boolean;inline;
begin Result:=ClearShip(s) and (b(s,rKind)=3) and (b(s,rOwner)=7) end;
function PirateSpace(st:Pointer):Boolean;inline;
begin Result:=(st<>nil) and (b(st,rFaction)=2) and (StarTagP(st)^=nil) and (StarHostileTagP(st)^=nil) end;
function AtHome(s,st:Pointer):Boolean;
var h:Pointer;
begin h:=ptrAt(s,rHome); Result:=(h<>nil) and (PlanetOwnerP(h)^=7) and
  (PlanetStar(h)=st) and (PlanetTagP(h)^=nil) end;
function Space(s:Pointer):Boolean;inline;
begin Result:=(s<>nil) and (TNormal(Pointer(normalFn))(s)<>0) end;
function Distance2(a,c:Pointer):Double;inline;
begin Result:=sqr(Double(PSingle(PtrUInt(a)+rX)^-PSingle(PtrUInt(c)+rX)^))+
  sqr(Double(PSingle(PtrUInt(a)+rY)^-PSingle(PtrUInt(c)+rY)^)) end;
function Threatens(s,t:Pointer):Boolean;
begin Result:=(ptrAt(s,rEnemy)=t) and (ptrAt(s,rTarget)=t) and (b(s,rOrder)=6) end;

{ Only the observer's ammunition is known. A failed scan uses a coarse
  class estimate. Never sample galaxy RNG or read the hidden cargo. }
function Firepower(s,t:Pointer;own,known:Boolean;out reach:LongInt):Double;
var i,n,lo,hi,skill,shots,repeatN,ammo:LongInt; w,inf:Pointer;def,armor,damage:Double;
begin
  Result:=0;reach:=0;n:=Min(5,LongInt(b(s,rCount)));
  skill:=TRaidSkill(fnSkill)(s,0,0) and 7;
  if known or not own then begin
    Dec(skill,TRaidSkill(fnSkill)(t,1,0) and 7);
    def:=TRaidDouble(fnDef)(t);armor:=TRaidInt(fnArmor)(t)
  end else begin Dec(skill,3);def:=0.85;armor:=3 end;
  for i:=0 to n-1 do begin
    w:=ptrAt(s,rWeapons+i*4);
    if (w=nil) or (TRaidPair(fnGear)(s,w)=0) then Continue;
    inf:=TRaidObj(fnInfo)(w); if inf=nil then Continue;
    repeatN:=EnsureRange(TRaidInt(fnCount)(w),1,100)*EnsureRange(TRaidInt(fnMulti)(s),0,100);
    shots:=repeatN;
    if b(inf,rShot) in [5..7] then begin
      shots:=shots*EnsureRange(TRaidInt(fnShots)(w),1,100);
      if own then begin ammo:=num(w,rAmmo);shots:=Min(shots,ammo) end
    end;
    if shots<=0 then Continue;
    lo:=TRaidTwo(fnMin)(s,w);hi:=TRaidTwo(fnMax)(s,w);
    damage:=lo+(Double(hi)-lo)*(6+skill)/12;
    Result:=Result+Max(0.0,damage*def-armor)*shots;
    reach:=Max(reach,TRaidTwo(fnRange)(s,w))
  end
end;
function RepairRate(s:Pointer):LongInt;
var d:Pointer;
begin d:=ptrAt(s,rDroid);Result:=0;
  if (d<>nil) and (TRaidPair(fnGear)(s,d)<>0) then Result:=b(d,rRepair)
end;
function Predict(s,t:Pointer;reverse:Boolean):Double;
var known:Boolean; h,g:Pointer; a,c,r,error:Double; ar,cr,spreadP:LongInt; seed:LongWord;
begin
  h:=ptrAt(s,rHull);g:=ptrAt(t,rHull);
  if (h=nil) or (g=nil) or (num(h,rHp)<1) or (num(g,rHp)<1) then Exit(0);
  known:=TRaidPair(fnScan)(s,t)<>0;
  a:=Firepower(s,t,True,known,ar);
  seed:=mix(LongWord(num(s,rSeed)) xor mix(LongWord(num(t,rSeed))));
  if known then begin
    c:=Firepower(t,s,False,True,cr);
    a:=a-Min(a*0.4,Double(RepairRate(t)));
    r:=num(g,rHp);
    if TRaidArtifact(fnArtifact)(s,rAnalyzer)>0 then spreadP:=0 else spreadP:=raidError div 5
  end else begin
    { Visible hull size and estimated class battery, no hidden weapon inventory. }
    r:=Max(1,num(g,rWeight)); cr:=400;
    c:=Max(0.0,((12+r/24)*TRaidDouble(fnDef)(s)-TRaidInt(fnArmor)(s)));
    if b(t,rKind)=3 then c:=c*2;
    spreadP:=raidError;
    if (ptrAt(s,rScanner)<>nil) and (TRaidPair(fnGear)(s,ptrAt(s,rScanner))<>0) then spreadP:=spreadP*2 div 3
  end;
  c:=c-Min(c*0.4,Double(RepairRate(s)));
  if reverse then begin if c<=0 then Exit(0);if a<=0 then Exit(100) end
  else begin if a<=0 then Exit(0);if c<=0 then Exit(100) end;
  error:=1+(LongInt(seed mod 201)-100)*spreadP/10000;
  Result:=(num(h,rHp)*a)/(r*c*error);
  if (num(s,rSpeed)>num(t,rSpeed)) and (ar>cr) then Result:=Result*1.1
  else if (num(s,rSpeed)<num(t,rSpeed)) and (ar<cr) then Result:=Result/1.1;
  if reverse then Result:=1/Result
end;
{$I npc_authority.inc}
function RebuildActive:Boolean;
begin Result:=rbEnabled end;
function ProtectedPair(s,t:Pointer):Boolean;forward;

function RaidOdds(s,t:Pointer):Double;register;
begin
  if raidOn and raidScanner and (Freebooter(s) or Clan(s)) and (Civil(t) or Clan(t)) then Exit(Predict(s,t,False));
  Result:=TChance(Pointer(chanceFn))(s,t)
end;
function RaidFear(t,s:Pointer):Double;register;
begin
  if raidOn and raidScanner and ((Civil(s) and (Freebooter(t) or Clan(t))) or
     (Civil(t) and (Freebooter(s) or Clan(s)))) then Exit(Predict(s,t,True));
  Result:=TChance(Pointer(chanceFn))(t,s)
end;
function RaidHunt(s,t:Pointer):Double;register;
var x:TRaidTrait;st:Pointer;v:Double;
begin
  if rbEnabled and ProtectedPair(s,t) then Exit(0);
  if not raidOn or not Civil(t) or not (Freebooter(s) or Clan(s)) then Exit(TChance(Pointer(chanceFn))(s,t));
  st:=ptrAt(s,rStar);
  if (st=nil) or (StarTagP(st)^<>nil) or (StarHostileTagP(st)^<>nil) or (b(st,rBattle)<>0) then Exit(TChance(Pointer(chanceFn))(s,t));
  x:=RaidTraits(s);v:=RaidOdds(s,t);
  if v<1.45-x.aggression*0.01 then Result:=0
  else Result:=v*(0.8+x.aggression/250)/(1+Min(0.35,Sqrt(Distance2(s,t))/12000));
  if raidTrace then BehaviorLog('raid_hunt turn='+IntToStr(today)+' ship='+IntToStr(num(s,rId))+' target='+IntToStr(num(t,rId))+
    ' ratio100='+IntToStr(Round(Min(v,10000.0)*100))+' aggression='+IntToStr(x.aggression)+' greed='+IntToStr(x.greed)+
    ' scanned='+IntToStr(TRaidPair(fnScan)(s,t))+' skip='+IntToStr(Ord(Result=0)))
end;

procedure RaidRadio(s,t:Pointer;const key:WideString;urgent:Boolean);
var pl,node:Pointer; msg,head:WideString; day,r:LongInt;
begin
  if not radioOn or (s=nil) or (t=nil) then Exit;
  pl:=RadioPlayer(s);if (pl=nil) or not Space(pl) or not RadioReady(s) then Exit;
  day:=today;
  if (b(s,rSilent)<>0) or (b(t,rSilent)<>0) or (ptrAt(t,rStar)<>ptrAt(s,rStar)) then Exit;
  if not urgent then begin
    if (day-radioDaily<radioGap) or (day=radioUrgent) then Exit;
    r:=TRadioRange(Pointer(radioRange))(pl);
    if (r<=0) or not RadioNear(s,pl,r) then Exit
  end;
  msg:=RadioText('Radio.'+key); if msg='' then Exit;
  head:=PWideString(PtrUInt(s)+rName)^+' '+RadioText('Radio.To')+' '+PWideString(PtrUInt(t)+rName)^;
  msg:=head+#13#10'- '+WideStringReplace(msg,'|',#13#10'- ',[rfReplaceAll]);
  node:=TPostBubble(Pointer(postFn))(1,day,Pointer(msg),nil);
  if (node=nil) or (b(node,$10)<>1) or (num(node,$1C)<>day) or (num(node,$24)<>0) or
     (num(node,$2C)<>0) or (num(node,$34)<>0) then Exit;
  PLongInt(PtrUInt(node)+$24)^:=num(s,rId);
  PLongInt(PtrUInt(node)+$2C)^:=num(t,rId);
  if urgent then radioUrgent:=day else radioDaily:=day;
  if raidTrace then BehaviorLog('raid_radio key='+AnsiString(key)+' turn='+IntToStr(day))
end;
procedure RaidTransit(s:Pointer);
var p:PInfo; st:Pointer;
begin
  if not raidOn or (s=nil) then Exit;
  p:=Info(s,visitKey,False);if (p=nil) or (p^.points=0) then Exit;
  st:=ptrAt(s,rStar);
  if (st=nil) or (b(s,rHyper)<>0) or (p^.updated<>num(st,rId)) then p^.points:=0
end;
function Paid(t,st:Pointer):Boolean;
var p:PInfo;
begin
  p:=Info(t,visitKey,False);
  Result:=(p<>nil) and (p^.updated=num(st,rId)) and (p^.points=rvPaid)
end;
function GuardFor(t,st,attacker:Pointer;guest:Boolean):Pointer;
var l,g:Pointer;i:LongInt;d,best:Double;
begin
  Result:=nil;best:=1e30;l:=StarShips(st);if l=nil then Exit;
  for i:=0 to LCount(l)-1 do begin
    g:=LGet(l,i);
    if not Clan(g) or (b(g,rVariant)=0) or not AtHome(g,st) or
      (not guest and (ptrAt(t,rHome)<>ptrAt(g,rHome))) or
      (b(g,rArmed)=0) or (b(g,rFear)<>0) or not Space(g) or
      ((ptrAt(g,rEnemy)<>nil) and (ptrAt(g,rEnemy)<>attacker)) or
      ((attacker<>nil) and ((ptrAt(g,rTruce)=attacker) or (ptrAt(attacker,rTruce)=g))) then Continue;
    d:=Distance2(g,t);if d<best then begin Result:=g;best:=d end
  end
end;
function RaidRoll(s,t:Pointer;salt:LongWord):LongInt;
begin Result:=mix(LongWord(num(s,rSeed)) xor mix(LongWord(num(t,rSeed))) xor
  LongWord(today) xor salt) mod 100 end;
function CollectGoods(s,t:Pointer;limit:LongInt):Boolean;
var g,q,book,unitCost:LongInt;src,dst:PLongInt;
begin
  Result:=False;
  if (TRaidObj(fnHook)(s)=nil) or (TRaidInt(fnFree)(s)<=0) then Exit;
  for g:=0 to 4 do begin
    src:=PLongInt(PtrUInt(t)+rCargo+16*PtrUInt(g));dst:=PLongInt(PtrUInt(s)+rCargo+16*PtrUInt(g));
    q:=src[0];book:=src[1];
    if (q<10) or (book<=0) or (src[2]<>0) or (src[3]<>0) or
      (dst[0]<0) or (dst[0]>=1000000) or (dst[1]<0) then Continue;
    unitCost:=Max(1,book div q);
    if (unitCost>limit) or (Int64(dst[1])+unitCost>High(LongInt)) then Continue;
    Dec(src[0]);Dec(src[1],unitCost);Inc(dst[0]);Inc(dst[1],unitCost);
    PLongInt(PtrUInt(t)+rFree)^:=TRaidInt(fnFree)(t);
    PLongInt(PtrUInt(s)+rFree)^:=TRaidInt(fnFree)(s);
    Exit(True)
  end
end;
function Payee(t,collector,st:Pointer;amount:LongInt):Pointer;forward;
procedure GrantPass(t,a,st:Pointer;amount:LongInt);forward;
procedure Offer(s,t,st:Pointer);
var p:PInfo;x:TRaidTrait;me:TPersonality;cash,fee,accept,roll:LongInt;
    topic:WideString; local:Boolean; a,receiver:Pointer;
begin
  if rbEnabled and (not rbSolar or not ClanWarrior(s) or Covered(t,st) or
    (AtHome(t,st) and (AuthorityHere(st)<>nil))) then Exit;
  if not raidToll or not raidGuard or (b(t,rSilent)<>0) or (b(s,rSilent)<>0) or (b(st,rBattle)<>0) or (b(s,rFear)<>0) or
    (b(t,rFear)<>0) or (ptrAt(t,rEnemy)<>nil) or (b(s,rArmed)=0) or
    (TRaidPair(fnContact)(s,t)=0) then Exit;
  p:=Info(t,visitKey,False);
  if (p<>nil) and (p^.updated=num(st,rId)) and (p^.points<>0) then Exit;
  x:=RaidTraits(s);local:=AtHome(t,st);
  if local and (ptrAt(s,rHome)<>ptrAt(t,rHome)) then Exit;
  if not local and (GuardFor(t,st,nil,True)=nil) then Exit;
  p:=Info(t,visitKey,True);if p=nil then Exit;
  p^.updated:=num(st,rId);p^.points:=rvPassed;
  roll:=RaidRoll(s,t,733);
  if roll>=EnsureRange(raidChance+(x.greed-50) div 3-x.discipline div 3,0,100) then Exit;
  fee:=0;
  if local then begin
    p^.points:=rvLocal;
    case b(t,rRole) of
      0:if (num(t,rCargo+5*16)>0) and (ptrAt(t,rTarget)=ptrAt(t,rHome)) then topic:='LocalTraderAlcohol'
        else topic:='LocalTrader';
      1:topic:='LocalLiner';
      else topic:='LocalDiplomat'
    end;
    case RaidRoll(s,t,797) mod 5 of
      0:topic:='Local1';1:topic:='Local2';2:topic:='Local3';
      3:if b(t,rRole)>0 then topic:=topic+'2'
    end
  end else begin
    if not Personality(t,me) then begin
      me:=profile[b(t,rRole)]
    end;
    cash:=Max(0,num(t,rCash)-raidReserve);
    fee:=Min(cash,LongInt(Int64(cash)*raidFee*(100+(x.greed-50) div 2-x.discipline div 5) div 10000));
    accept:=EnsureRange(70+(x.discipline-me.aggression) div 4+(me.enterprise-50) div 5-
      (x.greed-50) div 4,10,95);
    p^.points:=rvDeclined;topic:='PassRefuse';
    if RaidRoll(s,t,271)<accept then begin
      if (fee>0) and (num(s,rCash)>=0) and (num(s,rCash)<=100000000-fee) then begin
        topic:='PassMoney';
        if (b(t,rRole)=0) and (RaidRoll(s,t,273)<me.patience) then begin
          fee:=Max(1,fee*2 div 3);topic:='PassBargain'
        end else if b(t,rRole)=1 then topic:='PassLiner'
        else if b(t,rRole)=2 then topic:='PassDiplomat';
        a:=Payee(t,s,st,fee);receiver:=s;if a<>nil then receiver:=a;
        TRaidSet(fnMoney)(t,num(t,rCash)-fee);
        TRaidSet(fnMoney)(receiver,num(receiver,rCash)+fee);
        if a<>nil then GrantPass(t,a,st,fee);
        p^.points:=rvPaid
      end else if (raidFee>0) and CollectGoods(s,t,raidReserve div 5) then begin
        p^.points:=rvPaid;topic:='PassGoods'
      end
    end;
    if p^.points<>rvPaid then fee:=0
  end;
  if raidTrace then BehaviorLog('raid_offer turn='+IntToStr(today)+' star='+IntToStr(num(st,rId))+
    ' ship='+IntToStr(num(s,rId))+' target='+IntToStr(num(t,rId))+' rank='+IntToStr(b(s,rRank))+
    ' race='+IntToStr(b(s,rRace))+' discipline='+IntToStr(x.discipline)+' state='+IntToStr(p^.points)+
    ' fee='+IntToStr(fee)+' topic='+AnsiString(topic));
  RaidRadio(s,t,topic,False)
end;

function ProtectedPair(s,t:Pointer):Boolean;
var st:Pointer;
begin
  Result:=False;
  if rbEnabled and ClanWarrior(s) and ClearShip(s) and (t<>nil) then begin
    st:=ptrAt(s,rStar);
    if PirateSpace(st) and (ptrAt(t,rStar)=st) and not Threatens(t,s) then begin
      if ((t=TPlayerFn(rbPlayer)()) or Civil(t)) and Covered(t,st) then Exit(True);
      if (b(st,rBattle)=0) and ((Civil(t) and AtHome(t,st)) or
        (ClanWarrior(t) and ClearShip(t))) and (AuthorityHere(st)<>nil) then Exit(True)
    end
  end;
  if (rbEnabled and not rbSolar) or not raidOn or not raidGuard or not Clan(s) or not Civil(t) then Exit;
  st:=ptrAt(s,rStar);
  Result:=PirateSpace(st) and (ptrAt(t,rStar)=st) and not Threatens(t,s)
end;
procedure ClearPursuit(s,t:Pointer);
var i:LongInt;w:Pointer;
begin
  for i:=0 to Min(5,LongInt(b(s,rCount)))-1 do begin
    w:=ptrAt(s,rWeapons+i*4);
    if (w<>nil) and (ptrAt(w,rWeaponTarget)=t) then PPointer(PtrUInt(w)+rWeaponTarget)^:=nil
  end;
  if ptrAt(s,rEnemy)=t then PPointer(PtrUInt(s)+rEnemy)^:=nil;
  if (b(s,rOrder)=6) and (ptrAt(s,rTarget)=t) then TRaidSet(fnOrder)(s,0)
end;
{$I npc_authority_payment.inc}
procedure FilterTarget(s:Pointer);
var t:Pointer;
begin
  t:=ptrAt(s,rEnemy);
  if ProtectedPair(s,t) then ClearPursuit(s,t)
end;
procedure RaidAssign(s:Pointer);register;
var i,j:LongInt; t,w,l,st:Pointer;
begin
  if raidOn or rbEnabled then FilterTarget(s);
  TRaidOne(origAssign)(s);
  if not ((raidOn and raidGuard and Clan(s)) or (rbEnabled and ClanWarrior(s))) then Exit;
  st:=ptrAt(s,rStar); if not PirateSpace(st) then Exit;
  l:=StarShips(st);if l=nil then Exit;
  { Target may be an item or asteroid. Confirm list membership before
    interpreting it as a ship. No restriction on self-defense. }
  for i:=0 to Min(5,LongInt(b(s,rCount)))-1 do begin
    w:=ptrAt(s,rWeapons+i*4); if w=nil then Continue;
    t:=ptrAt(w,rWeaponTarget);if t=nil then Continue;
    for j:=0 to LCount(l)-1 do if LGet(l,j)=t then begin
      if ProtectedPair(s,t) then PPointer(PtrUInt(w)+rWeaponTarget)^:=nil;
      Break
    end
  end
end;
procedure RaidChoose(s:Pointer);register;
begin
  TRaidOne(origChoose)(s);
  if raidOn or rbEnabled then FilterTarget(s)
end;
procedure RaidProtect(p,t:Pointer);forward;
procedure RaidEngage(s:Pointer);register;
begin
  if raidOn or rbEnabled then FilterTarget(s);
  TRaidOne(origEngage)(s);
  if raidOn and (not rbEnabled or rbSolar) then RaidProtect(s,ptrAt(s,rEnemy))
end;
function RaidDemand(s,t:Pointer):Byte;register;
begin
  if ProtectedPair(s,t) then begin ClearPursuit(s,t);Exit(1) end;
  Result:=TRaidPair(origDemand)(s,t)
end;
function RaidMoney(t,s,response:Pointer;amount:LongInt):Byte;register;
var x:TRaidTrait;before:LongInt;a,st:Pointer;
begin
  if rbEnabled and not rbSolar and ClanWarrior(s) and ClearShip(s) and Civil(t) and (amount>0) then begin
    st:=ptrAt(s,rStar);
    if Covered(t,st) then Exit(1);
    before:=num(s,rCash);
    Result:=TRaidPay(origMoney)(t,s,response,amount);
    if (Result<>0) and (Int64(num(s,rCash))-before=amount) then begin
      a:=Payee(t,s,st,amount);
      if a<>nil then begin
        if a<>s then begin
          TRaidSet(fnMoney)(s,before);
          TRaidSet(fnMoney)(a,num(a,rCash)+amount)
        end;
        GrantPass(t,a,st,amount)
      end
    end;
    Exit
  end;
  if raidOn and Freebooter(s) and Civil(t) and (amount>0) then begin
    x:=RaidTraits(s);amount:=Max(1,LongInt(Int64(amount)*(75+x.greed div 2) div 100))
  end;
  Result:=TRaidPay(origMoney)(t,s,response,amount)
end;

procedure RaidIncident(s:Pointer);register;
var st,t,l,p,nearest:Pointer;i:LongInt;d,best:Double;
begin
  TRaidOne(origIncidental)(s);
  if rbEnabled and ClanWarrior(s) then FilterTarget(s);
  if (rbEnabled and not rbSolar) or not raidOn or not Clan(s) then Exit;
  FilterTarget(s);
  st:=ptrAt(s,rStar);
  if not PirateSpace(st) or (b(st,rBattle)<>0) or not Space(s) or
     (ptrAt(s,rEnemy)<>nil) or (b(s,rFear)<>0) then Exit;
  l:=StarShips(st);if l=nil then Exit;
  best:=1e30;nearest:=nil;
  for i:=0 to LCount(l)-1 do begin
    t:=LGet(l,i);
    if not Civil(t) or not Space(t) or (ptrAt(t,rEnemy)<>nil) or
       (ptrAt(t,rTruce)=s) or (ptrAt(s,rTruce)=t) then Continue;
    p:=Info(t,visitKey,False);
    if (p<>nil) and (PInfo(p)^.updated=num(st,rId)) and (PInfo(p)^.points<>0) then Continue;
    if rbEnabled and Covered(t,st) then Continue;
    if AtHome(t,st) and ((ptrAt(t,rHome)<>ptrAt(s,rHome)) or
      (rbEnabled and (AuthorityHere(st)<>nil))) then Continue;
    d:=Distance2(s,t);if d<best then begin best:=d;nearest:=t end
  end;
  if nearest<>nil then Offer(s,nearest,st)
end;

procedure RaidProtect(p,t:Pointer);
var st,g:Pointer;x:TRaidTrait;local:Boolean; mark:PInfo;
begin
  if not raidOn or not raidGuard or (t=nil) or not Freebooter(p) or not Civil(t) or not Threatens(p,t) then Exit;
  st:=ptrAt(t,rStar);
  if not PirateSpace(st) or (ptrAt(p,rStar)<>st) or not Space(t) then Exit;
  local:=AtHome(t,st);
  if not local and not Paid(t,st) then Exit;
  g:=GuardFor(t,st,p,not local);if (g=nil) or (ptrAt(g,rEnemy)=p) then Exit;
  x:=RaidTraits(g);
  { Same-home response is compulsory. Discipline sets willingness to
    divert for a paying visitor. }
  if (not local) and (RaidRoll(g,t,333)>60+x.discipline div 2) then Exit;
  mark:=Info(t,incidentKey,True);
  if mark=nil then Exit;
  if (mark^.points=num(p,rId)) and (today-mark^.updated<=1) then Exit;
  mark^.points:=num(p,rId);mark^.updated:=today;
  if (TRaidPair(fnContact)(g,p)<>0) and (RaidTraits(p).aggression<x.discipline) and
     (RaidOdds(p,g)<1.2) then begin
    ClearPursuit(p,t);RaidRadio(g,p,'GuardLeave',False)
  end else begin
    PPointer(PtrUInt(g)+rEnemy)^:=p;
    if b(g,rOrder) in [0,1] then TRaidFollow(fnFollow)(g,p,1,0);
    RaidRadio(g,p,'GuardFight',False)
  end;
  if raidTrace then BehaviorLog('raid_guard turn='+IntToStr(today)+' guard='+IntToStr(num(g,rId))+
    ' victim='+IntToStr(num(t,rId))+' pirate='+IntToStr(num(p,rId))+' local='+IntToStr(Ord(local)))
end;

function RaidPlayerCandidate(t,pl:Pointer):Boolean;
var st:Pointer; mark:PInfo;
begin
  Result:=False;
  if (rbEnabled and not rbSolar) or not raidOn or not raidGuard or not raidDamage or not Civil(t) or (pl=nil) or
    (b(pl,rDisguise)<>0) or not Space(t) then Exit;
  st:=ptrAt(t,rStar);
  if not PirateSpace(st) or (ptrAt(pl,rStar)<>st) or
    not (AtHome(t,st) or Paid(t,st)) then Exit;
  mark:=Info(t,incidentKey,False);
  if ((mark=nil) or (mark^.points<>-1) or (today-mark^.updated>2)) and
    (ptrAt(t,rEnemy)=pl) then Exit;
  Result:=True
end;
procedure RaidPlayerHit(t,pl:Pointer);
var st,g:Pointer;mark:PInfo;fatal,again:Boolean;k:WideString;
begin
  if not raidOn or (t=nil) or (pl=nil) then Exit;
  st:=ptrAt(t,rStar);
  if not PirateSpace(st) or (ptrAt(pl,rStar)<>st) then Exit;
  fatal:=(ptrAt(t,rHull)=nil) or (num(ptrAt(t,rHull),rHp)<=0);
  g:=GuardFor(t,st,pl,not AtHome(t,st));if g=nil then Exit;
  mark:=Info(t,incidentKey,True);if mark=nil then Exit;
  again:=(mark^.points=-1) and (today-mark^.updated<=2);
  if again and (mark^.updated=today) and not fatal then Exit;
  if again and (ptrAt(g,rEnemy)=pl) and not fatal then begin mark^.updated:=today;Exit end;
  mark^.points:=-1;mark^.updated:=today;
  if fatal or again then begin
    PPointer(PtrUInt(g)+rEnemy)^:=pl;
    if (b(g,rOrder) in [0,1]) or (ptrAt(g,rTarget)=t) then TRaidFollow(fnFollow)(g,pl,1,0);
    if fatal and AtHome(t,st) then k:='PlayerKill' else if fatal then k:='PlayerGuestKill' else k:='PlayerContinues'
  end else begin
    if b(g,rOrder) in [0,1] then TRaidFollow(fnFollow)(g,t,0,0);
    if b(pl,rRank)>b(g,rRank) then k:='PlayerSenior'
    else if RaidRoll(g,t,412)<50 then k:='PlayerWarning1' else k:='PlayerWarning2'
  end;
  RaidRadio(g,pl,k,True);
  if raidTrace then BehaviorLog('raid_player turn='+IntToStr(today)+' guard='+IntToStr(num(g,rId))+
    ' target='+IntToStr(num(t,rId))+' event='+AnsiString(k))
end;

procedure RaidVisitCheck(t:Pointer);
var st,g,pl:Pointer;p:PInfo;
begin
  if not raidOn or not raidGuard or not Civil(t) or not Space(t) then Exit;
  st:=ptrAt(t,rStar);if not PirateSpace(st) then Exit;
  p:=Info(t,incidentKey,False);
  if (p<>nil) and (p^.points=-1) and (today-p^.updated>2) then begin
    p^.points:=0;pl:=TPlayerFn(Pointer(playerFn))();
    if (pl<>nil) and (ptrAt(pl,rStar)=st) then begin
      g:=GuardFor(t,st,nil,not AtHome(t,st));
      if (g<>nil) and (ptrAt(g,rTarget)=t) and (ptrAt(g,rEnemy)=nil) then begin
        TRaidSet(fnOrder)(g,0);RaidRadio(g,pl,'PlayerStopped',True)
      end
    end
  end;
  if (rbEnabled and not rbSolar) or not raidToll or (b(st,rBattle)<>0) then Exit;
  p:=Info(t,visitKey,False);
  if (p<>nil) and (p^.updated=num(st,rId)) and (p^.points<>0) then Exit;
  g:=GuardFor(t,st,nil,not AtHome(t,st));
  if (g<>nil) and (ptrAt(g,rTruce)<>t) and (ptrAt(t,rTruce)<>g) and (b(g,rOrder) in [0,1]) then Offer(g,t,st)
end;

function RaidDamageEvent(ship,src:Pointer;damage:LongInt;hitRange:Single;color:PCardinal;flags:LongInt):LongInt;register;
var pl,actor:Pointer;notify:Boolean;pass:PInfo;
begin
  notify:=False;pl:=nil;pass:=nil;
  if rbEnabled and (hitRange=-1) and (damage>0) and (src<>nil) and (ship<>nil) and
     (ClanWarrior(ship) or (Civil(ship) and AtHome(ship,ptrAt(ship,rStar)))) then begin
    actor:=src;
    if (PPointer(fnMissile)^<>nil) and (TRaidPair(fnIsClass)(src,PPointer(fnMissile)^)<>0) then
      actor:=ptrAt(src,rMissileOwner);
    if (actor=TPlayerFn(rbPlayer)()) and Covered(actor,ptrAt(ship,rStar)) then
      pass:=RebuildInfo(actor,rbPassKey,False)
  end;
  if raidOn and raidGuard and (hitRange=-1) and (damage>0) and (src<>nil) and
     (ship<>nil) and (b(ship,rKind)=2) and PirateSpace(ptrAt(ship,rStar)) then begin
    pl:=TPlayerFn(Pointer(playerFn))();actor:=src;
    if (actor<>pl) and (PPointer(fnMissile)^<>nil) and (TRaidPair(fnIsClass)(src,PPointer(fnMissile)^)<>0) then
      actor:=ptrAt(src,rMissileOwner);
    notify:=(actor=pl) and RaidPlayerCandidate(ship,pl)
  end;
  Result:=TRaidDamage(origDamage)(ship,src,damage,hitRange,color,flags);
  if (pass<>nil) and (Result>0) then EndPass(TPlayerFn(rbPlayer)(),pass);
  if notify and (Result>0) then RaidPlayerHit(ship,pl)
end;

function RaidInstall:Boolean;
const keys:array[0..5] of AnsiString=('Hunt','Fear1','Fear2','Fear3','Fear4','Help');
var i:LongInt; hook:Pointer; slot:PtrUInt;
begin
  Result:=False;
  if not GeSymsOk(['VMTSLOT_TPIRATE','VMTSLOT_TTRANSPORT','TShip.ChanceToWin',
    'F_SelectIncidentalEnemy','SolNPC.Raid.Assign','SolNPC.Raid.Select','SolNPC.Raid.Engage','SolNPC.Raid.Money',
    'SolNPC.Raid.Demand','SolNPC.Raid.Scan','SolNPC.Raid.Contact','SolNPC.Raid.Free',
    'F_TShip_SetMoney','F_TShip_IsEquipmentUsable','F_ShipCountActiveArtefacts',
    'F_ShipGetEffectiveSkillLevel','F_TShip_GetWeaponMaxDamage','F_TShip_GetWeaponMinDamage',
    'F_ShipGetWeaponRange','TShip.GetDefenseDamageFactor','TShip.GetArmor','F_TShip_GetAttackMultiplier',
    'TWeapon.GetAttackCount','TWeapon.GetShotCount','TWeapon.GetWeaponInfo','F_ShipChangeState',
    'TShip.ApplyDamage','CR_TMissile','F_IsClass','F_nd_order_follow_ship',
    'F_TShip_GetCargoHook','F_TShip_InNormalSpace','F_Player']) then Exit;
  fnScan:=Pointer(GeSym(raidKey+'Scan'));fnContact:=Pointer(GeSym(raidKey+'Contact'));
  fnFree:=Pointer(GeSym(raidKey+'Free'));fnMoney:=Pointer(GeSym('F_TShip_SetMoney'));
  fnGear:=Pointer(GeSym('F_TShip_IsEquipmentUsable'));fnArtifact:=Pointer(GeSym('F_ShipCountActiveArtefacts'));
  fnSkill:=Pointer(GeSym('F_ShipGetEffectiveSkillLevel'));fnMin:=Pointer(GeSym('F_TShip_GetWeaponMinDamage'));
  fnMax:=Pointer(GeSym('F_TShip_GetWeaponMaxDamage'));fnRange:=Pointer(GeSym('F_ShipGetWeaponRange'));
  fnDef:=Pointer(GeSym('TShip.GetDefenseDamageFactor'));fnArmor:=Pointer(GeSym('TShip.GetArmor'));
  fnMulti:=Pointer(GeSym('F_TShip_GetAttackMultiplier'));fnCount:=Pointer(GeSym('TWeapon.GetAttackCount'));
  fnShots:=Pointer(GeSym('TWeapon.GetShotCount'));fnInfo:=Pointer(GeSym('TWeapon.GetWeaponInfo'));
  fnOrder:=Pointer(GeSym('F_ShipChangeState'));fnHook:=Pointer(GeSym('F_TShip_GetCargoHook'));
  chanceFn:=GeSym('TShip.ChanceToWin');
  slot:=GeSym('VMTSLOT_TPIRATE')-$18;
  if SolHookPtr(Api,'SolNPC.Raid.Assign',GE_OWNER,slot+$20,GeSym(raidKey+'Assign'),@RaidAssign,@origAssign)<>GH_OK then Exit;
  if SolHookPtr(Api,'SolNPC.Raid.Select',GE_OWNER,slot+$6C,GeSym(raidKey+'Select'),@RaidChoose,@origChoose)<>GH_OK then Exit;
  if SolHookPtr(Api,'SolNPC.Raid.Engage',GE_OWNER,slot+$70,GeSym(raidKey+'Engage'),@RaidEngage,@origEngage)<>GH_OK then Exit;
  if SolHookPtr(Api,'SolNPC.Raid.Money',GE_OWNER,GeSym('VMTSLOT_TTRANSPORT')-$18+$A8,
      GeSym(raidKey+'Money'),@RaidMoney,@origMoney)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'SolNPC.Raid.Incidental',GE_OWNER,GeSym('F_SelectIncidentalEnemy'),'',@RaidIncident,@origIncidental)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'SolNPC.Raid.Demand',GE_OWNER,GeSym(raidKey+'Demand'),'',@RaidDemand,@origDemand)<>GH_OK then Exit;
  for i:=0 to High(keys) do begin
    case i of 0:hook:=@RaidHunt;5:hook:=@RaidOdds;else hook:=@RaidFear end;
    if GeSym(raidKey+keys[i])=0 then Exit;
    if SolHookCallSite(Api,PAnsiChar(raidKey+keys[i]),GE_OWNER,GeSym(raidKey+keys[i]),chanceFn,hook,@raidCalls[i])<>GH_OK then Exit
  end;
  fnIsClass:=Pointer(GeSym('F_IsClass'));fnMissile:=Pointer(GeSym('CR_TMissile'));
  fnFollow:=Pointer(GeSym('F_nd_order_follow_ship'));
  if SolHookEntryAuto(Api,'SolNPC.Raid.Damage',GE_OWNER,GeSym('TShip.ApplyDamage'),'',@RaidDamageEvent,@origDamage)<>GH_OK then Exit;
  raidReady:=True;Result:=True
end;
