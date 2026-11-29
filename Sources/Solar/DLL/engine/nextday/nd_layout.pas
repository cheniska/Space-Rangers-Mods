unit nd_layout;
{ nd_layout -- the fail-closed offset self-check of the port lenses (PortLayoutOk) + the verbose diagnostic. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

function PortLayoutOk: Boolean;
procedure NdSelfCheckWarn;
function VerifyLayoutVerbose(buf: PAnsiChar; bufCap: LongInt): LongInt;

implementation

uses sol_engine, sol_lang, portcheck_logic;

{ ============================================================================
  offset self-check  --  fail-closed gate
  ============================================================================ }
var
  gChecked: Boolean = False;
  gLayoutOk: Boolean = False;

function Off(p: Pointer): PtrUInt; inline; begin Result := PtrUInt(p); end;

function BytesEqual(a, b: Pointer; n: LongInt): Boolean;
var i: LongInt;
begin
  for i := 0 to n - 1 do
    if PByte(PtrUInt(a) + PtrUInt(i))^ <> PByte(PtrUInt(b) + PtrUInt(i))^ then Exit(False);
  Result := True;
end;

function VerifyLayout: Boolean;
  function Ck(actual, expect: PtrUInt): Boolean;
  begin Ck := (actual = expect); end;
begin
  Result :=
    Ck(Off(@TPlanet(nil).GenerationSeed), $08) and
    Ck(Off(@TPlanet(nil).RandomState), $0C) and
    Ck(Off(@TPlanet(nil).CurrentStar), $18) and
    Ck(Off(@TPlanet(nil).Orbit), $20) and
    Ck(Off(@TPlanet(nil).Radius), $38) and
    Ck(Off(@TPlanet(nil).Population), $68) and
    Ck(Off(@TPlanet(nil).Economy), $6C) and
    Ck(Off(@TPlanet(nil).Money), $70) and
    Ck(Off(@TPlanet(nil).OwnerId), $74) and
    Ck(Off(@TPlanet(nil).RaceId), $76) and
    Ck(Off(@TPlanet(nil).Government), $77) and
    Ck(Off(@TPlanet(nil).Goods), $78) and
    Ck(Off(@TPlanet(nil).Warriors), $114) and
    Ck(Off(@TPlanet(nil).HomeTransportCount), $11C) and
    Ck(Off(@TPlanet(nil).GraphicRadius), $140) and
    Ck(Off(@TPlanet(nil).NoAutomaticShipSpawning), $15E) and
    Ck(Off(@TPlanet(nil).NoRandomEvents), $15F) and
    Ck(Off(@TPlanet(nil).IsMainPiratePlanet), $160) and
    Ck(Off(@TShip(nil).TypeId), $10) and
    Ck(Off(@TShip(nil).OwnerId), $11) and
    Ck(Off(@TShip(nil).PositionX), $14) and
    Ck(Off(@TShip(nil).PositionY), $18) and
    Ck(Off(@TShip(nil).CurrentPlanet), $1C) and
    Ck(Off(@TShip(nil).DockedTo), $20) and
    Ck(Off(@TShip(nil).CurrentStar), $24) and
    Ck(Off(@TShip(nil).Wealth), $B0) and
    Ck(Off(@TShip(nil).StrengthInBestRanger), $BC) and
    Ck(Off(@TShip(nil).StrengthInAverageRanger), $C0) and
    Ck(Off(@TShip(nil).Speed), $C4) and
    Ck(Off(@TShip(nil).CargoFreeSpace), $DC) and
    Ck(Off(@TShip(nil).Seed), $E0) and
    Ck(Off(@TShip(nil).RandomState), $E4) and
    Ck(Off(@TShip(nil).WeaponCount), $12C) and
    Ck(Off(@TShip(nil).Money), $F0) and
    Ck(Off(@TShip(nil).TotalExperience), $3A8) and
    Ck(Off(@TShip(nil).ScriptShip), $3CC) and
    Ck(Off(@TShip(nil).LiberationGroup), $3D0) and
    Ck(Off(@TShip(nil).PickupTargets), $3D8) and
    Ck(Off(@TShip(nil).EnemyShip), $3F4) and
    Ck(Off(@TShip(nil).TruceShip), $3F8) and
    Ck(Off(@TShip(nil).PartnerShip), $3FC) and
    Ck(Off(@TShip(nil).PartnershipDaysRemaining), $400) and
    Ck(Off(@TShip(nil).PilotRace), $408) and
    Ck(Off(@TShip(nil).MovementSpeed), $410) and
    Ck(Off(@TShip(nil).MovementDirection), $420) and
    Ck(Off(@TShip(nil).Order), $428) and
    Ck(Off(@TShip(nil).OrderStateData), $42C) and
    Ck(Off(@TShip(nil).OrderTarget), $430) and
    Ck(Off(@TShip(nil).OrderDestinationX), $434) and
    Ck(Off(@TShip(nil).OrderDestinationY), $438) and
    Ck(Off(@TShip(nil).OrderAbsolute), $43C) and
    Ck(Off(@TShip(nil).MovementPath), $440) and
    Ck(Off(@TShip(nil).InHyperspace), $459) and
    Ck(Off(@TShip(nil).RepulsionPositionX), $47C) and
    Ck(Off(@TShip(nil).RepulsionPositionY), $480) and
    Ck(Off(@TShip(nil).FilmAlphaStep), $48C) and
    Ck(Off(@TShip(nil).FilmObject), $494) and
    Ck(Off(@THull(nil).Weight), $18) and
    Ck(Off(@THull(nil).HullPoints), $60) and
    Ck(Off(@TStar(nil).GenerationSeed), $08) and
    Ck(Off(@TStar(nil).RandomState), $0C) and
    Ck(Off(@TStar(nil).MapDiameter), $20) and
    Ck(Off(@TStar(nil).Planets), $24) and
    Ck(Off(@TStar(nil).Asteroids), $28) and
    Ck(Off(@TStar(nil).Ships), $2C) and
    Ck(Off(@TStar(nil).Items), $30) and
    Ck(Off(@TStar(nil).MovingDropItems), $34) and
    Ck(Off(@TStar(nil).Missiles), $38) and
    Ck(Off(@TStar(nil).ControlFaction), $42) and
    Ck(Off(@TStar(nil).CustomFaction), $44) and
    Ck(Off(@TStar(nil).Battle), $48) and
    Ck(Off(@TStar(nil).SafeRadius), $5C) and
    Ck(Off(@TStar(nil).DamageRadius), $60) and
    Ck(Off(@TStar(nil).Radius), $68) and
    Ck(Off(@TStar(nil).Graphic), $6C) and
    Ck(Off(@TStar(nil).DaysSincePlayerVisit), $70) and
    Ck(Off(@TStar(nil).DaysSinceLastNpcShipSpawn), $74) and
    Ck(Off(@TStar(nil).PlayerPresenceLevel), $78) and
    Ck(Off(@TStar(nil).StarDistances), $94) and
    Ck(Off(@TStar(nil).ShipTypeCounts), $98) and
    Ck(Off(@TStar(nil).Constellation), $D0) and
    Ck(Off(@TStar(nil).CurrentStepIndex), $E8) and
    Ck(Off(@TStar(nil).SimulationStepCount), $EC) and
    Ck(Off(@TStar(nil).RecordingTurnFilm), $F0) and
    Ck(Off(@TStar(nil).PlayerCombatOccurred), $F1) and
    Ck(Off(@TStar(nil).InterruptLongTravel), $F2) and
    Ck(Off(@TStar(nil).KeepFilmRunning), $F3) and
    Ck(Off(@TStar(nil).CombatEvents), $F4) and
    Ck(Off(@TStar(nil).PendingFilmObjectRemovals), $F8) and
    Ck(Off(@TStar(nil).ReferencedItems), $FC) and
    Ck(Off(@TStar(nil).PlayerFilmPath), $100) and
    Ck(Off(@TStar(nil).MovementStepCount), $104) and
    Ck(Off(@TStar(nil).MovementStepScale), $108) and
    Ck(Off(@TGalaxy(nil).Stars), $2C) and
    Ck(Off(@TGalaxy(nil).Holes), $30) and
    Ck(Off(@TGalaxy(nil).Rangers), $3C) and
    Ck(Off(@TGalaxy(nil).PirateCount), $40) and
    Ck(Off(@TGalaxy(nil).PirateClanCount), $44) and
    Ck(Off(@TGalaxy(nil).TransportCount), $48) and
    Ck(Off(@TGalaxy(nil).DifficultyLevels), $50) and
    Ck(Off(@TGalaxy(nil).CurrentTurn), $4C) and
    Ck(Off(@TGalaxy(nil).MaxRangerWealth), $64) and
    Ck(Off(@TGalaxy(nil).KellerTargetStar), $C8) and
    Ck(Off(@TGalaxy(nil).KellerMissionState), $CC) and
    Ck(Off(@TGalaxy(nil).RangerSpawnQuotas), $100) and
    Ck(Off(@TGalaxy(nil).TerronWeaponLockTurn), $114) and
    Ck(Off(@TGalaxy(nil).TerronToStarTurn), $120) and
    Ck(Off(@TGalaxy(nil).KellerLeaveTurn), $124) and
    Ck(Off(@TGalaxy(nil).KellerResearchTargetStarId), $128) and
    Ck(Off(@TGalaxy(nil).PirateWinType), $144) and
    Ck(Off(@TGalaxy(nil).CoalitionDefeatedTurn), $148) and
    Ck(Off(@TGalaxy(nil).JumpGates), $158) and
    Ck(Off(@TGalaxy(nil).AmmoModEnabled), $17F) and
    Ck(Off(@TGalaxy(nil).GodModEnabled), $180) and
    Ck(Off(@TGalaxy(nil).SpecialSimulationMode), $1D8) and
    { ---- added for the TGalaxy.NextDay / TShip.NextDay ports ---- }
    Ck(Off(@TShip(nil).Id), $04) and
    Ck(Off(@TShip(nil).LastProcessedTurn), $EC) and
    Ck(Off(@TShip(nil).DaysSincePlayerSeen), $3B0) and
    Ck(Off(@TShip(nil).AfterburnerActive), $3B5) and
    Ck(Off(@TShip(nil).Artefacts), $3BC) and
    Ck(Off(@TShip(nil).ConsecutiveDockedDays), $448) and
    Ck(Off(@TShip(nil).Inventory), $3B8) and
    Ck(Off(@TShip(nil).PickupPathUpdatesAllowed), $3E0) and
    Ck(Off(@TShip(nil).Graphic), $450) and
    Ck(Off(@TShip(nil).DestroyQueued), $460) and
    Ck(Off(@TShip(nil).InterceptorPassesRemaining), $4A0) and
    Ck(Off(@TShip(nil).InterceptorSourceShip), $4A4) and
    Ck(Off(@TShip(nil).InterceptorGraphic), $4A8) and
    Ck(Off(@TShip(nil).AuxiliaryFilmObject), $4AC) and
    Ck(Off(@TShip(nil).CurrentStanding), $4B0) and
    Ck(Off(@TShip(nil).SmoothedSpeed), $4B4) and
    Ck(Off(@TShip(nil).EquipmentPriceSensitivity), $4CC) and
    Ck(Off(@TShip(nil).TransitOriginStar), $28) and
    Ck(Off(@TShip(nil).HomePlanet), $2C) and
    Ck(Off(@TShip(nil).CargoGoods), $30) and
    Ck(Off(@THull(nil).Energy), $74) and
    Ck(Off(@THull(nil).EnergyMax), $78) and
    Ck(Off(@THull(nil).InterceptorTarget), $7C) and
    Ck(Off(@THull(nil).OwnerId), $1C) and
    Ck(Off(@TGalaxy(nil).GenerationSeed), $58) and
    Ck(Off(@TGalaxy(nil).RandomState), $5C) and
    Ck(Off(@TGalaxy(nil).TechLevel), $F0) and
    Ck(Off(@TGalaxy(nil).WarDeltaWin), $F4) and
    Ck(Off(@TGalaxy(nil).Scripts), $150) and
    Ck(Off(@TGalaxy(nil).LiberationGroups), $154) and
    Ck(Off(@TGalaxy(nil).DominatorResearch), $D4) and
    { ---- added for the TPlayer.NextDay port ---- }
    Ck(Off(@TPlayer(nil).ScriptShipBindings), $58C) and
    Ck(Off(@TPlayer(nil).MedicalPolicyTicks), $5BC) and
    Ck(Off(@TPlayer(nil).PirateLicenseTicks), $5C0) and
    Ck(Off(@TPlayer(nil).PirateLicenseCash), $5C4) and
    Ck(Off(@TPlayer(nil).PendingPirateLicenseCash), $5C8) and
    Ck(Off(@TPlayer(nil).StatusEffectSourceNames[1]), $600) and
    Ck(Off(@TPlayer(nil).DiseaseImmunity), $660) and
    Ck(Off(@TPlayer(nil).DiseaseContractionCount), $6AE) and
    Ck(Off(@TPlayer(nil).AchievementStats), $DBC) and
    { ---- added for the Stage 29 (TStar.NextDay) item/asteroid/missile retrofit ---- }
    Ck(Off(@TItem(nil).GraphObject), $04) and
    Ck(Off(@TItem(nil).Id), $08) and
    Ck(Off(@TItem(nil).ItemType), $0C) and
    Ck(Off(@TItem(nil).PositionX), $10) and
    Ck(Off(@TItem(nil).PositionY), $14) and
    Ck(Off(@TItem(nil).FilmObject), $28) and
    Ck(Off(@TItem(nil).ScriptItem), $2C) and
    Ck(Off(@TItem(nil).DestroyFlag), $30) and
    Ck(Off(@TItem(nil).Weight), $18) and
    Ck(Off(@TItem(nil).OwnerId), $1C) and
    Ck(Off(@TItem(nil).Cost), $20) and
    Ck(Off(@TItem(nil).NameOverride), $24) and
    Ck(Off(@TItem(nil).NoDropFlag), $34) and
    Ck(Off(@TGoods(nil).Quantity), $38) and
    Ck(Off(@TGoods(nil).NaturalFlag), $3C) and
    Ck(Off(@TEquipment(nil).ConfigBlockName), $38) and
    Ck(Off(@TEquipment(nil).CustomFaction), $3C) and
    Ck(Off(@TEquipment(nil).ConditionPercent), $40) and
    Ck(Off(@TEquipment(nil).BrokenFlag), $48) and
    Ck(Off(@TEquipment(nil).EquippedFlag), $49) and
    Ck(Off(@TEquipment(nil).AssignedSlotData), $4C) and
    Ck(Off(@TEquipment(nil).MicroModuleIndex), $50) and
    Ck(Off(@TEquipment(nil).SpecialModuleIndex), $54) and
    Ck(Off(@TEquipment(nil).ExtraSpecials), $58) and
    Ck(Off(@TEquipment(nil).DominatorSeries), $5C) and
    Ck(Off(@TEquipment(nil).DetailImprovement), $5D) and
    Ck(Off(@TCistern(nil).Fuel), $60) and
    Ck(Off(@TAsteroid(nil).Id), $04) and
    Ck(Off(@TAsteroid(nil).PositionX), $0C) and
    Ck(Off(@TAsteroid(nil).PositionY), $10) and
    Ck(Off(@TAsteroid(nil).MineralCount), $30) and
    Ck(Off(@TMissile(nil).Graphic), $04) and
    Ck(Off(@TMissile(nil).OwnerShip), $3C) and
    Ck(Off(@TMissile(nil).Target), $40) and
    Ck(Off(@TMissile(nil).DestroyQueued), $58) and
    Ck(Off(@TMissile(nil).FilmObject), $5C) and
    Ck(Off(@TMissile(nil).Id), $08) and
    Ck(Off(@TMissile(nil).WeaponId), $0C) and
    Ck(Off(@TMissile(nil).ItemType), $10) and
    Ck(Off(@TMissile(nil).TechLevel), $11) and
    Ck(Off(@TMissile(nil).MinDamage), $14) and
    Ck(Off(@TMissile(nil).MaxDamage), $18) and
    Ck(Off(@TMissile(nil).MicroModuleIndex), $1C) and
    Ck(Off(@TMissile(nil).SpecialModuleIndex), $20) and
    Ck(Off(@TMissile(nil).PositionX), $24) and
    Ck(Off(@TMissile(nil).PositionY), $28) and
    Ck(Off(@TMissile(nil).Direction), $2C) and
    Ck(Off(@TMissile(nil).Speed), $30) and
    Ck(Off(@TMissile(nil).MaximumSpeed), $34) and
    Ck(Off(@TMissile(nil).CurrentStar), $38) and
    Ck(Off(@TMissile(nil).PreviousTarget), $44) and
    Ck(Off(@TMissile(nil).ShotIndex), $48) and
    Ck(Off(@TMissile(nil).TurnDirection), $4C) and
    Ck(Off(@TMissile(nil).SourceHeading), $50) and
    Ck(Off(@TMissile(nil).FlightTicks), $54) and
    Ck(Off(@TWarrior(nil).WarriorType), $510) and
    Ck(Off(@TRuins(nil).EquipmentShop), $4D0) and
    Ck(Off(@TRuins(nil).ShopGoods), $4D4) and
    Ck(Off(@TCountableItem(nil).StackCount), $60) and
    Ck(Off(@TCountableItem(nil).DropFlag), $64) and
    Ck(Off(@TEngine(nil).TechLevel), $60) and
    Ck(Off(@TEngine(nil).Speed), $64) and
    Ck(Off(@TEngine(nil).JumpRange), $68) and
    Ck(Off(@TEngine(nil).OutputPercent), $69) and
    Ck(Off(@TScriptShip(nil).Script), $04) and
    Ck(Off(@TObjectSE(nil).Prev), $04) and
    Ck(Off(@TObjectSE(nil).Space), $14) and
    Ck(Off(@TObjectSE(nil).GraphKey), $18) and
    Ck(Off(@TEFilm(nil).Turn), $38) and
    Ck(Off(@TEFilm(nil).PlayerCombatRecorded), $3C) and
    Ck(Off(@TEFilm(nil).BackgroundImage), $40) and
    Ck(Off(@TEFilm(nil).StarGenerationSeed), $44) and
    Ck(Off(@TEFilm(nil).InitialActivity), $48) and
    Ck(Off(@TEFilm(nil).FinalActivity), $4C) and
    Ck(PtrUInt(@PJumpGateEntry(nil)^.EffectFilmId), $10) and
    Ck(PtrUInt(@PJumpGateEntry(nil)^.Effect), $0C) and
    Ck(PtrUInt(@PJumpGateEntry(nil)^.GateFilmId), $08) and
    Ck(PtrUInt(@PJumpGateEntry(nil)^.UsedThisTurn), $04) and
    Ck(PtrUInt(@PJumpGateEntry(nil)^.Gate), $00) and
    Ck(Off(@THole(nil).Id), $04) and
    Ck(Off(@THole(nil).Star1), $08) and
    Ck(Off(@THole(nil).Position1X), $0C) and
    Ck(Off(@THole(nil).Star2), $14) and
    Ck(Off(@THole(nil).Position2X), $18) and
    Ck(Off(@THole(nil).CreatedTurn), $20) and
    Ck(Off(@THole(nil).HoleType), $24) and
    Ck(Off(@THole(nil).Graphic), $28) and
    Ck(Off(@THole(nil).FilmObjectId), $2C) and
    Ck(Off(@THole(nil).ArcadeMapName), $30) and
    Ck(PtrUInt(@PSPathNode(nil)^.Heading), $10) and
    Ck(PtrUInt(@PSPathNode(nil)^.PositionY), $0C) and
    Ck(PtrUInt(@PSPathNode(nil)^.PositionX), $08) and
    Ck(PtrUInt(@PSPathNode(nil)^.Next), $04) and
    Ck(Off(@TSPath(nil).ActiveHead), $04) and
    Ck(Off(@TSPath(nil).ActiveTail), $08) and
    Ck(Off(@TSPath(nil).FreeHead), $0C) and
    Ck(Off(@TSPath(nil).FreeTail), $10) and
    Ck(Off(@TSPath(nil).NodeCount), $14) and
    Ck(Off(@TTranclucator(nil).ArtefactSize), $4D0) and
    Ck(Off(@TTranclucator(nil).ArtefactSystemName), $4D4) and
    Ck(Off(@TTranclucator(nil).OwnerShip), $4D8) and
    Ck(Off(@TTranclucator(nil).FollowOwner), $4DC) and
    Ck(Off(@TTranclucator(nil).SeekItems), $4DD) and
    Ck(Off(@TTranclucator(nil).AutoArrange), $4DE) and
    Ck(Off(@TTranclucator(nil).StoreOnLanding), $4DF) and
    Ck(Off(@TKling(nil).KlingType), $4D0) and
    Ck(Off(@TKling(nil).DominatorSeries), $4D1) and
    Ck(Off(@TKling(nil).ActiveProgramAppliedTurn), $4D4) and
    Ck(Off(@TKling(nil).ActiveProgramId), $4D8) and
    Ck(Off(@TKling(nil).AuraEffectShownThisTurn), $4D9) and
    Ck(Off(@TArtefactTranclucator(nil).Ship), $68) and
    Ck(Off(@TEquipmentWithActCode(nil).ActionCode), $60) and
    Ck(Off(@TEquipmentWithActCode(nil).ActCodeInitialized), $64) and
    Ck(Off(@TEquipmentWithActCode(nil).DisplayAsArtefact), $65) and
    Ck(Off(@TWeapon(nil).TechLevel), $60) and
    Ck(Off(@TWeapon(nil).Range), $64) and
    Ck(Off(@TWeapon(nil).MinDamage), $68) and
    Ck(Off(@TWeapon(nil).MaxDamage), $6C) and
    Ck(Off(@TWeapon(nil).Target), $70) and
    Ck(Off(@TWeapon(nil).LoadedTargetKind), $74) and
    Ck(Off(@TWeapon(nil).Ammo), $78) and
    Ck(Off(@TWeapon(nil).AmmoCapacity), $7C) and
    Ck(PtrUInt(@PWeaponInfo(nil)^.ShotType), $35) and
    Ck(PtrUInt(@PWeaponInfo(nil)^.SecondaryDamageRadius), $38) and
    Ck(PtrUInt(@PWeaponInfo(nil)^.MiningFactor), $3C) and
    Ck(PtrUInt(@PWeaponInfo(nil)^.AreaSE), $68) and
    { Extended literals: our byte copies must equal the exe's own constants }
    BytesEqual(@Ext01Bytes, Pointer(K_Ext01), 10) and
    BytesEqual(@Ext03Bytes, Pointer(K_Ext03), 10) and
    BytesEqual(@Ext08Bytes, Pointer(K_Ext08), 10) and
    BytesEqual(@Ext066Bytes, Pointer(K_Ext066), 10) and
    BytesEqual(@Ext0001Bytes, Pointer(K_Ext0001), 10) and
    BytesEqual(@Ext095Bytes, Pointer(K_Ext095), 10) and
    BytesEqual(@Ext001Bytes, Pointer(K_Ext001), 10) and
    BytesEqual(@Ext04Bytes, Pointer(K_Ext04), 10) and
    BytesEqual(Pointer(K_Ext08_PlayerCopy), Pointer(K_Ext08), 10);   { player's 0.8 == Ext08 }
end;

{ ---- data self-check of the owner-mask helpers (rules: common\portcheck_logic) ---- }
var
  gDataOk: Boolean = True;
  gDataReport: AnsiString = '';
  gWarned: Boolean = False;

{ a mask cell is only dereferenced when the symbol resolved AND the cell and the table behind it are readable }
function MaskCellReadable: Boolean;
var tbl: Pointer;
begin
  Result := False;
  if G_OwnerInCoalitionMask = 0 then Exit;
  if IsBadReadPtr(Pointer(G_OwnerInCoalitionMask), 4) then Exit;
  tbl := PPointer(Pointer(G_OwnerInCoalitionMask))^;
  if (tbl = nil) or IsBadReadPtr(tbl, 4) then Exit;
  Result := True;
end;

function VerifyMasks(out report: AnsiString): Boolean;
var o: LongInt; c, k: Byte;
begin
  report := '';
  if not MaskCellReadable then
  begin
    report := 'owner-mask cell (G_OwnerInCoalitionMask) is not resolved or not readable' + #13#10;
    Exit(False);
  end;
  c := 0; k := 0;
  for o := 0 to 7 do
  begin
    if OwnerInCoalitionMask(o) then c := c or (1 shl o);
    if OwnerInPirateClanMask(o) then k := k or (1 shl o);
  end;
  report := MaskProblems(c, k);
  Result := report = '';
end;

{ every line of `text` (CRLF-separated) to SolHook.log under the SELFCHECK tag }
procedure LogLines(const text: AnsiString);
var i, st: LongInt;
begin
  st := 1;
  for i := 1 to Length(text) do
    if text[i] = #10 then
    begin
      if i - 1 >= st then GeLog('NextDay SELFCHECK:   ' + Copy(text, st, i - st - Ord(text[i - 1] = #13)));
      st := i + 1;
    end;
  if st <= Length(text) then GeLog('NextDay SELFCHECK:   ' + Copy(text, st, Length(text) - st + 1));
end;

procedure ReportSelfCheckFailure(layoutOk: Boolean);
var buf: array[0..8191] of AnsiChar; n: LongInt; sn: ShortString;
begin
  GeLog('NextDay SELFCHECK FAILED -> the NextDay ports stay OFF (the original game code runs). Please send this log with a bug report.');
  if not layoutOk then
  begin
    FillChar(buf, SizeOf(buf), 0);
    n := VerifyLayoutVerbose(@buf[0], SizeOf(buf));
    Str(n, sn);
    GeLog('NextDay SELFCHECK: struct layout mismatches: ' + AnsiString(sn));
    LogLines(AnsiString(PAnsiChar(@buf[0])));
  end;
  if not gDataOk then
  begin
    GeLog('NextDay SELFCHECK: owner-mask helpers read wrong values:');
    LogLines(gDataReport);
  end;
end;

function PortLayoutOk: Boolean;
var lay: Boolean;
begin
  if not gChecked then
  begin
    gChecked := True;
    lay := VerifyLayout;
    gDataOk := VerifyMasks(gDataReport);
    gLayoutOk := lay and gDataOk;
    if not gLayoutOk then ReportSelfCheckFailure(lay);
  end;
  Result := gLayoutOk;
end;

{ called by the dispatcher when a port is switched on in Lang but the self-check failed: once per process, when the player
  exists, a warning bubble (the engine's own ShowLocalizedWarning presentation: kind 5, turn 0) asks for a bug report }
procedure NdSelfCheckWarn;
var p: Pointer; txt: WideString;
begin
  if gWarned or not gChecked or gLayoutOk then Exit;
  if GetPlayer = nil then Exit;
  gWarned := True;
  txt := DefaultWarningText;
  p := LangGetStr(WARNING_LANG_KEY);
  if p <> nil then txt := WideString(PWideChar(p));
  AddOrUpdatePlayerBubble(5, 0, txt, '');
  GeLog('NextDay SELFCHECK: the player warning was posted');
end;

function VerifyLayoutVerbose(buf: PAnsiChar; bufCap: LongInt): LongInt;
var pos: LongInt;
  procedure PutS(s: AnsiString);
  var i: LongInt;
  begin
    for i := 1 to Length(s) do
      if pos < bufCap - 1 then begin buf[pos] := s[i]; Inc(pos); end;
  end;
  procedure PutH(v: PtrUInt);
  const H: array[0..15] of AnsiChar = '0123456789ABCDEF';
  var i: LongInt; started: Boolean;
  begin
    PutS('$');
    started := False;
    for i := 7 downto 0 do
    begin
      if ((v shr (i * 4)) and $F <> 0) or started or (i = 0) then
      begin
        PutS(H[(v shr (i * 4)) and $F]);
        started := True;
      end;
    end;
  end;
  procedure Chk(const name: AnsiString; actual, expect: PtrUInt);
  begin
    if actual <> expect then
    begin
      Inc(Result);
      PutS(name); PutS(' expect='); PutH(expect); PutS(' actual='); PutH(actual);
      PutS(#13#10);
    end;
  end;
begin
  Result := 0; pos := 0;
  Chk('TPlanet.GenerationSeed', Off(@TPlanet(nil).GenerationSeed), $08);
  Chk('TPlanet.RandomState', Off(@TPlanet(nil).RandomState), $0C);
  Chk('TPlanet.CurrentStar', Off(@TPlanet(nil).CurrentStar), $18);
  Chk('TPlanet.Orbit', Off(@TPlanet(nil).Orbit), $20);
  Chk('TPlanet.Radius', Off(@TPlanet(nil).Radius), $38);
  Chk('TPlanet.Population', Off(@TPlanet(nil).Population), $68);
  Chk('TPlanet.Economy', Off(@TPlanet(nil).Economy), $6C);
  Chk('TPlanet.Money', Off(@TPlanet(nil).Money), $70);
  Chk('TPlanet.OwnerId', Off(@TPlanet(nil).OwnerId), $74);
  Chk('TPlanet.RaceId', Off(@TPlanet(nil).RaceId), $76);
  Chk('TPlanet.Government', Off(@TPlanet(nil).Government), $77);
  Chk('TPlanet.Goods', Off(@TPlanet(nil).Goods), $78);
  Chk('TPlanet.Warriors', Off(@TPlanet(nil).Warriors), $114);
  Chk('TPlanet.HomeTransportCount', Off(@TPlanet(nil).HomeTransportCount), $11C);
  Chk('TPlanet.GraphicRadius', Off(@TPlanet(nil).GraphicRadius), $140);
  Chk('TPlanet.NoAutomaticShipSpawning',Off(@TPlanet(nil).NoAutomaticShipSpawning), $15E);
  Chk('TPlanet.NoRandomEvents', Off(@TPlanet(nil).NoRandomEvents), $15F);
  Chk('TPlanet.IsMainPiratePlanet', Off(@TPlanet(nil).IsMainPiratePlanet), $160);
  Chk('TShip.TypeId', Off(@TShip(nil).TypeId), $10);
  Chk('TShip.OwnerId', Off(@TShip(nil).OwnerId), $11);
  Chk('TShip.PositionX', Off(@TShip(nil).PositionX), $14);
  Chk('TShip.PositionY', Off(@TShip(nil).PositionY), $18);
  Chk('TShip.CurrentPlanet', Off(@TShip(nil).CurrentPlanet), $1C);
  Chk('TShip.DockedTo', Off(@TShip(nil).DockedTo), $20);
  Chk('TShip.CurrentStar', Off(@TShip(nil).CurrentStar), $24);
  Chk('TShip.Wealth', Off(@TShip(nil).Wealth), $B0);
  Chk('TShip.StrengthInBestRanger', Off(@TShip(nil).StrengthInBestRanger), $BC);
  Chk('TShip.StrengthInAverageRanger', Off(@TShip(nil).StrengthInAverageRanger), $C0);
  Chk('TShip.Speed', Off(@TShip(nil).Speed), $C4);
  Chk('TShip.CargoFreeSpace', Off(@TShip(nil).CargoFreeSpace), $DC);
  Chk('TShip.Seed', Off(@TShip(nil).Seed), $E0);
  Chk('TShip.RandomState', Off(@TShip(nil).RandomState), $E4);
  Chk('TShip.WeaponCount', Off(@TShip(nil).WeaponCount), $12C);
  Chk('TShip.Money', Off(@TShip(nil).Money), $F0);
  Chk('TShip.TotalExperience', Off(@TShip(nil).TotalExperience), $3A8);
  Chk('TShip.ScriptShip', Off(@TShip(nil).ScriptShip), $3CC);
  Chk('TShip.LiberationGroup', Off(@TShip(nil).LiberationGroup), $3D0);
  Chk('TShip.PickupTargets', Off(@TShip(nil).PickupTargets), $3D8);
  Chk('TShip.EnemyShip', Off(@TShip(nil).EnemyShip), $3F4);
  Chk('TShip.TruceShip', Off(@TShip(nil).TruceShip), $3F8);
  Chk('TShip.PartnerShip', Off(@TShip(nil).PartnerShip), $3FC);
  Chk('TShip.PartnershipDaysRemaining', Off(@TShip(nil).PartnershipDaysRemaining), $400);
  Chk('TShip.PilotRace', Off(@TShip(nil).PilotRace), $408);
  Chk('TShip.MovementSpeed', Off(@TShip(nil).MovementSpeed), $410);
  Chk('TShip.MovementDirection', Off(@TShip(nil).MovementDirection), $420);
  Chk('TShip.Order', Off(@TShip(nil).Order), $428);
  Chk('TShip.OrderStateData', Off(@TShip(nil).OrderStateData), $42C);
  Chk('TShip.OrderTarget', Off(@TShip(nil).OrderTarget), $430);
  Chk('TShip.OrderDestinationX', Off(@TShip(nil).OrderDestinationX), $434);
  Chk('TShip.OrderDestinationY', Off(@TShip(nil).OrderDestinationY), $438);
  Chk('TShip.OrderAbsolute', Off(@TShip(nil).OrderAbsolute), $43C);
  Chk('TShip.MovementPath', Off(@TShip(nil).MovementPath), $440);
  Chk('TShip.InHyperspace', Off(@TShip(nil).InHyperspace), $459);
  Chk('TShip.RepulsionPositionX', Off(@TShip(nil).RepulsionPositionX), $47C);
  Chk('TShip.RepulsionPositionY', Off(@TShip(nil).RepulsionPositionY), $480);
  Chk('TShip.FilmAlphaStep', Off(@TShip(nil).FilmAlphaStep), $48C);
  Chk('TShip.FilmObject', Off(@TShip(nil).FilmObject), $494);
  Chk('THull.Weight', Off(@THull(nil).Weight), $18);
  Chk('THull.HullPoints', Off(@THull(nil).HullPoints), $60);
  Chk('TStar.GenerationSeed', Off(@TStar(nil).GenerationSeed), $08);
  Chk('TStar.RandomState', Off(@TStar(nil).RandomState), $0C);
  Chk('TStar.MapDiameter', Off(@TStar(nil).MapDiameter), $20);
  Chk('TStar.Planets', Off(@TStar(nil).Planets), $24);
  Chk('TStar.Asteroids', Off(@TStar(nil).Asteroids), $28);
  Chk('TStar.Ships', Off(@TStar(nil).Ships), $2C);
  Chk('TStar.Items', Off(@TStar(nil).Items), $30);
  Chk('TStar.MovingDropItems', Off(@TStar(nil).MovingDropItems), $34);
  Chk('TStar.Missiles', Off(@TStar(nil).Missiles), $38);
  Chk('TStar.ControlFaction', Off(@TStar(nil).ControlFaction), $42);
  Chk('TStar.CustomFaction', Off(@TStar(nil).CustomFaction), $44);
  Chk('TStar.Battle', Off(@TStar(nil).Battle), $48);
  Chk('TStar.SafeRadius', Off(@TStar(nil).SafeRadius), $5C);
  Chk('TStar.DamageRadius', Off(@TStar(nil).DamageRadius), $60);
  Chk('TStar.Radius', Off(@TStar(nil).Radius), $68);
  Chk('TStar.Graphic', Off(@TStar(nil).Graphic), $6C);
  Chk('TStar.DaysSincePlayerVisit', Off(@TStar(nil).DaysSincePlayerVisit), $70);
  Chk('TStar.DaysSinceLastNpcShipSpawn', Off(@TStar(nil).DaysSinceLastNpcShipSpawn), $74);
  Chk('TStar.PlayerPresenceLevel', Off(@TStar(nil).PlayerPresenceLevel), $78);
  Chk('TStar.StarDistances', Off(@TStar(nil).StarDistances), $94);
  Chk('TStar.ShipTypeCounts', Off(@TStar(nil).ShipTypeCounts), $98);
  Chk('TStar.Constellation', Off(@TStar(nil).Constellation), $D0);
  Chk('TStar.CurrentStepIndex', Off(@TStar(nil).CurrentStepIndex), $E8);
  Chk('TStar.SimulationStepCount', Off(@TStar(nil).SimulationStepCount), $EC);
  Chk('TStar.RecordingTurnFilm', Off(@TStar(nil).RecordingTurnFilm), $F0);
  Chk('TStar.PlayerCombatOccurred', Off(@TStar(nil).PlayerCombatOccurred), $F1);
  Chk('TStar.InterruptLongTravel', Off(@TStar(nil).InterruptLongTravel), $F2);
  Chk('TStar.KeepFilmRunning', Off(@TStar(nil).KeepFilmRunning), $F3);
  Chk('TStar.CombatEvents', Off(@TStar(nil).CombatEvents), $F4);
  Chk('TStar.PendingFilmObjectRemovals', Off(@TStar(nil).PendingFilmObjectRemovals), $F8);
  Chk('TStar.ReferencedItems', Off(@TStar(nil).ReferencedItems), $FC);
  Chk('TStar.PlayerFilmPath', Off(@TStar(nil).PlayerFilmPath), $100);
  Chk('TStar.MovementStepCount', Off(@TStar(nil).MovementStepCount), $104);
  Chk('TStar.MovementStepScale', Off(@TStar(nil).MovementStepScale), $108);
  Chk('TGalaxy.Stars', Off(@TGalaxy(nil).Stars), $2C);
  Chk('TGalaxy.Holes', Off(@TGalaxy(nil).Holes), $30);
  Chk('TGalaxy.Rangers', Off(@TGalaxy(nil).Rangers), $3C);
  Chk('TGalaxy.PirateCount', Off(@TGalaxy(nil).PirateCount), $40);
  Chk('TGalaxy.PirateClanCount', Off(@TGalaxy(nil).PirateClanCount), $44);
  Chk('TGalaxy.TransportCount', Off(@TGalaxy(nil).TransportCount), $48);
  Chk('TGalaxy.DifficultyLevels', Off(@TGalaxy(nil).DifficultyLevels), $50);
  Chk('TGalaxy.CurrentTurn', Off(@TGalaxy(nil).CurrentTurn), $4C);
  Chk('TGalaxy.MaxRangerWealth', Off(@TGalaxy(nil).MaxRangerWealth), $64);
  Chk('TGalaxy.KellerTargetStar', Off(@TGalaxy(nil).KellerTargetStar), $C8);
  Chk('TGalaxy.KellerMissionState', Off(@TGalaxy(nil).KellerMissionState), $CC);
  Chk('TGalaxy.RangerSpawnQuotas', Off(@TGalaxy(nil).RangerSpawnQuotas), $100);
  Chk('TGalaxy.TerronWeaponLockTurn', Off(@TGalaxy(nil).TerronWeaponLockTurn), $114);
  Chk('TGalaxy.TerronToStarTurn', Off(@TGalaxy(nil).TerronToStarTurn), $120);
  Chk('TGalaxy.KellerLeaveTurn', Off(@TGalaxy(nil).KellerLeaveTurn), $124);
  Chk('TGalaxy.KellerResearchTargetStarId', Off(@TGalaxy(nil).KellerResearchTargetStarId), $128);
  Chk('TGalaxy.PirateWinType', Off(@TGalaxy(nil).PirateWinType), $144);
  Chk('TGalaxy.CoalitionDefeatedTurn', Off(@TGalaxy(nil).CoalitionDefeatedTurn), $148);
  Chk('TGalaxy.JumpGates', Off(@TGalaxy(nil).JumpGates), $158);
  Chk('TGalaxy.AmmoModEnabled', Off(@TGalaxy(nil).AmmoModEnabled), $17F);
  Chk('TGalaxy.GodModEnabled', Off(@TGalaxy(nil).GodModEnabled), $180);
  Chk('TGalaxy.SpecialSimulationMode', Off(@TGalaxy(nil).SpecialSimulationMode), $1D8);
  Chk('TShip.Id', Off(@TShip(nil).Id), $04);
  Chk('TShip.LastProcessedTurn', Off(@TShip(nil).LastProcessedTurn), $EC);
  Chk('TShip.DaysSincePlayerSeen', Off(@TShip(nil).DaysSincePlayerSeen), $3B0);
  Chk('TShip.AfterburnerActive', Off(@TShip(nil).AfterburnerActive), $3B5);
  Chk('TShip.Artefacts', Off(@TShip(nil).Artefacts), $3BC);
  Chk('TShip.ConsecutiveDockedDays', Off(@TShip(nil).ConsecutiveDockedDays), $448);
  Chk('TShip.Inventory', Off(@TShip(nil).Inventory), $3B8);
  Chk('TShip.PickupPathUpdatesAllowed', Off(@TShip(nil).PickupPathUpdatesAllowed), $3E0);
  Chk('TShip.Graphic', Off(@TShip(nil).Graphic), $450);
  Chk('TShip.DestroyQueued', Off(@TShip(nil).DestroyQueued), $460);
  Chk('TShip.InterceptorPassesRemaining', Off(@TShip(nil).InterceptorPassesRemaining), $4A0);
  Chk('TShip.InterceptorSourceShip', Off(@TShip(nil).InterceptorSourceShip), $4A4);
  Chk('TShip.InterceptorGraphic', Off(@TShip(nil).InterceptorGraphic), $4A8);
  Chk('TShip.AuxiliaryFilmObject', Off(@TShip(nil).AuxiliaryFilmObject), $4AC);
  Chk('TShip.CurrentStanding', Off(@TShip(nil).CurrentStanding), $4B0);
  Chk('TShip.SmoothedSpeed', Off(@TShip(nil).SmoothedSpeed), $4B4);
  Chk('TShip.EquipmentPriceSensitivity', Off(@TShip(nil).EquipmentPriceSensitivity), $4CC);
  Chk('TShip.TransitOriginStar', Off(@TShip(nil).TransitOriginStar), $28);
  Chk('TShip.HomePlanet', Off(@TShip(nil).HomePlanet), $2C);
  Chk('TShip.CargoGoods', Off(@TShip(nil).CargoGoods), $30);
  Chk('THull.Energy', Off(@THull(nil).Energy), $74);
  Chk('THull.EnergyMax', Off(@THull(nil).EnergyMax), $78);
  Chk('THull.InterceptorTarget', Off(@THull(nil).InterceptorTarget), $7C);
  Chk('THull.OwnerId', Off(@THull(nil).OwnerId), $1C);
  Chk('TGalaxy.GenerationSeed', Off(@TGalaxy(nil).GenerationSeed), $58);
  Chk('TGalaxy.RandomState', Off(@TGalaxy(nil).RandomState), $5C);
  Chk('TGalaxy.TechLevel', Off(@TGalaxy(nil).TechLevel), $F0);
  Chk('TGalaxy.WarDeltaWin', Off(@TGalaxy(nil).WarDeltaWin), $F4);
  Chk('TGalaxy.Scripts', Off(@TGalaxy(nil).Scripts), $150);
  Chk('TGalaxy.LiberationGroups', Off(@TGalaxy(nil).LiberationGroups), $154);
  Chk('TGalaxy.DominatorResearch', Off(@TGalaxy(nil).DominatorResearch), $D4);
  Chk('TPlayer.ScriptShipBindings', Off(@TPlayer(nil).ScriptShipBindings), $58C);
  Chk('TPlayer.MedicalPolicyTicks', Off(@TPlayer(nil).MedicalPolicyTicks), $5BC);
  Chk('TPlayer.PirateLicenseTicks', Off(@TPlayer(nil).PirateLicenseTicks), $5C0);
  Chk('TPlayer.PirateLicenseCash', Off(@TPlayer(nil).PirateLicenseCash), $5C4);
  Chk('TPlayer.PendingPirateLicenseCash', Off(@TPlayer(nil).PendingPirateLicenseCash), $5C8);
  Chk('TPlayer.StatusEffectSourceNames[1]', Off(@TPlayer(nil).StatusEffectSourceNames[1]), $600);
  Chk('TPlayer.DiseaseImmunity', Off(@TPlayer(nil).DiseaseImmunity), $660);
  Chk('TPlayer.DiseaseContractionCount', Off(@TPlayer(nil).DiseaseContractionCount), $6AE);
  Chk('TPlayer.AchievementStats', Off(@TPlayer(nil).AchievementStats), $DBC);
  Chk('TItem.GraphObject', Off(@TItem(nil).GraphObject), $04);
  Chk('TItem.Id', Off(@TItem(nil).Id), $08);
  Chk('TItem.ItemType', Off(@TItem(nil).ItemType), $0C);
  Chk('TItem.PositionX', Off(@TItem(nil).PositionX), $10);
  Chk('TItem.PositionY', Off(@TItem(nil).PositionY), $14);
  Chk('TItem.FilmObject', Off(@TItem(nil).FilmObject), $28);
  Chk('TItem.ScriptItem', Off(@TItem(nil).ScriptItem), $2C);
  Chk('TItem.DestroyFlag', Off(@TItem(nil).DestroyFlag), $30);
  Chk('TItem.Weight', Off(@TItem(nil).Weight), $18);
  Chk('TItem.OwnerId', Off(@TItem(nil).OwnerId), $1C);
  Chk('TItem.Cost', Off(@TItem(nil).Cost), $20);
  Chk('TItem.NameOverride', Off(@TItem(nil).NameOverride), $24);
  Chk('TItem.NoDropFlag', Off(@TItem(nil).NoDropFlag), $34);
  Chk('TGoods.Quantity', Off(@TGoods(nil).Quantity), $38);
  Chk('TGoods.NaturalFlag', Off(@TGoods(nil).NaturalFlag), $3C);
  Chk('TEquipment.ConfigBlockName', Off(@TEquipment(nil).ConfigBlockName), $38);
  Chk('TEquipment.CustomFaction', Off(@TEquipment(nil).CustomFaction), $3C);
  Chk('TEquipment.ConditionPercent', Off(@TEquipment(nil).ConditionPercent), $40);
  Chk('TEquipment.BrokenFlag', Off(@TEquipment(nil).BrokenFlag), $48);
  Chk('TEquipment.EquippedFlag', Off(@TEquipment(nil).EquippedFlag), $49);
  Chk('TEquipment.AssignedSlotData', Off(@TEquipment(nil).AssignedSlotData), $4C);
  Chk('TEquipment.MicroModuleIndex', Off(@TEquipment(nil).MicroModuleIndex), $50);
  Chk('TEquipment.SpecialModuleIndex', Off(@TEquipment(nil).SpecialModuleIndex), $54);
  Chk('TEquipment.ExtraSpecials', Off(@TEquipment(nil).ExtraSpecials), $58);
  Chk('TEquipment.DominatorSeries', Off(@TEquipment(nil).DominatorSeries), $5C);
  Chk('TEquipment.DetailImprovement', Off(@TEquipment(nil).DetailImprovement), $5D);
  Chk('TCistern.Fuel', Off(@TCistern(nil).Fuel), $60);
  Chk('TAsteroid.Id', Off(@TAsteroid(nil).Id), $04);
  Chk('TAsteroid.PositionX', Off(@TAsteroid(nil).PositionX), $0C);
  Chk('TAsteroid.PositionY', Off(@TAsteroid(nil).PositionY), $10);
  Chk('TAsteroid.MineralCount', Off(@TAsteroid(nil).MineralCount), $30);
  Chk('TMissile.Graphic', Off(@TMissile(nil).Graphic), $04);
  Chk('TMissile.OwnerShip', Off(@TMissile(nil).OwnerShip), $3C);
  Chk('TMissile.Target', Off(@TMissile(nil).Target), $40);
  Chk('TMissile.DestroyQueued', Off(@TMissile(nil).DestroyQueued), $58);
  Chk('TMissile.FilmObject', Off(@TMissile(nil).FilmObject), $5C);
  Chk('TMissile.Id', Off(@TMissile(nil).Id), $08);
  Chk('TMissile.WeaponId', Off(@TMissile(nil).WeaponId), $0C);
  Chk('TMissile.ItemType', Off(@TMissile(nil).ItemType), $10);
  Chk('TMissile.TechLevel', Off(@TMissile(nil).TechLevel), $11);
  Chk('TMissile.MinDamage', Off(@TMissile(nil).MinDamage), $14);
  Chk('TMissile.MaxDamage', Off(@TMissile(nil).MaxDamage), $18);
  Chk('TMissile.MicroModuleIndex', Off(@TMissile(nil).MicroModuleIndex), $1C);
  Chk('TMissile.SpecialModuleIndex', Off(@TMissile(nil).SpecialModuleIndex), $20);
  Chk('TMissile.PositionX', Off(@TMissile(nil).PositionX), $24);
  Chk('TMissile.PositionY', Off(@TMissile(nil).PositionY), $28);
  Chk('TMissile.Direction', Off(@TMissile(nil).Direction), $2C);
  Chk('TMissile.Speed', Off(@TMissile(nil).Speed), $30);
  Chk('TMissile.MaximumSpeed', Off(@TMissile(nil).MaximumSpeed), $34);
  Chk('TMissile.CurrentStar', Off(@TMissile(nil).CurrentStar), $38);
  Chk('TMissile.PreviousTarget', Off(@TMissile(nil).PreviousTarget), $44);
  Chk('TMissile.ShotIndex', Off(@TMissile(nil).ShotIndex), $48);
  Chk('TMissile.TurnDirection', Off(@TMissile(nil).TurnDirection), $4C);
  Chk('TMissile.SourceHeading', Off(@TMissile(nil).SourceHeading), $50);
  Chk('TMissile.FlightTicks', Off(@TMissile(nil).FlightTicks), $54);
  Chk('TWarrior.WarriorType', Off(@TWarrior(nil).WarriorType), $510);
  Chk('TRuins.EquipmentShop', Off(@TRuins(nil).EquipmentShop), $4D0);
  Chk('TRuins.ShopGoods', Off(@TRuins(nil).ShopGoods), $4D4);
  Chk('TCountableItem.StackCount', Off(@TCountableItem(nil).StackCount), $60);
  Chk('TCountableItem.DropFlag', Off(@TCountableItem(nil).DropFlag), $64);
  Chk('TEngine.TechLevel', Off(@TEngine(nil).TechLevel), $60);
  Chk('TEngine.Speed', Off(@TEngine(nil).Speed), $64);
  Chk('TEngine.JumpRange', Off(@TEngine(nil).JumpRange), $68);
  Chk('TEngine.OutputPercent', Off(@TEngine(nil).OutputPercent), $69);
  Chk('TScriptShip.Script', Off(@TScriptShip(nil).Script), $04);
  Chk('TObjectSE.Prev', Off(@TObjectSE(nil).Prev), $04);
  Chk('TObjectSE.Space', Off(@TObjectSE(nil).Space), $14);
  Chk('TObjectSE.GraphKey', Off(@TObjectSE(nil).GraphKey), $18);
  Chk('TEFilm.Turn', Off(@TEFilm(nil).Turn), $38);
  Chk('TEFilm.PlayerCombatRecorded', Off(@TEFilm(nil).PlayerCombatRecorded), $3C);
  Chk('TEFilm.BackgroundImage', Off(@TEFilm(nil).BackgroundImage), $40);
  Chk('TEFilm.StarGenerationSeed', Off(@TEFilm(nil).StarGenerationSeed), $44);
  Chk('TEFilm.InitialActivity', Off(@TEFilm(nil).InitialActivity), $48);
  Chk('TEFilm.FinalActivity', Off(@TEFilm(nil).FinalActivity), $4C);
  Chk('PJumpGateEntry.Gate', PtrUInt(@PJumpGateEntry(nil)^.Gate), $00);
  Chk('PJumpGateEntry.UsedThisTurn', PtrUInt(@PJumpGateEntry(nil)^.UsedThisTurn), $04);
  Chk('PJumpGateEntry.GateFilmId', PtrUInt(@PJumpGateEntry(nil)^.GateFilmId), $08);
  Chk('PJumpGateEntry.Effect', PtrUInt(@PJumpGateEntry(nil)^.Effect), $0C);
  Chk('PJumpGateEntry.EffectFilmId', PtrUInt(@PJumpGateEntry(nil)^.EffectFilmId), $10);
  Chk('THole.Id', Off(@THole(nil).Id), $04);
  Chk('THole.Star1', Off(@THole(nil).Star1), $08);
  Chk('THole.Position1X', Off(@THole(nil).Position1X), $0C);
  Chk('THole.Star2', Off(@THole(nil).Star2), $14);
  Chk('THole.Position2X', Off(@THole(nil).Position2X), $18);
  Chk('THole.CreatedTurn', Off(@THole(nil).CreatedTurn), $20);
  Chk('THole.HoleType', Off(@THole(nil).HoleType), $24);
  Chk('THole.Graphic', Off(@THole(nil).Graphic), $28);
  Chk('THole.FilmObjectId', Off(@THole(nil).FilmObjectId), $2C);
  Chk('THole.ArcadeMapName', Off(@THole(nil).ArcadeMapName), $30);
  Chk('PSPathNode.Next', PtrUInt(@PSPathNode(nil)^.Next), $04);
  Chk('PSPathNode.PositionX', PtrUInt(@PSPathNode(nil)^.PositionX), $08);
  Chk('PSPathNode.PositionY', PtrUInt(@PSPathNode(nil)^.PositionY), $0C);
  Chk('PSPathNode.Heading', PtrUInt(@PSPathNode(nil)^.Heading), $10);
  Chk('TSPath.ActiveHead', Off(@TSPath(nil).ActiveHead), $04);
  Chk('TSPath.ActiveTail', Off(@TSPath(nil).ActiveTail), $08);
  Chk('TSPath.FreeHead', Off(@TSPath(nil).FreeHead), $0C);
  Chk('TSPath.FreeTail', Off(@TSPath(nil).FreeTail), $10);
  Chk('TSPath.NodeCount', Off(@TSPath(nil).NodeCount), $14);
  Chk('TTranclucator.ArtefactSize', Off(@TTranclucator(nil).ArtefactSize), $4D0);
  Chk('TTranclucator.ArtefactSystemName', Off(@TTranclucator(nil).ArtefactSystemName), $4D4);
  Chk('TTranclucator.OwnerShip', Off(@TTranclucator(nil).OwnerShip), $4D8);
  Chk('TTranclucator.FollowOwner', Off(@TTranclucator(nil).FollowOwner), $4DC);
  Chk('TTranclucator.SeekItems', Off(@TTranclucator(nil).SeekItems), $4DD);
  Chk('TTranclucator.AutoArrange', Off(@TTranclucator(nil).AutoArrange), $4DE);
  Chk('TTranclucator.StoreOnLanding', Off(@TTranclucator(nil).StoreOnLanding), $4DF);
  Chk('TKling.KlingType', Off(@TKling(nil).KlingType), $4D0);
  Chk('TKling.DominatorSeries', Off(@TKling(nil).DominatorSeries), $4D1);
  Chk('TKling.ActiveProgramAppliedTurn', Off(@TKling(nil).ActiveProgramAppliedTurn), $4D4);
  Chk('TKling.ActiveProgramId', Off(@TKling(nil).ActiveProgramId), $4D8);
  Chk('TKling.AuraEffectShownThisTurn', Off(@TKling(nil).AuraEffectShownThisTurn), $4D9);
  Chk('TArtefactTranclucator.Ship', Off(@TArtefactTranclucator(nil).Ship), $68);
  Chk('TEquipmentWithActCode.ActionCode', Off(@TEquipmentWithActCode(nil).ActionCode), $60);
  Chk('TEquipmentWithActCode.ActCodeInitialized', Off(@TEquipmentWithActCode(nil).ActCodeInitialized), $64);
  Chk('TEquipmentWithActCode.DisplayAsArtefact', Off(@TEquipmentWithActCode(nil).DisplayAsArtefact), $65);
  Chk('TWeapon.TechLevel', Off(@TWeapon(nil).TechLevel), $60);
  Chk('TWeapon.Range', Off(@TWeapon(nil).Range), $64);
  Chk('TWeapon.MinDamage', Off(@TWeapon(nil).MinDamage), $68);
  Chk('TWeapon.MaxDamage', Off(@TWeapon(nil).MaxDamage), $6C);
  Chk('TWeapon.Target', Off(@TWeapon(nil).Target), $70);
  Chk('TWeapon.LoadedTargetKind', Off(@TWeapon(nil).LoadedTargetKind), $74);
  Chk('TWeapon.Ammo', Off(@TWeapon(nil).Ammo), $78);
  Chk('TWeapon.AmmoCapacity', Off(@TWeapon(nil).AmmoCapacity), $7C);
  Chk('TWeaponInfo.ShotType', PtrUInt(@PWeaponInfo(nil)^.ShotType), $35);
  Chk('TWeaponInfo.SecondaryDamageRadius', PtrUInt(@PWeaponInfo(nil)^.SecondaryDamageRadius), $38);
  Chk('TWeaponInfo.MiningFactor', PtrUInt(@PWeaponInfo(nil)^.MiningFactor), $3C);
  Chk('TWeaponInfo.AreaSE', PtrUInt(@PWeaponInfo(nil)^.AreaSE), $68);
  buf[pos] := #0;
end;

end.
