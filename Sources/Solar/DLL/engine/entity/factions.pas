unit factions;
{ ============================================================================
  factions -- custom-faction ALLIANCE override, variable player relation and the star battle flag.
  SCRIPT-DRIVEN registry (CustomFactionClear/Add/Group), additive: stock behaviour is untouched while it is empty.

  WHY: a ship with CurStanding == Standing_Custom(9) + a CustomFaction tag is, under stock rules, hostile to everyone
  whose tag differs and flat-hostile to the player. The registry lets several DISTINCT tagged races share an alliance
  GROUP (same group = allies) and gives the player a VARIABLE relation instead of flat hostility.
    registered tag, target in the same group      -> allied (100)
    registered tag, target is a ranger/the player -> the ship's own VMT+29 (per-ranger relation)
    anything else                                 -> stock (hostile)
  A ship belongs to a faction by its registered TAG alone, whatever its CurStanding is: a script may move a whole faction to
  another standing (coalition, neutral ...) and the group alliance, the planet rule and the star battle checks still hold.
  A tagged STAR's territory (planet attitude) mirrors the rule; gated on a registered tag, so other mods' custom
  faction tags are untouched. The registry is process-runtime only (the mod script re-registers on load/start).

  Hooks: TShip.GetAttitude, TPlanet.GetAttitudeToShip, and two spots of TStar.UpdateControlFaction (the stock
  CustomPresent-only battle rules cannot see alliances).
  The live galaxy is read through P_Galaxy (a deliberate correction of the C++ original's single deref of the
  new-game pointer, see the legacy GalaxyGrowth.pas history).
  Transcribed from the legacy GalaxyGrowth.pas (faction.cpp).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function Factions_Install: Boolean;
{ is a CustomFaction tag WideString one of OUR registered alliance tags }
function CfTagRegistered(tagWs: Pointer): Boolean;

implementation

uses gh_types, gh_client, sol_engine, gg_syms, gg_types, gg_calls, script_fns, faction_registry;

const
  FACT_GAL_WARFLAG = 472;      { galaxy+0x1D8: "all vs all" war flag }
  FACT_SHIP_SCRIPT = GG_SHIP_OFS_SCRIPT;       { TShip.ScriptObj }
  FACT_PLANET_STAR = $18;      { TPlanet.Star }
  FACT_STAR_TAG = $44;         { TStar.CustomFaction (WideString ptr) }
  FACT_STANDING_CUSTOM = 9;
  FACT_DEC_STOCK = -1;
  FACT_DEC_VMT29 = -2;
  FACT_DEC_VMT29_SWAP = -3;    { a ranger judging a faction ship: that ship's own relation to the ranger }
  FACT_SCR_TAG = GG_SCRIPT_OFS_TAG;            { scriptObj.CustomFaction (WideString ptr) }
  FACT_TR_ENEMY = $3F4;        { TTransport.EnemyShip }

  CB_SHIP_HYPER   = $459;      { TShip.InHyperspace (byte) }
  CB_SHIP_DOCKDAYS = $448;     { TShip.ConsecutiveDockedDays }
  CB_OWNER_UNINHABITED = 6;
  CB_SCREEN_PLANETQUEST = 7;
  CB_AGGRO = 10;
  CB_MAX = 512;

type
  TProcSelEnemy = procedure(tr: Pointer); register;
  TFnShipAtt = function(subject, target: Pointer): Byte; register;
  TFnIsClass = function(obj, cls: Pointer): Boolean; register;
  TFnIdxOf   = function(list, item: Pointer): LongInt; register;
  TFnRel     = function(planet: Pointer; idx: LongInt): LongInt; register;
  TCbList = array[0..CB_MAX - 1] of Pointer;

var
  fIsClass, fPlanetRel, fShipAtt, fPlanetAtt, pRangerCls, pCurScreen: PtrUInt;
  { SolHook trampolines of the two attitude entries (the vanilla bodies) and the continuation addresses of the two battle gates }
  gShipAttOrig, gPlanetAttOrig: Pointer;
  gTaggedStore: Pointer;
  gOrigSelEnemy: Pointer;

function GalWarFlagP(g: Pointer): PByte; inline; begin Result := PByte(PtrUInt(g) + FACT_GAL_WARFLAG); end;
function ScrTagP(scr: Pointer): PPointer; inline; begin Result := ScriptTagP(scr); end;

{ ---- script-facing registry API (the table is common\faction_registry) ---- }
procedure FactionRegClear; begin FregClearAlliance(GFactions); end;

function FactionRegAdd(chars: PWideChar; n, group: LongInt): LongInt;
begin Result := FregSetAlliance(GFactions, chars, n, group); end;

function FactionRegGroup(chars: PWideChar; n: LongInt): LongInt;
var k: LongInt;
begin
  Result := -1;
  k := FregAllianceFind(GFactions, chars, n);
  if k >= 0 then Result := GFactions.e[k].alliance;
end;

{ ---- internal lookups ---- }
function TagFaction(ws: Pointer): LongInt;
begin
  Result := -1;
  if ws = nil then Exit;
  Result := FregAllianceFind(GFactions, PWideChar(ws), PLongInt(PtrUInt(ws) - 4)^ div 2);
end;

function CfTagRegistered(tagWs: Pointer): Boolean;
begin Result := TagFaction(tagWs) >= 0; end;

{ registry index of a ship's faction, or -1 (a registered tag; the ship's CurStanding does not matter, so a script may move a
  whole faction to another standing -- coalition, neutral -- and its ships stay in their alliance group) }
function ShipFaction(ship: Pointer): LongInt;
var scr: Pointer;
begin
  Result := -1;
  if PtrUInt(ship) < $10000 then Exit;
  scr := ShipScriptObjP(ship)^;
  if scr = nil then Exit;
  Result := TagFaction(ScrTagP(scr)^);
end;

{ a peaceful non-custom ship of the coalition/neutral side (standing 2..5): the civilised ships a faction lives next to.  Pirates (6..8),
  dominators (0), the unaligned and other custom factions are not. }
function IsPeacefulOther(ship: Pointer): Boolean;
var st: Byte;
begin
  Result := False;
  if PtrUInt(ship) < $10000 then Exit;
  st := ShipStandingP(ship)^;
  Result := (st >= 2) and (st <= 5);
end;

{ the exact ranger test TShip_GetAttitude itself uses (IsClass against the TRanger classref) }
function IsRangerObj(obj: Pointer): Boolean;
begin
  if obj = nil then begin Result := False; Exit; end;
  Result := TFnIsClass(Pointer(fIsClass))(obj, PPointer(pRangerCls)^);
end;

{ a1 or a2 is a ship with a script tag (asm pre-checked; the registry decides whether it is ours). FACT_DEC_STOCK runs the
  original, FACT_DEC_VMT29 uses a1's own per-ranger relation, FACT_DEC_VMT29_SWAP uses a2's own relation to the ranger a1,
  0..100 forces the value.
  The relation of a pair is read from BOTH sides by the AI: the faction ship asks about the ranger (a1 = ship) and the ranger
  side is asked about the ship (a1 = ranger: TTransport.RecomputeFearState asks `Ship.RelationToShip(this) < 10`, the pirate and
  warrior scans, ...). Without the swapped case the stock rule (custom standing vs non-custom = hostile) answered the second
  question, so a transport with a NORMAL relation to the player still feared him and shot at him. }
function FactionDecideC(a1, a2: Pointer): LongInt; register;
var gal: Pointer; fa, fb: LongInt;
begin
  Result := FACT_DEC_STOCK;
  if FregAllianceCount(GFactions) = 0 then Exit;
  gal := LiveGalaxy;
  if (PtrUInt(gal) > $10000) and (GalWarFlagP(gal)^ <> 0) then Exit;
  fa := ShipFaction(a1);
  if fa < 0 then
  begin
    if (PtrUInt(a2) >= $10000) and (ShipFaction(a2) >= 0) and IsRangerObj(a1) then Result := FACT_DEC_VMT29_SWAP;
    Exit;
  end;
  fb := ShipFaction(a2);
  if fb >= 0 then begin                          { both faction ships }
    if GFactions.e[fa].alliance = GFactions.e[fb].alliance then Result := 100;
    Exit;
  end;
  if IsRangerObj(a2) then Result := FACT_DEC_VMT29;   { variable player relation }
end;

{ TTransport.SelectEnemyShipInStar (EAX = the transport).  In a tagged system stock makes a transport pick ANY ship of standing
  Dominator/Custom as its enemy, whatever the attitude says -- so the transports of the factions (standing 9) shot at each other
  and at the vanilla ones.  The original runs; then an enemy that is a ship of a registered faction is dropped when it is an ally
  (same alliance group) or when the transport is a civilised vanilla ship (standing 2..5). }
procedure HkSelectEnemy(tr: Pointer); register;
var enemy: Pointer; fe, ft: LongInt;
begin
  TProcSelEnemy(gOrigSelEnemy)(tr);
  if FregAllianceCount(GFactions) = 0 then Exit;
  if PtrUInt(tr) < $10000 then Exit;
  enemy := PPointer(PtrUInt(tr) + FACT_TR_ENEMY)^;
  if PtrUInt(enemy) < $10000 then Exit;
  fe := ShipFaction(enemy);
  if fe < 0 then Exit;
  ft := ShipFaction(tr);
  if ft >= 0 then
  begin
    if GFactions.e[ft].alliance = GFactions.e[fe].alliance then PPointer(PtrUInt(tr) + FACT_TR_ENEMY)^ := nil;
  end
  else if IsPeacefulOther(tr) then PPointer(PtrUInt(tr) + FACT_TR_ENEMY)^ := nil;
end;

{ the planet's per-ranger variable relation for a ranger ship; -1 if unresolvable }
function PlanetRelToRanger(planet, ship: Pointer): LongInt;
var gal, rl: Pointer; idx: LongInt;
begin
  Result := -1;
  if not IsRangerObj(ship) then Exit;
  gal := LiveGalaxy;
  if PtrUInt(gal) <= $10000 then Exit;
  rl := GalRangers(gal);
  if PtrUInt(rl) <= $10000 then Exit;
  idx := TFnIdxOf(Pointer(F_TListIndexOf))(rl, ship);
  if idx < 0 then Exit;
  Result := TFnRel(Pointer(fPlanetRel))(planet, idx) and $7F;
end;

{ planet->ship attitude override for a tagged star's territory. -1 = stock; 0..100 = forced. Called only when the
  star carries SOME tag (asm fast-reject in the trampoline); gated to OUR factions }
function FactionPlanetAttitudeC(planet, ship: Pointer): LongInt; register;
var star, tag: Pointer; sf, shf, rel: LongInt;
begin
  Result := -1;
  star := PlanetStarP(planet)^;
  if PtrUInt(star) < $10000 then Exit;
  tag := StarTagP(star)^;
  if not CfTagRegistered(tag) then Exit;
  if FregAllianceCount(GFactions) > 0 then
  begin
    sf := TagFaction(tag);
    shf := ShipFaction(ship);
    if (sf >= 0) and (shf >= 0) and (GFactions.e[sf].alliance = GFactions.e[shf].alliance) then
    begin Result := 100; Exit; end;
  end;
  rel := PlanetRelToRanger(planet, ship);
  if rel >= 0 then Result := rel;
end;

{ TShip_GetAttitude. eax = a1 (subject), edx = a2 (target). Only tagged ships (a1 has a script tag) consult the
  decision; FACT_DEC_VMT29 tail-jumps a1's own VMT+29 so the per-ranger relation flows back to the caller.
  The original path continues in the vanilla body through the SolHook trampoline (gShipAttOrig). }
procedure ShipAttTramp; assembler; nostackframe;
asm
  mov  ecx, [eax+FACT_SHIP_SCRIPT]
  test ecx, ecx
  jz   @sp_try2                      { no script object on a1: maybe a2 is ours }
  mov  ecx, [ecx+FACT_SCR_TAG]
  test ecx, ecx
  jnz  @sp_decide
@sp_try2:
  test edx, edx
  jz   @sp_orig
  mov  ecx, [edx+FACT_SHIP_SCRIPT]
  test ecx, ecx
  jz   @sp_orig                      { neither is a script ship: stock }
  mov  ecx, [ecx+FACT_SCR_TAG]
  test ecx, ecx
  jz   @sp_orig                      { neither is tagged: stock }
@sp_decide:
  push eax
  push edx
  push edx
  push eax
  call FactionDecideC
  add  esp, 8
  cmp  eax, 0FFFFFFFEh               { FACT_DEC_VMT29 }
  je   @sp_vmt29
  cmp  eax, 0FFFFFFFDh               { FACT_DEC_VMT29_SWAP }
  je   @sp_vmt29_swap
  cmp  eax, 0FFFFFFFFh               { FACT_DEC_STOCK }
  je   @sp_pop_orig
  add  esp, 8
  ret                                { al = forced value }
@sp_vmt29:
  pop  edx
  pop  eax
  mov  ecx, [eax]
  jmp  dword ptr [ecx+74h]           { VMT+29 GetAttitudeTowardsRanger }
@sp_vmt29_swap:
  pop  eax                           { a2: the faction ship }
  pop  edx                           { a1: the ranger }
  mov  ecx, [eax]
  jmp  dword ptr [ecx+74h]           { a2's own relation to the ranger a1 }
@sp_pop_orig:
  pop  edx
  pop  eax
@sp_orig:
  jmp  dword ptr [gShipAttOrig]
end;

{ TPlanet_GetAttitudeToShip. eax = a1 (planet), edx = a2 (ship). The original path goes through the SolHook trampoline. }
procedure PlanetAttTramp; assembler; nostackframe;
asm
  push eax
  push edx
  mov  ecx, [eax+FACT_PLANET_STAR]
  test ecx, ecx
  jz   @pl_orig
  mov  ecx, [ecx+FACT_STAR_TAG]
  test ecx, ecx
  jz   @pl_orig                      { untagged star -> stock }
  push edx
  push eax
  call FactionPlanetAttitudeC
  add  esp, 8
  cmp  eax, 0FFFFFFFFh
  je   @pl_orig
  add  esp, 8
  ret
@pl_orig:
  pop  edx
  pop  eax
  jmp  dword ptr [gPlanetAttOrig]
end;

{ ---- star battle flag for custom-faction ships ----
  Stock TStar.UpdateControlFaction decides custom ships with two blind rules: (a) an untagged star: ANY
  Standing_Custom ship present -> Battle := 1 (even alone, or next to its allies); (b) a tagged star: Battle :=
  Coalition|Pirates|Dominators present -- custom ships are ignored, so an ENEMY custom faction never raises it.
  Two READ-ONLY trampolines re-decide those spots; both idle (pure stock) while the registry is empty.
    - uninhabited star (all planets Owner = 6), tagged or not: battle iff some present custom ship has a present
      enemy (hostile pair);
    - inhabited untagged star: stock;
    - inhabited star with OUR tag: battle when a present custom ship has a hostile ship target, or any present ship
      is hostile to an inhabited planet there. Mere presence of a friendly coalition ranger does not raise it;
    - a star tagged by another mod: stock.
  Presence = the stock filter of GetControlPresence. Hostile pair = attitude < 10 (the engine auto-aggro threshold)
  in either direction through TShip_GetAttitude (our SHIP_ATT hook included); towards the player only the custom
  ship's side counts. Planet side through TPlanet_GetAttitudeToShip (PLANET_ATT hook included). }
function CbPresent(ship, player: Pointer): Boolean;
var cp, dock: Pointer;
begin
  Result := False;
  if PByte(PtrUInt(ship) + CB_SHIP_HYPER)^ <> 0 then Exit;
  cp := ShipCurPlanetP(ship)^;
  if (cp <> nil) and (PlanetOwnerP(cp)^ = CB_OWNER_UNINHABITED) then Exit;
  dock := ShipCurRuinsP(ship)^;
  if (dock <> nil) and (ship <> player) then Exit;
  if (ship = player) and ((cp <> nil) or (dock <> nil))
     and (PLongInt(PtrUInt(ship) + CB_SHIP_DOCKDAYS)^ > 2)
     and (PByte(PPointer(pCurScreen)^)^ <> CB_SCREEN_PLANETQUEST) then Exit;
  Result := True;
end;

function CbInhabited(star: Pointer): Boolean;
var pl: Pointer; i: LongInt;
begin
  Result := True;
  pl := StarPlanets(star);
  for i := 0 to LCount(pl) - 1 do
    if PlanetOwnerP(LGet(pl, i))^ <> CB_OWNER_UNINHABITED then Exit;
  Result := False;
end;

{ present ships of the star -> lst; -1 on overflow (the caller falls back to stock) }
function CbCollect(star, player: Pointer; var lst: TCbList): LongInt;
var ships, sh: Pointer; i: LongInt;
begin
  Result := 0;
  ships := StarShips(star);
  for i := 0 to LCount(ships) - 1 do
  begin
    sh := LGet(ships, i);
    if CbPresent(sh, player) then
    begin
      if Result >= CB_MAX then begin Result := -1; Exit; end;
      lst[Result] := sh; Inc(Result);
    end;
  end;
end;

{ some present custom ship has a present enemy }
function CbCustomHostilePair(const lst: TCbList; n: LongInt; player: Pointer): Boolean;
var j, k: LongInt; s, t: Pointer; att: TFnShipAtt;
begin
  Result := True;
  att := TFnShipAtt(Pointer(fShipAtt));
  for k := 0 to n - 1 do
  begin
    s := lst[k];
    if ShipFaction(s) < 0 then Continue;
    for j := 0 to n - 1 do
    begin
      t := lst[j];
      if t = s then Continue;
      if att(s, t) < CB_AGGRO then Exit;
      if (t <> player) and (att(t, s) < CB_AGGRO) then Exit;
    end;
  end;
  Result := False;
end;

{ A present ship hostile to an inhabited planet is a real battle even when no
  registered custom ship is in space (for example a pirate facing the planet). }
function CbHostilePlanet(star: Pointer; const lst: TCbList; n: LongInt): Boolean;
var planets, pl, s: Pointer; i, k: LongInt; patt: TFnShipAtt;
begin
  Result := True;
  patt := TFnShipAtt(Pointer(fPlanetAtt));
  planets := StarPlanets(star);
  for k := 0 to n - 1 do
  begin
    s := lst[k];
    for i := 0 to LCount(planets) - 1 do
    begin
      pl := LGet(planets, i);
      if PlanetOwnerP(pl)^ = CB_OWNER_UNINHABITED then Continue;
      if patt(pl, s) < CB_AGGRO then Exit;
    end;
  end;
  Result := False;
end;

{ site (a), untagged star, CustomPresent set. 1 = run the stock Battle:=1 branch, 0 = skip it }
function CustomBattleDecide(star: Pointer): LongInt; register;
var lst: TCbList; n: LongInt; player: Pointer;
begin
  Result := 1;
  if FregAllianceCount(GFactions) = 0 then Exit;
  if CbInhabited(star) then Exit;
  player := PlayerShipC;
  n := CbCollect(star, player, lst);
  if n < 0 then Exit;
  if not CbCustomHostilePair(lst, n, player) then Result := 0;
end;

{ site (b), tagged star; stock = Coalition|Pirates|Dominators present (0/1).
  The stock flag can be set by a friendly ranger alone, so decide from attitudes. }
function TaggedBattleDecide(star: Pointer; stock: LongInt): LongInt; register;
var lst: TCbList; n: LongInt; player: Pointer; inhabited: Boolean;
begin
  Result := stock;
  if FregAllianceCount(GFactions) = 0 then Exit;
  if not CfTagRegistered(StarTagP(star)^) then Exit;
  inhabited := CbInhabited(star);
  player := PlayerShipC;
  n := CbCollect(star, player, lst);
  if n < 0 then Exit;
  Result := 1;
  if CbCustomHostilePair(lst, n, player) then Exit;
  if inhabited and CbHostilePlanet(star, lst, n) then Exit;
  Result := 0;
end;

{ GATE over `cmp byte [ebp-0Bh],0; jz skip` of the custom-ship branch of TStar.UpdateControlFaction (SolHook API v4; registers: EBX, EBP).
  BUILD-SPECIFIC FACTS (2026-10-06, O+): the star (Self) lives in EBX and the 'custom ship present' flag is the frame byte [ebp-0Bh]; before that
  build [ebp-4] and [ebp-13h]. The install pattern pins the flag offset, facts.src (core\tables) pins the star register.
  Vanilla: flag = 0 -> the jz skips; otherwise the branch body runs. We only add a veto: when CustomBattleDecide says no, behave as if the jz was taken. }
function CustomBattleCb(star, fp, a2: PtrUInt): LongInt; cdecl;
begin
  Result := GH_GATE_VANILLA;
  if PByte(fp - $0B)^ = 0 then Exit;
  if CustomBattleDecide(Pointer(star)) = 0 then Result := GH_GATE_TAKEN;
end;

{ replaces `movzx eax,[ebp-5]; or al,[ebp-9]` (+ the [ebp-7] test behind them) and resumes at the stock store `mov [ebx+48h],al`
  (TAGGED_BATTLE_STORE). BUILD-SPECIFIC FACTS (2026-10-06, O+): the three presence flags (Coalition / Pirates / Dominators) are at
  [ebp-5], [ebp-9], [ebp-7]; the star is in EBX. Before 2026-10-06 (O-): [ebp-0Dh], [ebp-11h], [ebp-0Fh] and [ebp-4]. }
procedure TaggedBattleTramp; assembler; nostackframe;
asm
  mov  dl, [ebp-5]
  or   dl, [ebp-9]
  or   dl, [ebp-7]
  setnz dl
  movzx edx, dl
  mov  eax, ebx
  call TaggedBattleDecide
  jmp  dword ptr [gTaggedStore]
end;

{ ---- CustomFaction* script functions ---- }
function Handler_CFClear(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  FactionRegClear;
  SvSet(argArray[0], 0);
  Result := LongInt(argArray[0]);
end;

function Handler_CFAdd(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ws: WideString; group, res: LongInt;
begin
  res := -1;
  if argCount >= 2 then
  begin
    SvGetStr(argArray[1], @ws);
    group := SvGet(argArray[2]);
    if ws <> '' then res := FactionRegAdd(PWideChar(ws), Length(ws), group);
  end;
  SvSet(argArray[0], res);
  Result := LongInt(argArray[0]);
end;

function Handler_CFGroup(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ws: WideString; res: LongInt;
begin
  res := -1;
  if argCount >= 1 then
  begin
    SvGetStr(argArray[1], @ws);
    if ws <> '' then res := FactionRegGroup(PWideChar(ws), Length(ws));
  end;
  SvSet(argArray[0], res);
  Result := LongInt(argArray[0]);
end;

function FactionsRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'CustomFactionClear', @Handler_CFClear);
  RegisterScriptFn(registry, 'CustomFactionAdd',   @Handler_CFAdd);
  RegisterScriptFn(registry, 'CustomFactionGroup', @Handler_CFGroup);
  Result := 3;
end;

function Factions_Install: Boolean;
const
  { what the two gates' trampolines rely on, as a masked pattern (?? = a branch offset): any other layout is refused }
  CustomPattern = '80 7D F5 00 74 ??';          { cmp byte [ebp-0Bh],0; jz skip }
  TaggedPattern = '0F B6 45 FB 0A 45 F7';       { movzx eax,[ebp-5]; or al,[ebp-9] }
var aShip, aPlanet, aCustom, aTagged, aStore, aSel: PtrUInt; ok: Boolean;
begin
  Result := False;
  aShip := GeSym('SITE_SHIP_ATT_ADDR');
  aPlanet := GeSym('SITE_PLANET_ATT_ADDR');
  aCustom := GeSym('SITE_CUSTOM_BATTLE_ADDR');
  aTagged := GeSym('SITE_TAGGED_BATTLE_ADDR');
  aStore := GeSym('TAGGED_BATTLE_STORE');
  aSel := GeSym('F_TTransport_SelectEnemyShipInStar');
  fIsClass := GeSym('F_IsClass');
  fPlanetRel := GeSym('F_PlanetRelToRanger');
  fShipAtt := GeSym('F_ShipGetAttitude');
  fPlanetAtt := GeSym('F_PlanetGetAttitude');
  pRangerCls := GeSym('P_TRangerClassRef');
  pCurScreen := GeSym('P_CurScreenIdPtr');
  if (not GeSymsOk(['SITE_SHIP_ATT_ADDR', 'SITE_PLANET_ATT_ADDR', 'SITE_CUSTOM_BATTLE_ADDR', 'SITE_TAGGED_BATTLE_ADDR',
                    'TAGGED_BATTLE_STORE', 'F_TTransport_SelectEnemyShipInStar', 'F_IsClass',
                    'F_PlanetRelToRanger', 'F_ShipGetAttitude', 'F_PlanetGetAttitude', 'P_TRangerClassRef', 'P_CurScreenIdPtr']))
     or (not GgSymsResolve(['F_Player', 'F_TListIndexOf', 'P_Galaxy'])) then
  begin GeLog('factions: symbols missing -> no custom-faction alliances'); Exit; end;
  gTaggedStore := Pointer(aStore);
  ScriptFns_AddRegistrar(@FactionsRegistrar);
  ok := SolHookEntryAuto(Api, 'Factions.ShipAttitude', GE_OWNER, aShip, '', @ShipAttTramp, @gShipAttOrig) = GH_OK;
  ok := (SolHookEntryAuto(Api, 'Factions.PlanetAttitude', GE_OWNER, aPlanet, '', @PlanetAttTramp, @gPlanetAttOrig) = GH_OK) and ok;
  ok := (SolHookGate(Api, 'Factions.CustomBattle', GE_OWNER, aCustom, CustomPattern, @CustomBattleCb, 'ebx ebp', 0) = GH_OK) and ok;
  ok := (SolHookSiteAuto(Api, 'Factions.TaggedBattle', GE_OWNER, aTagged, TaggedPattern, @TaggedBattleTramp, nil) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'Factions.TransportEnemy', GE_OWNER, aSel, '', @HkSelectEnemy, @gOrigSelEnemy) = GH_OK) and ok;
  Result := ok;
end;

end.
