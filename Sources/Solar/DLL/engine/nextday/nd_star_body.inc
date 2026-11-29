{ ============================================================================
  SINGLE SOURCE for two compiled variants (kr_engine.pas includes this file
  twice): plain -> TStar_NextDay_Full (byte-for-byte baseline); with STAR_OPT
  defined -> TStar_NextDay_Full_Opt, the "Class A" perf variant with exactly 3
  verified, output-preserving micro-opts (hoisted count div/shr, PD-turret
  count dedup, cargo-hook distance dedup), each marked by a
  conditional-compilation block on STAR_OPT below (IFDEF opt / ELSE baseline /
  ENDIF; audit trail:
  memory [[fpc_reimpl_pilot_star_classA_opt]]). Selected at runtime via ini
  [NextDay] StarOptimized=1, so both can be A/B-compared. NONE of the opts
  touch RNG draw order, list iteration order, or subtick count -- per-star
  simulation depth/fidelity is UNCHANGED, only redundant recompute of
  already-known values is removed. 2026-09-19.

  TStar_NextDay_Full -- FPC port of TStar.NextDay @0x7C70CC (44 "Stage"
  markers total in both the source AND the disassembly -- see below). Ports
  ALL stages 0..44 IN FULL (including Stage 29's ~1800 lines: missile impacts,
  asteroid/planet hits, weapon fire, ship loop, point defence, cargo-hook pull
  with the nested CompleteItemPickup, Kling effects, holes) and every
  RecordFilm-only stage. No stage is left as a TODO/stub. Stage 12 is
  genuinely empty in the source (verified twice, see its own comment).
  NOT ported (by design): the source's try/except wrapper that re-raises with
  a "label = N" message -- the port has no SEH frame; an engine exception
  propagates to the original caller's handler instead.

  METHODOLOGY (2026-09-18, per user instruction: verify LOGIC, not names):
  Every statement below was cross-checked THREE ways before being trusted:
    1. src\galaxy_gen\nextday.cpp :: TStar_NextDay_reimpl (already fully
       debugged and in-game-validated C reimpl; 18 bugs found+fixed there).
    2. E:\mods\space rangers\GAMESOURCE\...\aGalaxy.pas :: TStar.NextDay
       (real Delphi source, real field/method names, the literal `Stage :=`
       counter -- confirmed to be the SAME frame slot as nextday.cpp's/IDA's
       `v461`/`g_nd_phase`, so Stage numbers line up 1:1 with the compiled
       binary's SEH-tracked stage counter).
    3. Live decompile of the CURRENT exe via IDA MCP (idb Rangers_newest.exe,
       same build the whole project targets), address-by-address.
  Old IDA auto-names for several callees turned out to be WRONG (a stale
  labeling artifact, not evidence GAMESOURCE is a different build):
    - 0x7C591C: old label "TPlanet_PreStepDayCalc" -> really
      TStar.TryGenerateSystemNews (confirmed: identical magic constants
      2111/2211/.../3211, identical MB_AnswerRandomChoose/RemapClamped calls,
      identical GalaxyNews.Star.Transport.* string structure).
    - 0x797200: old label "TOrbitalObject_StepDay" -> really
      TAsteroid.RespawnIfOutsideSystem (confirmed: Pos.X^2+Pos.Y^2 vs
      CurrentStar.MapDiameter^2, matches aAsteroid.pas:130 exactly).
    - TShip+0x428 byte "State" -> really the `Order: TShipOrder` enum
      (soNone=0 soMove=1 soLand=2 soJump=3 soJumpHole=4 soTakeoff=5
      soFollowShip=6 soTeleport=7, aShip.pas:63-72 -- ordinals match the
      disasm's raw comparisons to 2/5/7/0 exactly).
    - TShip+0x430 "DockTarget" -> really OrderTarget; TShip+0x20 "Leader" ->
      really DockedTo; "ChangeState(x,0)" -> really x.OrderNone(False).
    - g_TempShipList@0x88B0F8 -> really WingmenPendingLeadershipPenalty.
    - "loadflag"/off_883D5C -> really Globals.PlayerStarDayPrepared (nothing
      to do with save-loading; gates re-processing the player's own star,
      which TPlayer.DailyUpdate handles separately).
  The STRUCTURE/LOGIC of Stages 0-5 as already ported from nextday.cpp was
  independently confirmed correct by this cross-check -- only names changed.

  STATUS: port COMPLETE (0..44) and WIRED IN: NextDayEngine.lpr's
  Hook_TStar_NextDay runs it (via TStar_NextDay_Body) at both engine call
  sites (0x7A403E in TGalaxy.NextDay, 0x7E4A36) when ini Star=1.
  2026-09-23 review vs GAMESOURCE: SpaceRangersHD_FPC is the branch the exe
  was built from (the _Personal branch adds ObserverStep hooks, drops the
  Stage-2931 anti-tamper Sleep(1) and the `Quantity > 0` scan guards; the exe
  has both Sleep calls @0x7CBC8F/0x7CFDC9). Fixed then: Stage 41 honours ini
  Planet=0 via PlanetNextDayHook; Stage 8/2910 float locals are Single and
  the unit-float RNG is Extended, as in the source.

  `dl` mirrors the engine's RecordFilm.
  ============================================================================ }
{$IFDEF STAR_OPT}
procedure TStar_NextDay_Full_Opt(Star: TStar; dl: Byte);
{$ELSE}
procedure TStar_NextDay_Full(Star: TStar; dl: Byte);
{$ENDIF}
var
  player, keller: TShip;
  i, n: LongInt;
  ships, roids, wingmen, combatEvents: TEngineList;
  sh, target, dockedTo: TShip;
  hole: Pointer;
  { Stage 8 }
  count, attackRound, entryIndex, candidateIndex: LongInt;
{$IFDEF STAR_OPT}
  { Class-A opt: subtick-loop invariants, hoisted out of the per-pathStep
    loop (count itself never changes for the loop's duration -- see the opt
    header comment). }
  countDiv5, countDiv9, countDiv11: LongInt;
  countShr2, countShr3: LongWord;
{$ENDIF}
  weapon, weaponTarget, weaponInfo: Pointer;
  shotEndMargin, qty, insertAt, attackCount, extraCount: LongInt;
  ev, ev2: PStarCombatEvent;
  shotType: Byte;
  wearMultiplier: Single;   { Single as in the source (WearMultiplier) }
  { Stage 11 }
  pathStep, entryCount, pickupIndex, pickupWeight: LongInt;
  ownerShip: TShip;
  pt: Pointer;
  pointX, pointY, deltaX, deltaY: Single;
  distance, workValue, workScale: Single;
  extA, extB: Extended; dArg, dDist: Double; extDx, extDy: Single;
  followRadius: LongInt;
  angle, ex, ey, sinD, cosD: Single;
  posVec: TVec2;
  groupLeader: TShip;
  { Stage 6/9/13/17/18 (film) }
  recordFilm: Boolean;
  stepIndex, objectFilm, combatGroup: LongInt;
  ev3: PStarCombatEvent;
  gatePtr, effectPtr: Pointer;
  jumpGateIdx, holeIdx: LongInt;
  holePos: TVec2;
  { Stage 21-28 }
  missile, itemPtr: Pointer;
  effectFilm: LongInt;
  nearestShip: TShip;   { Stage 28 result, used by the Stage 2975 cargo-hook pull }
  nearestItem: Pointer; { ditto }
  spath: Pointer;
  { Stage 29 }
  hitTarget: Pointer;
  actionResult: LongInt;
  movingDropCount, movingDropIdx: LongInt;
  movingDropPtr: Pointer;
  shipCount, shipIdx: LongInt;
  shipPtr: TShip;
  damage, damageColor: LongInt;
  otherItemCount, otherItemIdx: LongInt;
  otherItemPtr: Pointer;
  distSq, chanceRoll: Single;
  asteroidPtr: Pointer;
  mineralValue: LongInt;
  hitShipPtr: TShip;
  drainedDamage, hitFlags: LongInt;
  splashRadiusSq: Single;
  { Stage 2910 }
  asteroidCount2910, asteroidIdx2910: LongInt;
  planetPtr: Pointer;
  planetIdx, planetCount: LongInt;
  planetPos: TVec2;
  dropQty: LongInt;
  goodsPtr: Pointer;
  newDrop: PMovingDropItem;
  dropDistance, dropAngle: Single;        { Single as in the source (Distance/Angle) -- Extended skipped the per-store rounding }
  dropSeed: LongWord;
  dropCandidateCount, dropCandidateIndex, dropWorkCount: LongInt;
  dropWorkValue, dropWorkScale: Single;  { Single as in the source (WorkValue/WorkScale) }
  artefactIdx, remainingAmmo: LongInt;
  bertorBoost: Boolean;
  { Stage 2940-2961 }
  trancPtr, invItem, artTranc: Pointer;
  invIdx, itemLoopIdx: LongInt;
  scanShip: TShip;
  { Stage 2970-2978 }
  shipLoopIdx, candIdx: LongInt;
  loopShip, ownerShipPtr: TShip;
  hullPtr, interceptedMissile: Pointer;
  nearestMissileDistance, missileDistance, pdRangeSq, bestMissilePriority, missilePriority: LongInt;
  mslPtr: Pointer;
{$IFDEF STAR_OPT}
  pdTurretCount: LongInt; { Class-A opt: cache of ShipCountActiveArtefacts(loopShip, t_ArtPDTurret) }
{$ENDIF}
  movingDrop2: PMovingDropItem;
  itemSeed2: LongWord;
  shipDamage, shipDamageColor: LongInt;
  { Stage 2974-2978 pickup pull }
  canPull: LongInt;
  pickTarget, pickNode, pickPath: Pointer;
  closestNodeIndex, nodeIndex, pulledItemCount: LongInt;
  pickDistance, pickClosest: Single;
  pickAngle: Single;
{$IFDEF STAR_OPT}
  rawPickDistance: Single; { Class-A opt: cache of PointDistance(item,ship) reused at :2636/:2657 }
{$ENDIF}
  holePtr: Pointer;
  holeShipIdx, holeShipCount: LongInt;
  { Stage 29999 - 44 }
  tailIdx, camStep, camCount, camWorkCount, stationDestroyed: LongInt;
  camNode, deathEvent, storedTranc, gfxPtr: Pointer;
  camPoint, camDelta: TVec2;

  { -- TStar.NextDay's own nested `CompleteItemPickup` (aGalaxy.pas:14490-
     14649): finishes a pickup -- moves the item from the star into the
     ship (artefact/countable/equipment/goods), fires the pickup script hook
     and the follow-up equip/overload housekeeping. The engine's compiled copy
     takes the parent's frame as a static link, so it is transcribed here from
     the source instead of being called. ------------------------------------ }
  procedure CompleteItemPickup(pItem: Pointer; pShip: TShip);
  var
    ser, ser2, researchCount, k, cnt, pickupResult: LongInt;
    inv: TEngineList;
    itemType: Byte;
  begin
{$IFDEF SCOV}SCov(0);{$ENDIF}
    if TEquipment(pItem).DestroyFlag > 0 then Exit;
    pShip.ApplyItemDegradation(pShip.GetCargoHook, idkUse, 3);
    Star.Items.Delete(Star.Items.IndexOf(pItem));
    Star.ClearItemReferences(pItem);
    itemType := TEquipment(pItem).ItemType;
    inv := pShip.Inventory;
    if EngineIsClass(pItem, TArtefactClassRef) then
    begin
{$IFDEF SCOV}SCov(1);{$ENDIF}
      TEquipment(pItem).EquippedFlag := 0;                                   { EquippedFlag }
      TEngineList(pShip.Artefacts).Add(pItem);            { Ship.Artefacts }
      if EngineIsClass(pItem, TArtefactTranclucatorClassRef) then
        TTranclucator(EngineAsClass(
            TArtefactTranclucator(EngineAsClass(pItem, TArtefactTranclucatorClassRef)).Ship,
            TTranclucatorClassRef)).OwnerShip := pShip;                    { Tranclucator.OwnerShip := Ship }
    end
    else if EngineIsClass(pItem, TCountableItemClassRef) then
    begin
{$IFDEF SCOV}SCov(2);{$ENDIF}
      TCountableItem(pItem).DropFlag := 0;                                   { DropFlag }
      if not recordFilm then
        ItemReleaseGraphObject(pItem)
      else
      begin
{$IFDEF SCOV}SCov(3);{$ENDIF}
        Star.PendingFilmObjectRemovals.Add(Pointer(TEquipment(pItem).FilmObject));
        ReleaseSpaceObject(@TEquipment(pItem).GraphObject);
      end;
      TEquipment(pItem).EquippedFlag := 0;
      cnt := inv.Count;
      k := 0;
      while k < cnt do
      begin
{$IFDEF SCOV}SCov(4);{$ENDIF}
        if CountableCanMerge(pItem, inv[k]) then Break;
        Inc(k);
      end;
      if k < cnt then
      begin
{$IFDEF SCOV}SCov(5);{$ENDIF}
        CountableMerge(inv[k], pItem);
        TEquipment(pItem).DestroyFlag := 1;
      end
      else
      begin
{$IFDEF SCOV}SCov(6);{$ENDIF}
        TEquipment(pItem).DestroyFlag := 0;
        inv.Add(pItem);
      end;
    end
    else if EngineIsClass(pItem, TEquipmentClassRef) then
    begin
{$IFDEF SCOV}SCov(7);{$ENDIF}
      TEquipment(pItem).EquippedFlag := 0;
      if EngineIsClass(pShip, TRuinsClassRef) and (itemType >= 42) and (itemType <= 68) then
        TEngineList(TRuins(pShip).EquipmentShop).Add(pItem)           { Ruins.EquipmentShop }
      else if EngineIsClass(pShip, TWarriorClassRef)
              and (TWarrior(EngineAsClass(pShip, TWarriorClassRef)).WarriorType = wtFlagship)
              and EngineIsClass(pItem, TUselessItemClassRef)
              and UselessItemIsDominatorRemains(pItem) then
      begin
{$IFDEF SCOV}SCov(8);{$ENDIF}
        ser := TEquipment(pItem).DominatorSeries;                               { Equipment.DominatorSeries }
        if (Galaxy.DominatorResearch[ser].Progress < 100) and GalaxyIsDominatorSeriesUnresolved(ser) then
          TShip(pShip).SetMoney(Round(TEquipment(pItem).Cost * 3.0) + pShip.Money)
        else
          TShip(pShip).SetMoney(Round(TEquipment(pItem).Cost * 2.0) + pShip.Money);
        if (Galaxy.DominatorResearch[ser].Progress < 100) and GalaxyIsDominatorSeriesUnresolved(ser) then
          Inc(Galaxy.DominatorResearch[ser].Material, TEquipment(pItem).Weight)
        else
        begin
{$IFDEF SCOV}SCov(9);{$ENDIF}
          researchCount := 0;
          for ser2 := dsBlazer to dsTerron do
            if (Galaxy.DominatorResearch[ser2].Progress < 100) and GalaxyIsDominatorSeriesUnresolved(ser2) then
              Inc(researchCount);
          if researchCount > 0 then
            for ser2 := dsBlazer to dsTerron do
              if (Galaxy.DominatorResearch[ser2].Progress < 100) and GalaxyIsDominatorSeriesUnresolved(ser2) then
                Inc(Galaxy.DominatorResearch[ser2].Material, TEquipment(pItem).Weight div researchCount);
        end;
      end
      else
        inv.Add(pItem);
    end
    else if EngineIsClass(pItem, TGoodsClassRef) then
    begin
{$IFDEF SCOV}SCov(10);{$ENDIF}
      if EngineIsClass(pShip, TRuinsClassRef) then
        Inc(TRuins(pShip).ShopGoods[itemType].Count, TGoods(pItem).Quantity)   { ShopGoods[].Count += Quantity }
      else
      begin
{$IFDEF SCOV}SCov(11);{$ENDIF}
        Inc(pShip.CargoGoods[itemType].Count, TGoods(pItem).Quantity);   { CargoGoods[].Count }
        Inc(pShip.CargoGoods[itemType].TotalCost, TEquipment(pItem).Cost); { .TotalCost += Cost }
      end;
    end;
    TShip(pShip).RefreshDerivedStats(True);
    pickupResult := pShip.ScriptItemsAct(satOnItemPickUp, pItem, nil, 0);
    if pickupResult <> 0 then
    begin
{$IFDEF SCOV}SCov(12);{$ENDIF}
      if EngineIsClass(pItem, TArtefactClassRef) then
      begin
{$IFDEF SCOV}SCov(13);{$ENDIF}
        k := TEngineList(pShip.Artefacts).IndexOf(pItem);
        if k >= 0 then TEngineList(pShip.Artefacts).Delete(k);
      end
      else
      begin
{$IFDEF SCOV}SCov(14);{$ENDIF}
        k := inv.IndexOf(pItem);
        if k >= 0 then inv.Delete(k);
      end;
    end;
    if (pShip.CargoFreeSpace < 0) and (Pointer(GetPlayer) <> Pointer(pShip)) then
    begin
{$IFDEF SCOV}SCov(15);{$ENDIF}
      TShip(pShip).AutoEquipInventory;
      ShipClearUnequippedWeaponTargets(pShip);
      TShip(pShip).DropCargoUntilNotOverloaded;
      TShip(pShip).AutoEquipInventory;
      ShipClearUnequippedWeaponTargets(pShip);
      if pShip.CargoFreeSpace <= 0 then pShip.ClearPickupTargets;
      TShip(pShip).RefreshDerivedStats(True);
    end
    else if (itemType >= 43) and (itemType <= 68)
            and (PlayerAutomaticControl
                 or ((Pointer(GetPlayer) <> Pointer(pShip)) and (pShip.TypeId <> stTranclucator))) then
    begin
{$IFDEF SCOV}SCov(16);{$ENDIF}
      TShip(pShip).AutoEquipInventory;
      ShipClearUnequippedWeaponTargets(pShip);
      TShip(pShip).RefreshDerivedStats(True);
    end;
    if Pointer(GetPlayer) = Pointer(pShip) then Star.InterruptLongTravel := 1;
    if recordFilm then
    begin
{$IFDEF SCOV}SCov(17);{$ENDIF}
      FilmPlayPickupSound(stepIndex, TEquipment(pItem).FilmObject);
      FilmDetachObject(stepIndex, TEquipment(pItem).FilmObject);
    end;
    if (pickupResult < 0)
       or EngineIsClass(pItem, TGoodsClassRef)
       or (EngineIsClass(pShip, TWarriorClassRef)
           and (TWarrior(EngineAsClass(pShip, TWarriorClassRef)).WarriorType = wtFlagship)
           and EngineIsClass(pItem, TUselessItemClassRef)
           and UselessItemIsDominatorRemains(pItem)) then
    begin
{$IFDEF SCOV}SCov(18);{$ENDIF}
      if recordFilm then FilmReleaseObject(stepIndex, TEquipment(pItem).FilmObject);
      ObjectFree(pItem);
    end
    else if EngineIsClass(pItem, TCountableItemClassRef) and (TEquipment(pItem).DestroyFlag > 0) then
      ObjectFree(pItem)
    else if recordFilm and (TEquipment(pItem).GraphObject <> nil) then
    begin
{$IFDEF SCOV}SCov(19);{$ENDIF}
      ReleaseSpaceObject(@TEquipment(pItem).GraphObject);
      FilmReleaseObject(stepIndex, TEquipment(pItem).FilmObject);
    end;
    if pShip.Speed <= 0 then SPathClear(pShip.MovementPath);
  end;

begin
{$IFDEF SCOV}SCov(20);{$ENDIF}
  { -- Stage 0 (aGalaxy.pas:14651-14675) ------------------------------------
     RefreshMovementStepParameters; player-visit counters; per-turn film
     flags reset. Player.BombKillsThisTurn is a one-off raw offset (+0xDE8
     on TPlayer/TShip) -- not worth a named field for a single use site. --- }
  TraceStageStar := 0;
  Star.RefreshMovementStepParameters;
  player := GetPlayer;
  if (player <> nil) and (player.CurrentStar = Star) then
  begin
{$IFDEF SCOV}SCov(21);{$ENDIF}
    Star.DaysSincePlayerVisit := 0;
    TPlayer(player).BombKillsThisTurn := 0;
    if Star.PlayerPresenceLevel < 90 then Inc(Star.PlayerPresenceLevel);
  end
  else
  begin
{$IFDEF SCOV}SCov(22);{$ENDIF}
    Inc(Star.DaysSincePlayerVisit);
    if Star.PlayerPresenceLevel > 0 then Dec(Star.PlayerPresenceLevel);
  end;
  if not PlayerStarDayPrepared then Inc(Star.DaysSinceLastNpcShipSpawn);
  Star.RecordingTurnFilm := dl;
  Star.PlayerCombatOccurred := 0;
  Star.InterruptLongTravel := 0;
  Star.KeepFilmRunning := 0;
  Star.CurrentStepIndex := 0;
  recordFilm := dl <> 0;
  stepIndex := 0;

  { -- Stage 1 (aGalaxy.pas:14676-14678) ------------------------------------ }
  TraceStageStar := 1;
  if not PlayerStarDayPrepared then Star.TryGenerateSystemNews;

  { -- Stage 2 (aGalaxy.pas:14680-14686) ------------------------------------ }
  TraceStageStar := 2;
  if (not PlayerStarDayPrepared) and (not StasisModEnabled) then
  begin
{$IFDEF SCOV}SCov(23);{$ENDIF}
    roids := Star.Asteroids;
    n := roids.Count;
    for i := 0 to n - 1 do AsteroidRespawnIfOutsideSystem(roids[i]);
  end;

  { -- Stage 3 (aGalaxy.pas:14688-14708) -------------------------------------
     loop A: RefreshCurrentStanding (VMT+0xC4) for every ship, unconditional.
     loop B: Ship.NextDay (VMT+0x18, virtual per-subtype), gated by
     StasisModEnabled unless it's the player's own ship; then collect ships
     with an active, still-running partnership into the wingman-penalty
     scratch list (lazily created). -------------------------------------- }
  TraceStageStar := 3;
  wingmen := TEngineList(EnsureWingmenPendingLeadershipPenalty);
  if not PlayerStarDayPrepared then
  begin
{$IFDEF SCOV}SCov(24);{$ENDIF}
    ships := Star.Ships;
    for i := ships.Count - 1 downto 0 do TShip(ships[i]).RefreshCurrentStanding;
    for i := ships.Count - 1 downto 0 do
    begin
{$IFDEF SCOV}SCov(25);{$ENDIF}
      sh := TShip(ships[i]);
      { VCall(sh, $18) = the real engine's own virtual NextDay slot (subtype-
        dispatched: Ranger/Pirate/Transport/Warrior/Kling/Tranclucator/Ruins
        each override it) -- deliberately NOT TShip.NextDay (our own port's
        entry point, ship_nextday.inc), which is a different call target
        wired in only where its own hook is active. Left untouched. }
      if not (StasisModEnabled and (GetPlayer <> sh)) then VCall(sh, $18);
      if (sh.PartnerShip <> nil) and (sh.PartnershipDaysRemaining > 0)
         and (wingmen.IndexOf(sh) < 0) then
        wingmen.Add(sh);
    end;
  end;

  { -- Stage 4 (aGalaxy.pas:14710-14711) ------------------------------------ }
  TraceStageStar := 4;
  Star.ProcessItemScripts(0);

  { -- Stage 5 (aGalaxy.pas:14713-14733) -------------------------------------
     Interrupted land/takeoff orders: if a ship is landing on another ship
     whose own order is no longer soNone, cancel one side or the other
     (unless the target is mid-teleport, in which case cancel ourselves
     instead); symmetric handling for takeoff vs. a busy DockedTo host. --- }
  TraceStageStar := 5;
  ships := Star.Ships;
  n := ships.Count;
  for i := 0 to n - 1 do
  begin
{$IFDEF SCOV}SCov(26);{$ENDIF}
    sh := TShip(ships[i]);
    if sh.Order = 2 {soLand} then                        { OrderTarget is TShip? }
    begin
{$IFDEF SCOV}SCov(27);{$ENDIF}
      target := TShip(sh.OrderTarget);
      if EngineIsClass(target, TShipClassRef) then
      begin
{$IFDEF SCOV}SCov(28);{$ENDIF}
        target := TShip(EngineAsClass(target, TShipClassRef));
        if target.Order <> 0 {soNone} then
        begin
{$IFDEF SCOV}SCov(29);{$ENDIF}
          if target.Order <> 7 {soTeleport} then
            target.OrderNone(False)
          else
            sh.OrderNone(False);
        end;
      end;
    end
    else if sh.Order = 5 {soTakeoff} then
    begin
{$IFDEF SCOV}SCov(30);{$ENDIF}
      dockedTo := sh.DockedTo;
      if (dockedTo <> nil) and (dockedTo.Order <> 0 {soNone}) and (dockedTo.Order <> 7 {soTeleport}) then
        dockedTo.OrderNone(False);
    end;
  end;

  { -- Stage 6 (aGalaxy.pas:14735-14753) -- ported in full. ------------------
     Film/replay setup for this star's own icon. Only runs when RecordFilm
     (dl<>0); dead on the daily background tick, but transcribed in full per
     explicit instruction -- no stage left as a stub. All TFilm offsets/
     addresses cross-checked field-by-field against nextday.cpp's own
     (address-only) exploration of this exact call sequence. ---------------- }
  TraceStageStar := 6;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(31);{$ENDIF}
    nd_WStrAsg(Pointer(PtrUInt(PrimaryFilm) + $2C), Star.SystemProcessName);
    PLongInt(PtrUInt(PrimaryFilm) + $30)^ := Star.ComputeMapDiameter;
    PLongInt(PtrUInt(PrimaryFilm) + $44)^ := LongInt(Star.GenerationSeed);
    PLongInt(PtrUInt(PrimaryFilm) + $40)^ := Star.BackgroundImage;
    PLongInt(PtrUInt(PrimaryFilm) + $38)^ := Galaxy.CurrentTurn;
    PLongInt(PtrUInt(PrimaryFilm) + $34)^ := 0;                                  { RadarRange := 0 }
    if GetPlayer.IsEquipmentUsable(GetPlayer.GetRadar) then
      PLongInt(PtrUInt(PrimaryFilm) + $34)^ := GetPlayer.GetRadarRange;
    objectFilm := FilmAddObject(Star.Id, Star.Graphic);
    FilmSetObjectPosition(stepIndex, objectFilm, MakeVec2(0.0, 0.0));
    FilmAttachObject(stepIndex, objectFilm);
    FilmObjectInfoLoadFromStar(Star);
  end;

  { -- Stage 7 (aGalaxy.pas:14755-14777) -------------------------------------
     Keller/Terron boss-mission triggers. Two independent (non-exclusive)
     checks against Galaxy.KellerMissionState; NOT RecordFilm-gated, so this
     DOES run on the background tick and is ported in full. Both actions are
     plain trampolines into the engine's own (complex) implementations --
     OpenKellerMissionHole creates the mission hole + spawns reinforcements
     internally; we do not reimplement that body, only call it. `raise
     Exception.Create('Hole not found')` is NOT reproduced (established
     policy: Delphi/FPC exceptions do not cross the ABI boundary faithfully)
     -- guarded with an early skip instead, same deviation as TPlanet.NextDay. }
  TraceStageStar := 7;
  keller := KellerShip;
  if (Galaxy.KellerMissionState = 2) and (Galaxy.KellerTargetStar = Star)
     and (keller <> nil) and (keller.CurrentStar = Star) and (not StasisModEnabled) then
    keller.OpenKellerMissionHole;
  if (Galaxy.KellerMissionState = 4) and (keller <> nil) and (keller.CurrentStar = Star)
     and (keller.InHyperspace <> 0) and (not StasisModEnabled) then
  begin
{$IFDEF SCOV}SCov(32);{$ENDIF}
    hole := Galaxy.FindHoleInStarByKind(Star, 4);
    if hole <> nil then
    begin
{$IFDEF SCOV}SCov(33);{$ENDIF}
      keller.Order := 3;              {soJump}
      keller.OrderTarget := keller.CurrentStar;
      keller.OrderAbsolute := 0;
      keller.OrderDestinationX := 0.0;
      keller.OrderDestinationY := 0.0;
      keller.OrderStateData := 2;
      Galaxy.KellerMissionState := 5;
    end;
  end;

  { -- Stage 8 (aGalaxy.pas:14779-14884) -------------------------------------
     Weapon-fire scheduling: build CombatEvents (sorted by StepIndex) for
     every "in range, has a target" weapon on every eligible ship, then apply
     wear to non-Kling ships' weapons. Every address below was resolved from
     the LIVE disasm of this exact Stage-8 block (0x7C7770-0x7C7B8E area),
     not guessed from names -- see IsOutsideStarSpace/GetAttackMultiplier/
     InNormalSpace/GetShotDelayFactor comments in kr_engine.pas.
     TKling cast: TypeId=0 already IS the stKling invariant, so a raw +0x4D4/
     +0x4D8 offset read is used instead of a redundant IsClass/AsClass round
     trip (the disasm does call AsClass here, but only because it does not
     yet know the object is a TKling -- we already know from TypeId). ------ }
  TraceStageStar := 8;
  count := Star.Ships.Count;
  for i := 0 to count - 1 do
  begin
{$IFDEF SCOV}SCov(34);{$ENDIF}
    sh := TShip(Star.Ships[i]);
    if (not sh.IsOutsideStarSpace)
       and ((not StasisModEnabled) or (GetPlayer = sh))
       and ((sh.TypeId <> 0 {stKling})
            or (PLongInt(PtrUInt(sh) + $4D4)^ <= 0)
            or ((PByte(PtrUInt(sh) + $4D8)^ <> 7) and (PByte(PtrUInt(sh) + $4D8)^ <> 11))) then
    begin
{$IFDEF SCOV}SCov(35);{$ENDIF}
      for attackRound := 1 to sh.GetAttackMultiplier do
      begin
{$IFDEF SCOV}SCov(36);{$ENDIF}
        for entryIndex := 1 to sh.WeaponCount do
        begin
{$IFDEF SCOV}SCov(37);{$ENDIF}
          weapon := ShipWeapon(sh, entryIndex);
          weaponTarget := PPointer(PtrUInt(weapon) + $70)^;
          if weaponTarget <> nil then
          begin
{$IFDEF SCOV}SCov(38);{$ENDIF}
            if EngineIsClass(weaponTarget, TItemClassRef)
               or EngineIsClass(weaponTarget, TAsteroidClassRef)
               or EngineIsClass(weaponTarget, TMissileClassRef)
               or (EngineIsClass(weaponTarget, TShipClassRef)
                   and TShip(EngineAsClass(weaponTarget, TShipClassRef)).InNormalSpace) then
            begin
{$IFDEF SCOV}SCov(39);{$ENDIF}
              ev := PStarCombatEvent(AllocEC(SizeOf(TStarCombatEvent)));
              try
                ev^.Attacker := sh;
                ev^.Target := weaponTarget;
                ev^.Weapon := weapon;
                ev^.CombatGroup := 0;
                if Star.MovementStepCount = BaseMovementStepsPerTurn then shotEndMargin := 30 else shotEndMargin := 1;
                ev^.StepIndex := Round(WeaponGetShotDelayFactor(weapon) * (Star.MovementStepCount - shotEndMargin));
                if (GetPlayer = sh) or (Pointer(GetPlayer) = weaponTarget) then Star.PlayerCombatOccurred := 1;

                combatEvents := Star.CombatEvents;
                qty := combatEvents.Count;
                insertAt := 0;
                while insertAt < qty do
                begin
{$IFDEF SCOV}SCov(40);{$ENDIF}
                  if ev^.StepIndex < PStarCombatEvent(combatEvents[insertAt])^.StepIndex then Break;
                  Inc(insertAt);
                end;
                if insertAt >= qty then combatEvents.Add(ev)
                else combatEvents.Insert(insertAt, ev);
              except
                FreeEC(ev);
                raise;
              end;

              attackCount := TWeaponAttackCount(weapon);
              if attackCount > 1 then
              begin
{$IFDEF SCOV}SCov(41);{$ENDIF}
                weaponInfo := Pointer(VCall(weapon, $50));
                shotType := PByte(PtrUInt(weaponInfo) + $35)^;
                if (shotType < 5) or (shotType > 7) {not in [wstTorpedo..wstRocket]} then
                begin
{$IFDEF SCOV}SCov(42);{$ENDIF}
                  extraCount := attackCount - 1;
                  for candidateIndex := 1 to extraCount do
                  begin
{$IFDEF SCOV}SCov(43);{$ENDIF}
                    ev2 := PStarCombatEvent(AllocEC(SizeOf(TStarCombatEvent)));
                    ev2^.Attacker := sh;
                    ev2^.Target := weaponTarget;
                    ev2^.Weapon := weapon;
                    ev2^.CombatGroup := 0;
                    ev2^.StepIndex := ev^.StepIndex;
                    try
                      if insertAt >= qty then combatEvents.Add(ev2)
                      else combatEvents.Insert(insertAt, ev2);
                    except
                      FreeEC(ev2);
                      raise;
                    end;
                  end;
                end;
              end;

              if sh.TypeId <> 0 {stKling} then
              begin
{$IFDEF SCOV}SCov(44);{$ENDIF}
                if (GetPlayer = sh) and sh.IsHealthEffectActive(heBitterPelenosia) then wearMultiplier := 3.0
                else wearMultiplier := 1.0;
                sh.ApplyItemDegradation(weapon, 1 {idkUse}, NextRandomUnitFloatX(sh.RandomState) * 2.0 * wearMultiplier);
              end;
            end;
          end;
        end;
      end;
    end;
  end;

  { -- Stage 9 (aGalaxy.pas:14886-14927) -- ported in full. -------------------
     Combat-group regroup/stagger of Star.CombatEvents for film timing: DFS-
     group connected events (MarkConnectedCombatEvents, a real engine call --
     not reimplemented, the DFS itself lives in the engine), then restagger
     each group's StepIndex to a 5.0 + k*(170/GroupSize) sequence. --------- }
  TraceStageStar := 9;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(45);{$ENDIF}
    combatGroup := 0;
    count := Star.CombatEvents.Count;
    for i := 0 to count - 1 do
    begin
{$IFDEF SCOV}SCov(46);{$ENDIF}
      ev3 := PStarCombatEvent(Star.CombatEvents[i]);
      if ev3^.CombatGroup = 0 then
      begin
{$IFDEF SCOV}SCov(47);{$ENDIF}
        Inc(combatGroup);
        ev3^.CombatGroup := combatGroup;
        Star.MarkConnectedCombatEvents(Star.CombatEvents, ev3^.Attacker, combatGroup);
        Star.MarkConnectedCombatEvents(Star.CombatEvents, ev3^.Target, combatGroup);
      end;
    end;
    for entryIndex := 1 to combatGroup do
    begin
{$IFDEF SCOV}SCov(48);{$ENDIF}
      qty := 0;
      for i := 0 to count - 1 do
      begin
{$IFDEF SCOV}SCov(49);{$ENDIF}
        ev3 := PStarCombatEvent(Star.CombatEvents[i]);
        if ev3^.CombatGroup = entryIndex then Inc(qty);
      end;
      workValue := 5.0;
      workScale := 170.0 / qty;
      for i := 0 to count - 1 do
      begin
{$IFDEF SCOV}SCov(50);{$ENDIF}
        ev3 := PStarCombatEvent(Star.CombatEvents[i]);
        if ev3^.CombatGroup = entryIndex then
        begin
{$IFDEF SCOV}SCov(51);{$ENDIF}
          ev3^.StepIndex := Round(workValue);
          workValue := workValue + workScale;
        end;
      end;
    end;
  end;

  { -- Stage 10 (aGalaxy.pas:14929-14960) ------------------------------------
     Per-ship route (re)build: soFollowShip ships clear their path and orbit
     their OrderTarget at a repulsion offset (skipped once already in an
     effective follow mode); everyone else just rebuilds their order path.
     NOT RecordFilm-gated -> runs on the background tick, ported in full.
     Two more stale-name corrections found via live disasm of this exact
     block (0x7C7770ish is Stage 8; this is further down, addresses in
     kr_engine.pas comments): old "TShip_OnArriveAtStar"(0x774104, only 24
     bytes long -- far too small to be a real arrival handler) is really
     ClearMovementPath; old "TShip_CalcRoute"(0x7719F4) is really
     BuildOrderMovementPath. ------------------------------------------------ }
  TraceStageStar := 10;
  count := Star.Ships.Count;
  for i := 0 to count - 1 do
  begin
{$IFDEF SCOV}SCov(52);{$ENDIF}
    sh := TShip(Star.Ships[i]);
    if sh.InHyperspace = 0 then
    begin
{$IFDEF SCOV}SCov(53);{$ENDIF}
      if sh.Order <> 6 {soFollowShip} then
        sh.BuildOrderMovementPath(Star.MovementStepCount)
      else
      begin
{$IFDEF SCOV}SCov(54);{$ENDIF}
        sh.ClearMovementPath;
        sh.OrderDestinationX := sh.PositionX;
        sh.OrderDestinationY := sh.PositionY;
        if sh.GetEffectiveFollowMode = fmFollowNear then
        begin
{$IFDEF SCOV}SCov(55);{$ENDIF}
          target := TShip(EngineAsClass(sh.OrderTarget, TShipClassRef));
          n := Abs(LongInt(LongWord(Galaxy.CurrentTurn) * (sh.Seed * LongWord(target.Seed)))) mod 360;
          qty := sh.CalculateFollowRadius;
          sh.RepulsionPositionX := Sin(HeadingDegreesToRadians(n)) * qty;
          sh.RepulsionPositionY := Cos(HeadingDegreesToRadians(n)) * (-qty);
        end;
      end;
    end;
  end;

  { -- Stage 11 (aGalaxy.pas:14962-15085) -------------------------------------
     Follower/Tranclucator steering: for every soFollowShip ship, pick a
     target Point near OwnerShip (its own OrderDestination if OwnerShip is
     itself mid-follow-hop and has cargo room; otherwise OwnerShip's planet/
     dock/path-tail/current position, in that priority), then step
     OrderDestination toward Point by up to WorkScale units, with an
     overshoot-avoidance rotation near the map edge. Runs Star.MovementStepCount
     times per tick (PathStep loop) -- NOT a bug, matches source exactly.
     This is the SAME logic already fully verified+in-game-tested as
     nextday.cpp's "phase 0xB" (see that file's own header comment on RNG/
     float-store faithfulness) -- transcribed here with GAMESOURCE's real
     names instead of the old file's placeholder offsets. Two more stale-name
     corrections found by decompiling the callees directly (not guessed):
     old "MB_PlayerOnPlanet"(0x752AE0) is really IsOnPlanet; old
     "Player_HasTradeContracts2"(0x752AFC) is really IsDockedToShip; old
     "TShip_ProcessCargo"(0x65D9B8) is really CanFollowOwnerInCurrentStar
     (decompiled body: FollowOwner and OwnerShip<>nil and OwnerShip.
     CurrentStar=CurrentStar and not OwnerShip.InHyperspace -- an exact
     match for aTranclucator.pas:565, confirmed by direct decompile, not
     inlined here to keep a single source of truth). ----------------------- }
  TraceStageStar := 11;
  count := Star.MovementStepCount;
  Star.SimulationStepCount := count;
  entryCount := Star.Ships.Count;
  for pathStep := 0 to count - 1 do
  begin
{$IFDEF SCOV}SCov(56);{$ENDIF}
    for entryIndex := 0 to entryCount - 1 do
    begin
{$IFDEF SCOV}SCov(57);{$ENDIF}
      sh := TShip(Star.Ships[entryIndex]);
      if sh.Order = 6 {soFollowShip} then
      begin
{$IFDEF SCOV}SCov(58);{$ENDIF}
        ownerShip := TShip(EngineAsClass(sh.OrderTarget, TShipClassRef));
        pickupWeight := 0;
        if (Pointer(GetPlayer) = Pointer(ownerShip)) and (ownerShip.PickupTargets <> nil) and ownerShip.InNormalSpace then
          for pickupIndex := 0 to ownerShip.PickupTargets.Count - 1 do
          begin
{$IFDEF SCOV}SCov(59);{$ENDIF}
            pt := ownerShip.PickupTargets[pickupIndex];
            if ownerShip.IsItemInPickupRange(pt) then
              Inc(pickupWeight, PLongInt(PtrUInt(pt) + $18)^);   { TItem.Weight }
          end;

        if (ownerShip.Order <> 6 {soFollowShip}) or (ownerShip.CargoFreeSpace < pickupWeight) then
        begin
{$IFDEF SCOV}SCov(60);{$ENDIF}
          if ownerShip.IsOnPlanet and (ownerShip.Order = 0 {soNone}) then
          begin
{$IFDEF SCOV}SCov(61);{$ENDIF}
            if EngineIsClass(sh, TTranclucatorClassRef)
               and sh.CanFollowOwnerInCurrentStar
               and (PPointer(PtrUInt(sh) + $4D8)^ = Pointer(ownerShip)) then
              ownerShip.CurrentPlanet.PredictPosition(Star.MovementStepCount, posVec)
            else
              ownerShip.CurrentPlanet.GetPosition(posVec);
            pointX := posVec.X; pointY := posVec.Y;
          end
          else if ownerShip.IsDockedToShip and (ownerShip.Order = 0 {soNone}) then
          begin
{$IFDEF SCOV}SCov(62);{$ENDIF}
            pointX := ownerShip.DockedTo.PositionX;
            pointY := ownerShip.DockedTo.PositionY;
          end
          else if (PPointer(PtrUInt(ownerShip.MovementPath) + $08)^ = nil)
                  or (ownerShip.CargoFreeSpace < pickupWeight) then
          begin
{$IFDEF SCOV}SCov(63);{$ENDIF}
            pointX := ownerShip.PositionX;
            pointY := ownerShip.PositionY;
          end
          else
          begin
{$IFDEF SCOV}SCov(64);{$ENDIF}
            pt := PPointer(PtrUInt(ownerShip.MovementPath) + $08)^;  { ActiveTail node }
            pointX := PSingle(PtrUInt(pt) + $08)^;
            pointY := PSingle(PtrUInt(pt) + $0C)^;
          end;
        end
        else
        begin
{$IFDEF SCOV}SCov(65);{$ENDIF}
          pointX := ownerShip.OrderDestinationX;
          pointY := ownerShip.OrderDestinationY;
        end;

        if StasisModEnabled and (GetPlayer = sh) then
        begin
{$IFDEF SCOV}SCov(66);{$ENDIF}
          pointX := ownerShip.PositionX;
          pointY := ownerShip.PositionY;
        end;

        if (sh.GetEffectiveFollowMode = fmFollowNear)
           and EngineIsClass(sh, TTranclucatorClassRef)
           and sh.CanFollowOwnerInCurrentStar then
        begin
{$IFDEF SCOV}SCov(67);{$ENDIF}
          sh.OrderDestinationX := pointX;
          sh.OrderDestinationY := pointY;
          workValue := 0.0;                  { source: `WorkValue := 0.0` (aGalaxy.pas:15016) }
        end
        else
        begin
{$IFDEF SCOV}SCov(68);{$ENDIF}
          followRadius := sh.CalculateFollowRadius;
          workScale := sh.MovementSpeed * 200.0 * Star.MovementStepScale;
          if sh.GetEffectiveFollowMode = fmFollowNear then
          begin
{$IFDEF SCOV}SCov(69);{$ENDIF}
            pointX := pointX + sh.RepulsionPositionX;
            pointY := pointY + sh.RepulsionPositionY;
            distance := PointDistance(sh.OrderDestinationX, sh.OrderDestinationY, pointX, pointY);
            workValue := 0.0 - distance;
          end
          else
          begin
{$IFDEF SCOV}SCov(70);{$ENDIF}
            distance := PointDistance(sh.OrderDestinationX, sh.OrderDestinationY, pointX, pointY);
            workValue := followRadius - distance;
          end;
          if distance <> 0.0 then
          begin
{$IFDEF SCOV}SCov(71);{$ENDIF}
            if workValue <= 0.0 then
            begin
{$IFDEF SCOV}SCov(72);{$ENDIF}
              workValue := Min(-workValue, workScale) / distance;
              deltaX := (pointX - sh.OrderDestinationX) * workValue;
              deltaY := (pointY - sh.OrderDestinationY) * workValue;
            end
            else
            begin
{$IFDEF SCOV}SCov(73);{$ENDIF}
              workValue := Min(workValue, workScale) / distance;
              deltaX := (sh.OrderDestinationX - pointX) * workValue;
              deltaY := (sh.OrderDestinationY - pointY) * workValue;
            end;
            distance := Star.MapDiameter / 2.0;
            workScale := sh.OrderDestinationX * sh.OrderDestinationX + sh.OrderDestinationY * sh.OrderDestinationY;
            if (Sqr(0.7 * distance) < workScale)
               and (deltaX * sh.OrderDestinationX + deltaY * sh.OrderDestinationY > 0.0)
               and (ownerShip.Order = 6 {soFollowShip})
               and (ownerShip.OrderDestinationX * ownerShip.OrderDestinationX
                        + ownerShip.OrderDestinationY * ownerShip.OrderDestinationY <= workScale) then
            begin
{$IFDEF SCOV}SCov(74);{$ENDIF}
              angle := HeadingDegreesToRadians(RemapClamped(Sqrt(workScale) - 0.7 * distance, 0.0, 0.5 * distance, 0.0, 45.0));
              if deltaX * sh.OrderDestinationY - deltaY * sh.OrderDestinationX > 0.0 then angle := -angle;
              ex := deltaX; ey := deltaY;
              sinD := Sin(angle); cosD := Cos(angle);
              deltaX := ex * cosD - ey * sinD;
              deltaY := ex * sinD + ey * cosD;
            end;
            sh.OrderDestinationX := sh.OrderDestinationX + deltaX;
            sh.OrderDestinationY := sh.OrderDestinationY + deltaY;
          end;
        end;
      end;
    end;
  end;

  { -- Stage 12 (aGalaxy.pas:15087-15089) -- empty in the source (a bare
     `Stage := 12;` immediately followed by `Stage := 13;`, no statements in
     between -- verified directly against the source, not a reading gap).
     Confirmed empty in the disasm too: no `v461 = 12` store exists at all
     between the Stage-11 and Stage-13 blocks, matching nextday.cpp's own
     historical "phase 0xC @0x7C8673 is empty (just a label)" note. --------- }
  TraceStageStar := 12;

  { -- Stage 13 (aGalaxy.pas:15089-15143) -- ported in full. ------------------
     Film-only RepulsionPosition smoothing (separate from the steering OFFSET
     Stage 11 computes under the same field name -- this one re-derives a
     smoothed anchor purely for the replay camera). Exclusion condition
     (skip a ship that's an actively-following Tranclucator, or a Terron
     boss Kling) matches nextday.cpp's already-validated "nd_dp_skip" 1:1 --
     transcribed here as the literal GAMESOURCE boolean instead of calling
     that helper, since it is itself just two IsClass checks + raw field
     reads, not something worth a black-box call. ktBoss=0, dsTerron=2
     (confirmed by nd_dp_skip's own body: KlingType=0 and DominatorSeries=2). }
  TraceStageStar := 13;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(75);{$ENDIF}
    for entryIndex := 0 to entryCount - 1 do
    begin
{$IFDEF SCOV}SCov(76);{$ENDIF}
      sh := TShip(Star.Ships[entryIndex]);
      if sh.Order = 6 {soFollowShip} then
      begin
{$IFDEF SCOV}SCov(77);{$ENDIF}
        sh.RepulsionPositionX := sh.PositionX;
        sh.RepulsionPositionY := sh.PositionY;
      end;
    end;
    for pathStep := 1 to count - 1 do
    begin
{$IFDEF SCOV}SCov(78);{$ENDIF}
      for entryIndex := 0 to entryCount - 1 do
      begin
{$IFDEF SCOV}SCov(79);{$ENDIF}
        sh := TShip(Star.Ships[entryIndex]);
        if (sh.Order in [1, 6] {soMove, soFollowShip})
           and (not ((EngineIsClass(sh, TTranclucatorClassRef) and (PByte(PtrUInt(sh) + $4DC)^ <> 0))
                     or (EngineIsClass(sh, TKlingClassRef)
                         and (PByte(PtrUInt(EngineAsClass(sh, TKlingClassRef)) + $4D0)^ = 0)
                         and (PByte(PtrUInt(EngineAsClass(sh, TKlingClassRef)) + $4D1)^ = 2)))) then
        begin
{$IFDEF SCOV}SCov(80);{$ENDIF}
          workScale := sh.MovementSpeed;
          if StasisModEnabled and (GetPlayer <> sh) then workScale := 0.0;
          distance := PointDistanceSquared_Vec(MakeVec2(sh.RepulsionPositionX, sh.RepulsionPositionY),
                                                MakeVec2(sh.OrderDestinationX, sh.OrderDestinationY));
          if distance <> 0.0 then
          begin
{$IFDEF SCOV}SCov(81);{$ENDIF}
            if Sqr(workScale) >= distance then
            begin
{$IFDEF SCOV}SCov(82);{$ENDIF}
              sh.RepulsionPositionX := sh.OrderDestinationX;
              sh.RepulsionPositionY := sh.OrderDestinationY;
            end
            else
            begin
{$IFDEF SCOV}SCov(83);{$ENDIF}
              distance := 1.0 / Sqrt(distance) * workScale;
              sh.RepulsionPositionX := (sh.OrderDestinationX - sh.RepulsionPositionX) * distance + sh.RepulsionPositionX;
              sh.RepulsionPositionY := (sh.OrderDestinationY - sh.RepulsionPositionY) * distance + sh.RepulsionPositionY;
            end;
            if not StasisModEnabled then sh.RepelFollowingShips;
          end;
        end;
      end;
    end;
    for entryIndex := 0 to entryCount - 1 do
    begin
{$IFDEF SCOV}SCov(84);{$ENDIF}
      sh := TShip(Star.Ships[entryIndex]);
      if (sh.Order = 6 {soFollowShip})
         and (not ((EngineIsClass(sh, TTranclucatorClassRef) and (PByte(PtrUInt(sh) + $4DC)^ <> 0))
                   or (EngineIsClass(sh, TKlingClassRef)
                       and (PByte(PtrUInt(EngineAsClass(sh, TKlingClassRef)) + $4D0)^ = 0)
                       and (PByte(PtrUInt(EngineAsClass(sh, TKlingClassRef)) + $4D1)^ = 2)))) then
      begin
{$IFDEF SCOV}SCov(85);{$ENDIF}
        sh.OrderDestinationX := sh.RepulsionPositionX;
        sh.OrderDestinationY := sh.RepulsionPositionY;
      end;
    end;
  end;

  { -- Stage 14 (aGalaxy.pas:15145-15174) -- ported in full. ------------------
     For every soFollowShip ship: if it has drifted outside Star.SafeRadius
     while its OrderDestination is still inside, re-aim OrderDestination at
     the circle-boundary crossing point (RayIntersectsOriginCircle + ArcTan2
     + Heading<->Radians conversions, all copied verbatim from
     aMyFunction.pas -- pure geometry, no engine calls needed); then
     unconditionally rebuild the move path. -------------------------------- }
  TraceStageStar := 14;
  count := Star.Ships.Count;
  for i := 0 to count - 1 do
  begin
{$IFDEF SCOV}SCov(86);{$ENDIF}
    sh := TShip(Star.Ships[i]);
    if sh.Order = 6 {soFollowShip} then
    begin
{$IFDEF SCOV}SCov(87);{$ENDIF}
      if (Sqr(sh.PositionX) + Sqr(sh.PositionY) > Sqr(Star.SafeRadius))
         and (Sqr(sh.OrderDestinationX) + Sqr(sh.OrderDestinationY) < Sqr(Star.SafeRadius)) then
      begin
{$IFDEF SCOV}SCov(88);{$ENDIF}
        RayIntersectsOriginCircle(MakeVec2(sh.PositionX, sh.PositionY),
                                   MakeVec2(sh.OrderDestinationX, sh.OrderDestinationY),
                                   posVec, Star.SafeRadius);
        { Engine-exact x87 evaluation (0x7C8AA8..): Single stores only where the exe stores
          to a Single/Double slot, Extended everywhere else; constants are the exe's own
          80-bit literals (2*Pi, 3.1415926/180, 0.1). }
        extDx := posVec.X - sh.OrderDestinationX;                 { Dist2: Single stores }
        extDy := posVec.Y - sh.OrderDestinationY;
        dDist := Sqrt(Extended(extDx) * extDx + Extended(extDy) * extDy);   { Dist2 returns a Double }
        workValue := dDist;
        extA := (Extended(workValue) * 360.0) / (ExtC(Ext2Pi) * Star.SafeRadius);
        dArg := extA;                                              { pushed as Double }
        if dArg > 180 then dArg := dArg - 360;
        dArg := ExtC(ExtRadPerDeg) * dArg;                         { HeadingDegreesToRadians -> Double }
        workScale := dArg;
        extA := posVec.X;
        extB := -Extended(posVec.Y);
        workValue := ArcTan2(extA, extB);                          { fpatan }
        if HeadingDifferenceDegrees(
             RadiansToHeadingDegrees(workValue),
             RadiansToHeadingDegrees(ArcTan2(sh.PositionX - posVec.X, -(sh.PositionY - posVec.Y)))
           ) < 0.0 then
          workValue := Extended(workValue) + workScale
        else
          workValue := Extended(workValue) - workScale;
        if gStarDigest and (gDigestLevel >= 2) then DigTraceS14(Star, sh, posVec, workValue, workScale);
        extA := Sin(Extended(workValue));
        extB := -Cos(Extended(workValue));
        sh.OrderDestinationX := extA * (ExtC(ExtTenth) + Star.SafeRadius);
        sh.OrderDestinationY := extB * (ExtC(ExtTenth) + Star.SafeRadius);
        if gStarDigest and (gDigestLevel >= 2) then DigTraceS14Out(sh);
      end;
      sh.RebuildMovePath;
    end;
  end;

  { -- Stage 15 (aGalaxy.pas:15176-15253) -- ported in full. -----------------
     Ranger squad hyperjump-departure synchronization: when a jumping
     TRanger's own movement path is about to run out before it reaches jump
     speed, every OTHER ranger in its squad (same PartnerShip leader) whose
     own path is in the same situation and isn't currently pathfinding for
     passengers gets its path cleared, possibly an extra turning/approach
     segment appended, then a hyperspace-transition segment appended, so
     the whole squad's ships jump out together instead of straggling.
     `(Ship as TRanger).PartnerShip` is literally TShip.PartnerShip (aShip.pas:
     208 declares it once, on TShip itself -- TRanger/TNormalShip add no
     shadowing field, verified by grep, no new offset needed).
     MovementPath node layout (already used in Stage 11 for ActiveTail):
     MovementPath object +0x4 = ActiveHead, +0x8 = ActiveTail (both node
     pointers); node +0x8/+0xC = node.Position.X/Y. --------------------- }
  TraceStageStar := 15;
  count := Star.Ships.Count;
  for i := 0 to count - 1 do
  begin
{$IFDEF SCOV}SCov(89);{$ENDIF}
    sh := TShip(Star.Ships[i]);
    if (sh.Order = 3 {soJump}) and (sh.TypeId = 1 {stRanger}) then
    begin
{$IFDEF SCOV}SCov(90);{$ENDIF}
      pt := PPointer(PtrUInt(sh.MovementPath) + $04)^;      { ActiveHead }
      if pt <> nil then
      begin
{$IFDEF SCOV}SCov(91);{$ENDIF}
        if Sqr(sh.Speed + 100) <
           PointDistanceSquared_Vec(
             MakeVec2(PSingle(PtrUInt(pt) + $08)^, PSingle(PtrUInt(pt) + $0C)^),
             MakeVec2(PSingle(PtrUInt(PPointer(PtrUInt(sh.MovementPath) + $08)^) + $08)^,
                      PSingle(PtrUInt(PPointer(PtrUInt(sh.MovementPath) + $08)^) + $0C)^)) then
        begin
{$IFDEF SCOV}SCov(92);{$ENDIF}
          groupLeader := TShip(sh.PartnerShip);
          if groupLeader = nil then groupLeader := sh;
          for entryIndex := 0 to count - 1 do
          begin
{$IFDEF SCOV}SCov(93);{$ENDIF}
            ownerShip := TShip(Star.Ships[entryIndex]);
            if (ownerShip.Order = 3 {soJump}) and (Pointer(ownerShip.OrderTarget) = Pointer(sh.OrderTarget))
               and (ownerShip.TypeId = 1 {stRanger}) and (sh <> ownerShip) then
            begin
{$IFDEF SCOV}SCov(94);{$ENDIF}
              if (Pointer(ownerShip.PartnerShip) = Pointer(groupLeader)) or (Pointer(ownerShip) = Pointer(groupLeader)) then
              begin
{$IFDEF SCOV}SCov(95);{$ENDIF}
                pt := PPointer(PtrUInt(ownerShip.MovementPath) + $04)^;    { OwnerShip ActiveHead }
                if (pt = nil) or
                   (Sqr(ownerShip.Speed + 100) >=
                    PointDistanceSquared_Vec(
                      MakeVec2(PSingle(PtrUInt(pt) + $08)^, PSingle(PtrUInt(pt) + $0C)^),
                      MakeVec2(PSingle(PtrUInt(PPointer(PtrUInt(ownerShip.MovementPath) + $08)^) + $08)^,
                               PSingle(PtrUInt(PPointer(PtrUInt(ownerShip.MovementPath) + $08)^) + $0C)^))) then
                begin
{$IFDEF SCOV}SCov(96);{$ENDIF}
                  if ((ownerShip.PickupTargets = nil) or (ownerShip.PickupTargets.Count <= 0))
                     and (PointDistanceSquared_Vec(MakeVec2(sh.PositionX, sh.PositionY),
                                                    MakeVec2(ownerShip.PositionX, ownerShip.PositionY)) <= 640000.0) then
                  begin
{$IFDEF SCOV}SCov(97);{$ENDIF}
                    angle := Abs(HeadingDifferenceDegrees(ownerShip.MovementDirection,
                                   RadiansToHeadingDegrees(ArcTan2(-sh.PositionX, sh.PositionY))));
                    if ((angle >= 90.0) and (ownerShip.Speed >= 200)) or (angle >= 175.0) then
                    begin
{$IFDEF SCOV}SCov(98);{$ENDIF}
                      ownerShip.ClearMovementPath;
                      if (angle < 175.0) and (ownerShip.Speed >= 200) and (ownerShip.CurrentStar = PlayerStar) then
                      begin
{$IFDEF SCOV}SCov(99);{$ENDIF}
                        distance := 1.0 / Sqrt(sh.PositionX * sh.PositionX + sh.PositionY * sh.PositionY);
                        posVec.X := sh.PositionX * distance * 10000.0 + ownerShip.PositionX;
                        posVec.Y := sh.PositionY * distance * 10000.0 + ownerShip.PositionY;
                        ownerShip.AppendTurningPath(posVec, False, BaseMovementStepsPerTurn);
                      end;
                      ownerShip.AppendHyperspaceTransitionPath(1.0);
                      pt := PPointer(PtrUInt(ownerShip.MovementPath) + $08)^;   { ActiveTail }
                      if pt <> nil then
                      begin
{$IFDEF SCOV}SCov(100);{$ENDIF}
                        ownerShip.OrderDestinationX := PSingle(PtrUInt(pt) + $08)^;
                        ownerShip.OrderDestinationY := PSingle(PtrUInt(pt) + $0C)^;
                      end
                      else
                      begin
{$IFDEF SCOV}SCov(101);{$ENDIF}
                        ownerShip.OrderDestinationX := ownerShip.PositionX;
                        ownerShip.OrderDestinationY := ownerShip.PositionY;
                      end;
                    end;
                  end;
                end;
              end;
            end;
          end;
        end;
      end;
    end;
  end;

  { -- Stage 16 (aGalaxy.pas:15255-15257) ------------------------------------ }
  TraceStageStar := 16;
  if PlayerStar = Star then Star.AvoidShipPathCollisions;

  { -- Stage 17 (aGalaxy.pas:15259-15286) -- ported in full. ------------------
     JumpGates film/effect objects. TJumpGateEntry layout (verified field-by-
     field against nextday.cpp's own address-only exploration of this exact
     sequence): +0=Gate +4=UsedThisTurn +8=GateFilmId +0xC=Effect
     +0x10=EffectFilmId. TObjectSE (Gate/Effect): +0x1C=Size.X,
     +0x24=Position(TVec2), VMT+0x28=GetAngle, VMT+0x30=GetText. ------------ }
  TraceStageStar := 17;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(102);{$ENDIF}
    entryCount := Galaxy.JumpGates.Count;
    for jumpGateIdx := 0 to entryCount - 1 do
    begin
{$IFDEF SCOV}SCov(103);{$ENDIF}
      pt := Galaxy.JumpGates[jumpGateIdx];
      PByte(PtrUInt(pt) + $04)^ := 1;                       { UsedThisTurn := True }
      gatePtr := PPointer(PtrUInt(pt))^;                    { Gate }
      objectFilm := FilmAddObject(0, gatePtr);
      PLongInt(PtrUInt(pt) + $08)^ := objectFilm;           { GateFilmId }
      FilmSetObjectPosition(stepIndex, objectFilm,
        MakeVec2(PSingle(PtrUInt(gatePtr) + $24)^, PSingle(PtrUInt(gatePtr) + $28)^));
      FilmSetObjectAngle(stepIndex, objectFilm, VCall(gatePtr, $28) and $FF);   { GetAngle: Byte }
      FilmSetGateSize(stepIndex, objectFilm, PLongInt(PtrUInt(gatePtr) + $1C)^);
      FilmSetGateState(stepIndex, objectFilm, 2);
      FilmCloseGate(stepIndex, objectFilm);
      FilmSetObjectTextVirt(stepIndex, objectFilm, gatePtr, $30);   { Gate.GetText: WideString (hidden Result in EDX) }
      FilmAttachObject(stepIndex, objectFilm);
      effectPtr := PPointer(PtrUInt(pt) + $0C)^;
      if (effectPtr <> nil) and IsAttachedToSpace(effectPtr) then
      begin
{$IFDEF SCOV}SCov(104);{$ENDIF}
        objectFilm := FilmAddObject(0, effectPtr);
        PLongInt(PtrUInt(pt) + $10)^ := objectFilm;         { EffectFilmId }
        FilmSetObjectPosition(stepIndex, objectFilm,
          MakeVec2(PSingle(PtrUInt(effectPtr) + $24)^, PSingle(PtrUInt(effectPtr) + $28)^));
        FilmSetObjectAngle(stepIndex, objectFilm, VCall(effectPtr, $28) and $FF);   { GetAngle: Byte }
        FilmSetGateSize(stepIndex, objectFilm, PLongInt(PtrUInt(effectPtr) + $1C)^);
        FilmAttachObject(stepIndex, objectFilm);
      end;
    end;
  end;

  { -- Stage 18 (aGalaxy.pas:15288-15317) -- ported in full. ------------------
     Holes film objects. THole layout: +4=Id +8=Star1 +0xC=Position1(TVec2)
     +0x14=Star2 +0x18=Position2(TVec2) +0x20=CreatedTurn +0x28=Graphic
     +0x2C=FilmObjectId. -------------------------------------------------- }
  TraceStageStar := 18;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(105);{$ENDIF}
    entryCount := Galaxy.Holes.Count;
    for holeIdx := 0 to entryCount - 1 do
    begin
{$IFDEF SCOV}SCov(106);{$ENDIF}
      pt := Galaxy.Holes[holeIdx];
      if PPointer(PtrUInt(pt) + $08)^ = Pointer(Star) then
        holePos := MakeVec2(PSingle(PtrUInt(pt) + $0C)^, PSingle(PtrUInt(pt) + $10)^)
      else if PPointer(PtrUInt(pt) + $14)^ = Pointer(Star) then
        holePos := MakeVec2(PSingle(PtrUInt(pt) + $18)^, PSingle(PtrUInt(pt) + $1C)^)
      else
        Continue;
      objectFilm := FilmAddObject(PLongInt(PtrUInt(pt) + $04)^, PPointer(PtrUInt(pt) + $28)^);
      PLongInt(PtrUInt(pt) + $2C)^ := objectFilm;           { FilmObjectId }
      FilmSetObjectPosition(stepIndex, objectFilm, holePos);
      if Galaxy.CurrentTurn = PLongInt(PtrUInt(pt) + $20)^ then
        FilmSetHoleState(stepIndex, objectFilm, 1)
      else
        FilmSetHoleState(stepIndex, objectFilm, 0);
      FilmAttachObject(stepIndex, objectFilm);
    end;
  end;

  { -- Stage 19 (aGalaxy.pas:15319-15324) ------------------------------------
     Planet.InitializeFilmState(StepIndex, RecordFilm) for every planet.
     NOT RecordFilm-gated at the call site (the callee itself branches
     internally on the RecordFilm byte) -- ported in full. StepIndex is
     always 0 here (Stage 0 zeroed it; Stage 25 is the first
     place that advances it -- so this call always passes 0, matching old
     nextday.cpp's own "phase 0x13" which hardcodes the same EDX=0). ------- }
  TraceStageStar := 19;
  count := Star.Planets.Count;
  for i := 0 to count - 1 do
    TPlanet(Star.Planets[i]).InitializeFilmState(0, dl <> 0);

  { -- Stage 20 (aGalaxy.pas:15326-15331) ------------------------------------
     Asteroid.PrepareTurnMovement(StepIndex, RecordFilm) for every asteroid.
     Same StepIndex=0 reasoning as Stage 19; matches old nextday.cpp's own
     "phase 0x14". ----------------------------------------------------------- }
  TraceStageStar := 20;
  count := Star.Asteroids.Count;
  for i := 0 to count - 1 do
    AsteroidPrepareTurnMovement(Star.Asteroids[i], 0, dl <> 0);

  { -- Stage 21 (aGalaxy.pas:15333-15348) ------------------------------------ }
  TraceStageStar := 21;
  for i := 0 to Star.Ships.Count - 1 do
  begin
{$IFDEF SCOV}SCov(107);{$ENDIF}
    sh := TShip(Star.Ships[i]);
    if (not StasisModEnabled) or (GetPlayer = sh) then
    begin
{$IFDEF SCOV}SCov(108);{$ENDIF}
      if sh.GetHull.InterceptorsEnabled <> 0 then sh.LaunchInterceptors;
      sh.GetHull.InterceptorTarget := nil;
      if sh.AfterburnerActive <> 0 then
        if sh.IsEquipmentUsable(sh.GetEngine) and (sh.GetSlotCount(9 {sskAfterburner}) > 0) then
          sh.ApplyAfterburnerItemDegradation;
    end;
  end;

  { -- Stage 22 (aGalaxy.pas:15350-15352) ------------------------------------ }
  TraceStageStar := 22;
  for i := 0 to Star.Ships.Count - 1 do
    TShip(Star.Ships[i]).PrepareTurnMovement(stepIndex, recordFilm);

  { -- Stage 23 (aGalaxy.pas:15354-15359) ------------------------------------
     TMissile.PrepareTurnMovement(StepIndex,RecordFilm,False): the trailing
     False always compiles to a literal 0 stack push (old nextday.cpp's own
     "TMissile_FirstFrameInit" naked thunk, already validated). ------------- }
  TraceStageStar := 23;
  for i := 0 to Star.Missiles.Count - 1 do
  begin
{$IFDEF SCOV}SCov(109);{$ENDIF}
    missile := Star.Missiles[i];
    nd_missile_prepare(missile, Ord(recordFilm), stepIndex);
  end;

  { -- Stage 24 (aGalaxy.pas:15361-15372) -- ported in full (film-only). ----- }
  TraceStageStar := 24;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(110);{$ENDIF}
    count := Star.Items.Count;
    for i := 0 to count - 1 do
    begin
{$IFDEF SCOV}SCov(111);{$ENDIF}
      itemPtr := Star.Items[i];
      effectFilm := FilmAddObject(PLongInt(PtrUInt(itemPtr) + $08)^, ItemGetGraphObject(itemPtr));
      PLongInt(PtrUInt(itemPtr) + $28)^ := effectFilm;              { Item.FilmObject }
      FilmSetObjectPosition(stepIndex, effectFilm,
        MakeVec2(PSingle(PtrUInt(itemPtr) + $10)^, PSingle(PtrUInt(itemPtr) + $14)^));
      FilmAttachObject(stepIndex, effectFilm);
    end;
  end;

{$IFDEF STAR_OPT}
  { -- Stage 25 (aGalaxy.pas:15374-15396) ------------------------------------ }
  TraceStageStar := 25;
{$ELSE}
  { -- Stage 25 (aGalaxy.pas:15374-15378) ------------------------------------ }
  TraceStageStar := 25;
{$ENDIF}
  count := Star.MovementStepCount;
{$IFDEF STAR_OPT}
  { Class-A opt: count is invariant for the whole subtick loop below (it is
    a local snapshot, never reassigned inside the loop) -- the div/shr forms
    derived from it were being recomputed on every one of the loop's up-to-
    ~50 iterations in the baseline port; compute each exactly once here. }
  countDiv5 := count div 5;
  countDiv9 := count div 9;
  countDiv11 := count div 11;
  countShr2 := LongWord(count) shr 2;
  countShr3 := LongWord(count) shr 3;
{$ENDIF}
  FilmAdvanceObjects(stepIndex);
  Inc(stepIndex);
  Star.CurrentStepIndex := stepIndex;

  { -- Stage 26 (aGalaxy.pas:15380-15396) -- ported in full (film-only).
     PlayerFilmPath rebuild: hide (nil) if no combat happened, or the player's
     path-tail is already within braking distance, or the player is landing
     with its film-alpha fade already running; otherwise start a fresh SPath
     anchored at the player's current position. --------------------------- }
  TraceStageStar := 26;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(112);{$ENDIF}
    player := GetPlayer;
    pt := PPointer(PtrUInt(player.MovementPath) + $08)^;            { ActiveTail }
    if (Star.PlayerCombatOccurred = 0)
       or ((pt <> nil) and not (Sqr(player.Speed) + 100 >= PointDistanceSquared_Vec(
             MakeVec2(player.PositionX, player.PositionY),
             MakeVec2(PSingle(PtrUInt(pt) + $08)^, PSingle(PtrUInt(pt) + $0C)^))))
       or ((player.Order = 2 {soLand}) and (player.FilmAlphaStep <> 0.0)) then
      Star.PlayerFilmPath := nil
    else
    begin
{$IFDEF SCOV}SCov(113);{$ENDIF}
      spath := TSPathCreate;
      Star.PlayerFilmPath := spath;
      SPathAppendWaypoint(spath, MakeVec2(player.PositionX, player.PositionY), stepIndex);
    end;
  end;

  { -- Stage 27 (aGalaxy.pas:15398-15420) -- ported in full. -----------------
     Sweep Items outside Self.DamageRadius (destroyed by the star's own
     radiation/edge), clearing references and (film-only) spawning a
     "Weapon.NoGraph" hit effect before freeing each one. ------------------ }
  TraceStageStar := 27;
  i := 0;
  while Star.Items.Count > i do
  begin
{$IFDEF SCOV}SCov(114);{$ENDIF}
    itemPtr := Star.Items[i];
    if Sqr(Star.DamageRadius) > Sqr(PSingle(PtrUInt(itemPtr) + $10)^) + Sqr(PSingle(PtrUInt(itemPtr) + $14)^) then
    begin
{$IFDEF SCOV}SCov(115);{$ENDIF}
      Star.ClearItemReferences(itemPtr);
      if recordFilm then
      begin
{$IFDEF SCOV}SCov(116);{$ENDIF}
        effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
        FilmSetWeaponEndpoints(stepIndex, effectFilm, 0, PLongInt(PtrUInt(itemPtr) + $28)^);
        FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, True, True);
        FilmAttachObject(stepIndex, effectFilm);
        ReleaseSpaceObject(Pointer(PtrUInt(itemPtr) + $04));        { &Item.GraphObject }
        Star.PendingFilmObjectRemovals.Add(Pointer(PLongInt(PtrUInt(itemPtr) + $28)^));
      end;
      Star.Items.Delete(i);
      ObjectFree(itemPtr);
    end
    else
      Inc(i);
  end;

  { -- Stage 28 (aGalaxy.pas:15422-15445) ------------------------------------
     Find the single nearest ship+pickup-target pair across the star (used by
     Stage 2975's cargo-hook pull); also demotes ships whose cargo hook was
     stowed/removed since they queued a pickup. ---------------------------- }
  TraceStageStar := 28;
  nearestShip := nil;
  nearestItem := nil;
  workValue := 1.0e20;
  for i := 0 to Star.Ships.Count - 1 do
  begin
{$IFDEF SCOV}SCov(117);{$ENDIF}
    sh := TShip(Star.Ships[i]);
    if sh.PickupTargets <> nil then
    begin
{$IFDEF SCOV}SCov(118);{$ENDIF}
      if sh.GetCargoHook = nil then
        sh.ClearPickupTargets
      else
      begin
{$IFDEF SCOV}SCov(119);{$ENDIF}
        itemPtr := sh.PickupTargets[0];
        workScale := PointDistanceSquared_Vec(
          MakeVec2(sh.PositionX, sh.PositionY),
          MakeVec2(PSingle(PtrUInt(itemPtr) + $10)^, PSingle(PtrUInt(itemPtr) + $14)^));
        if workScale < workValue then
        begin
{$IFDEF SCOV}SCov(120);{$ENDIF}
          workValue := workScale;
          nearestShip := sh;
          nearestItem := itemPtr;
        end;
      end;
    end;
  end;

  { -- Stage 29 (aGalaxy.pas:15447-17281) -- missile impacts + player-star
     combat resolution. By far the largest stage (~1835 source lines); ported
     sub-stage by sub-stage (2900, 2901, 2902, 2903, ... matching the source's
     OWN nested `Stage := 29xx` counters exactly, confirmed identical to the
     compiled binary's SEH stage-tracking slot). ---------------------------- }
  TraceStageStar := 29;
  Star.PlayerCombatOccurred := 0;
  for pathStep := 0 to count - 1 do
  begin
{$IFDEF SCOV}SCov(121);{$ENDIF}
    entryIndex := 0;
    { -- Stage 2900 (aGalaxy.pas:15452-15462) -- per-missile dispatch loop
       head: skip missiles already queued for destruction. --------------- }
    TraceStageStar := 2900;
    if not StasisModEnabled then
    begin
{$IFDEF SCOV}SCov(122);{$ENDIF}
      while Star.Missiles.Count > entryIndex do
      begin
{$IFDEF SCOV}SCov(123);{$ENDIF}
        missile := Star.Missiles[entryIndex];
        if TMissile(missile).DestroyQueued <> 0 then
        begin
{$IFDEF SCOV}SCov(124);{$ENDIF}
          Inc(entryIndex);
          Continue;
        end;

        { -- Stage 2901 (aGalaxy.pas:15463-15469) -------------------------- }
        TraceStageStar := 2901;
        hitTarget := Pointer(MissileStepDay(missile, Ord(recordFilm), stepIndex));
        if hitTarget = nil then
        begin
{$IFDEF SCOV}SCov(125);{$ENDIF}
          Inc(entryIndex);
          Continue;
        end;

        { -- Stage 2902 (aGalaxy.pas:15471-15521) -- TGoods "natural pickup"
           branch: player flying through a natural (non-dropped) resource
           patch. ------------------------------------------------------- }
        TraceStageStar := 2902;
        if (Pointer(GetPlayer) = Pointer(TMissile(missile).OwnerShip))
           and EngineIsClass(hitTarget, TGoodsClassRef)
           and (TGoods(EngineAsClass(hitTarget, TGoodsClassRef)).NaturalFlag <> 0)
        then
        begin
{$IFDEF SCOV}SCov(126);{$ENDIF}
          itemPtr := hitTarget;
          if GetPlayer.ScriptItemsAct(satOnMissileHittingObject, itemPtr, missile, 1) = 0 then
          begin
{$IFDEF SCOV}SCov(127);{$ENDIF}
            Inc(entryIndex);
            Continue;
          end;
          if recordFilm then
          begin
{$IFDEF SCOV}SCov(128);{$ENDIF}
            weaponInfo := MissileGetWeaponInfo(missile);
            effectFilm := CreateFilmEffect(
                PWeaponInfo(weaponInfo)^.AreaSE,
                MissileGetShotVisual(missile));
            FilmSetObjectPosition(stepIndex, effectFilm,
                MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
            FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, False, True);
            FilmAttachObject(stepIndex, effectFilm);
            FilmDetachObject(stepIndex, TMissile(missile).FilmObject);
            Star.PendingFilmObjectRemovals.Add(Pointer(TMissile(missile).FilmObject));
            ReleaseSpaceObject(@TMissile(missile).Graphic);
            FilmDetachObject(stepIndex, TItem(itemPtr).FilmObject);
          end;
          Star.ClearItemReferences(itemPtr);
          qty := TGoods(itemPtr).Quantity;
          if qty >= 5 then
          begin
{$IFDEF SCOV}SCov(129);{$ENDIF}
            weaponInfo := MissileGetWeaponInfo(missile);
            Star.DropMinerals(
                Trunc(qty * 0.8 / PWeaponInfo(weaponInfo)^.MiningFactor),
                MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY),
                Star.GenerationSeed * LongWord(TItem(itemPtr).Id));
          end;
          { GAMESOURCE also reads `Point := Item.Position` here; the value is
            never used afterward (confirmed dead in both the Delphi source and
            the disasm -- v489/v490 assigned, never read again), so it is
            provably a no-op and is not transcribed as a store. }
          if recordFilm then
          begin
{$IFDEF SCOV}SCov(130);{$ENDIF}
            Star.PendingFilmObjectRemovals.Add(Pointer(TItem(itemPtr).FilmObject));
            ReleaseSpaceObject(@TItem(itemPtr).GraphObject);
          end;
          Star.Items.Delete(Star.Items.IndexOf(itemPtr));
          ObjectFree(itemPtr);
          { NB: GAMESOURCE has NO `Continue`/`Inc(EntryIndex)` at the end of
            this branch -- it falls through to the elseif chain's SHARED tail
            (Stage 29098, aGalaxy.pas:15884-15885: unconditional Missile.Free
            -- confirmed via disasm, this branch jumps straight to it and
            skips the TShip-only Stage-29097 DrainedDamage check entirely).
            `Missile.Free` self-unlinks from `Star.Missiles` (confirmed: no
            branch anywhere calls `Star.Missiles.Delete`, yet the enclosing
            `while Star.Missiles.Count > entryIndex` loop still terminates)
            -- so `entryIndex` is deliberately NOT incremented here. }
          ObjectFree(missile);
        end

        { -- Stage 2903 (aGalaxy.pas:15522-15592) -- generic TItem hit branch
           (also reached for a TGoods that failed the natural-pickup test
           above, since TGoods is-a TItem -- see the file-level note on
           branch-merging by result). Runs the item's script/config
           action-code hooks, then shows a hit effect. ---------------------- }
        else if EngineIsClass(hitTarget, TItemClassRef) then
        begin
{$IFDEF SCOV}SCov(131);{$ENDIF}
          TraceStageStar := 2903;
          itemPtr := EngineAsClass(hitTarget, TItemClassRef);
          if (TMissile(missile).OwnerShip <> nil)
             and (TShip(TMissile(missile).OwnerShip).ScriptItemsAct(
                    satOnMissileHittingObject, itemPtr, missile, 1) = 0) then
          begin
{$IFDEF SCOV}SCov(132);{$ENDIF}
            Inc(entryIndex);
            Continue;
          end;

          actionResult := 0;
          if TItem(itemPtr).DestroyFlag = 0 then
            TItem(itemPtr).DestroyFlag := 1;
          if TItem(itemPtr).ScriptItem <> nil then
            actionResult := nd_RunActionCode(
                TItem(itemPtr).ScriptItem, satOnItemHit,
                Pointer(TMissile(missile).OwnerShip), missile, Star, actionResult);
          if EngineIsClass(itemPtr, TEquipmentWithActCodeClassRef) then
            actionResult := nd_RunItemConfigActionCode(
                itemPtr, satOnItemHit,
                Pointer(TMissile(missile).OwnerShip), missile, Star, actionResult);

          if (TItem(itemPtr).DestroyFlag < 0)
             and (TMissile(missile).Target <> itemPtr) then
          begin
{$IFDEF SCOV}SCov(133);{$ENDIF}
            Inc(entryIndex);
            Inc(TItem(itemPtr).DestroyFlag);
            Continue;
          end;

          if recordFilm then
          begin
{$IFDEF SCOV}SCov(134);{$ENDIF}
            weaponInfo := MissileGetWeaponInfo(missile);
            effectFilm := CreateFilmEffect(
                PWeaponInfo(weaponInfo)^.AreaSE, MissileGetShotVisual(missile));
            FilmSetObjectPosition(stepIndex, effectFilm,
                MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
            FilmSetWeaponHit(stepIndex, effectFilm, 0, 0,
                (TItem(itemPtr).ItemType = t_ArtefactBomb) and (TItem(itemPtr).DestroyFlag >= 0),
                True);
            if ((TItem(itemPtr).ItemType = t_ArtefactBomb)
                or (EngineIsClass(itemPtr, TCisternClassRef)
                    and (TCistern(EngineAsClass(itemPtr, TCisternClassRef)).Fuel > 0)))
               and (TItem(itemPtr).DestroyFlag > 0) then
              FilmSetDestructionEffect(stepIndex, effectFilm, 1);
            FilmAttachObject(stepIndex, effectFilm);
            FilmDetachObject(stepIndex, TMissile(missile).FilmObject);
            Star.PendingFilmObjectRemovals.Add(Pointer(TMissile(missile).FilmObject));
            ReleaseSpaceObject(@TMissile(missile).Graphic);
          end;

          { -- Stage 2904 (aGalaxy.pas:15593-15606) --------------------------- }
          TraceStageStar := 2904;
          if TItem(itemPtr).DestroyFlag >= 0 then
          begin
{$IFDEF SCOV}SCov(135);{$ENDIF}
            if recordFilm then
              FilmDetachObject(stepIndex, TItem(itemPtr).FilmObject);
            movingDropCount := Star.MovingDropItems.Count;
            for movingDropIdx := 0 to movingDropCount - 1 do
            begin
{$IFDEF SCOV}SCov(136);{$ENDIF}
              movingDropPtr := Star.MovingDropItems[movingDropIdx];
              if PPointer(movingDropPtr)^ = itemPtr then               { MovingDrop^.Payload }
                PPointer(movingDropPtr)^ := nil;
            end;
            Star.ClearItemReferences(itemPtr);
          end;

          { -- Stage 2905 (aGalaxy.pas:15607-15693) -- ArtefactBomb / leaking
             TCistern / script-flagged item explodes: per-ship blast damage
             plus a chain-reaction roll against every other item in range;
             otherwise a lone "ExampleAsteroid" TUselessItem drops a small,
             seeded mineral reward. --------------------------------------- }
          TraceStageStar := 2905;
          if (TItem(itemPtr).ItemType = t_ArtefactBomb)
             or (EngineIsClass(itemPtr, TCisternClassRef)
                 and (TCistern(EngineAsClass(itemPtr, TCisternClassRef)).Fuel > 0))
             or (actionResult <> 0) then
          begin
{$IFDEF SCOV}SCov(137);{$ENDIF}
            shipCount := Star.Ships.Count;
            for shipIdx := 0 to shipCount - 1 do
            begin
{$IFDEF SCOV}SCov(138);{$ENDIF}
              shipPtr := TShip(Star.Ships[shipIdx]);
              if shipPtr.InNormalSpace and (not shipPtr.IsHullDestroyed)
                 and ((GetPlayer <> shipPtr)
                      or ((Galaxy.GodModEnabled <> 1) and (Galaxy.SpecialSimulationMode = 0))) then
              begin
{$IFDEF SCOV}SCov(139);{$ENDIF}
                distSq := PointDistanceSquared_Vec(
                    MakeVec2(shipPtr.PositionX, shipPtr.PositionY),
                    MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
                if ItemExplosionRadiusSquared >= distSq then
                begin
{$IFDEF SCOV}SCov(140);{$ENDIF}
                  damage := LongInt(nd_ApplyExplosionDamage(
                      shipPtr, Pointer(TMissile(missile).OwnerShip), itemPtr, actionResult, missile));
                  if shipPtr.IsHullDestroyed and (GetPlayer <> nil)
                     and (TItem(itemPtr).ItemType = t_ArtefactBomb)
                     and (Pointer(GetPlayer) = Pointer(TMissile(missile).OwnerShip)) then
                    Inc(TPlayer(GetPlayer).BombKillsThisTurn);
                  damageColor := PackRgbBytes(255, 0, 0);
                  if recordFilm then
                  begin
{$IFDEF SCOV}SCov(141);{$ENDIF}
                    effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
                    FilmSetWeaponEndpoints(stepIndex, effectFilm,
                        shipPtr.FilmObject, shipPtr.FilmObject);
                    FilmSetWeaponHit(stepIndex, effectFilm, damageColor, damage,
                        shipPtr.IsHullDestroyed, True);
                    FilmAttachObject(stepIndex, effectFilm);
                  end;
                end;
              end;
            end;
            otherItemCount := Star.Items.Count;
            for otherItemIdx := 0 to otherItemCount - 1 do
            begin
{$IFDEF SCOV}SCov(142);{$ENDIF}
              otherItemPtr := Star.Items[otherItemIdx];
              if otherItemPtr <> itemPtr then
              begin
{$IFDEF SCOV}SCov(143);{$ENDIF}
                distSq := PointDistanceSquared_Vec(
                    MakeVec2(TItem(otherItemPtr).PositionX, TItem(otherItemPtr).PositionY),
                    MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
                if ItemExplosionRadiusSquared >= distSq then
                begin
{$IFDEF SCOV}SCov(144);{$ENDIF}
                  chanceRoll := RandRangeState(1, 100, @Star.RandomState);
                  if (20.0 - 20.0 * distSq / ItemExplosionRadiusSquared) >= chanceRoll then
                  begin
{$IFDEF SCOV}SCov(145);{$ENDIF}
                    if TItem(otherItemPtr).DestroyFlag < 0 then
                      Inc(TItem(otherItemPtr).DestroyFlag)
                    else
                      Star.ReferencedItems.Add(otherItemPtr);
                  end;
                end;
              end;
            end;
          end
          else if EngineIsClass(itemPtr, TUselessItemClassRef)
                  and (TEquipment(itemPtr).ConfigBlockName = WideString('ExampleAsteroid')) then
          begin
{$IFDEF SCOV}SCov(146);{$ENDIF}
            qty := Rnd(20, 30, Star.GenerationSeed * LongWord(TItem(itemPtr).Id));
            Star.DropMinerals(
                qty,
                MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY),
                Star.GenerationSeed * LongWord(TItem(itemPtr).Id));
          end;
          { GAMESOURCE re-reads `Point := Item.Position` here too -- same
            provably-dead value as Stage 2902's, see the note above. }

          { -- Stage 2906 (aGalaxy.pas:15694-15714) --------------------------- }
          TraceStageStar := 2906;
          if TItem(itemPtr).DestroyFlag >= 0 then
          begin
{$IFDEF SCOV}SCov(147);{$ENDIF}
            if recordFilm then
            begin
{$IFDEF SCOV}SCov(148);{$ENDIF}
              Star.PendingFilmObjectRemovals.Add(Pointer(TItem(itemPtr).FilmObject));
              ReleaseSpaceObject(@TItem(itemPtr).GraphObject);
            end;
            Star.Items.Delete(Star.Items.IndexOf(itemPtr));
            ObjectFree(itemPtr);
          end
          else
            Inc(TItem(itemPtr).DestroyFlag);
          { NB: both sub-branches fall through to the shared Stage-29098 tail
            (unconditional Missile.Free, entryIndex NOT incremented) -- see
            the note at the end of the Stage 2902 branch above. }
          ObjectFree(missile);
        end

        { -- Stage 2907-2908 (aGalaxy.pas:15714-15756) -- TAsteroid hit branch:
           hit effect, mineral drop scaled by the weapon's MiningFactor, a
           player-specific reward roll, then the asteroid respawns in place
           (it is never destroyed/freed, unlike TItem). -------------------- }
        else if EngineIsClass(hitTarget, TAsteroidClassRef) then
        begin
{$IFDEF SCOV}SCov(149);{$ENDIF}
          TraceStageStar := 2907;
          asteroidPtr := EngineAsClass(hitTarget, TAsteroidClassRef);
          if (TMissile(missile).OwnerShip <> nil)
             and (TShip(TMissile(missile).OwnerShip).ScriptItemsAct(
                    satOnMissileHittingObject, asteroidPtr, missile, 1) = 0) then
          begin
{$IFDEF SCOV}SCov(150);{$ENDIF}
            Inc(entryIndex);
            Continue;
          end;

          if recordFilm then
          begin
{$IFDEF SCOV}SCov(151);{$ENDIF}
            weaponInfo := MissileGetWeaponInfo(missile);
            effectFilm := CreateFilmEffect(
                PWeaponInfo(weaponInfo)^.AreaSE, MissileGetShotVisual(missile));
            FilmSetObjectPosition(stepIndex, effectFilm,
                MakeVec2(TAsteroid(asteroidPtr).PositionX, TAsteroid(asteroidPtr).PositionY));
            FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, False, True);
            FilmAttachObject(stepIndex, effectFilm);
            FilmDetachObject(stepIndex, TMissile(missile).FilmObject);
            Star.PendingFilmObjectRemovals.Add(Pointer(TMissile(missile).FilmObject));
            ReleaseSpaceObject(@TMissile(missile).Graphic);
          end;
          Star.ClearTargetReferences(asteroidPtr);

          { -- Stage 2908 (aGalaxy.pas:15746-15755) --------------------------- }
          TraceStageStar := 2908;
          weaponInfo := MissileGetWeaponInfo(missile);
          mineralValue := Star.DropMinerals(
              Trunc(TAsteroid(asteroidPtr).MineralCount / PWeaponInfo(weaponInfo)^.MiningFactor),
              MakeVec2(TAsteroid(asteroidPtr).PositionX, TAsteroid(asteroidPtr).PositionY),
              Star.GenerationSeed * LongWord(TAsteroid(asteroidPtr).Id));
          if Pointer(GetPlayer) = Pointer(TMissile(missile).OwnerShip) then
            Star.ProcessPlayerAsteroidKill(
                mineralValue,
                MakeVec2(TAsteroid(asteroidPtr).PositionX, TAsteroid(asteroidPtr).PositionY),
                LongWord(TAsteroid(asteroidPtr).Id));
          AsteroidRespawn(asteroidPtr);
          { GAMESOURCE's trailing `Point := Asteroid.Position` is the same
            provably-dead store noted at Stage 2902/2906. }
          { NB: falls through to the shared Stage-29098 tail, same as the
            TItem branch above. }
          ObjectFree(missile);
        end

        { -- Stage 29090-29097 (aGalaxy.pas:15760-15880) -- TShip hit branch:
           direct-hit damage roll, then (torpedo/missile shot types only) an
           area-splash pass over every other ship in radius, then (if any
           damage was drained by a leech weapon) a leech-effect visual on
           the firing ship. All of it is skipped if the target ship was
           already destroyed by an earlier iteration this turn -- but the
           missile is freed either way (Stage 29098, unconditional). ----- }
        else if EngineIsClass(hitTarget, TShipClassRef) then
        begin
{$IFDEF SCOV}SCov(152);{$ENDIF}
          TraceStageStar := 29090;
          hitShipPtr := TShip(hitTarget);
          if not hitShipPtr.IsHullDestroyed then
          begin
{$IFDEF SCOV}SCov(153);{$ENDIF}
            if Pointer(GetPlayer) = Pointer(hitShipPtr) then
              Star.PlayerCombatOccurred := 1;

            drainedDamage := 0;
            damage := nd_ApplyMissileHit(hitShipPtr, missile, @damageColor, @hitFlags);
            if (hitFlags and $20 <> 0) and (damage > 0) then
              drainedDamage := drainedDamage + damage;
            if recordFilm then
            begin
{$IFDEF SCOV}SCov(154);{$ENDIF}
              weaponInfo := MissileGetWeaponInfo(missile);
              effectFilm := CreateFilmEffect(
                  PWeaponInfo(weaponInfo)^.AreaSE, MissileGetShotVisual(missile));
              FilmSetObjectPosition(stepIndex, effectFilm,
                  MakeVec2(hitShipPtr.PositionX, hitShipPtr.PositionY));
              FilmSetWeaponEndpoints(stepIndex, effectFilm, 0, hitShipPtr.FilmObject);
              FilmSetWeaponHit(stepIndex, effectFilm, damageColor, damage,
                  hitShipPtr.IsHullDestroyed, True);
              FilmAttachObject(stepIndex, effectFilm);
              FilmDetachObject(stepIndex, TMissile(missile).FilmObject);
              Star.PendingFilmObjectRemovals.Add(Pointer(TMissile(missile).FilmObject));
              ReleaseSpaceObject(@TMissile(missile).Graphic);
            end;

            { -- Stage 29093-29096 -- torpedo/missile-only splash damage. -- }
            TraceStageStar := 29093;
            weaponInfo := MissileGetWeaponInfo(missile);
            if PWeaponInfo(weaponInfo)^.ShotType in [5, 6] then                     { wstTorpedo..wstMissile }
            begin
{$IFDEF SCOV}SCov(155);{$ENDIF}
              splashRadiusSq := nd_power(PWeaponInfo(weaponInfo)^.SecondaryDamageRadius, 2.0);
              shipCount := Star.Ships.Count;
              for shipIdx := 0 to shipCount - 1 do
              begin
{$IFDEF SCOV}SCov(156);{$ENDIF}
                shipPtr := TShip(Star.Ships[shipIdx]);
                if shipPtr.InNormalSpace and (not shipPtr.IsHullDestroyed)
                   and (Pointer(shipPtr) <> hitTarget) then
                begin
{$IFDEF SCOV}SCov(157);{$ENDIF}
                  distSq := PointDistanceSquared_Vec(
                      MakeVec2(hitShipPtr.PositionX, hitShipPtr.PositionY),
                      MakeVec2(shipPtr.PositionX, shipPtr.PositionY));
                  if distSq < splashRadiusSq then
                  begin
{$IFDEF SCOV}SCov(158);{$ENDIF}
                    damage := nd_ApplyMissileHit(shipPtr, missile, @damageColor, @hitFlags);
                    if (hitFlags and $20 <> 0) and (damage > 0) then
                      drainedDamage := drainedDamage + damage;
                    TShip(shipPtr).RefreshDerivedStats(True);
                    if recordFilm then
                    begin
{$IFDEF SCOV}SCov(159);{$ENDIF}
                      effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
                      FilmSetWeaponEndpoints(stepIndex, effectFilm,
                          shipPtr.FilmObject, shipPtr.FilmObject);
                      FilmSetWeaponHit(stepIndex, effectFilm, damageColor, damage,
                          shipPtr.IsHullDestroyed, True);
                      FilmAttachObject(stepIndex, effectFilm);
                    end;
                  end;
                end;
              end;
            end;

            { -- Stage 29097 -- leech-weapon visual on the firing ship. ---- }
            TraceStageStar := 29097;
            if (drainedDamage > 0) and (TMissile(missile).OwnerShip <> nil)
               and (TMissile(missile).OwnerShip.InNormalSpace)
               and (Pointer(TMissile(missile).OwnerShip.CurrentStar)
                    = Pointer(Star)) then                                            { OwnerShip.CurrentStar = Self }
            begin
{$IFDEF SCOV}SCov(160);{$ENDIF}
              effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
              FilmSetWeaponEndpoints(stepIndex, effectFilm,
                  TMissile(missile).OwnerShip.FilmObject,
                  TMissile(missile).OwnerShip.FilmObject);
              if GetPlayer <> TMissile(missile).OwnerShip then
                FilmSetWeaponHit(stepIndex, effectFilm,
                    nd_owner_to_film_color(TMissile(missile).OwnerShip.OwnerId),
                    -drainedDamage, False, True)
              else
                FilmSetWeaponHit(stepIndex, effectFilm,
                    nd_owner_to_film_color(nd_race_to_owner(
                        TMissile(missile).OwnerShip.PilotRace)),
                    -drainedDamage, False, True);
              FilmAttachObject(stepIndex, effectFilm);
            end;
          end;
          { -- Stage 29098 -- unconditional, whether or not the ship was
             already destroyed (matches the disasm exactly: that path skips
             straight here too). ------------------------------------------ }
          TraceStageStar := 29098;
          ObjectFree(missile);
        end

        { -- No recognized target class (or nothing matched above) -- the
           missile is still freed unconditionally (Stage 29098 is reached
           from here too, confirmed via disasm: the `IsClass(Target,TShip)`
           failure case jumps straight to the same Missile.Free). --------- }
        else
        begin
{$IFDEF SCOV}SCov(161);{$ENDIF}
          ObjectFree(missile);
        end;
      end;
    end;

    { -- Stage 2910 opening (aGalaxy.pas:15888-15904) -- a second, simpler
       pass over Star.Missiles: frees any missile that was queued for
       destruction (by running out of range/fuel, expiring, etc. -- NOT by
       hitting something, which Stage 2900's loop above already handles)
       without ever having produced a Target this turn. ------------------- }
    TraceStageStar := 2910;
    entryIndex := 0;
    while Star.Missiles.Count > entryIndex do
    begin
{$IFDEF SCOV}SCov(162);{$ENDIF}
      missile := Star.Missiles[entryIndex];
      if TMissile(missile).DestroyQueued <> 0 then                 { Missile.DestroyQueued }
      begin
{$IFDEF SCOV}SCov(163);{$ENDIF}
        if recordFilm then
        begin
{$IFDEF SCOV}SCov(164);{$ENDIF}
          ReleaseSpaceObject(@TMissile(missile).Graphic);    { &Missile.Graphic }
          Star.PendingFilmObjectRemovals.Add(Pointer(TMissile(missile).FilmObject)); { Missile.FilmObject }
        end;
        ObjectFree(missile);
      end
      else
        Inc(entryIndex);
    end;

    { -- Stage 2910 remainder (aGalaxy.pas:15905-16121) -- once every 4
       simulation steps, sweep every asteroid: one too close to the star is
       simply destroyed; otherwise it either hits the nearest covering
       planet (spawning a scattered TGoods mineral-drop animation toward
       it) or, failing that, the nearest eligible ship in range (splash
       damage + its own, denser mineral scatter). Either way the asteroid
       then respawns. ------------------------------------------------------ }
    TraceStageStar := 29101;
    if (not StasisModEnabled) and (pathStep and 3 = 0) then
    begin
{$IFDEF SCOV}SCov(165);{$ENDIF}
      asteroidCount2910 := Star.Asteroids.Count;
      for asteroidIdx2910 := 0 to asteroidCount2910 - 1 do
      begin
{$IFDEF SCOV}SCov(166);{$ENDIF}
        TraceStageStar := 29102;
        asteroidPtr := Star.Asteroids[asteroidIdx2910];
        if Sqr(TAsteroid(asteroidPtr).PositionX) + Sqr(TAsteroid(asteroidPtr).PositionY)
            < Sqr(Star.Radius * 0.7) then
        begin
{$IFDEF SCOV}SCov(167);{$ENDIF}
          { -- too close to the star: destroyed outright. ----------------- }
          if recordFilm then
          begin
{$IFDEF SCOV}SCov(168);{$ENDIF}
            effectFilm := CreateFilmEffect(SWeaponAsteroid, 0);
            FilmSetObjectPosition(stepIndex, effectFilm,
                MakeVec2(TAsteroid(asteroidPtr).PositionX, TAsteroid(asteroidPtr).PositionY));
            FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, False, True);
            FilmAttachObject(stepIndex, effectFilm);
          end;
          TraceStageStar := 29103;
          Star.ClearTargetReferences(asteroidPtr);
          AsteroidRespawn(asteroidPtr);
        end
        else
        begin
{$IFDEF SCOV}SCov(169);{$ENDIF}
          { -- find the nearest planet whose GraphicRadius covers it. ----- }
          TraceStageStar := 29104;
          planetPtr := nil;
          planetCount := Star.Planets.Count;
          planetIdx := 0;
          if planetCount > 0 then
          begin
{$IFDEF SCOV}SCov(170);{$ENDIF}
            while planetIdx < planetCount do
            begin
{$IFDEF SCOV}SCov(171);{$ENDIF}
              planetPtr := Star.Planets[planetIdx];
              planetPos := PlanetGetPosition(planetPtr);
              if Sqr(TPlanet(planetPtr).GraphicRadius) >=
                  Sqr(planetPos.X - TAsteroid(asteroidPtr).PositionX)
                  + Sqr(planetPos.Y - TAsteroid(asteroidPtr).PositionY) then
                Break;
              Inc(planetIdx);
            end;
          end;

          if Star.Planets.Count > planetIdx then
          begin
{$IFDEF SCOV}SCov(172);{$ENDIF}
            { -- hits the planet: impact + a single scattered mineral drop. }
            TraceStageStar := 29105;
            PlanetHandleAsteroidImpact(planetPtr, asteroidPtr);
            if recordFilm then
            begin
{$IFDEF SCOV}SCov(173);{$ENDIF}
              effectFilm := CreateFilmEffect(SWeaponAsteroid, 0);
              FilmSetObjectPosition(stepIndex, effectFilm,
                  MakeVec2(TAsteroid(asteroidPtr).PositionX, TAsteroid(asteroidPtr).PositionY));
              FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, False, True);
              FilmAttachObject(stepIndex, effectFilm);
            end;
            if Star.Items.Count < 8 then
            begin
{$IFDEF SCOV}SCov(174);{$ENDIF}
              dropQty := Trunc(TAsteroid(asteroidPtr).MineralCount / 5.0);    { MineralCount/5.0 }
              goodsPtr := GoodsCreate;
              newDrop := nil;
              try
                goodsPtr := EngineAsClass(goodsPtr, TGoodsClassRef);
                nd_goods_init(goodsPtr, t_Minerals, dropQty);
                TGoods(goodsPtr).NaturalFlag := 1;                            { NaturalFlag := True }
                TItem(goodsPtr).PositionX := TAsteroid(asteroidPtr).PositionX;
                TItem(goodsPtr).PositionY := TAsteroid(asteroidPtr).PositionY;
                newDrop := AllocEC(SizeOf(TMovingDropItem));
                newDrop^.Payload := goodsPtr;
                newDrop^.SourceShipId := 0;
                newDrop^.InsertedIntoStar := 0;
                newDrop^.DeployTranclucator := 0;
                dropSeed := Star.GenerationSeed * LongWord(Galaxy.CurrentTurn)
                    * LongWord(TItem(goodsPtr).Id);              { * Item.Id }
                dropDistance := Rnd(50, 150, dropSeed);
                if (Pointer(PlayerStar) = Pointer(Star)) and (count - 20 < pathStep) then
                  dropDistance := 5.0;
                dropAngle := SeededRandomUnitFloat(dropSeed) * 1.2 - 0.6
                    + ArcTan2(
                        TAsteroid(asteroidPtr).PositionX - planetPos.X,
                        -(TAsteroid(asteroidPtr).PositionY - planetPos.Y));
                newDrop^.Destination.X := Sin(dropAngle) * dropDistance + TItem(goodsPtr).PositionX;
                newDrop^.Destination.Y := TItem(goodsPtr).PositionY - Cos(dropAngle) * dropDistance;
                Star.MovingDropItems.Add(newDrop);
                newDrop := nil;
                goodsPtr := nil;
              finally
                try
                  if newDrop <> nil then FreeEC(newDrop);
                finally
                  if goodsPtr <> nil then ObjectFree(goodsPtr);
                end;
              end;
            end;
            Star.ClearTargetReferences(asteroidPtr);
            AsteroidRespawn(asteroidPtr);
          end
          else
          begin
{$IFDEF SCOV}SCov(175);{$ENDIF}
            { -- no covering planet: find the nearest eligible ship. ------ }
            TraceStageStar := 29106;
            shipPtr := nil;
            shipCount := Star.Ships.Count;
            shipIdx := 0;
            if shipCount > 0 then
            begin
{$IFDEF SCOV}SCov(176);{$ENDIF}
              while shipIdx < shipCount do
              begin
{$IFDEF SCOV}SCov(177);{$ENDIF}
                shipPtr := TShip(Star.Ships[shipIdx]);
                if shipPtr.InNormalSpace and (not shipPtr.IsHullDestroyed)
                   and (PointDistanceSquared_Vec(
                          MakeVec2(TAsteroid(asteroidPtr).PositionX, TAsteroid(asteroidPtr).PositionY),
                          MakeVec2(shipPtr.PositionX, shipPtr.PositionY)) <= 2500.0)
                   and ((Pointer(GetPlayer) = Pointer(shipPtr))
                        or (shipPtr.ScriptShip = nil)
                        or ShipHasScriptStateText(shipPtr)) then
                  Break;
                Inc(shipIdx);
              end;
            end;
            if Star.Ships.Count <= shipIdx then Continue;

            TraceStageStar := 29107;
            shipDamage := nd_apply_asteroid_impact_damage(shipPtr, asteroidPtr, @shipDamageColor);
            if recordFilm then
            begin
{$IFDEF SCOV}SCov(178);{$ENDIF}
              effectFilm := CreateFilmEffect(SWeaponAsteroid, 0);
              FilmSetObjectPosition(stepIndex, effectFilm,
                  MakeVec2(TAsteroid(asteroidPtr).PositionX, TAsteroid(asteroidPtr).PositionY));
              FilmSetWeaponEndpoints(stepIndex, effectFilm, 0, shipPtr.FilmObject);
              FilmSetWeaponHit(stepIndex, effectFilm, shipDamageColor, shipDamage,
                  shipPtr.IsHullDestroyed, True);
              FilmAttachObject(stepIndex, effectFilm);
            end;

            { -- denser mineral scatter: several drops around the asteroid. }
            TraceStageStar := 29108;
            dropQty := Trunc(TAsteroid(asteroidPtr).MineralCount / 4.0);     { MineralCount/4.0 }
            dropAngle := HeadingDegreesToRadians(
                Rnd(0, 360, LongWord(TAsteroid(asteroidPtr).Id)    { Asteroid.Id }
                    * Star.GenerationSeed * LongWord(Galaxy.CurrentTurn)));
            dropCandidateCount := 0;
            while dropQty > 0 do
            begin
{$IFDEF SCOV}SCov(179);{$ENDIF}
              if (dropQty < 10) or (dropCandidateCount >= 3) then
                dropWorkCount := dropQty
              else
              begin
{$IFDEF SCOV}SCov(180);{$ENDIF}
                itemSeed2 := Star.GenerationSeed * LongWord(Galaxy.CurrentTurn)
                    * LongWord(TAsteroid(asteroidPtr).Id);
                dropWorkCount := Round((SeededRandomUnitFloat(itemSeed2) * 0.2 + 0.55) * dropQty);
              end;
              dropQty := dropQty - dropWorkCount;
              goodsPtr := GoodsCreate;
              newDrop := nil;
              try
                goodsPtr := EngineAsClass(goodsPtr, TGoodsClassRef);
                nd_goods_init(goodsPtr, t_Minerals, dropWorkCount);
                TGoods(goodsPtr).NaturalFlag := 1;
                TItem(goodsPtr).PositionX := TAsteroid(asteroidPtr).PositionX;
                TItem(goodsPtr).PositionY := TAsteroid(asteroidPtr).PositionY;
                newDrop := AllocEC(SizeOf(TMovingDropItem));
                newDrop^.Payload := goodsPtr;
                newDrop^.SourceShipId := 0;
                newDrop^.InsertedIntoStar := 0;
                newDrop^.DeployTranclucator := 0;
                Star.MovingDropItems.Add(newDrop);
                newDrop := nil;
                goodsPtr := nil;
              finally
                try
                  if newDrop <> nil then FreeEC(newDrop);
                finally
                  if goodsPtr <> nil then ObjectFree(goodsPtr);
                end;
              end;
              Inc(dropCandidateCount);
            end;
            TraceStageStar := 29109;
            dropWorkValue := 3.1415925;
            if dropCandidateCount > 1 then
              dropWorkValue := GameTwoPi / dropCandidateCount;
            for dropCandidateIndex := 0 to dropCandidateCount - 1 do
            begin
{$IFDEF SCOV}SCov(181);{$ENDIF}
              movingDrop2 := PMovingDropItem(
                  Star.MovingDropItems[Star.MovingDropItems.Count - 1 - dropCandidateIndex]);
              itemSeed2 := LongWord(TItem(movingDrop2^.Payload).Id)   { Item.Id }
                  * (Star.GenerationSeed * LongWord(Galaxy.CurrentTurn));
              dropDistance := Rnd(50, 150, itemSeed2);
              if (Pointer(PlayerStar) = Pointer(Star)) and (count - 20 < pathStep) then
                dropDistance := 5.0;
              dropWorkScale := SeededRandomUnitFloat(itemSeed2) * 0.3 - 0.15;
              movingDrop2^.Destination.X :=
                  TItem(movingDrop2^.Payload).PositionX
                  + Sin(SeededRandomUnitFloat(itemSeed2) * (dropAngle + dropWorkScale) * 113.0) * dropDistance;
              movingDrop2^.Destination.Y :=
                  TItem(movingDrop2^.Payload).PositionY
                  - Cos(SeededRandomUnitFloat(itemSeed2) * (dropAngle + dropWorkScale) * 517.0) * dropDistance;
              dropAngle := dropAngle + dropWorkValue;
            end;
            Star.ClearTargetReferences(asteroidPtr);
            AsteroidRespawn(asteroidPtr);
          end;
        end;
      end;
    end;

    { -- Stage 29300/2930-2935 (aGalaxy.pas:16122-16351) -- execute every
       CombatEvent scheduled (Stage 8) for THIS step: shots from live, armed
       attackers. Torpedo/missile/rocket weapons spawn TMissile objects
       (spending ammo); every other weapon type fires instantly at its target
       class (ship/item/asteroid/missile) if within 1.3x its range. -------- }
    TraceStageStar := 29300;
    entryCount := Star.CombatEvents.Count;
    for entryIndex := 0 to entryCount - 1 do
    begin
{$IFDEF SCOV}SCov(182);{$ENDIF}
      ev := PStarCombatEvent(Star.CombatEvents[entryIndex]);
      if (ev^.StepIndex = pathStep) and (ev^.Attacker <> nil) and (ev^.Target <> nil)
         and (not TShip(ev^.Attacker).IsHullDestroyed)
         and (TShip(ev^.Attacker).DestroyQueued = 0)                    { Ship.DestroyQueued }
         and (ev^.Weapon <> nil)
         and (TWeapon(ev^.Weapon).EquippedFlag <> 0) then                 { Weapon.EquippedFlag }
      begin
{$IFDEF SCOV}SCov(183);{$ENDIF}
        if not (nd_combat_status_strength(ev^.Attacker, cseWeaponBlock) <= 0.01) then
        begin
{$IFDEF SCOV}SCov(184);{$ENDIF}
          if NextRandomUnitFloatX(TShip(ev^.Attacker).RandomState)
             < nd_combat_status_strength(ev^.Attacker, cseWeaponBlock) then
          begin
{$IFDEF SCOV}SCov(185);{$ENDIF}
            ShipReduceCombatStatusStrength(ev^.Attacker, cseWeaponBlock, 1.0);
            Continue;
          end;
          ShipReduceCombatStatusStrength(ev^.Attacker, cseWeaponBlock, 1.0);
        end;

        weaponInfo := Pointer(VCall(ev^.Weapon, $50));                       { Weapon.GetWeaponInfo }
        shotType := PWeaponInfo(weaponInfo)^.ShotType;
        if (shotType >= 5) and (shotType <= 7) then                           { wstTorpedo..wstRocket }
        begin
{$IFDEF SCOV}SCov(186);{$ENDIF}
          { -- Stage 2931 -- missile-type weapons. ------------------------ }
          TraceStageStar := 2931;
          if TWeapon(ev^.Weapon).Ammo > 0 then                    { Weapon.Ammo }
          begin
{$IFDEF SCOV}SCov(187);{$ENDIF}
            if EngineIsClass(ev^.Target, TShipClassRef) then
              posVec := MakeVec2(TShip(ev^.Target).PositionX, TShip(ev^.Target).PositionY)
            else if EngineIsClass(ev^.Target, TAsteroidClassRef) then
              posVec := MakeVec2(TAsteroid(ev^.Target).PositionX, TAsteroid(ev^.Target).PositionY)
            else if EngineIsClass(ev^.Target, TItemClassRef) then
              posVec := MakeVec2(TItem(ev^.Target).PositionX, TItem(ev^.Target).PositionY)
            else if EngineIsClass(ev^.Target, TMissileClassRef) then
              posVec := MakeVec2(TMissile(ev^.Target).PositionX, TMissile(ev^.Target).PositionY)
            else
              posVec := MakeVec2(1000000.0, 1000000.0);
            if Sqr(ShipGetWeaponActionRange(ev^.Attacker, ev^.Weapon) + 200)
               > PointDistanceSquared_Vec(
                   MakeVec2(TShip(ev^.Attacker).PositionX, TShip(ev^.Attacker).PositionY),
                   posVec) then
            begin
{$IFDEF SCOV}SCov(188);{$ENDIF}
              qty := 1;
              attackCount := TWeaponAttackCount(ev^.Weapon);
              if (shotType >= 6) and (shotType <= 7) then                     { wstMissile..wstRocket }
                qty := WeaponGetShotCount(ev^.Weapon);
              bertorBoost := EngineIsClass(ev^.Attacker, TKlingClassRef)
                 and (TKling(EngineAsClass(ev^.Attacker, TKlingClassRef)).DominatorSeries = 0) { dsBlazer }
                 and KlingHasNearbyBertorAura(EngineAsClass(ev^.Attacker, TKlingClassRef));
              for artefactIdx := 1 to
                  (TWeaponAttackCount(ev^.Weapon) * ShipCountActiveArtefacts(ev^.Attacker, t_ArtFastRacks))
                  * (LongInt(nd_can_boost_artefact(ev^.Attacker, t_ArtFastRacks, ev^.Weapon, 0) and $FF) + 1) do
              begin
{$IFDEF SCOV}SCov(189);{$ENDIF}
                if (NextRandomUnitFloatX(TShip(ev^.Attacker).RandomState) <= ExtraMissileChance)
                   and EngineIsClass(ev^.Target, TShipClassRef) then
                  Inc(attackCount);
              end;
              if TWeapon(ev^.Weapon).Ammo < attackCount then
                attackCount := Max(1, TWeapon(ev^.Weapon).Ammo);
              qty := qty * attackCount;
              if (TShip(ev^.Attacker).TypeId <> 0 {stKling})
                 and ((Pointer(GetPlayer) <> ev^.Attacker) or (Galaxy.AmmoModEnabled <> 1)) then
              begin
{$IFDEF SCOV}SCov(190);{$ENDIF}
                remainingAmmo := TWeapon(ev^.Weapon).Ammo - attackCount;
                TWeapon(ev^.Weapon).Ammo := remainingAmmo;
                if Pointer(GetPlayer) = ev^.Attacker then
                begin
{$IFDEF SCOV}SCov(191);{$ENDIF}
                  Sleep(1);
                  if (TWeapon(ev^.Weapon).Ammo <> remainingAmmo) and (not TamperDetected) then
                    SetTamperDetected(True);
                end;
              end;
              for i := 0 to qty - 1 do
              begin
{$IFDEF SCOV}SCov(192);{$ENDIF}
                if EngineIsClass(ev^.Weapon, TCustomWeaponClassRef) then
                begin
{$IFDEF SCOV}SCov(193);{$ENDIF}
                  missile := Pointer(Tcedr(Pointer(F_TMissile_Create))(TCustomMissileClassRef, 1));
                  nd_missile_init_shot(missile, Star, ev^.Attacker, ev^.Weapon, ev^.Target,
                      i + Ord(qty mod 2 = 0), Pointer(F_TMissile_InitTrajectory));
                end
                else
                begin
{$IFDEF SCOV}SCov(194);{$ENDIF}
                  missile := Pointer(Tcedr(Pointer(F_TMissile_Create))(TMissileClassRef, 1));
                  nd_missile_init_shot(missile, Star, ev^.Attacker, ev^.Weapon, ev^.Target,
                      i + Ord(qty mod 2 = 0), Pointer(F_TMissile_Init_FromOwner));
                end;
                if bertorBoost then
                begin
{$IFDEF SCOV}SCov(195);{$ENDIF}
                  if (Star.RecordingTurnFilm <> 0)
                     and (TKling(EngineAsClass(ev^.Attacker, TKlingClassRef)).AuraEffectShownThisTurn = 0) then
                  begin
{$IFDEF SCOV}SCov(196);{$ENDIF}
                    effectFilm := CreateFilmEffect(SWeaponAuraEffect, 0);
                    FilmSetWeaponEndpoints(Star.CurrentStepIndex, effectFilm,
                        TShip(ev^.Attacker).FilmObject, TShip(ev^.Attacker).FilmObject);
                    FilmSetWeaponHit(Star.CurrentStepIndex, effectFilm, 0, 0, False, True);
                    FilmAttachObject(Star.CurrentStepIndex, effectFilm);
                    TKling(EngineAsClass(ev^.Attacker, TKlingClassRef)).AuraEffectShownThisTurn := 1;
                  end;
                  TMissile(missile).MinDamage := Round(TMissile(missile).MinDamage * 1.25); { MinDamage }
                  TMissile(missile).MaxDamage := Round(TMissile(missile).MaxDamage * 1.25); { MaxDamage }
                end;
                TShip(ev^.Attacker).ScriptItemsAct(satOnMissileShot, missile, ev^.Weapon, 0);
                nd_missile_prepare_flag(missile, Ord(recordFilm), stepIndex, 1);
                if recordFilm then
                  FilmDetachObject(0, TMissile(missile).FilmObject);       { Missile.FilmObject }
              end;
            end;
          end;
        end
        else if EngineIsClass(ev^.Target, TMissileClassRef) then
        begin
{$IFDEF SCOV}SCov(197);{$ENDIF}
          { -- Stage 2932 ------------------------------------------------- }
          TraceStageStar := 2932;
          if PointDistanceSquared_Vec(
                 MakeVec2(TShip(ev^.Attacker).PositionX, TShip(ev^.Attacker).PositionY),
                 MakeVec2(TMissile(ev^.Target).PositionX, TMissile(ev^.Target).PositionY))
             < 1.3 * Sqr(ShipGetWeaponRange(ev^.Attacker, ev^.Weapon)) then
            nd_fire_weapon_at(ev^.Attacker, ev^.Weapon, ev^.Target, Ord(recordFilm), Pointer(F_SE_FireWeapon_LaunchProjectile));
        end
        else if EngineIsClass(ev^.Target, TShipClassRef) then
        begin
{$IFDEF SCOV}SCov(198);{$ENDIF}
          { -- Stage 2933 ------------------------------------------------- }
          TraceStageStar := 2933;
          if PointDistanceSquared_Vec(
                 MakeVec2(TShip(ev^.Attacker).PositionX, TShip(ev^.Attacker).PositionY),
                 MakeVec2(TShip(ev^.Target).PositionX, TShip(ev^.Target).PositionY))
             < 1.3 * Sqr(ShipGetWeaponRange(ev^.Attacker, ev^.Weapon)) then
            nd_fire_weapon_at(ev^.Attacker, ev^.Weapon, ev^.Target, Ord(recordFilm), Pointer(F_SE_FireWeapon_CalcTrajectory));
        end
        else if EngineIsClass(ev^.Target, TItemClassRef) then
        begin
{$IFDEF SCOV}SCov(199);{$ENDIF}
          { -- Stage 2934 ------------------------------------------------- }
          TraceStageStar := 2934;
          if PointDistanceSquared_Vec(
                 MakeVec2(TShip(ev^.Attacker).PositionX, TShip(ev^.Attacker).PositionY),
                 MakeVec2(TItem(ev^.Target).PositionX, TItem(ev^.Target).PositionY))
             < 1.3 * Sqr(ShipGetWeaponRange(ev^.Attacker, ev^.Weapon)) then
            nd_fire_weapon_at(ev^.Attacker, ev^.Weapon, ev^.Target, Ord(recordFilm), Pointer(F_SE_FireWeapon_ProcessMissile));
        end
        else if EngineIsClass(ev^.Target, TAsteroidClassRef) then
        begin
{$IFDEF SCOV}SCov(200);{$ENDIF}
          { -- Stage 2935 ------------------------------------------------- }
          TraceStageStar := 2935;
          if PointDistanceSquared_Vec(
                 MakeVec2(TShip(ev^.Attacker).PositionX, TShip(ev^.Attacker).PositionY),
                 MakeVec2(TAsteroid(ev^.Target).PositionX, TAsteroid(ev^.Target).PositionY))
             < 1.3 * Sqr(ShipGetWeaponRange(ev^.Attacker, ev^.Weapon)) then
            nd_fire_weapon_at(ev^.Attacker, ev^.Weapon, ev^.Target, Ord(recordFilm), Pointer(F_TShip_OnHitAsteroid_Mine));
        end;
      end;
    end;

    { -- Stage 2940 (aGalaxy.pas:16352-16440) -- advance every "moving drop"
       (mineral/goods items or Tranclucators tossed out of a ship/asteroid
       impact) toward its Destination; first step inserts it into the star. -- }
    TraceStageStar := 2940;
    entryCount := Star.MovingDropItems.Count;
    for entryIndex := 0 to entryCount - 1 do
    begin
{$IFDEF SCOV}SCov(201);{$ENDIF}
      movingDrop2 := PMovingDropItem(Star.MovingDropItems[entryIndex]);
      if movingDrop2^.Payload <> nil then
      begin
{$IFDEF SCOV}SCov(202);{$ENDIF}
        if EngineIsClass(movingDrop2^.Payload, TItemClassRef) then
        begin
{$IFDEF SCOV}SCov(203);{$ENDIF}
          itemPtr := EngineAsClass(movingDrop2^.Payload, TItemClassRef);
          if movingDrop2^.InsertedIntoStar = 0 then
          begin
{$IFDEF SCOV}SCov(204);{$ENDIF}
            if EngineIsClass(itemPtr, TArtefactTranclucatorClassRef) and (movingDrop2^.DeployTranclucator <> 0) then
            begin
{$IFDEF SCOV}SCov(205);{$ENDIF}
              artTranc := EngineAsClass(itemPtr, TArtefactTranclucatorClassRef);
              trancPtr := EngineAsClass(TArtefactTranclucator(artTranc).Ship, TTranclucatorClassRef);
              Star.Ships.Add(trancPtr);
              TArtefactTranclucator(artTranc).Ship := nil;
              TTranclucator(trancPtr).CurrentStar := Star;
              TTranclucator(trancPtr).PositionX := TItem(itemPtr).PositionX;
              TTranclucator(trancPtr).PositionY := TItem(itemPtr).PositionY;
              TShip(trancPtr).MovementDirection := 0.0;                     { MovementDirection }
              movingDrop2^.Payload := trancPtr;
              movingDrop2^.InsertedIntoStar := 1;
              ObjectFree(itemPtr);
              if recordFilm then
              begin
{$IFDEF SCOV}SCov(206);{$ENDIF}
                TTranclucator(trancPtr).FilmObject :=                       { FilmObject }
                    FilmAddObject(TTranclucator(trancPtr).Id, TTranclucator(trancPtr).Graphic);
                FilmDetachObject(0, TTranclucator(trancPtr).FilmObject);
                FilmSetObjectPosition(stepIndex, TTranclucator(trancPtr).FilmObject,
                    MakeVec2(Star.PositionX, Star.PositionY)); { Star.Position }
                FilmSetObjectAngle(stepIndex, TTranclucator(trancPtr).FilmObject, 0);
                FilmSetObjectAlpha(stepIndex, TTranclucator(trancPtr).FilmObject, 255);
                FilmAttachObject(stepIndex, TTranclucator(trancPtr).FilmObject);
              end;
            end
            else
            begin
{$IFDEF SCOV}SCov(207);{$ENDIF}
              Star.Items.Add(itemPtr);
              movingDrop2^.InsertedIntoStar := 1;
              if recordFilm then
              begin
{$IFDEF SCOV}SCov(208);{$ENDIF}
                TItem(itemPtr).FilmObject :=                         { Item.FilmObject }
                    FilmAddObject(TItem(itemPtr).Id, ItemGetGraphObject(itemPtr));
                FilmDetachObject(0, TItem(itemPtr).FilmObject);
                FilmSetObjectPosition(stepIndex, TItem(itemPtr).FilmObject,
                    MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
                FilmAttachObject(stepIndex, TItem(itemPtr).FilmObject);
              end;
            end;
          end
          else
          begin
{$IFDEF SCOV}SCov(209);{$ENDIF}
            TItem(itemPtr).PositionX :=
                (movingDrop2^.Destination.X - TItem(itemPtr).PositionX) / (count - pathStep)
                + TItem(itemPtr).PositionX;
            TItem(itemPtr).PositionY :=
                (movingDrop2^.Destination.Y - TItem(itemPtr).PositionY) / (count - pathStep)
                + TItem(itemPtr).PositionY;
            if recordFilm then
              FilmSetObjectPosition(stepIndex, TItem(itemPtr).FilmObject,
                  MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
            if Star.DamageRadius * Star.DamageRadius
               > Sqr(TItem(itemPtr).PositionX) + Sqr(TItem(itemPtr).PositionY) then
            begin
{$IFDEF SCOV}SCov(210);{$ENDIF}
              if recordFilm then
              begin
{$IFDEF SCOV}SCov(211);{$ENDIF}
                effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
                FilmSetWeaponEndpoints(stepIndex, effectFilm, 0, TItem(itemPtr).FilmObject);
                FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, True, True);
                FilmAttachObject(stepIndex, effectFilm);
                ReleaseSpaceObject(@TItem(itemPtr).GraphObject);         { &Item.GraphObject }
                Star.PendingFilmObjectRemovals.Add(Pointer(TItem(itemPtr).FilmObject));
              end;
              Star.Items.Delete(Star.Items.IndexOf(itemPtr));
              movingDrop2^.Payload := nil;
              ObjectFree(itemPtr);
            end;
          end;
        end
        else
        begin
{$IFDEF SCOV}SCov(212);{$ENDIF}
          hitShipPtr := TShip(movingDrop2^.Payload);
          hitShipPtr.PositionX :=
              (movingDrop2^.Destination.X - hitShipPtr.PositionX) / (count - pathStep)
              + hitShipPtr.PositionX;
          hitShipPtr.PositionY :=
              (movingDrop2^.Destination.Y - hitShipPtr.PositionY) / (count - pathStep)
              + hitShipPtr.PositionY;
          if recordFilm then
            FilmSetObjectPosition(stepIndex, hitShipPtr.FilmObject,
                MakeVec2(hitShipPtr.PositionX, hitShipPtr.PositionY));
        end;
      end;
    end;

    { -- Stage 2950-2952 (aGalaxy.pas:16441-16463) -- planets/asteroids
       advance their orbit one step; scripts' per-11th-of-turn hook. ------- }
    TraceStageStar := 2950;
    if not StasisModEnabled then
      for i := 0 to Star.Planets.Count - 1 do
        PlanetAdvanceOrbitStep(Star.Planets[i], stepIndex, recordFilm);
    if not StasisModEnabled then
      for i := 0 to Star.Asteroids.Count - 1 do
        AsteroidAdvanceOrbitStep(Star.Asteroids[i], stepIndex, recordFilm);
{$IFDEF STAR_OPT}
    if stepIndex mod (countDiv11) = 0 then
      if stepIndex div (countDiv11) >= 1 then
        if stepIndex div (countDiv11) <= 10 then
          Star.ProcessItemScripts(stepIndex div (countDiv11));
{$ELSE}
    if stepIndex mod (count div 11) = 0 then
      if stepIndex div (count div 11) >= 1 then
        if stepIndex div (count div 11) <= 10 then
          Star.ProcessItemScripts(stepIndex div (count div 11));
{$ENDIF}

    { -- Stage 2960 (aGalaxy.pas:16464-16482) -- every count/8 steps: a ship
       carrying an item flagged for destruction is queued for destruction
       itself (its dock-chain root, actually). ---------------------------- }
    TraceStageStar := 2960;
{$IFDEF STAR_OPT}
    if (pathStep + 1) mod LongInt(countShr3) = 0 then
{$ELSE}
    if (pathStep + 1) mod LongInt(LongWord(count) shr 3) = 0 then
{$ENDIF}
      for entryIndex := 0 to Star.Ships.Count - 1 do
      begin
{$IFDEF SCOV}SCov(213);{$ENDIF}
        scanShip := TShip(Star.Ships[entryIndex]);
        if scanShip.InNormalSpace
           and ((Pointer(GetPlayer) <> Pointer(scanShip)) or (CurrentScreenId = 16)) then
          for invIdx := 0 to scanShip.Inventory.Count - 1 do
          begin
{$IFDEF SCOV}SCov(214);{$ENDIF}
            invItem := scanShip.Inventory[invIdx];
            if TItem(invItem).DestroyFlag > 0 then
            begin
{$IFDEF SCOV}SCov(215);{$ENDIF}
              while scanShip.DockedTo <> nil do
                scanShip := scanShip.DockedTo;
              scanShip.DestroyQueued := 1;                          { DestroyQueued }
              Break;
            end;
          end;
      end;

    { -- Stage 2961 (aGalaxy.pas:16483-16573) -- items flagged for
       destruction blow up (bombs/leaking cisterns/DestroyFlag>1 chain
       reactions damage nearby ships and possibly flag neighbouring items). -- }
    TraceStageStar := 2961;
    itemLoopIdx := 0;
    while Star.Items.Count > itemLoopIdx do
    begin
{$IFDEF SCOV}SCov(216);{$ENDIF}
      itemPtr := Star.Items[itemLoopIdx];
      if TItem(itemPtr).DestroyFlag > 0 then
      begin
{$IFDEF SCOV}SCov(217);{$ENDIF}
        Star.Items.Delete(itemLoopIdx);
        Dec(itemLoopIdx);
        if recordFilm then
        begin
{$IFDEF SCOV}SCov(218);{$ENDIF}
          effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
          FilmSetWeaponEndpoints(stepIndex, effectFilm,
              TItem(itemPtr).FilmObject, TItem(itemPtr).FilmObject);
          FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, True, True);
          if TItem(itemPtr).DestroyFlag = 1 then
            FilmSetDestructionEffect(stepIndex, effectFilm, 3)
          else
            FilmSetDestructionEffect(stepIndex, effectFilm, 1);
          FilmAttachObject(stepIndex, effectFilm);
        end;
        Star.ClearItemReferences(itemPtr);
        if (TItem(itemPtr).DestroyFlag > 1)
           or (TItem(itemPtr).ItemType = t_ArtefactBomb)
           or (EngineIsClass(itemPtr, TCisternClassRef)
               and (TCistern(EngineAsClass(itemPtr, TCisternClassRef)).Fuel > 0)) then
        begin
{$IFDEF SCOV}SCov(219);{$ENDIF}
          shipCount := Star.Ships.Count;
          for shipIdx := 0 to shipCount - 1 do
          begin
{$IFDEF SCOV}SCov(220);{$ENDIF}
            shipPtr := TShip(Star.Ships[shipIdx]);
            if shipPtr.InNormalSpace and (not shipPtr.IsHullDestroyed) then
            begin
{$IFDEF SCOV}SCov(221);{$ENDIF}
              distSq := PointDistanceSquared_Vec(
                  MakeVec2(shipPtr.PositionX, shipPtr.PositionY),
                  MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
              if (Sqr(BombDamageRadius) >= distSq)
                 and ((Pointer(GetPlayer) <> Pointer(shipPtr))
                      or ((Galaxy.GodModEnabled <> 1) and (Galaxy.SpecialSimulationMode = 0))) then
              begin
{$IFDEF SCOV}SCov(222);{$ENDIF}
                damage := nd_ApplyExplosionDamage(shipPtr, nil, itemPtr, 0, nil);
                damageColor := PackRgbBytes(255, 0, 0);
                if recordFilm then
                begin
{$IFDEF SCOV}SCov(223);{$ENDIF}
                  effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
                  FilmSetWeaponEndpoints(stepIndex, effectFilm,
                      shipPtr.FilmObject, shipPtr.FilmObject);
                  if TItem(itemPtr).DestroyFlag > 0 then
                    FilmSetWeaponHit(stepIndex, effectFilm, damageColor, damage,
                        shipPtr.IsHullDestroyed, True)
                  else
                    FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, shipPtr.IsHullDestroyed, True);
                  FilmAttachObject(stepIndex, effectFilm);
                end;
              end;
            end;
          end;
          otherItemCount := Star.Items.Count;
          for otherItemIdx := 0 to otherItemCount - 1 do
          begin
{$IFDEF SCOV}SCov(224);{$ENDIF}
            otherItemPtr := Star.Items[otherItemIdx];
            distSq := PointDistanceSquared_Vec(
                MakeVec2(TItem(otherItemPtr).PositionX, TItem(otherItemPtr).PositionY),
                MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
            if ItemExplosionRadiusSquared >= distSq then
            begin
{$IFDEF SCOV}SCov(225);{$ENDIF}
              chanceRoll := RandRangeState(1, 100, @Star.RandomState);
              if (20.0 - 20.0 * distSq / ItemExplosionRadiusSquared) >= chanceRoll then
              begin
{$IFDEF SCOV}SCov(226);{$ENDIF}
                if TItem(otherItemPtr).DestroyFlag < 0 then
                  Inc(TItem(otherItemPtr).DestroyFlag)
                else
                  Star.ReferencedItems.Add(otherItemPtr);
              end;
            end;
          end;
        end;
        if recordFilm then
        begin
{$IFDEF SCOV}SCov(227);{$ENDIF}
          Star.PendingFilmObjectRemovals.Add(Pointer(TItem(itemPtr).FilmObject));
          ReleaseSpaceObject(@TItem(itemPtr).GraphObject);
        end;
        ObjectFree(itemPtr);
      end;
      Inc(itemLoopIdx);
    end;

    { -- Stage 2970-2978 (aGalaxy.pas:16574-17162) -- the per-ship pass of
       this simulation step: deferred deaths, star-heat, interceptors, shock,
       Kling kamikaze/aura, point-defense turrets, cargo-hook item pull and
       finally the ship's own movement step. -------------------------------- }
    TraceStageStar := 2970;
    shipLoopIdx := 0;
    while Star.Ships.Count > shipLoopIdx do
    begin
{$IFDEF SCOV}SCov(228);{$ENDIF}
      loopShip := TShip(Star.Ships[shipLoopIdx]);
      if loopShip.IsHullDestroyed then
      begin
{$IFDEF SCOV}SCov(229);{$ENDIF}
        Inc(shipLoopIdx);
        Continue;
      end;

      { -- Stage 2971 -- ships queued for destruction die at step count/4. -- }
      TraceStageStar := 2971;
      if (loopShip.DestroyQueued <> 0)
{$IFDEF STAR_OPT}
         and ((LongWord(countShr2) = LongWord(pathStep))
{$ELSE}
         and ((LongWord(LongWord(count) shr 2) = LongWord(pathStep))
{$ENDIF}
              and ((Pointer(GetPlayer) <> Pointer(loopShip)) or (CurrentScreenId = 16))) then
      begin
{$IFDEF SCOV}SCov(230);{$ENDIF}
        loopShip.ScriptItemsAct(satOnDeath, nil, nil, 0);
        loopShip.GetHull.HullPoints := 0;
        if GetPlayer <> nil then
          PlayerProcessShipDestructionQuests(GetPlayer, loopShip);
        TShip(loopShip).RefreshDerivedStats(True);
        if recordFilm and (loopShip.FilmObject <> 0) then
        begin
{$IFDEF SCOV}SCov(231);{$ENDIF}
          if loopShip.InNormalSpace then
          begin
{$IFDEF SCOV}SCov(232);{$ENDIF}
            effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
            FilmSetWeaponEndpoints(stepIndex, effectFilm,
                loopShip.FilmObject, loopShip.FilmObject);
            FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, loopShip.IsHullDestroyed, True);
            FilmAttachObject(stepIndex, effectFilm);
          end
          else
            FilmDetachObject(stepIndex, loopShip.FilmObject);
        end;
        StarClearShipReferences(Star, loopShip);
        Inc(shipLoopIdx);
        Continue;
      end;

      { -- Stage 2972 -- star heat damage (steps count/5, 2count/5, 3count/5). }
      TraceStageStar := 2972;
{$IFDEF STAR_OPT}
      if (stepIndex mod (countDiv5) = 0) and (stepIndex div (countDiv5) >= 1) then
{$ELSE}
      if (stepIndex mod (count div 5) = 0) and (stepIndex div (count div 5) >= 1) then
{$ENDIF}
      begin
{$IFDEF SCOV}SCov(233);{$ENDIF}
{$IFDEF STAR_OPT}
        if (stepIndex div (countDiv5) <= 3)
{$ELSE}
        if (stepIndex div (count div 5) <= 3)
{$ENDIF}
           and (not loopShip.IsHullDestroyed
                and (loopShip.InNormalSpace
                     and ((Pointer(GetPlayer) <> Pointer(loopShip))
                          or ((Galaxy.GodModEnabled <> 1) and (Galaxy.SpecialSimulationMode = 0))))
                and ((Pointer(GetPlayer) = Pointer(loopShip)) or (not StasisModEnabled))) then
        begin
{$IFDEF SCOV}SCov(234);{$ENDIF}
          distSq := Sqr(loopShip.PositionX) + Sqr(loopShip.PositionY);
          if Star.DamageRadius * Star.DamageRadius > distSq then
          begin
{$IFDEF SCOV}SCov(235);{$ENDIF}
            if Pointer(GetPlayer) = Pointer(loopShip) then
              Star.PlayerCombatOccurred := 1;
            damage := ShipApplyStarHeatDamage(loopShip);
            if recordFilm and (damage > 0) then
            begin
{$IFDEF SCOV}SCov(236);{$ENDIF}
              effectFilm := CreateFilmEffect(SWeaponStar, 0);
              FilmSetWeaponEndpoints(stepIndex, effectFilm,
                  loopShip.FilmObject, loopShip.FilmObject);
              FilmSetWeaponHit(stepIndex, effectFilm, PackRgbBytes(255, 255, 255), damage,
                  loopShip.IsHullDestroyed, True);
              FilmAttachObject(stepIndex, effectFilm);
            end;
            loopShip.InterceptorPassesRemaining := 0;                   { InterceptorPassesRemaining }
            if loopShip.IsHullDestroyed then
            begin
{$IFDEF SCOV}SCov(237);{$ENDIF}
              Inc(shipLoopIdx);
              Continue;
            end;
          end;
        end;
      end;

      { -- Stage 29731 -- interceptor damage (same step cadence). ---------- }
      TraceStageStar := 29731;
{$IFDEF STAR_OPT}
      if (stepIndex mod (countDiv5) = 0) and (stepIndex div (countDiv5) >= 1) then
{$ELSE}
      if (stepIndex mod (count div 5) = 0) and (stepIndex div (count div 5) >= 1) then
{$ENDIF}
      begin
{$IFDEF SCOV}SCov(238);{$ENDIF}
{$IFDEF STAR_OPT}
        if (stepIndex div (countDiv5) <= 3)
{$ELSE}
        if (stepIndex div (count div 5) <= 3)
{$ENDIF}
           and (not loopShip.IsHullDestroyed
                and (loopShip.InNormalSpace
                     and ((Pointer(GetPlayer) <> Pointer(loopShip))
                          or ((Galaxy.GodModEnabled <> 1) and (Galaxy.SpecialSimulationMode = 0))))
                and (((Pointer(GetPlayer) = Pointer(loopShip)) or (not StasisModEnabled))
                     and (loopShip.InterceptorPassesRemaining > 0))) then
        begin
{$IFDEF SCOV}SCov(239);{$ENDIF}
          if (Pointer(GetPlayer) = Pointer(loopShip))
             or (GetPlayer = loopShip.InterceptorSourceShip) then      { InterceptorSourceShip }
          begin
{$IFDEF SCOV}SCov(240);{$ENDIF}
            Star.PlayerCombatOccurred := 1;
            if GetPlayer = loopShip.InterceptorSourceShip then
              FilmAddCameraEvent(stepIndex, @GetPlayer.PositionX, @loopShip.PositionX, 1);
            if (Pointer(GetPlayer) = Pointer(loopShip)) and (loopShip.InterceptorSourceShip <> nil) then
              FilmAddCameraEvent(stepIndex, @GetPlayer.PositionX,
                  @loopShip.InterceptorSourceShip.PositionX, 1);
          end;
          damage := ShipApplyInterceptorDamage(loopShip, @damageColor);
          if recordFilm then
          begin
{$IFDEF SCOV}SCov(241);{$ENDIF}
            effectFilm := CreateFilmEffect(SWeaponStar, 0);
            FilmSetWeaponEndpoints(stepIndex, effectFilm,
                loopShip.FilmObject, loopShip.FilmObject);
            FilmSetWeaponHit(stepIndex, effectFilm, damageColor and $FFFF, damage,
                loopShip.IsHullDestroyed, True);
            FilmAttachObject(stepIndex, effectFilm);
          end;
          if loopShip.IsHullDestroyed then
          begin
{$IFDEF SCOV}SCov(242);{$ENDIF}
            Inc(shipLoopIdx);
            Continue;
          end;
        end;
      end;

      { -- Stage 29732 -- interceptor pass accounting at step 4*count/5. --- }
      TraceStageStar := 29732;
      if (not StasisModEnabled)
{$IFDEF STAR_OPT}
         and ((4 * (countDiv5) = stepIndex)
{$ELSE}
         and ((4 * (count div 5) = stepIndex)
{$ENDIF}
              and (not loopShip.IsHullDestroyed
                   and (loopShip.InNormalSpace and (loopShip.InterceptorSourceShip <> nil)))) then
      begin
{$IFDEF SCOV}SCov(243);{$ENDIF}
        hullPtr := Pointer(TShip(loopShip.InterceptorSourceShip).GetHull);
        if THull(hullPtr).Energy >= 3 then                        { Hull.Energy }
        begin
{$IFDEF SCOV}SCov(244);{$ENDIF}
          THull(hullPtr).Energy := THull(hullPtr).Energy - 3;
          Dec(loopShip.InterceptorPassesRemaining);
        end
        else
        begin
{$IFDEF SCOV}SCov(245);{$ENDIF}
          THull(hullPtr).Energy := 0;
          loopShip.InterceptorPassesRemaining := 0;
        end;
        if loopShip.InterceptorPassesRemaining <= 0 then
          loopShip.InterceptorSourceShip := nil;
      end;

      { -- Stage 29733 -- shock-status damage at step 4*count/5. ---------- }
      TraceStageStar := 29733;
{$IFDEF STAR_OPT}
      if 4 * (countDiv5) = stepIndex then
{$ELSE}
      if 4 * (count div 5) = stepIndex then
{$ENDIF}
      begin
{$IFDEF SCOV}SCov(246);{$ENDIF}
        if (Round(nd_combat_status_strength(loopShip, cseShock)) >= 1)
           and (not loopShip.IsHullDestroyed
                and (loopShip.InNormalSpace
                     and ((Pointer(GetPlayer) <> Pointer(loopShip))
                          or ((Galaxy.GodModEnabled <> 1) and (Galaxy.SpecialSimulationMode = 0))))
                and ((Pointer(GetPlayer) = Pointer(loopShip)) or (not StasisModEnabled))) then
        begin
{$IFDEF SCOV}SCov(247);{$ENDIF}
          damage := ShipApplyShockStatusDamage(loopShip, @damageColor);
          if recordFilm then
          begin
{$IFDEF SCOV}SCov(248);{$ENDIF}
            effectFilm := CreateFilmEffect(SWeaponShock, 0);
            FilmSetWeaponEndpoints(stepIndex, effectFilm,
                loopShip.FilmObject, loopShip.FilmObject);
            FilmSetWeaponHit(stepIndex, effectFilm, damageColor and $FFFF, damage,
                loopShip.IsHullDestroyed, True);
            FilmAttachObject(stepIndex, effectFilm);
          end;
        end;
      end;

      { -- Kling kamikaze (between 29733 and 29734 in the source). ------- }
      if EngineIsClass(loopShip, TKlingClassRef) then
      begin
{$IFDEF SCOV}SCov(249);{$ENDIF}
        if KlingShouldKamikaze(loopShip) and (not loopShip.IsHullDestroyed) and loopShip.InNormalSpace then
        begin
{$IFDEF SCOV}SCov(250);{$ENDIF}
          if loopShip.OrderTarget <> nil then                  { OrderTarget }
          begin
{$IFDEF SCOV}SCov(251);{$ENDIF}
            if EngineIsClass(loopShip.OrderTarget, TShipClassRef) then
            begin
{$IFDEF SCOV}SCov(252);{$ENDIF}
              ownerShipPtr := TShip(loopShip.OrderTarget);
              if not ownerShipPtr.IsHullDestroyed then
              begin
{$IFDEF SCOV}SCov(253);{$ENDIF}
                if ownerShipPtr.InNormalSpace then
                begin
{$IFDEF SCOV}SCov(254);{$ENDIF}
                  if PointDistance(loopShip.PositionX, loopShip.PositionY,
                                   ownerShipPtr.PositionX, ownerShipPtr.PositionY)
                     <= 100.0 then
                  begin
{$IFDEF SCOV}SCov(255);{$ENDIF}
                    loopShip.GetHull.HullPoints := 0;
                    StarClearShipReferences(Star, loopShip);
                    loopShip.ScriptItemsAct(satOnDeath, loopShip, loopShip, 0);
                    if GetPlayer <> nil then
                      PlayerProcessShipDestructionQuests(GetPlayer, loopShip);
                    for candIdx := 0 to Star.Ships.Count - 1 do
                    begin
{$IFDEF SCOV}SCov(256);{$ENDIF}
                      ownerShipPtr := TShip(Star.Ships[candIdx]);
                      if (not ownerShipPtr.IsHullDestroyed)
                         and (ownerShipPtr.InNormalSpace
                              and ((PointDistanceSquared_Vec(
                                      MakeVec2(loopShip.PositionX, loopShip.PositionY),
                                      MakeVec2(ownerShipPtr.PositionX, ownerShipPtr.PositionY))
                                    <= 22500.0)
                                   and ((Pointer(GetPlayer) <> Pointer(ownerShipPtr))
                                        or ((Galaxy.GodModEnabled <> 1) and (Galaxy.SpecialSimulationMode = 0))))) then
                      begin
{$IFDEF SCOV}SCov(257);{$ENDIF}
                        if (not EngineIsClass(ownerShipPtr, TKlingClassRef))
                           or (TKling(ownerShipPtr).DominatorSeries <> TKling(loopShip).DominatorSeries) then
                        begin
{$IFDEF SCOV}SCov(258);{$ENDIF}
                          damage := nd_ApplyExplosionDamage(ownerShipPtr, nil, loopShip, 0, nil);
                          damageColor := PackRgbBytes(255, 0, 0);
                          if recordFilm then
                          begin
{$IFDEF SCOV}SCov(259);{$ENDIF}
                            effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
                            FilmSetWeaponEndpoints(stepIndex, effectFilm,
                                ownerShipPtr.FilmObject, ownerShipPtr.FilmObject);
                            FilmSetWeaponHit(stepIndex, effectFilm, damageColor and $FFFF, damage,
                                ownerShipPtr.IsHullDestroyed, True);
                            FilmAttachObject(stepIndex, effectFilm);
                          end;
                        end;
                      end;
                    end;
                    if recordFilm then
                    begin
{$IFDEF SCOV}SCov(260);{$ENDIF}
                      FilmSetObjectAlpha(stepIndex, loopShip.FilmObject, 0);
                      effectFilm := CreateFilmEffect(SWeaponKamikaze, 0);
                      FilmSetWeaponEndpoints(stepIndex, effectFilm,
                          loopShip.FilmObject, loopShip.FilmObject);
                      FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, True, True);
                      FilmSetDestructionEffect(stepIndex, effectFilm, 5);
                      FilmAttachObject(stepIndex, effectFilm);
                    end;
                  end;
                end;
              end;
            end;
          end;
        end;
      end;

      { -- Stage 29734 -- Kling periodic effects (radial aura visual, Terron
         heal under a Bertor aura, Bertor degrading enemy dominator gear). -- }
      TraceStageStar := 29734;
{$IFDEF STAR_OPT}
      if (stepIndex mod (countDiv9) = 0)
{$ELSE}
      if (stepIndex mod (count div 9) = 0)
{$ENDIF}
         and (EngineIsClass(loopShip, TKlingClassRef)
              and (not loopShip.IsHullDestroyed
                   and (loopShip.InNormalSpace and (not StasisModEnabled)))) then
      begin
{$IFDEF SCOV}SCov(261);{$ENDIF}
        if recordFilm
           and ((TKling(loopShip).KlingType = ktBertor)
{$IFDEF STAR_OPT}
                and ((stepIndex div (countDiv9) = 1) or (stepIndex div (countDiv9) = 3))) then
{$ELSE}
                and ((stepIndex div (count div 9) = 1) or (stepIndex div (count div 9) = 3))) then
{$ENDIF}
        begin
{$IFDEF SCOV}SCov(262);{$ENDIF}
          effectFilm := CreateFilmEffect(SWeaponRadialEffect, TKling(loopShip).DominatorSeries);
          FilmSetWeaponEndpoints(stepIndex, effectFilm,
              loopShip.FilmObject, loopShip.FilmObject);
          FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, False, True);
          FilmAttachObject(stepIndex, effectFilm);
        end;
{$IFDEF STAR_OPT}
        if (stepIndex div (countDiv9) = 3) and (TKling(loopShip).DominatorSeries = dsTerron) then
{$ELSE}
        if (stepIndex div (count div 9) = 3) and (TKling(loopShip).DominatorSeries = dsTerron) then
{$ENDIF}
        begin
{$IFDEF SCOV}SCov(263);{$ENDIF}
          if KlingHasNearbyBertorAura(loopShip) then
          begin
{$IFDEF SCOV}SCov(264);{$ENDIF}
            hullPtr := Pointer(loopShip.GetHull);
            damage := Max(1, Round(THull(hullPtr).Weight * 0.05));   { Hull.Weight }
            THull(hullPtr).HullPoints :=
                Min(THull(hullPtr).Weight, damage + THull(hullPtr).HullPoints);
            if recordFilm then
            begin
{$IFDEF SCOV}SCov(265);{$ENDIF}
              effectFilm := CreateFilmEffect(SWeaponAuraEffect, 2);
              FilmSetWeaponEndpoints(stepIndex, effectFilm,
                  loopShip.FilmObject, loopShip.FilmObject);
              FilmSetWeaponHit(stepIndex, effectFilm,
                  nd_owner_to_film_color(loopShip.OwnerId) and $FFFF, -damage, False, True);
              FilmAttachObject(stepIndex, effectFilm);
            end;
          end;
        end;
{$IFDEF STAR_OPT}
        if (stepIndex div (countDiv9) = 3)
{$ELSE}
        if (stepIndex div (count div 9) = 3)
{$ENDIF}
           and ((TKling(loopShip).KlingType = ktBertor)
                and ((not loopShip.IsHullDestroyed) and loopShip.InNormalSpace)) then
          for candIdx := 0 to Star.Ships.Count - 1 do
          begin
{$IFDEF SCOV}SCov(266);{$ENDIF}
            ownerShipPtr := TShip(Star.Ships[candIdx]);
            if (not ownerShipPtr.IsHullDestroyed)
               and ownerShipPtr.InNormalSpace
               and (Pointer(loopShip) <> Pointer(ownerShipPtr))
               and ((not EngineIsClass(ownerShipPtr, TKlingClassRef))
                    or (not (TKling(ownerShipPtr).KlingType in [ktBoss, ktBertor])))
               and (PointDistance(loopShip.PositionX, loopShip.PositionY,
                                  ownerShipPtr.PositionX, ownerShipPtr.PositionY)
                    <= 500.0) then
              for invIdx := 0 to ownerShipPtr.Inventory.Count - 1 do
              begin
{$IFDEF SCOV}SCov(267);{$ENDIF}
                invItem := ownerShipPtr.Inventory[invIdx];
                if TEquipment(invItem).OwnerId = oiDominator then
                begin
{$IFDEF SCOV}SCov(268);{$ENDIF}
                  { NB: the source casts `Item as TEquipment` BEFORE checking
                    `Item is TEquipment` (a latent EInvalidCast for non-equipment
                    dominator items); the IsClass check is hoisted here so a
                    non-equipment item is skipped instead of raising. }
                  if EngineIsClass(invItem, TEquipmentClassRef)
                     and (TEquipment(invItem).DominatorSeries <> TKling(loopShip).DominatorSeries)
                     and (((TEquipment(invItem).ItemType >= 43) and (TEquipment(invItem).ItemType <= 68))
                          or (TEquipment(invItem).ItemType = 73)) then
                  begin
{$IFDEF SCOV}SCov(269);{$ENDIF}
                    if TEquipment(invItem).EquippedFlag <> 0 then                 { EquippedFlag }
                    begin
{$IFDEF SCOV}SCov(270);{$ENDIF}
                      if TEquipment(invItem).BrokenFlag = 0 then                { BrokenFlag }
                      begin
{$IFDEF SCOV}SCov(271);{$ENDIF}
                        if TEquipment(invItem).CustomFaction = nil then         { CustomFaction = '' }
                          ownerShipPtr.ApplyItemDegradation(invItem, idkForce,
                              RandRangeState(5, 10, @TShip(loopShip).RandomState));
                      end;
                    end;
                  end;
                end;
              end;
          end;
      end;

      { -- Stage 29735 -- point-defense turrets shoot down nearby missiles. -- }
      TraceStageStar := 29735;
      if stepIndex mod (count div (PointDefensePassCount + 2)) = 0 then
      begin
{$IFDEF SCOV}SCov(272);{$ENDIF}
        if stepIndex div (count div (PointDefensePassCount + 2)) >= 1 then
        begin
{$IFDEF SCOV}SCov(273);{$ENDIF}
{$IFDEF STAR_OPT}
          pdTurretCount := ShipCountActiveArtefacts(loopShip, t_ArtPDTurret); { Class-A opt: was called twice }
{$ENDIF}
          if (stepIndex div (count div (PointDefensePassCount + 2)) <= PointDefensePassCount)
             and (not loopShip.IsHullDestroyed
                  and (loopShip.InNormalSpace
{$IFDEF STAR_OPT}
                       and ((pdTurretCount > 0)
{$ELSE}
                       and ((ShipCountActiveArtefacts(loopShip, t_ArtPDTurret) > 0)
{$ENDIF}
                            and ((Pointer(GetPlayer) = Pointer(loopShip)) or (not StasisModEnabled))))) then
          begin
{$IFDEF SCOV}SCov(274);{$ENDIF}
{$IFDEF STAR_OPT}
            for artefactIdx := 1 to pdTurretCount do
{$ELSE}
            for artefactIdx := 1 to ShipCountActiveArtefacts(loopShip, t_ArtPDTurret) do
{$ENDIF}
            begin
{$IFDEF SCOV}SCov(275);{$ENDIF}
              candIdx := 0;
              interceptedMissile := nil;
              nearestMissileDistance := 0;
              bestMissilePriority := -1;
              missilePriority := 0;
              pdRangeSq := (PointDefenseBaseRange + PointDefenseBonusRange)
                  * (PointDefenseBaseRange
                     + PointDefenseBonusRange
                       * (LongInt(nd_can_boost_artefact(loopShip, t_ArtPDTurret, nil, 0) and $FF) and 127));
              while Star.Missiles.Count > candIdx do
              begin
{$IFDEF SCOV}SCov(276);{$ENDIF}
                mslPtr := Star.Missiles[candIdx];
                Inc(candIdx);
                if (TMissile(mslPtr).OwnerShip <> loopShip)
                   and ((not EngineIsClass(loopShip, TTranclucatorClassRef))
                        or ((TTranclucator(loopShip).OwnerShip = nil)
                            or ((TMissile(mslPtr).OwnerShip = nil)
                                or ((TTranclucator(loopShip).OwnerShip <> TMissile(mslPtr).OwnerShip)
                                    and ((not EngineIsClass(TMissile(mslPtr).OwnerShip, TTranclucatorClassRef))
                                         or (TTranclucator(loopShip).OwnerShip
                                             <> TTranclucator(TMissile(mslPtr).OwnerShip).OwnerShip)))))) then
                begin
{$IFDEF SCOV}SCov(277);{$ENDIF}
                  missileDistance := Round(PointDistanceSquared_Vec(
                      MakeVec2(loopShip.PositionX, loopShip.PositionY),
                      MakeVec2(TMissile(mslPtr).PositionX, TMissile(mslPtr).PositionY)));
                  if missileDistance <= pdRangeSq then
                  begin
{$IFDEF SCOV}SCov(278);{$ENDIF}
                    if TMissile(mslPtr).Target = Pointer(loopShip) then
                      missilePriority := 3
                    else if (TMissile(mslPtr).Target <> nil)
                            and EngineIsClass(TMissile(mslPtr).Target, TShipClassRef)
                            and (TMissile(mslPtr).Target <> Pointer(TMissile(mslPtr).OwnerShip))
                            and (ShipGetRelationLevelToShip(TMissile(mslPtr).Target, loopShip) > 0)
                            and (ShipGetRelationLevelToShip(loopShip, TMissile(mslPtr).Target) > 0) then
                      missilePriority := 2
                    else if (TMissile(mslPtr).OwnerShip <> nil)
                            and ((ShipGetRelationLevelToShip(TMissile(mslPtr).OwnerShip, loopShip) <= 0)
                                 or (ShipGetRelationLevelToShip(loopShip, TMissile(mslPtr).OwnerShip) <= 0)) then
                      missilePriority := 1
                    else
                      Continue;
                    if (missilePriority >= bestMissilePriority)
                       and ((missilePriority <> bestMissilePriority)
                            or (missileDistance <= nearestMissileDistance)) then
                    begin
{$IFDEF SCOV}SCov(279);{$ENDIF}
                      nearestMissileDistance := missileDistance;
                      bestMissilePriority := missilePriority;
                      interceptedMissile := mslPtr;
                    end;
                  end;
                end;
              end;
              if interceptedMissile <> nil then
              begin
{$IFDEF SCOV}SCov(280);{$ENDIF}
                if recordFilm then
                begin
{$IFDEF SCOV}SCov(281);{$ENDIF}
                  effectFilm := CreateFilmEffect(SWeaponPDTurret, 0);
                  FilmSetWeaponEndpoints(stepIndex, effectFilm,
                      loopShip.FilmObject, TMissile(interceptedMissile).FilmObject);
                  FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, False, True);
                  FilmAttachObject(stepIndex, effectFilm);
                  effectFilm := CreateFilmEffect(SWeaponAsteroid, 0);
                  FilmSetObjectPosition(stepIndex, effectFilm,
                      MakeVec2(TMissile(interceptedMissile).PositionX, TMissile(interceptedMissile).PositionY));
                  FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, False, True);
                  FilmAttachObject(stepIndex, effectFilm);
                  FilmDetachObject(stepIndex, TMissile(interceptedMissile).FilmObject);
                  Star.PendingFilmObjectRemovals.Add(Pointer(TMissile(interceptedMissile).FilmObject));
                  ReleaseSpaceObject(@TMissile(interceptedMissile).Graphic);
                end;
                ObjectFree(interceptedMissile);
              end;
            end;
          end;
        end;
      end;

      { -- Stage 2974 -- can the player's cargo hook pull anything along the
         player's current path? (CanPull=0 only if every queued item lies
         ahead of the path's first node within hook range.) ---------------- }
      TraceStageStar := 2974;
      canPull := 1;
      pickPath := loopShip.MovementPath;                    { MovementPath }
      if (Pointer(GetPlayer) = Pointer(loopShip))
         and (loopShip.PickupTargets <> nil)                 { PickupTargets }
         and (loopShip.GetCargoHook <> nil)
         and (TSPath(pickPath).NodeCount <> 0) then               { MovementPath.NodeCount }
      begin
{$IFDEF SCOV}SCov(282);{$ENDIF}
        canPull := 0;
        for candIdx := 0 to TEngineList(loopShip.PickupTargets).Count - 1 do
        begin
{$IFDEF SCOV}SCov(283);{$ENDIF}
          pickTarget := TEngineList(loopShip.PickupTargets)[candIdx];
          closestNodeIndex := 0;
          if Star.Items.IndexOf(pickTarget) >= 0 then
          begin
{$IFDEF SCOV}SCov(284);{$ENDIF}
            itemPtr := EngineAsClass(pickTarget, TItemClassRef);
            pickNode := TSPath(pickPath).ActiveHead;              { ActiveHead }
            pickClosest := PointDistance(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY,
                PSPathNode(pickNode)^.PositionX, PSPathNode(pickNode)^.PositionY);
            if ShipGetCargoHookRange(loopShip) < pickClosest then Continue;
            closestNodeIndex := 0;
            pickNode := PSPathNode(pickNode)^.Next;              { Node.Next }
            for nodeIndex := 1 to TSPath(pickPath).NodeCount - 1 do
            begin
{$IFDEF SCOV}SCov(285);{$ENDIF}
              pickDistance := PointDistance(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY,
                  PSPathNode(pickNode)^.PositionX, PSPathNode(pickNode)^.PositionY);
              if ShipGetCargoHookRange(loopShip) >= pickDistance then
              begin
{$IFDEF SCOV}SCov(286);{$ENDIF}
                if pickDistance >= pickClosest then Break;
                if pickDistance < pickClosest then
                begin
{$IFDEF SCOV}SCov(287);{$ENDIF}
                  pickClosest := pickDistance;
                  closestNodeIndex := nodeIndex;
                  Break;
                end;
                pickNode := PSPathNode(pickNode)^.Next;
              end;
            end;
          end;
          if closestNodeIndex = 0 then
          begin
{$IFDEF SCOV}SCov(288);{$ENDIF}
            canPull := 1;
            Break;
          end;
        end;
      end;

      { -- Stage 2975 -- pull the nearest queued item toward the ship (and
         finish the pickup when within 5 units). ---------------------------- }
      TraceStageStar := 2975;
      if not ((StasisModEnabled and (Pointer(GetPlayer) <> Pointer(loopShip)))
              or ((loopShip.PickupTargets = nil)
                  or ((loopShip.GetCargoHook = nil) or (canPull = 0)))) then
      begin
{$IFDEF SCOV}SCov(289);{$ENDIF}
        canPull := 0;
        pulledItemCount := 0;
        for candIdx := TEngineList(loopShip.PickupTargets).Count - 1 downto 0 do
        begin
{$IFDEF SCOV}SCov(290);{$ENDIF}
          pickTarget := TEngineList(loopShip.PickupTargets)[candIdx];
          if Star.Items.IndexOf(pickTarget) >= 0 then
          begin
{$IFDEF SCOV}SCov(291);{$ENDIF}
            itemPtr := EngineAsClass(pickTarget, TItemClassRef);
{$IFDEF STAR_OPT}
            rawPickDistance := PointDistance(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY,
{$ELSE}
            pickDistance := PointDistance(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY,
{$ENDIF}
                loopShip.PositionX, loopShip.PositionY);
{$IFDEF STAR_OPT}
            pickDistance := rawPickDistance; { Class-A opt: raw value reused below instead of recomputed }
{$ENDIF}
            if ShipGetCargoHookRange(loopShip) < pickDistance then Continue;
            if loopShip.PickupPathUpdatesAllowed = 0 then Continue;       { PickupPathUpdatesAllowed }
            if pickDistance < 5.0 then
              CompleteItemPickup(itemPtr, loopShip)
            else
            begin
{$IFDEF SCOV}SCov(292);{$ENDIF}
              if (Pointer(loopShip) <> Pointer(nearestShip)) and (itemPtr = nearestItem) then
                pickDistance := pickDistance
                    - (2.5 - RemapClamped(pickDistance, 0.0, ShipGetCargoHookRange(loopShip), 1.0, 2.0))
                    - SeededRandomFloatRange(
                        LongWord(loopShip.Id + Galaxy.CurrentTurn), 0.1, 0.3)
              else
                pickDistance := pickDistance
                    - RemapClamped(pickDistance, 0.0, ShipGetCargoHookRange(loopShip),
                        ShipGetCargoHookMaxPullSpeed(loopShip), ShipGetCargoHookMinPullSpeed(loopShip))
                    - SeededRandomFloatRange(
                        LongWord(loopShip.Id + Galaxy.CurrentTurn), 0.1, 0.3);
              if TItem(itemPtr).DestroyFlag > 0 then
{$IFDEF STAR_OPT}
                pickDistance := Max(rawPickDistance * 0.99, pickDistance); { Class-A opt: was recomputed }
{$ELSE}
                pickDistance := Max(
                    PointDistance(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY,
                        loopShip.PositionX, loopShip.PositionY) * 0.99,
                    pickDistance);
{$ENDIF}
              if pickDistance < 1.0 then pickDistance := 1.0;
              pickAngle := ArcTan2(
                  TItem(itemPtr).PositionX - loopShip.PositionX,
                  -(TItem(itemPtr).PositionY - loopShip.PositionY));
              TItem(itemPtr).PositionX := Sin(pickAngle) * pickDistance + loopShip.PositionX;
              TItem(itemPtr).PositionY := loopShip.PositionY - Cos(pickAngle) * pickDistance;
              if not EngineIsClass(loopShip, TRuinsClassRef) then
              begin
{$IFDEF SCOV}SCov(293);{$ENDIF}
                loopShip.PositionX := Sin(pickAngle) * 0.01 + loopShip.PositionX;
                loopShip.PositionY := loopShip.PositionY - Cos(pickAngle) * 0.01;
              end;
              if recordFilm then
              begin
{$IFDEF SCOV}SCov(294);{$ENDIF}
                FilmSetObjectPosition(stepIndex, TItem(itemPtr).FilmObject,
                    MakeVec2(TItem(itemPtr).PositionX, TItem(itemPtr).PositionY));
                FilmSetObjectPosition(stepIndex, loopShip.FilmObject,
                    MakeVec2(loopShip.PositionX, loopShip.PositionY));
              end;
              Inc(pulledItemCount);
              if pickDistance < 5.0 then
                CompleteItemPickup(itemPtr, loopShip);
            end;
          end
          else
            ShipRemovePickupTarget(loopShip, pickTarget);
          canPull := 1;
          Break;
        end;
        if canPull <> 0 then
        begin
{$IFDEF SCOV}SCov(295);{$ENDIF}
          Inc(shipLoopIdx);
          Continue;
        end;
      end;

      { -- Stage 2976 -- an overloaded NPC sheds cargo. ---------------------- }
      TraceStageStar := 2976;
      if (not StasisModEnabled) and (loopShip.CargoFreeSpace < 0)
         and (Pointer(GetPlayer) <> Pointer(loopShip)) then
      begin
{$IFDEF SCOV}SCov(296);{$ENDIF}
        TShip(loopShip).AutoEquipInventory;
        TShip(loopShip).DropCargoUntilNotOverloaded;
        TShip(loopShip).AutoEquipInventory;
        if loopShip.CargoFreeSpace <= 0 then
          loopShip.ClearPickupTargets;
      end;

      { -- Stage 2977/2978 -- the ship's own movement step. ------------------- }
      TraceStageStar := 2977;
      if (not StasisModEnabled) or (Pointer(GetPlayer) = Pointer(loopShip)) then
      begin
{$IFDEF SCOV}SCov(297);{$ENDIF}
        if (nd_ship_process_movement(loopShip, Ord(recordFilm), stepIndex) and $FF) = 0 then
          Inc(shipLoopIdx);
      end
      else
        Inc(shipLoopIdx);
    end;

    { -- Stage 2980 (aGalaxy.pas:17163-17221) -- at step count/4 (film only):
       retire wormhole "Holes" attached to this star once nobody is jumping
       through them and their lifetime/mission condition has lapsed. ------- }
    TraceStageStar := 2980;
{$IFDEF STAR_OPT}
    if recordFilm and (LongWord(countShr2) = LongWord(stepIndex)) then
{$ELSE}
    if recordFilm and (LongWord(LongWord(count) shr 2) = LongWord(stepIndex)) then
{$ENDIF}
    begin
{$IFDEF SCOV}SCov(298);{$ENDIF}
      entryIndex := 0;
      while Galaxy.Holes.Count > entryIndex do
      begin
{$IFDEF SCOV}SCov(299);{$ENDIF}
        holePtr := Galaxy.Holes[entryIndex];
        if (THole(holePtr).Star1 <> Star)
           and (THole(holePtr).Star2 <> Star) then
          Inc(entryIndex)
        else
        begin
{$IFDEF SCOV}SCov(300);{$ENDIF}
          if ((THole(holePtr).HoleType = 1)
              and (Galaxy.CurrentTurn - THole(holePtr).CreatedTurn > 200))
             or ((THole(holePtr).HoleType = 3)
                 or ((THole(holePtr).HoleType = 4)
                     and ((Galaxy.KellerMissionState = 5)
                          and (GalaxyScaleIntByTechLevel(1, 10)
                               < Galaxy.CurrentTurn - THole(holePtr).CreatedTurn)))
                 or ((THole(holePtr).HoleType = 4) and (KellerShip = nil))) then
          begin
{$IFDEF SCOV}SCov(301);{$ENDIF}
            holeShipIdx := 0;
            holeShipCount := TStar(THole(holePtr).Star1).Ships.Count;
            while holeShipIdx < holeShipCount do
            begin
{$IFDEF SCOV}SCov(302);{$ENDIF}
              ownerShipPtr := TShip(TStar(THole(holePtr).Star1).Ships[holeShipIdx]);
              if (ownerShipPtr.Order = soJumpHole) and (ownerShipPtr.OrderTarget = holePtr) then Break;
              Inc(holeShipIdx);
            end;
            if holeShipIdx >= holeShipCount then
            begin
{$IFDEF SCOV}SCov(303);{$ENDIF}
              holeShipIdx := 0;
              holeShipCount := TStar(THole(holePtr).Star2).Ships.Count;
              while holeShipIdx < holeShipCount do
              begin
{$IFDEF SCOV}SCov(304);{$ENDIF}
                ownerShipPtr := TShip(TStar(THole(holePtr).Star2).Ships[holeShipIdx]);
                if (ownerShipPtr.Order = soJumpHole) and (ownerShipPtr.OrderTarget = holePtr) then Break;
                Inc(holeShipIdx);
              end;
              if holeShipIdx >= holeShipCount then
              begin
{$IFDEF SCOV}SCov(305);{$ENDIF}
                if THole(holePtr).FilmObjectId <> 0 then
                begin
{$IFDEF SCOV}SCov(306);{$ENDIF}
                  ReleaseSpaceObject(@THole(holePtr).Graphic);          { &Hole.Graphic }
                  Star.PendingFilmObjectRemovals.Add(Pointer(THole(holePtr).FilmObjectId));
                  FilmSetHoleState(stepIndex, THole(holePtr).FilmObjectId, 2);
                end;
                if THole(holePtr).HoleType = 4 then
                  Galaxy.KellerMissionState := 0;
                Galaxy.Holes.Delete(entryIndex);
                ObjectFree(holePtr);
                Dec(entryIndex);
              end;
            end;
          end;
          Inc(entryIndex);
        end;
      end;
    end;

    { -- Stage 2990/2999 -- close the step: advance film objects, bump the
       step counter, promote items referenced by explosions to DestroyFlag>=1. }
    TraceStageStar := 2990;
    if recordFilm then
      FilmAdvanceObjects(stepIndex);
    Inc(stepIndex);
    Star.CurrentStepIndex := stepIndex;
    for candIdx := 0 to Star.ReferencedItems.Count - 1 do
    begin
{$IFDEF SCOV}SCov(307);{$ENDIF}
      itemPtr := Star.ReferencedItems[candIdx];
      if Star.Items.IndexOf(itemPtr) >= 0 then
        TItem(itemPtr).DestroyFlag := Max(1, TItem(itemPtr).DestroyFlag);
    end;
    Star.ReferencedItems.Clear;
  end;

  { -- Stage 29999 (aGalaxy.pas:17237-17280) -- after the last simulation
     step: run the 11th item-script phase, sweep items now inside the star,
     and finish any deferred ship deaths. ---------------------------------- }
  TraceStageStar := 29999;
  Star.ProcessItemScripts(11);
  entryIndex := 0;
  while Star.Items.Count > entryIndex do
  begin
{$IFDEF SCOV}SCov(308);{$ENDIF}
    itemPtr := Star.Items[entryIndex];
    if Star.DamageRadius * Star.DamageRadius
       > Sqr(TItem(itemPtr).PositionX) + Sqr(TItem(itemPtr).PositionY) then
    begin
{$IFDEF SCOV}SCov(309);{$ENDIF}
      Star.ClearItemReferences(itemPtr);
      if recordFilm then
      begin
{$IFDEF SCOV}SCov(310);{$ENDIF}
        ReleaseSpaceObject(@TItem(itemPtr).GraphObject);
        Star.PendingFilmObjectRemovals.Add(Pointer(TItem(itemPtr).FilmObject));
      end;
      Star.Items.Delete(entryIndex);
      ObjectFree(itemPtr);
    end
    else
      Inc(entryIndex);
  end;
  for tailIdx := 0 to Star.Ships.Count - 1 do
  begin
{$IFDEF SCOV}SCov(311);{$ENDIF}
    sh := TShip(Star.Ships[tailIdx]);
    if (sh.DestroyQueued <> 0)
       and ((not sh.IsHullDestroyed) and ((Pointer(GetPlayer) <> Pointer(sh)) or (CurrentScreenId = 16))) then
    begin
{$IFDEF SCOV}SCov(312);{$ENDIF}
      sh.ScriptItemsAct(satOnDeath, nil, nil, 0);
      sh.GetHull.HullPoints := 0;
      if sh.IsHullDestroyed and (GetPlayer <> nil) then
        PlayerProcessShipDestructionQuests(GetPlayer, sh);
      TShip(sh).RefreshDerivedStats(True);
      if recordFilm
         and ((sh.FilmObject <> 0)
              and ((sh.CurrentPlanet = nil) and (sh.DockedTo = nil))) then
      begin
{$IFDEF SCOV}SCov(313);{$ENDIF}
        effectFilm := CreateFilmEffect(SWeaponNoGraph, 0);
        FilmSetWeaponEndpoints(stepIndex, effectFilm,
            sh.FilmObject, sh.FilmObject);
        FilmSetWeaponHit(stepIndex, effectFilm, 0, 0, sh.IsHullDestroyed, True);
        FilmAttachObject(stepIndex, effectFilm);
      end;
      StarClearShipReferences(Star, sh);
    end;
  end;

  { -- Stage 30 (aGalaxy.pas:17282-17329) -- camera path for the player's
     film: resample PlayerFilmPath into a speed-limited polyline. ------------ }
  TraceStageStar := 30;
  if recordFilm and (Star.PlayerFilmPath <> nil) then
  begin
{$IFDEF SCOV}SCov(314);{$ENDIF}
    camWorkCount := 0;
    SPathAppendWaypoint(Star.PlayerFilmPath, MakeVec2(GetPlayer.PositionX, GetPlayer.PositionY), stepIndex);
    camNode := TSPath(Star.PlayerFilmPath).ActiveHead;                 { ActiveHead }
    camPoint := MakeVec2(PSPathNode(camNode)^.PositionX, PSPathNode(camNode)^.PositionY);
    camStep := Round(PSPathNode(camNode)^.Heading);                       { Node.Heading }
    camNode := PSPathNode(camNode)^.Next;                             { Node.Next }
    while (camNode <> nil) and not (camStep < Round(PSPathNode(camNode)^.Heading)) do
      camNode := PSPathNode(camNode)^.Next;
    while camNode <> nil do
    begin
{$IFDEF SCOV}SCov(315);{$ENDIF}
      camCount := Round(PSPathNode(camNode)^.Heading) - camStep + 1;
      workValue := PointDistance(camPoint.X, camPoint.Y,
          PSPathNode(camNode)^.PositionX, PSPathNode(camNode)^.PositionY);
      if (workValue > 200.0)
         or ((workValue > 0.0) and (TSPath(Star.PlayerFilmPath).ActiveTail = camNode)) then  { ActiveTail }
      begin
{$IFDEF SCOV}SCov(316);{$ENDIF}
        camDelta.X := (PSPathNode(camNode)^.PositionX - camPoint.X) / workValue;
        camDelta.Y := (PSPathNode(camNode)^.PositionY - camPoint.Y) / workValue;
        workValue := workValue / camCount;
        if (camWorkCount = 0) or (TSPath(Star.PlayerFilmPath).ActiveTail = camNode) then
        begin
{$IFDEF SCOV}SCov(317);{$ENDIF}
          if FastCameraSpeed < workValue then workValue := FastCameraSpeed;
          if CameraSpeed < workValue then camWorkCount := 1;
        end
        else
        begin
{$IFDEF SCOV}SCov(318);{$ENDIF}
          if CameraSpeed < workValue then workValue := CameraSpeed;
        end;
        camDelta.X := camDelta.X * workValue;
        camDelta.Y := camDelta.Y * workValue;
        for tailIdx := 0 to camCount - 1 do
        begin
{$IFDEF SCOV}SCov(319);{$ENDIF}
          camPoint.X := camPoint.X + camDelta.X;
          camPoint.Y := camPoint.Y + camDelta.Y;
          Inc(camStep);
        end;
      end;
      camNode := PSPathNode(camNode)^.Next;
      while (camNode <> nil) and not (camStep < Round(PSPathNode(camNode)^.Heading)) do
        camNode := PSPathNode(camNode)^.Next;
    end;
    ObjectFree(Star.PlayerFilmPath);
    Star.PlayerFilmPath := nil;
  end;

  { -- Stage 31 (aGalaxy.pas:17331-17346) ------------------------------------ }
  TraceStageStar := 31;
  for tailIdx := 0 to Star.Ships.Count - 1 do
  begin
{$IFDEF SCOV}SCov(320);{$ENDIF}
    sh := TShip(Star.Ships[tailIdx]);
    ShipClearCompletedTakeoffOrHoleOrder(sh, stepIndex, recordFilm);
    if ((sh.InterceptorGraphic <> nil) and (sh.InterceptorPassesRemaining = 0))
       or ((not sh.InNormalSpace) and (sh.InterceptorPassesRemaining > 0)) then
    begin
{$IFDEF SCOV}SCov(321);{$ENDIF}
      if sh.AuxiliaryFilmObject <> 0 then                            { AuxiliaryFilmObject }
        FilmDetachObject(stepIndex, sh.AuxiliaryFilmObject);
      sh.InterceptorSourceShip := nil;
      sh.InterceptorPassesRemaining := 0;
    end;
  end;
  if GetPlayer <> nil then
    CheckTranclucatorFleetAchievement;

  { -- Stage 32 (aGalaxy.pas:17348-17391) -- moving drops that never got
     inserted (turn ended first) are dropped at their destination; every
     TMovingDropItem record is freed and the list emptied. ----------------- }
  TraceStageStar := 32;
  entryCount := Star.MovingDropItems.Count;
  for entryIndex := 0 to entryCount - 1 do
  begin
{$IFDEF SCOV}SCov(322);{$ENDIF}
    movingDrop2 := PMovingDropItem(Star.MovingDropItems[entryIndex]);
    if (movingDrop2^.InsertedIntoStar = 0) and (movingDrop2^.Payload <> nil) then
    begin
{$IFDEF SCOV}SCov(323);{$ENDIF}
      itemPtr := EngineAsClass(movingDrop2^.Payload, TItemClassRef);
      if EngineIsClass(itemPtr, TArtefactTranclucatorClassRef) and (movingDrop2^.DeployTranclucator <> 0) then
      begin
{$IFDEF SCOV}SCov(324);{$ENDIF}
        artTranc := EngineAsClass(itemPtr, TArtefactTranclucatorClassRef);
        trancPtr := EngineAsClass(TArtefactTranclucator(artTranc).Ship, TTranclucatorClassRef);
        Star.Ships.Add(trancPtr);
        TArtefactTranclucator(artTranc).Ship := nil;
        TTranclucator(trancPtr).CurrentStar := Star;
        TTranclucator(trancPtr).PositionX := movingDrop2^.Destination.X;
        TTranclucator(trancPtr).PositionY := movingDrop2^.Destination.Y;
        TShip(trancPtr).MovementDirection := 0.0;
        movingDrop2^.Payload := nil;
        movingDrop2^.InsertedIntoStar := 1;
        ObjectFree(itemPtr);
        if recordFilm then
        begin
{$IFDEF SCOV}SCov(325);{$ENDIF}
          TTranclucator(trancPtr).FilmObject :=
              FilmAddObject(TTranclucator(trancPtr).Id, TTranclucator(trancPtr).Graphic);
          FilmDetachObject(0, TTranclucator(trancPtr).FilmObject);
          FilmSetObjectPosition(stepIndex, TTranclucator(trancPtr).FilmObject,
              MakeVec2(Star.PositionX, Star.PositionY));
          FilmSetObjectAngle(stepIndex, TTranclucator(trancPtr).FilmObject, 0);
          FilmSetObjectAlpha(stepIndex, TTranclucator(trancPtr).FilmObject, 255);
          FilmAttachObject(stepIndex, TTranclucator(trancPtr).FilmObject);
        end;
      end
      else
      begin
{$IFDEF SCOV}SCov(326);{$ENDIF}
        TItem(itemPtr).PositionX := movingDrop2^.Destination.X;
        TItem(itemPtr).PositionY := movingDrop2^.Destination.Y;
        Star.Items.Add(itemPtr);
        movingDrop2^.InsertedIntoStar := 1;
        movingDrop2^.Payload := nil;
        if recordFilm then
        begin
{$IFDEF SCOV}SCov(327);{$ENDIF}
          TItem(itemPtr).FilmObject :=
              FilmAddObject(TItem(itemPtr).Id, ItemGetGraphObject(itemPtr));
          FilmDetachObject(0, TItem(itemPtr).FilmObject);
          FilmSetObjectPosition(stepIndex, TItem(itemPtr).FilmObject,
              MakeVec2(Star.PositionX, Star.PositionY));
          FilmAttachObject(stepIndex, TItem(itemPtr).FilmObject);
        end;
      end;
    end;
    movingDrop2^.Payload := nil;
  end;
  { Leave the list intact during placement. Unlink records before freeing
    them so an exception cannot expose a freed record to TStar.Destroy. }
  for entryIndex := entryCount - 1 downto 0 do
  begin
    movingDrop2 := PMovingDropItem(Star.MovingDropItems[entryIndex]);
    Star.MovingDropItems.Delete(entryIndex);
    FreeEC(movingDrop2);
  end;

  { -- Stage 33 (aGalaxy.pas:17393-17403) ------------------------------------ }
  TraceStageStar := 33;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(328);{$ENDIF}
    Inc(stepIndex);
    Star.CurrentStepIndex := stepIndex;
    FilmBeginTrailingEffects(stepIndex);
    Inc(stepIndex);
    Star.CurrentStepIndex := stepIndex;
  end;
  if recordFilm then
    FilmReleaseWeaponEffects(stepIndex);

  { -- Stage 34 (aGalaxy.pas:17405-17412) ------------------------------------ }
  TraceStageStar := 34;
  ClearCombatEvents(Star.CombatEvents);

  { -- Stage 35 (aGalaxy.pas:17414-17425) ------------------------------------ }
  TraceStageStar := 35;
  if (not recordFilm) and ((GetPlayer <> nil) and (Pointer(GetPlayer.CurrentStar) <> Pointer(Star))) then
  begin
{$IFDEF SCOV}SCov(329);{$ENDIF}
    shipLoopIdx := 0;
    while Star.Ships.Count > shipLoopIdx do
    begin
{$IFDEF SCOV}SCov(330);{$ENDIF}
      sh := TShip(Star.Ships[shipLoopIdx]);
      if sh.IsHullDestroyed and EngineIsClass(sh, TRangerClassRef) then
        ShipTryRelocateUnseenShip(sh);
      Inc(shipLoopIdx);
    end;
  end;

  { -- Stage 36 (aGalaxy.pas:17427-17460) -- ships docked to a destroyed
     carrier die with it (a destroyed player station ends the game). ------- }
  TraceStageStar := 36;
  shipLoopIdx := 0;
  while Star.Ships.Count > shipLoopIdx do
  begin
{$IFDEF SCOV}SCov(331);{$ENDIF}
    sh := TShip(Star.Ships[shipLoopIdx]);
    if (sh.DockedTo <> nil) and sh.DockedTo.IsHullDestroyed then
    begin
{$IFDEF SCOV}SCov(332);{$ENDIF}
      sh.ScriptItemsAct(satOnDeath, nil, nil, 0);
      StarClearShipReferences(Star, sh);
      sh.DockedTo := nil;
      sh.GetHull.HullPoints := 0;
      if sh.IsHullDestroyed then
      begin
{$IFDEF SCOV}SCov(333);{$ENDIF}
        if GetPlayer <> nil then
        begin
{$IFDEF SCOV}SCov(334);{$ENDIF}
          PlayerProcessShipDestructionQuests(GetPlayer, sh);
          if Pointer(GetPlayer) = Pointer(sh) then
          begin
{$IFDEF SCOV}SCov(335);{$ENDIF}
            ScoreScreenRecordPlayerResult(False);
            deathEvent := GalaxyAddEventPlayerDeath;
            GalaxyEventAddTextDataStationDestroyed(deathEvent);
          end;
        end;
      end;
      shipLoopIdx := 0;
      if recordFilm and (sh.FilmObject = 0) then
      begin
{$IFDEF SCOV}SCov(336);{$ENDIF}
        sh.FilmObject := FilmAddObject(sh.Id, sh.Graphic);
        FilmDetachObject(0, sh.FilmObject);
      end;
    end
    else
      Inc(shipLoopIdx);
  end;

  { -- Stage 37 (aGalaxy.pas:17462-17538) -- remove destroyed ships (and
     release their film objects), wind down finished interceptor beams. ---- }
  TraceStageStar := 37;
  shipLoopIdx := 0;
  stationDestroyed := 0;
  while Star.Ships.Count > shipLoopIdx do
  begin
{$IFDEF SCOV}SCov(337);{$ENDIF}
    sh := TShip(Star.Ships[shipLoopIdx]);
    if sh.IsHullDestroyed then
    begin
{$IFDEF SCOV}SCov(338);{$ENDIF}
      if recordFilm then
      begin
{$IFDEF SCOV}SCov(339);{$ENDIF}
        entryCount := sh.Inventory.Count;
        for entryIndex := 0 to entryCount - 1 do
        begin
{$IFDEF SCOV}SCov(340);{$ENDIF}
          itemPtr := sh.Inventory[entryIndex];
          if FilmContainsObject(TItem(itemPtr).FilmObject) then
          begin
{$IFDEF SCOV}SCov(341);{$ENDIF}
            FilmReleaseObject(stepIndex, TItem(itemPtr).FilmObject);
            ReleaseSpaceObject(@TItem(itemPtr).GraphObject);
          end;
        end;
        entryCount := TEngineList(sh.Artefacts).Count;
        for entryIndex := 0 to entryCount - 1 do
        begin
{$IFDEF SCOV}SCov(342);{$ENDIF}
          itemPtr := TEngineList(sh.Artefacts)[entryIndex];
          if FilmContainsObject(TItem(itemPtr).FilmObject) then
          begin
{$IFDEF SCOV}SCov(343);{$ENDIF}
            FilmReleaseObject(stepIndex, TItem(itemPtr).FilmObject);
            ReleaseSpaceObject(@TItem(itemPtr).GraphObject);
          end;
        end;
        if sh.FilmObject = 0 then
        begin
{$IFDEF SCOV}SCov(344);{$ENDIF}
          sh.FilmObject := FilmAddObject(sh.Id, sh.Graphic);
          FilmDetachObject(0, sh.FilmObject);
        end;
        if sh.FilmObject <> 0 then
        begin
{$IFDEF SCOV}SCov(345);{$ENDIF}
          FilmReleaseObject(stepIndex, sh.FilmObject);
          ReleaseSpaceObject(@sh.Graphic);                  { &Ship.Graphic }
        end;
        if sh.AuxiliaryFilmObject <> 0 then
        begin
{$IFDEF SCOV}SCov(346);{$ENDIF}
          FilmReleaseObject(stepIndex, sh.AuxiliaryFilmObject);
          ReleaseSpaceObject(@sh.InterceptorGraphic);                  { &Ship.InterceptorGraphic }
        end;
      end;
      if EngineIsClass(sh, TRuinsClassRef) then
        stationDestroyed := 1;
      if Pointer(GetPlayer) = Pointer(sh) then
      begin
{$IFDEF SCOV}SCov(347);{$ENDIF}
        ScoreScreenRecordPlayerResult(False);
        while ((CurrentScreenId = 19) or (CurrentScreenId = 21))
              and (Galaxy.ScoreScreenDismissed = 0) do
          Sleep(1);
        Galaxy.ScoreScreenDismissed := 0;
      end;
      Star.Ships.Delete(shipLoopIdx);
      ObjectFree(sh);
    end
    else
    begin
{$IFDEF SCOV}SCov(348);{$ENDIF}
      if not sh.InNormalSpace then
        sh.InterceptorPassesRemaining := 0;
      if (sh.InterceptorPassesRemaining <= 0) and (sh.InterceptorGraphic <> nil) then
      begin
{$IFDEF SCOV}SCov(349);{$ENDIF}
        if recordFilm and (sh.AuxiliaryFilmObject <> 0) then
        begin
{$IFDEF SCOV}SCov(350);{$ENDIF}
          FilmReleaseObject(stepIndex, sh.AuxiliaryFilmObject);
          ReleaseSpaceObject(@sh.InterceptorGraphic);
        end;
        ShipClearIncomingInterceptors(sh);
      end;
      Inc(shipLoopIdx);
    end;
  end;
  if (stationDestroyed <> 0) and (GetPlayer <> nil) then
    PlayerRefreshStorageBubbles(GetPlayer);

  { -- Stage 38 (aGalaxy.pas:17540-17591) -- a Tranclucator that caught up
     with its owner is packed back into an artefact in the owner's hold. --- }
  TraceStageStar := 38;
  shipLoopIdx := 0;
  while Star.Ships.Count > shipLoopIdx do
  begin
{$IFDEF SCOV}SCov(351);{$ENDIF}
    sh := TShip(Star.Ships[shipLoopIdx]);
    if EngineIsClass(sh, TTranclucatorClassRef)
       and ((TTranclucator(sh).FollowOwner <> 0) and (TTranclucator(sh).OwnerShip <> nil)) then
    begin
{$IFDEF SCOV}SCov(352);{$ENDIF}
      ownerShipPtr := TShip(TTranclucator(sh).OwnerShip);
      if ((ownerShipPtr.CurrentPlanet <> nil)
          and (PointDistanceSquared_Vec(
                 MakeVec2(sh.PositionX, sh.PositionY),
                 PlanetGetPosition(ownerShipPtr.CurrentPlanet)) < 25.0))
         or (((ownerShipPtr.DockedTo <> nil)
              and (PointDistanceSquared_Vec(
                     MakeVec2(sh.PositionX, sh.PositionY),
                     MakeVec2(ownerShipPtr.DockedTo.PositionX, ownerShipPtr.DockedTo.PositionY)) < 25.0))
             or (ownerShipPtr.InNormalSpace
                 and (PointDistanceSquared_Vec(
                        MakeVec2(sh.PositionX, sh.PositionY),
                        MakeVec2(ownerShipPtr.PositionX, ownerShipPtr.PositionY)) < 25.0))) then
      begin
{$IFDEF SCOV}SCov(353);{$ENDIF}
        StarHandleObjectLeavingStar(Star, sh);
        sh.EnemyShip := nil;                               { EnemyShip }
        sh.TruceShip := nil;                               { TruceShip }
        sh.PartnerShip := nil;                               { PartnerShip }
        sh.OrderNone(False);
        sh.AfterburnerActive := 0;                                    { AfterburnerActive }
        for entryIndex := 1 to sh.WeaponCount do
          TWeapon(ShipWeapon(sh, entryIndex)).Target := nil;      { Weapon.Target }
        if recordFilm then
          FilmDetachObject(stepIndex, sh.FilmObject);
        Star.Ships.Delete(shipLoopIdx);
        sh.CurrentStar := nil;                                { CurrentStar }
        if sh.ScriptShip <> nil then                        { ScriptShip }
          ScriptUnbindShip(TScriptShip(EngineAsClass(sh.ScriptShip, TScriptShipClassRef)).Script, sh);
        storedTranc := Pointer(Tcedr(Pointer(F_TArtefact_Create))(TArtefactTranclucatorClassRef, 1));
        nd_init_tranclucator(storedTranc, sh.GetHull.OwnerId, ownerShipPtr, sh);
        if sh.GetEngine <> nil then
          TEngine(sh.GetEngine).OutputPercent := 100;                       { Engine.OutputPercent }
        TranclucatorTransferUnequippedCargo(sh, ownerShipPtr);
        TEngineList(ownerShipPtr.Artefacts).Add(storedTranc);
        TShip(ownerShipPtr).RefreshDerivedStats(True);
        TTranclucator(sh).FollowOwner := 0;                                    { FollowOwner := False }
        sh.ScriptItemsAct(satOnTrancPacking, storedTranc, ownerShipPtr, 0);
        ownerShipPtr.ScriptItemsAct(satOnTrancPacking, storedTranc, ownerShipPtr, 0);
      end
      else
        Inc(shipLoopIdx);
    end
    else
      Inc(shipLoopIdx);
  end;

  { -- Stage 39 (aGalaxy.pas:17593-17616) -- retire jump-gate film objects
     used this turn; prune weapon targets that left the star. ------------- }
  TraceStageStar := 39;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(354);{$ENDIF}
    shipLoopIdx := 0;
    while Galaxy.JumpGates.Count > shipLoopIdx do
    begin
{$IFDEF SCOV}SCov(355);{$ENDIF}
      gatePtr := Galaxy.JumpGates[shipLoopIdx];
      if PJumpGateEntry(gatePtr)^.UsedThisTurn <> 0 then                            { UsedThisTurn }
      begin
{$IFDEF SCOV}SCov(356);{$ENDIF}
        FilmReleaseObject(stepIndex, PJumpGateEntry(gatePtr)^.GateFilmId);      { GateFilmId }
        if PJumpGateEntry(gatePtr)^.EffectFilmId <> 0 then                       { EffectFilmId }
          FilmReleaseObject(stepIndex, PJumpGateEntry(gatePtr)^.EffectFilmId);
        Galaxy.JumpGates.Delete(shipLoopIdx);
        if PPointer(gatePtr)^ <> nil then
          ReleaseSpaceObject(gatePtr);                                        { &Gate }
        if PJumpGateEntry(gatePtr)^.Effect <> nil then
          ReleaseSpaceObject(@PJumpGateEntry(gatePtr)^.Effect);                { &Effect }
        FreeEC(gatePtr);
      end
      else
        Inc(shipLoopIdx);
    end;
  end;
  StarPruneWeaponTargetsAfterTurn(Star);

  { -- Stage 40 (aGalaxy.pas:17618-17636) ------------------------------------ }
  TraceStageStar := 40;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(357);{$ENDIF}
    entryCount := Star.PendingFilmObjectRemovals.Count;
    for entryIndex := 0 to entryCount - 1 do
      FilmReleaseObject(stepIndex, LongInt(Star.PendingFilmObjectRemovals[entryIndex]));
    Star.PendingFilmObjectRemovals.Clear;
  end;
  Star.ReferencedItems.Clear;
  TEFilm(PrimaryFilm).PlayerCombatRecorded := Ord(recordFilm and (Star.PlayerCombatOccurred <> 0));
  for tailIdx := Star.Ships.Count - 1 downto 0 do
    VCall(Star.Ships[tailIdx], $C4);                                          { Ship.RefreshCurrentStanding }
  StarRefreshDerivedStats(Star);

{$IFDEF STAR_OPT}
  { -- Stage 41 (aGalaxy.pas:17638-17655) ------------------------------------
     NOTE: this second RefreshCurrentStanding pass looked redundant with the
     Stage-40 one at first glance (same loop, nothing obviously mutated the
     ships in between) -- REJECTED as an optimization target after checking
     TStar.RefreshDerivedStats (aGalaxy.pas:12722): it calls UpdateControlFaction,
     which (via GetControlPresence) reads each ship's CurrentStanding that the
     FIRST pass just set, to recompute Star.ControlFaction; TPlayer.RefreshCurrentStanding
     (aPlayer.pas:4355) then reads CurrentStar.ControlFaction back. The two
     passes are a genuine 2-step fixed-point (standings -> ControlFaction ->
     standings), not a duplicate -- do not collapse them. -------------------------- }
  TraceStageStar := 41;
{$ELSE}
  { -- Stage 41 (aGalaxy.pas:17638-17655) ------------------------------------ }
  TraceStageStar := 41;
{$ENDIF}
  if (not PlayerStarDayPrepared) and (not StasisModEnabled) then
    for tailIdx := 0 to Star.Planets.Count - 1 do
      if Assigned(PlanetNextDayHook) then
        PlanetNextDayHook(Star.Planets[tailIdx])           { planet hook: port/timer/exc-trace }
      else
        Tce(Pointer(ADDR_TPlanet_NextDay))(Star.Planets[tailIdx]);  { Planet=0: engine original }
  for tailIdx := Star.Ships.Count - 1 downto 0 do
    VCall(Star.Ships[tailIdx], $C4);
  if (Star.LiberationRewardsPending <> 0) and (GetPlayer <> nil) then
  begin
{$IFDEF SCOV}SCov(358);{$ENDIF}
    PlayerProcessSystemLiberationRewards(GetPlayer, Star);
    Star.LastLiberationRewardsTurn := Galaxy.CurrentTurn;
    Star.LiberationRewardsPending := 0;
  end;

  { -- Stage 42 (aGalaxy.pas:17657-17691) -- film "activity" bookkeeping
     (drives the travel-time-scaling of the played-back turn) and archiving. }
  TraceStageStar := 42;
  if recordFilm then
  begin
{$IFDEF SCOV}SCov(359);{$ENDIF}
    if Star.PlayerCombatOccurred <> 0 then
    begin
{$IFDEF SCOV}SCov(360);{$ENDIF}
      TEFilm(PrimaryFilm).InitialActivity := 0;                             { InitialActivity }
      TEFilm(PrimaryFilm).FinalActivity := 0;                             { FinalActivity }
    end
    else
    begin
{$IFDEF SCOV}SCov(361);{$ENDIF}
      TEFilm(PrimaryFilm).InitialActivity := LongInt(PreviousFilmActivityPtr^);
      TEFilm(PrimaryFilm).FinalActivity := TEFilm(PrimaryFilm).InitialActivity;
      workValue := EstimatePlayerTravelTurns;
      if PreviousFilmActivityPtr^ = 0 then
      begin
{$IFDEF SCOV}SCov(362);{$ENDIF}
        if workValue >= 1.0 then
          TEFilm(PrimaryFilm).FinalActivity := 1;
      end
      else
      begin
{$IFDEF SCOV}SCov(363);{$ENDIF}
        if PreviousFilmActivityPtr^ = 1 then
        begin
{$IFDEF SCOV}SCov(364);{$ENDIF}
          if workValue >= 2.0 then
            TEFilm(PrimaryFilm).FinalActivity := 2;
        end
        else
        begin
{$IFDEF SCOV}SCov(365);{$ENDIF}
          if (PreviousFilmActivityPtr^ = 2) and (workValue <= 2.0) then
            TEFilm(PrimaryFilm).FinalActivity := 1;
        end;
      end;
      PreviousFilmActivityPtr^ := LongWord(TEFilm(PrimaryFilm).FinalActivity);
    end;
    FilmHistoryAddFilm;
  end;

  { -- Stage 43 (aGalaxy.pas:17693-17722) -- the Terron boss arriving at the
     star swaps the star's sprite to its post-Terron variant. ------------- }
  TraceStageStar := 43;
  if (Galaxy.TerronToStarTurn > 0) and (Galaxy.TerronToStarTurn < TerronTransformationFlag) then
  begin
{$IFDEF SCOV}SCov(366);{$ENDIF}
    if TerronShip <> nil then
    begin
{$IFDEF SCOV}SCov(367);{$ENDIF}
      if TerronShip.CurrentStar = Star then
      begin
{$IFDEF SCOV}SCov(368);{$ENDIF}
        if PointDistanceSquared_Vec(MakeVec2(-100.0, -100.0),
             MakeVec2(TerronShip.PositionX, TerronShip.PositionY)) < 25.0 then
        begin
{$IFDEF SCOV}SCov(369);{$ENDIF}
          Galaxy.TerronToStarTurn := Galaxy.CurrentTurn or TerronTransformationFlag;
          gfxPtr := Star.Graphic;
          TObjectSE(gfxPtr).GraphKey := WideString('Star.TerronAfter');
          Tced(PPointer(PtrUInt(PPointer(gfxPtr)^) + $50)^)(gfxPtr,
              LongInt(BlockPathGet(MainConfigRoot, WideString('SE.') + TObjectSE(gfxPtr).GraphKey)));
          if GetPlayer <> nil then
          begin
{$IFDEF SCOV}SCov(370);{$ENDIF}
            if Pointer(GetPlayer.CurrentStar) <> Pointer(Star) then
            begin
{$IFDEF SCOV}SCov(371);{$ENDIF}
              TerronShip.Order := 3;                        { Order := soJump }
              TerronShip.OrderTarget := Pointer(Star);          { OrderTarget }
              TerronShip.InHyperspace := 1;                        { InHyperspace }
              TerronShip.OrderStateData := 2;                     { OrderStateData }
              TerronShip.PositionX := 0.0;
              TerronShip.PositionY := 0.0;
            end;
          end;
        end;
      end;
    end;
  end;

  { -- Stage 44 (aGalaxy.pas:17724-17737) ------------------------------------ }
  TraceStageStar := 44;
  if (GetPlayer <> nil)
     and ((Pointer(GetPlayer.CurrentStar) = Pointer(Star))
          and ((AutoBattleShip <> nil)
               and ((TShip(AutoBattleShip).CurrentStar <> Star)
                    or (not TShip(AutoBattleShip).InNormalSpace)))) then
  begin
{$IFDEF SCOV}SCov(372);{$ENDIF}
    SetAutoBattleShip(nil);
    GetPlayer.OrderNone(False);
  end;
  Star.RecordingTurnFilm := 0;
  if (GetPlayer <> nil) and (Pointer(GetPlayer.CurrentStar) = Pointer(Star)) then
    CheckBomberAchievement(TPlayer(GetPlayer).AchievementStats, TPlayer(GetPlayer).BombKillsThisTurn);
  SetSimulationContext(0);
end;
