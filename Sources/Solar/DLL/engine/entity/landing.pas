unit landing;
{ ============================================================================
  landing -- selective landing on dominator/faction planets. Lang DLLSettings.Galaxy.DominatorPlanetLanding:
    absent / 0 -- vanilla: dominator (Owner = 5) planets stay hard-blocked, the tag is irrelevant
    1          -- ANY dominator planet becomes landable, PLUS any planet whose own tag or star's tag carries 'CanBeLanded'
    2          -- ONLY tag-gated: a planet is landable iff its own or star's tag carries 'CanBeLanded' (a dominator star
                  without the keyword stays blocked)
  'CanBeLanded' is a keyword embedded directly in the CustomFaction tag STRING (tested by a plain substring scan, the
  same idiom the engine's own 'SubFaction'/'FixedStanding' markers use -- verified against GAMESOURCE), not a
  separately registered property.
  THREE independent gates, all keyed on the planet's faction tag (own, then star):
    - TPlayer_CanLandOnPlanet (the virtual landing-permission gate)
    - the interface's inlined land-vs-move click decision
    - the same inlined decision inside the order/route handler
  Only lifts the landing CLICK gate; the planet's own race/owner content (government/shops) is the mod's business.
  TWO more gates keep the player on a planet the mod let him land on (the post-turn handler sub_814D70 of the main form):
    - start guard: a player standing on an Owner = 5 planet makes the handler return at once (the turn is never finished)
    - after the turn: the player's planet owned by dominators = PlayerDeath / 'PlanetCaptured' ending ("the dominators
      captured the system while you were on the planet")
  TWO more gates (TfPlanet.OnOpen / TfGov.OnOpen): opening the planet or government screen of a dominator-held star
  (star ControlFaction = 1) is the same death -- this is the "went to land" case; exempt when the landing gate permits
  the player's planet. The vanilla capture death is KEPT: only a planet that was ALREADY dominator-owned (and landable by the gate) when the
  turn began is exempt -- the player landed on it knowingly. A planet that turns dominator-owned during the turn while he
  is on it (he was there when it was captured) still ends the game.
  Optional joke ending: Lang DLLSettings.Galaxy.DominatorLandingDeath = 1 turns the landing on a permitted Owner = 5 planet into the
  vanilla 'planet captured' death at once (TfPlanet.OnOpen / TfGov.OnOpen), and the ending screen takes its text from the Lang key
  FormGameEnd.LossInPlanetDominatorLanding (+ 1, 2, ... variants; tokens <Player> <Planet> <Date>) instead of FormGameEnd.LossInPlanet.
  "The tag" of a planet is one rule for every faction entity (faction_info.PlanetFactionLandable): the keyword in the planet's
  OWN tag or its star's. Log: channel Landing of the family Factions (Lang DLLSettings.Log.Landing / .Factions / .All).
  Transcribed from the legacy GalaxyGrowth.pas (landing.cpp).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function Landing_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, faction_keys, gg_types, faction_info;

const
  { struct layout of this build (the symbol table's build gate vouches for it) }
  PLAYER_OFS_PLANET = $1C;      { TShip.CurrentPlanet }

var
  gCanLandOrig: Pointer = nil;                       { SolHook trampoline: the vanilla TPlayer.CanLandOnPlanet }
  gPlayerFn: Pointer = nil;
  gLog: PLogChannel = nil;
  gLandedOnDominator: Pointer = nil;                 { the player's planet if it was a permitted dominator planet at the turn start }

type TPlayerFn = function: Pointer;

const
  KEY_LANDING_DEATH = 'DLLSettings.Galaxy.DominatorLandingDeath';   { 1 = landing on a dominator planet is a death with its own ending text }

var
  gDeathText: Boolean = False;                       { set by the death above, consumed by the ending screen's text pick }
  gDeathKey: WideString = 'FormGameEnd.LossInPlanetDominatorLanding';
  gOrigPick1, gOrigPick2, gOrigPick3: Pointer;

function LandingAllowed(planet: Pointer): Boolean;
var mode: LongInt;
begin
  Result := False;
  mode := LangGetInt(KEY_LANDING, 0);
  if mode <= 0 then Exit;                       { 0/absent: vanilla, dominator planets blocked }
  if not IsObj(planet) then Exit;
  if (mode = 1) and (PlanetOwnerP(planet)^ = 5) then begin Result := True; Exit; end;
  { the same faction rule as the planet card: the keyword CanBeLanded in the planet's own tag or its star's }
  Result := PlanetFactionLandable(planet);
end;

{ a PLAIN dominator planet: Owner = 5 and NOT a tagged faction planet (CanBeLanded in its own or its star's tag). The death ending
  and the no-services rules apply to these only, so a mod can open faction planets (mode 2) without opening the dominators' own. }
function PlainDominator(planet: Pointer): Boolean;
begin
  Result := IsObj(planet) and (PlanetOwnerP(planet)^ = 5) and not PlanetFactionLandable(planet);
end;

{ the Owner = 5 decision for TPlayer_CanLandOnPlanet's trampoline: 1 = permit }
function CanLandOwner5Allowed(planet: Pointer): LongInt; register;
begin
  if LandingAllowed(planet) then Result := 1 else Result := 0;
end;

{ entry hook; eax = ship (player), edx = planet. Only the Owner = 5 case goes through the decision; every other
  owner continues in the original through the SolHook trampoline. }
procedure CanLandTramp; assembler; nostackframe;
asm
  cmp  byte ptr [edx+74h], 5
  jne  @do_original
  push eax                          { save ship }
  push edx                          { save planet }
  mov  eax, edx                     { arg: planet }
  call CanLandOwner5Allowed
  test eax, eax
  pop  edx                          { restore planet (pop keeps the flags) }
  pop  eax                          { restore ship }
  jz   @do_original
  mov  al, 1
  ret
@do_original:
  jmp  dword ptr [gCanLandOrig]
end;

{ the shared decision of the two inlined click/order gates: keyed on the planet's OWN star tag, ANY owner.
  0 = leave vanilla; 1 = force land }
function CanLandClickForceLand(planet: Pointer): LongInt; register;
begin
  if LandingAllowed(planet) then Result := 1 else Result := 0;
end;

{ click gate / order-route gate: the inlined `cmp byte [planet+74h],5; jz move-only` of TfStarMap. GATE callback (SolHook API v4): the planet is the
  register the compared operand is addressed through (read from the instruction, whatever the compiler picked); a permitted landing jumps to the
  game's own 'land' exit (the ALT target), anything else runs the original pair. }
function ClickGateCb(planet, a1, a2: PtrUInt): LongInt; cdecl;
begin
  if CanLandClickForceLand(Pointer(planet)) <> 0 then Result := GH_GATE_ALT else Result := GH_GATE_VANILLA;
end;

{ start of the post-turn handler: remember whether the player is knowingly on a permitted dominator planet; 1 = proceed }
function CaptureGuardAllow(planet: Pointer): LongInt; register;
begin
  Result := 0;
  gLandedOnDominator := nil;
  if IsObj(planet) and (PlanetOwnerP(planet)^ = 5) and LandingAllowed(planet) then
  begin
    gLandedOnDominator := planet;
    LogAt(gLog, LV_INFO, 'the player stands on a permitted dominator planet at the turn start -> the capture death is exempt');
    Result := 1;
  end;
end;

{ capture check after the turn: 1 = exempt (the planet was a permitted dominator one already when the turn began) }
function CaptureDeathExempt(planet: Pointer): LongInt; register;
begin
  if (planet <> nil) and (planet = gLandedOnDominator) then Result := 1 else Result := 0;
end;

{ screen-open death check: 0 = vanilla, 1 = exempt (the planet the player landed on is permitted by the landing gate),
  2 = die now (Lang DLLSettings.Galaxy.DominatorLandingDeath = 1 and the planet is a permitted Owner = 5 one: the joke ending) }
function OpenDeathExempt: LongInt; register;
var pl, planet: Pointer;
begin
  Result := 0;
  if gPlayerFn = nil then Exit;
  pl := TPlayerFn(gPlayerFn)();
  if pl = nil then Exit;
  planet := PPointer(PtrUInt(pl) + PLAYER_OFS_PLANET)^;
  if (planet <> nil) and LandingAllowed(planet) then
  begin
    Result := 1;
    if PlainDominator(planet) and (LangGetInt(KEY_LANDING_DEATH, 0) <> 0) then
    begin
      gDeathText := True;
      LogAt(gLog, LV_INFO, 'the player landed on a dominator planet -> the joke ending');
      Result := 2;
    end;
  end;
end;

{ TfGameEnd.OnOpen: the three PickLocalizedTextVariant calls of the 'planet captured' ending; swap the key once after our death.
  eax = the key (WideString), returns the key to use }
function DeathTextKey(key: Pointer): Pointer; register;
begin
  Result := key;
  if not gDeathText then Exit;
  gDeathText := False;
  Result := Pointer(gDeathKey);
end;

procedure DeathTextThunk1; assembler; nostackframe;
asm
  push edx
  push ecx
  call DeathTextKey
  pop  ecx
  pop  edx
  jmp  dword ptr [gOrigPick1]
end;

procedure DeathTextThunk2; assembler; nostackframe;
asm
  push edx
  push ecx
  call DeathTextKey
  pop  ecx
  pop  edx
  jmp  dword ptr [gOrigPick2]
end;

procedure DeathTextThunk3; assembler; nostackframe;
asm
  push edx
  push ecx
  call DeathTextKey
  pop  ecx
  pop  edx
  jmp  dword ptr [gOrigPick3]
end;

{ TfPlanet.OnOpen / TfGov.OnOpen: the star the player stands at is addressed through the compared operand (`cmp byte [star+42h],1; jnz alive`).
  OpenDeathExempt: 0 = vanilla, 1 = exempt (jump to 'alive'), 2 = die now (fall through = the death branch). }
function OpenDeathCb(star, a1, a2: PtrUInt): LongInt; cdecl;
begin
  case OpenDeathExempt of
    2: Result := GH_GATE_FALL;
    0: Result := GH_GATE_VANILLA;
  else Result := GH_GATE_TAKEN;
  end;
end;

{ post-turn handler start guard: `cmp byte [planet+74h],5; jz return`. A permitted dominator planet at the turn start proceeds. }
function CaptureGuardCb(planet, a1, a2: PtrUInt): LongInt; cdecl;
begin
  if CaptureGuardAllow(Pointer(planet)) <> 0 then Result := GH_GATE_FALL else Result := GH_GATE_VANILLA;
end;

{ post-turn capture check: `cmp byte [planet+74h],5; jnz alive`. Exempt = alive (the jnz is taken). }
function CaptureDeathCb(planet, a1, a2: PtrUInt): LongInt; cdecl;
begin
  if CaptureDeathExempt(Pointer(planet)) <> 0 then Result := GH_GATE_TAKEN else Result := GH_GATE_VANILLA;
end;

{ ---- the player standing on a permitted dominator planet: no government, no shops ----
  Stock: the attitude of an Owner = 5 planet to anything but a Kling is 0 -> relation category 'hostile' -> TfPlanet.OnOpen,
  the end-turn handler and the ship screen bounce the player to the government screen, which offers prison (the EnterPrison /
  prison-quest chain that left the player without a planet). Blocking the government screen itself would make that bounce an
  endless planet <-> government loop, so the cause is removed instead: for the player on such a planet the category is 'bad'
  (no auto-redirect; the vanilla 'bad relations' message already refuses the shops and the info screen) and the panel buttons
  of the government and both shops do nothing. }

const
  REL_BAD = 1;                                       { TRelationLevel: 0 hostile, 1 bad }

var
  gRelOrig, gGovOrig, gEqOrig, gGoodsOrig: Pointer;     { SolHook trampolines of the vanilla bodies }

{ 1 = override the category: the ship is the player and the planet a permitted dominator planet }
function RelOverride(planet, ship: Pointer): LongInt; register;
begin
  Result := 0;
  if gPlayerFn = nil then Exit;
  if (ship = nil) or (TPlayerFn(gPlayerFn)() <> ship) then Exit;
  if PlainDominator(planet) and LandingAllowed(planet) then Result := 1;
end;

{ 1 = the player stands on a permitted dominator planet (its government and shop buttons are dead) }
function PlayerOnDominator: LongInt; register;
var pl, planet: Pointer;
begin
  Result := 0;
  if gPlayerFn = nil then Exit;
  pl := TPlayerFn(gPlayerFn)();
  if pl = nil then Exit;
  planet := PPointer(PtrUInt(pl) + PLAYER_OFS_PLANET)^;
  if PlainDominator(planet) and LandingAllowed(planet) then Result := 1;
end;

{ TPlanet.GetRelationCategory; eax = planet, edx = ship }
procedure RelCategoryTramp; assembler; nostackframe;
asm
  cmp  byte ptr [eax+74h], 5
  jne  @orig
  push eax
  push edx
  call RelOverride
  test eax, eax
  pop  edx
  pop  eax
  jz   @orig
  mov  al, REL_BAD
  ret
@orig:
  jmp  dword ptr [gRelOrig]
end;

{ TfPanelPlanet.GovernmentClicked; eax = panel, edx = sender }
procedure GovClickTramp; assembler; nostackframe;
asm
  push eax
  push edx
  call PlayerOnDominator
  test eax, eax
  pop  edx
  pop  eax
  jnz  @dead
  jmp  dword ptr [gGovOrig]
@dead:
  ret
end;

{ TfPanelPlanet.EquipmentShopClicked / GoodsShopClicked; same shape }
procedure EqClickTramp; assembler; nostackframe;
asm
  push eax
  push edx
  call PlayerOnDominator
  test eax, eax
  pop  edx
  pop  eax
  jnz  @dead
  jmp  dword ptr [gEqOrig]
@dead:
  ret
end;

procedure GoodsClickTramp; assembler; nostackframe;
asm
  push eax
  push edx
  call PlayerOnDominator
  test eax, eax
  pop  edx
  pop  eax
  jnz  @dead
  jmp  dword ptr [gGoodsOrig]
@dead:
  ret
end;

function Landing_Install: Boolean;
const
  { the gate pairs: `cmp byte [reg+disp],imm` + a conditional jump; ?? = the branch offset (it differs per build, the operand does not).
    The register is NOT pinned any more: the gate reads it from the instruction. }
  ClickPattern = '80 78 74 05 0F 84 ?? ?? ?? ??';   { cmp byte [eax+74h],5; jz rel32 }
  OrderPattern = '80 78 74 05 74 ??';               { cmp byte [eax+74h],5; jz rel8 }
  GuardPattern = '80 78 74 05 0F 84 ?? ?? ?? ??';   { cmp byte [eax+74h],5; jz rel32 }
  DeathPattern = '80 78 74 05 75 ??';               { cmp byte [eax+74h],5; jnz rel8 }
  PlanetOpenPattern = '80 78 42 01 75 ??';          { cmp byte [eax+42h],1; jnz rel8 }
  GovOpenPattern    = '80 78 42 01 75 ??';
var aRel, aGovBtn, aEqBtn, aGoodsBtn, aPick: PtrUInt;
    aPO, aGO, aPl: PtrUInt;
    aCan, aClick, aOrder, cLand, oLand, aGuard, aDeath: PtrUInt; ok: Boolean;
begin
  Result := False;
  gLog := LogChannel('Landing', LOG_FAMILY);
  aCan := GeSym('SITE_CANLAND_ADDR');
  aClick := GeSym('SITE_CANLAND_CLICK_ADDR');
  aOrder := GeSym('SITE_CANLAND_ORDER_ADDR');
  cLand := GeSym('CANLAND_CLICK_LAND');
  oLand := GeSym('CANLAND_ORDER_LAND');
  if (aCan = 0) or (aClick = 0) or (aOrder = 0) or (cLand = 0) or (oLand = 0) or (not SolHookHasGate(Api)) then
  begin LogProblem(gLog, 'symbols or SolHook gates missing -> no selective landing'); Exit; end;
  ok := SolHookEntryAuto(Api, 'Landing.CanLand', GE_OWNER, aCan, '', @CanLandTramp, @gCanLandOrig) = GH_OK;
  ok := (SolHookGate(Api, 'Landing.ClickGate', GE_OWNER, aClick, ClickPattern, @ClickGateCb, 'base', cLand) = GH_OK) and ok;
  ok := (SolHookGate(Api, 'Landing.OrderGate', GE_OWNER, aOrder, OrderPattern, @ClickGateCb, 'base', oLand) = GH_OK) and ok;
  aGuard := GeSym('SITE_CAPTURE_GUARD_ADDR');
  aDeath := GeSym('SITE_CAPTURE_DEATH_ADDR');
  if (aGuard = 0) or (aDeath = 0) then
    LogProblem(gLog, 'capture-gate symbols missing -> a captured planet still kills the player')
  else
  begin
    ok := (SolHookGate(Api, 'Landing.CaptureGuard', GE_OWNER, aGuard, GuardPattern, @CaptureGuardCb, 'base', 0) = GH_OK) and ok;
    ok := (SolHookGate(Api, 'Landing.CaptureDeath', GE_OWNER, aDeath, DeathPattern, @CaptureDeathCb, 'base', 0) = GH_OK) and ok;
  end;
  aPO := GeSym('SITE_PLANETOPEN_DEATH_ADDR');
  aGO := GeSym('SITE_GOVOPEN_DEATH_ADDR');
  aPl := GeSym('F_Player');
  if (aPO = 0) or (aGO = 0) or (aPl = 0) then
    LogProblem(gLog, 'screen-open death symbols missing -> landing on a dominator-held star still ends the game')
  else
  begin
    gPlayerFn := Pointer(aPl);
    ok := (SolHookGate(Api, 'Landing.PlanetOpenDeath', GE_OWNER, aPO, PlanetOpenPattern, @OpenDeathCb, 'base', 0) = GH_OK) and ok;
    ok := (SolHookGate(Api, 'Landing.GovOpenDeath', GE_OWNER, aGO, GovOpenPattern, @OpenDeathCb, 'base', 0) = GH_OK) and ok;
    aPick := GeSym('F_PostPickedVariant');
    if (aPick = 0) or (GeSym('SITE_GAMEEND_PLANET_TEXT') = 0) or (GeSym('SITE_GAMEEND_PLANET_TEXT_PLANET') = 0)
       or (GeSym('SITE_GAMEEND_PLANET_TEXT_STAR') = 0) then
      LogProblem(gLog, 'ending-text symbols missing -> the dominator landing death keeps the stock text')
    else
    begin
      ok := (SolHookCallSite(Api, 'Landing.EndText', GE_OWNER, GeSym('SITE_GAMEEND_PLANET_TEXT'), aPick, @DeathTextThunk1, @gOrigPick1) = GH_OK) and ok;
      ok := (SolHookCallSite(Api, 'Landing.EndTextPlanet', GE_OWNER, GeSym('SITE_GAMEEND_PLANET_TEXT_PLANET'), aPick, @DeathTextThunk2, @gOrigPick2) = GH_OK) and ok;
      ok := (SolHookCallSite(Api, 'Landing.EndTextStar', GE_OWNER, GeSym('SITE_GAMEEND_PLANET_TEXT_STAR'), aPick, @DeathTextThunk3, @gOrigPick3) = GH_OK) and ok;
    end;
    aRel := GeSym('TPlanet.GetRelationCategory'); aGovBtn := GeSym('TfPanelPlanet.GovernmentClicked');
    aEqBtn := GeSym('TfPanelPlanet.EquipmentShopClicked'); aGoodsBtn := GeSym('TfPanelPlanet.GoodsShopClicked');
    if (aRel = 0) or (aGovBtn = 0) or (aEqBtn = 0) or (aGoodsBtn = 0) then
      LogProblem(gLog, 'planet-screen symbols missing -> a dominator planet keeps the stock hostile bounce to the government')
    else
    begin
      ok := (SolHookEntryAuto(Api, 'Landing.RelationCategory', GE_OWNER, aRel, '', @RelCategoryTramp, @gRelOrig) = GH_OK) and ok;
      ok := (SolHookEntryAuto(Api, 'Landing.GovButton', GE_OWNER, aGovBtn, '', @GovClickTramp, @gGovOrig) = GH_OK) and ok;
      ok := (SolHookEntryAuto(Api, 'Landing.EquipmentButton', GE_OWNER, aEqBtn, '', @EqClickTramp, @gEqOrig) = GH_OK) and ok;
      ok := (SolHookEntryAuto(Api, 'Landing.GoodsButton', GE_OWNER, aGoodsBtn, '', @GoodsClickTramp, @gGoodsOrig) = GH_OK) and ok;
    end;
  end;
  Result := ok;
end;

end.
