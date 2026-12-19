unit npc_pirate_planets;
{$mode objfpc}{$H+}{$B-}{$R-}{$Q-}
interface
function PiratePlanetsInstall: Boolean;
procedure PiratePlanetsReload;
procedure PirateKillReputation(killer,victim: Pointer; severity: Double; original: Pointer);
procedure PirateKillInstalled;
{$ifdef PIRATE_PLANET_TEST}
function TestPiratePlanets: LongInt;
{$endif}
implementation
uses npc_behavior,gh_types, gh_client, sol_engine, sol_lang, gg_types;
type
  TGetRel = function(planet: Pointer; idx: LongInt): LongInt; register;
  TChangeRel = procedure(planet, ranger: Pointer; delta: LongInt); register;
  TPlayer = function: Pointer; register;
  TInPrison = function(ship: Pointer): Byte; register;
  TOpinion = function(s,r: Pointer): Byte; register;
  TReact = procedure(s,a: Pointer); register;
  TPayment = function(s,other,response: Pointer; amount: LongInt): Byte; register;
  TAttack = procedure(s,v: Pointer; severity: Double); register;
  TScriptRelation = procedure(av: PPointer; highArg: LongInt; code: Pointer); register;
  TIndex = function(list,item: Pointer): LongInt; register;
  TGetInt = function(v: Pointer): LongInt; register;
const
  PirateOwner = 7;
  ShipPlanetOffset = $1C;
var
  origRead, origChange: Pointer;
  galaxyCell: PPointer;
  player: TPlayer;
  inPrison: TInPrison;
  ready, enabled: Boolean;
  killReady: Boolean;
  origOpinion,origReact,origScript,origPayment: Pointer;
  capitalCell: PPointer;
  indexOf: TIndex;
  getInt, getDword: TGetInt;
threadvar
  killHome,paymentHome: Pointer;

procedure PirateKillInstalled;
begin killReady:=True end;

function LocalPort(p: Pointer): Boolean; inline;
var s: Pointer;
begin
  Result := False;
  if (p=nil) or (PlanetOwnerP(p)^<>PirateOwner) or
     (PlanetMainPirateP(p)^<>0) or (PlanetTagP(p)^<>nil) then Exit;
  s := PlanetStar(p);
  Result := (s<>nil) and (StarHostileTagP(s)^=nil) and (StarTagP(s)^=nil);
end;

function SlotOK(list: Pointer; idx: LongInt): Boolean; inline;
begin
  Result := (list<>nil) and (idx>=0) and (idx<LCount(list)) and (LBase(list)<>nil);
end;

function ByteAt(p: Pointer; offset: PtrUInt): Byte; inline;
begin Result := PByte(PtrUInt(p)+offset)^ end;

function Field(p: Pointer; offset: PtrUInt): Pointer; inline;
begin Result := PPointer(PtrUInt(p)+offset)^ end;

function HomeOf(s: Pointer): Pointer;
var h: Pointer;
begin
  Result:=nil;
  if (s=nil) or (ShipTypeP(s)^<>3) or (ShipOwnerP(s)^<>PirateOwner) or
    (ShipScriptObjP(s)^<>nil) or (ByteAt(s,$4B0)=9) or (capitalCell^=nil) or
    (PlanetOwnerP(capitalCell^)^<>PirateOwner) then Exit;
  h:=ShipHomePlanetP(s)^;
  if LocalPort(h) then Result:=h;
end;

function RangerIndex(s: Pointer): LongInt;
var list: Pointer;
begin
  Result:=-1;
  if (s=nil) or (galaxyCell^=nil) then Exit;
  list:=GalRangers(galaxyCell^);
  if list<>nil then Result:=indexOf(list,s);
end;

function Rating(list: Pointer; idx: LongInt): PLongInt;
begin
  Result:=nil;
  if SlotOK(list,idx) and (PtrUInt(LGet(list,idx))<=100) then
    Result:=PLongInt(@LBase(list)[idx]);
end;

procedure Shift(slot: PLongInt; delta: LongInt);
var v: LongInt;
begin
  if slot=nil then Exit;
  v:=slot^+delta;
  if v<0 then v:=0 else if v>100 then v:=100;
  slot^:=v;
end;

function PirateOpinion(s,r: Pointer): Byte; register;
var h: Pointer; i: LongInt; personal, local: PLongInt;
begin
  if enabled and (ByteAt(s,$514)<>0) and (r=player()) then
  begin
    h:=HomeOf(s);
    if h<>nil then
    begin
      i:=RangerIndex(r);
      personal:=Rating(Field(s,$3F0),i);
      local:=Rating(PlanetAttList(h),i);
      if (personal<>nil) and (local<>nil) then
      begin
        if personal^<local^ then Exit(Byte(personal^));
        Exit(Byte(local^));
      end;
    end;
  end;
  Result:=TOpinion(origOpinion)(s,r);
end;

{ ReactToAttack writes straight into the capital list. Keep the original
  enemy, partner, drone recursion and personal penalties. Each recursive
  call handles only its own attacker. The capital may already be at zero. }
procedure PirateReact(s,attacker: Pointer); register;
var h,r: Pointer; capital,local: PLongInt; i,loss,previous,expected: LongInt;
begin
  if enabled and (attacker<>nil) and (ByteAt(s,$4B0) in [7,8]) then
  begin
    h:=HomeOf(s);
    r:=player();
    if (h<>nil) and (r<>nil) and (ByteAt(r,$4B0) in [2,3]) then
    begin
      loss:=0;
      if attacker=r then loss:=3;
      if Field(attacker,$3FC)=r then Inc(loss);
      if loss>0 then
      begin
        i:=RangerIndex(r);
        capital:=Rating(PlanetAttList(capitalCell^),i);
        local:=Rating(PlanetAttList(h),i);
        if (capital<>nil) and (local<>nil) and (capital<>local) then
        begin
          previous:=capital^;
          TReact(origReact)(s,attacker);
          expected:=previous-loss;
          if expected<0 then expected:=0;
          if capital^=expected then
          begin
            capital^:=previous;
            Shift(local,-loss);
          end;
          Exit;
        end;
      end;
    end;
  end;
  TReact(origReact)(s,attacker);
end;

{ Reuse the owner of F_TRanger_ApplyAttackReputation. The nested
  TPlanet.ChangeRelationToRanger still computes and applies the stock amount. }
procedure PirateKillReputation(killer,victim: Pointer; severity: Double; original: Pointer);
var saved: Pointer;
begin
  if not enabled then begin TAttack(original)(killer,victim,severity); Exit end;
  saved:=killHome;
  killHome:=nil;
  try
    if killer=player() then killHome:=HomeOf(victim);
    TAttack(original)(killer,victim,severity);
  finally
    killHome:=saved;
  end;
end;

{ Only AcceptPayment in the original dialogue gives +10. Rejection, cost,
  the truce itself and the current-system counters stay with the game. }
function PiratePayment(s,other,response: Pointer; amount: LongInt): Byte; register;
var saved: Pointer;
begin
  if RebuildRansom(s,other,amount) then begin
    if response<>nil then PWideString(response)^:=WideString(PWideChar(LangGetStr('SR2Rebuild.Pirates.Accepted')));
    Exit(1)
  end;
  if not enabled then Exit(TPayment(origPayment)(s,other,response,amount));
  saved:=paymentHome;
  paymentHome:=nil;
  try
    if other=player() then paymentHome:=HomeOf(s);
    Result:=TPayment(origPayment)(s,other,response,amount);
  finally
    paymentHome:=saved;
  end;
end;

procedure SpreadDelta(cap: Pointer; i,delta: LongInt);
var planets,p: Pointer; j: LongInt;
begin
  if (delta=0) or (i<0) or (galaxyCell^=nil) then Exit;
  planets:=GalPlanets(galaxyCell^);
  if (planets=nil) or (LBase(planets)=nil) then Exit;
  for j:=0 to LCount(planets)-1 do
  begin
    p:=LGet(planets,j);
    if (p<>cap) and LocalPort(p) then Shift(Rating(PlanetAttList(p),i),delta);
  end;
end;

{ The stock builtin returns the previous raw score in av[0]. Only a
  three-argument write to the active capital has clan-wide meaning. }
procedure ScriptRelation(av: PPointer; highArg: LongInt; code: Pointer); register;
var cap,r: Pointer; i,previous: LongInt; current: PLongInt;
begin
  TScriptRelation(origScript)(av,highArg,code);
  if not enabled or (highArg<3) or (av=nil) then Exit;
  cap:=capitalCell^;
  if (cap=nil) or (PlanetOwnerP(cap)^<>PirateOwner) or
    (Pointer(PtrUInt(getDword(av[1])))<>cap) then Exit;
  r:=player();
  if (r=nil) or (Pointer(PtrUInt(getDword(av[2])))<>r) then Exit;
  i:=RangerIndex(r);
  current:=Rating(PlanetAttList(cap),i);
  if current=nil then Exit;
  previous:=getInt(av[0]);
  if (previous>=0) and (previous<=100) then SpreadDelta(cap,i,current^-previous);
end;

{ Only the indexed lookup is redirected. RelationToShip has already applied
  its rank, hostility and standing checks before reaching this point. }
function ReadRel(p: Pointer; idx: LongInt): LongInt; register;
var list, ship: Pointer; value: PtrUInt;
begin
  if enabled and LocalPort(p) and (galaxyCell^<>nil) then
  begin
    list := GalRangers(galaxyCell^);
    if SlotOK(list,idx) then
    begin
      ship := LGet(list,idx);
      list := PlanetAttList(p);
      if (ship<>nil) and (ship=player()) and SlotOK(list,idx) then
      begin
        value := PtrUInt(LGet(list,idx));
        if value<=100 then Exit(Byte(value));
      end;
    end;
  end;
  Result := TGetRel(origRead)(p,idx);
end;

{ TfGov.EnterPrison sets InPrison before giving +80 to the capital.
  Redirect that award once, keeping the stock charisma and clamping code. }
procedure ChangeRel(p, ranger: Pointer; delta: LongInt); register;
var port: Pointer;
begin
  if enabled and (delta<0) and (killHome<>nil) and (p=capitalCell^) and
    (ranger=player()) then p:=killHome;
  if enabled and (delta=10) and (paymentHome<>nil) and (p=capitalCell^) and
    (ranger=player()) then p:=paymentHome;
  if enabled and (delta=80) and (p<>nil) and (PlanetMainPirateP(p)^<>0)
     and (ranger<>nil) and (ranger=player()) and (inPrison(ranger)<>0) then
  begin
    port := PPointer(PByte(ranger)+ShipPlanetOffset)^;
    if LocalPort(port) then p := port;
  end;
  TChangeRel(origChange)(p,ranger,delta);
end;

procedure PiratePlanetsReload;
begin
  enabled := False;
  if ready and (LangGetInt('SolNPC.PiratePlanets.LocalPlayerRelations',0)=1) then
  begin
    enabled := True;
    GeLog('SolNPC.PiratePlanets: local player relations enabled');
  end;
end;

function PiratePlanetsInstall: Boolean;
begin
  Result := False;
  if not killReady or not GeSymsOk(['P_Galaxy','F_Player','F_TShip_IsInPrison',
    'SolNPC.MainPiratePlanet','SolNPC.SF_RelationToRanger','F_TListIndexOf','F_VarGetStr','SE50.TVarEC_GetDword',
    'SolNPC.TPirate.RelationToRanger','SolNPC.TPirate.ReactToAttack','VMTSLOT_TPIRATE',
    'SolNPC.TPirate.BuildTrucePaymentResponse',
    'F_PlanetRelToRanger','F_TPlanet_ChangeRelationToRanger']) then Exit;
  galaxyCell := PPointer(GeSym('P_Galaxy'));
  capitalCell:=PPointer(GeSym('SolNPC.MainPiratePlanet'));
  indexOf:=TIndex(GeSym('F_TListIndexOf'));
  getInt:=TGetInt(GeSym('F_VarGetStr'));
  getDword:=TGetInt(GeSym('SE50.TVarEC_GetDword'));
  player := TPlayer(GeSym('F_Player'));
  inPrison := TInPrison(GeSym('F_TShip_IsInPrison'));
  if SolHookEntryAuto(Api,'SolNPC.PiratePlanets.Read',GE_OWNER,
    GeSym('F_PlanetRelToRanger'),'',@ReadRel,@origRead)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'SolNPC.PiratePlanets.Change',GE_OWNER,
    GeSym('F_TPlanet_ChangeRelationToRanger'),'',@ChangeRel,@origChange)<>GH_OK then Exit;
  if SolHookPtr(Api,'SolNPC.PiratePlanets.Opinion',GE_OWNER,
    GeSym('VMTSLOT_TPIRATE')+$74-$18,GeSym('SolNPC.TPirate.RelationToRanger'),
    @PirateOpinion,@origOpinion)<>GH_OK then Exit;
  if SolHookPtr(Api,'SolNPC.PiratePlanets.React',GE_OWNER,
    GeSym('VMTSLOT_TPIRATE')+$7C-$18,GeSym('SolNPC.TPirate.ReactToAttack'),
    @PirateReact,@origReact)<>GH_OK then Exit;
  if SolHookPtr(Api,'SolNPC.PiratePlanets.Payment',GE_OWNER,
    GeSym('VMTSLOT_TPIRATE')+$B0-$18,GeSym('SolNPC.TPirate.BuildTrucePaymentResponse'),
    @PiratePayment,@origPayment)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'SolNPC.PiratePlanets.Script',GE_OWNER,
    GeSym('SolNPC.SF_RelationToRanger'),'',@ScriptRelation,@origScript)<>GH_OK then Exit;
  ready := True;
  Result := True;
end;
{$ifdef PIRATE_PLANET_TEST}
{$I pirate_planets_test.inc}
{$endif}
end.
