unit nd_core;
{ ============================================================================
  nd_core -- the shared layer of the NextDay ports (migrated from the legacy NextDayEngine kr_engine.pas):
  the flat-layout "lens" classes over the engine objects (TShip/TStar/TGalaxy/TPlanet ... with their real field
  names and exact offsets), the register-convention call shims, the engine-call helpers and the hook/diagnostic
  variables the ports share. Every address comes from nd_syms, none is a literal.
  The per-entity ports live in nd_planet / nd_star / nd_galaxy / nd_ship / ... ; Pascal does not allow a class
  method to be implemented outside the unit of its class, so the few methods the ports implement are class
  HELPERS in their entity unit.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms;

type
  TStarNextDayProc = procedure(Self: Pointer; RecordFilm: Boolean); register;
  TPlanetNextDayProc = function(Self: Pointer): LongInt; register;
type
  TMemoSlot = record Ship: Pointer; Kind, Res: LongInt; Seq: LongWord; Own, Inv, Art, Mag: LongInt; end;
  TMemoTable = array[0..8191] of TMemoSlot;
  PMemoTable = ^TMemoTable;
var
  { Set by the plugin: TGalaxy.NextDay's per-star call goes through it so the
    TStar port / timing / exception trace stay in effect. nil -> raw engine call. }
  StarNextDayHook: TStarNextDayProc = nil;
  { Same for TStar.NextDay's per-planet call (Stage 41): set by the plugin only
    when the TPlanet port is enabled (ini Planet=1); nil -> the ENGINE's own
    TPlanet.NextDay, exactly what the original's (then unpatched) call site
    0x7D03A5 would run. Before 2026-09-23 Stage 41 called the Pascal planet
    port directly, silently ignoring Planet=0. }
  PlanetNextDayHook: TPlanetNextDayProc = nil;
  { Same for TShip.RepelFollowingShips (TStar.NextDay Stage 13, film only):
    set by the plugin only when ini RepelOptimized=1 and the engine's own call
    site 0x7C88BD was patched; nil -> the ENGINE's original @0x771208. }
  RepelFollowingShipsHook: procedure(Self: Pointer); register = nil;
  { Set by the plugin when the GetTotalStatBonus fast path is installed: the
    engine's 6 prologue bytes + JMP 0x75F612, i.e. the untouched original. }
  gStatBonusTrampoline: Pointer = nil;
  { ini StatBonusFast: 1 = fast path, 2 = verify (both run on the same input,
    ORIGINAL value returned, mismatches logged, paired cycle timing),
    3 = hook installed but the ORIGINAL runs (timing baseline for A/B). }
  gStatBonusMode: LongInt = 1;
  gStatBonusVerifyCalls: LongInt = 0;
  gStatBonusVerifyMismatches: LongInt = 0;
  gMemoDiag: LongInt = 0;              { Lang StatMemoDiag=1: repeat statistics of (Ship,Kind) calls, result never altered }
  gMemoSeq: LongWord = 0;
  gMemoMiss: LongInt = 0;
  gMemoSame, gMemoDiff: array[0..5] of LongInt;
  gMemoTab: PMemoTable = nil;
  gSbOwn, gSbInv, gSbArt, gSbMag: LongInt;
  gMemoMask: array[0..2, 0..15] of LongInt;
  gMemoCaller: array[0..63] of record Addr: LongWord; Cnt: LongInt; end;
  StatBonusMismatchLog: procedure(Ship: Pointer; Kind, Orig, Fast: LongInt) = nil;
  { CalculateAttackStrength fast path: trampoline = original, mode 1 fast /
    2 verify / else original (set from Lang DLLSettings.NextDay.AttackStrengthFast) }
  gAttackTrampoline: Pointer = nil;
  gAttackMode: LongInt = 0;
  { Lang DLLSettings.NextDay.ClanWarriorK: 0 = vanilla clan-warrior spawn (default), >0 = the
    coalition garrison rule scaled by K percent (100 = same as coalition). Needs the Planet port. }
  gClanWarriorK: LongInt = 0;
  { Lang DLLSettings.NextDay.ClanRaidPreference: keep vanilla raid order at 0;
    put eligible clan warriors ahead of ordinary pirates at 1. }
  gClanRaidPreference: Boolean = False;
  gAttackVerifyCalls: LongInt = 0;
  gAttackVerifyMismatches: LongInt = 0;
  AttackMismatchLog: procedure(Ship: Pointer; Orig, Fast: Int64) = nil;
  { SelectBestUnequippedWeapon fast path (Lang DLLSettings.NextDay.SelectBestFast) }
  gSelectTrampoline: Pointer = nil;
  gSelectMode: LongInt = 0;
  gSelectVerifyCalls: LongInt = 0;
  gSelectVerifyMismatches: LongInt = 0;
  SelectMismatchLog: procedure(Ship, Orig, Fast: Pointer) = nil;
  { Diagnostics (plugin TransitDiag): called by the TGalaxy.NextDay port at
    Kind 0 = day start, 1 = after TStar.NextDay(Obj=Star), 2 = after
    TScript.RunTurnCode(Obj=Script), 3 = end of day. nil -> nothing. }
  TransitDiagHook: procedure(Kind: LongInt; Obj: Pointer) = nil;
  { ini [Timing] DayProfile=1: per-game-day cost profile (RDTSC cycles),
    accumulated by the optimization hooks, reset/reported by the plugin
    around each TGalaxy.NextDay. Int64 sums under gProfCS. }
  gProfile: Boolean = False;
  gProfCS: TRTLCriticalSection;
  gProfStatCalls, gProfRepelCalls: LongInt;
  gProfStatCyc, gProfStatOrigCyc, gProfStatFastCyc, gProfRepelCyc: Int64;
  gProfRepelPairs, gProfRepelFollowers, gProfRepelHits: LongInt;
  gProfRepelCullReject, gProfRepelCullMiss: LongInt;
  gProfRepelRndDeferred, gProfRepelRndVerified, gProfRepelRndMiss, gProfRepelRndChaos: LongInt;
  gProfRepelSelfCyc, gProfRepelHitCyc: Int64;
  { Source "Stage" checkpoints of the ported functions (diagnostics: the plugin's
    exception trace reports them, like the original's "label = N"). }
  TraceStageGalaxy: LongInt = 0;
  TraceStageShip: LongInt = 0;
  TraceStagePlayer: LongInt = 0;
  TraceStageStar: LongInt = 0;   { 2026-09-20: wired up for the EOutOfMemory
    crash hunt -- was nil before, so "EXC in TStar.NextDay" never reported
    WHICH of the ~44 stages was executing at the OOM. }
  { Set by the plugin from ini [NextDay] StarOptimized: False = baseline
    TStar_NextDay_Full (star_nextday_part1.inc), True = the "Class A" perf
    variant TStar_NextDay_Full_Opt (same star_nextday_part1.inc, compiled with
    STAR_OPT) -- see that file's header for what's different and why each change is output-
    preserving. Lets both be A/B-compared in-game without losing the
    baseline. }
  gStarUseOptimized: Boolean = False;
  { Set by the plugin once the ship-subclass ports (ini ShipSubclasses=1) are
    installed; TPlayer.NextDay's `inherited` then runs TRanger_NextDay_Full. }
  gShipSubclassesActive: Boolean = False;
  { StarDigest (Lang StarDigest=1): after every non-player TStar.NextDay the
    Galaxy port logs a per-star state hash through gDigestWrite (set by the
    plugin) -- compare two runs (Star=0 vs Star=1) with star_digest_cmp.py. }
  gStarDigest: Boolean = False;
  gDigestLevel: LongInt = 1;   { 1 = per-star hashes, 2 = + per-ship group hashes }
  gDigestWrite: procedure(P: PAnsiChar; N: LongInt; Final: Boolean) = nil;





{ ---- enum / faction constants (from aGalaxyStruct.pas) ------------------- }
const
  oiMaloc = 0; oiGaal = 4; oiDominator = 5; oiUninhabited = 6; oiPirate = 7;
  stTransport = 2; stPirate = 3;
  sfCoalition = 0; sfDominators = 1; sfPirates = 2;
  wtFlagship = 1; peIndustrial = 2; pgAnarchy = 0;

{ ---- Delphi register-convention call shims ------------------------------- }
type
  Tce    = function(Self: Pointer): LongInt; register;
  Tcev   = procedure(Self: Pointer); register;
  Tcev0  = procedure; register;
  Tced   = procedure(Self: Pointer; edx: LongInt); register;
  Tcedr  = function(Self: Pointer; edx: LongInt): LongInt; register;
  Tcedc  = function(Self: Pointer; edx, ecx: LongInt): LongInt; register;
  Tcedcv = procedure(Self: Pointer; edx, ecx: LongInt); register;
  Trnd   = function(seed: Pointer): Double; register;
  Tgalf  = function(g: Pointer): Double; register;
  Tply   = function: Pointer; register;

{ ---- forward class refs -------------------------------------------------- }
type
  TStar = class;
  TGalaxy = class;
  THull = class;
  TPlanet = class;

  TPolarPoint = record AngleDegrees, Radius: Double; end;                 // 16
  TGoodsEntry = record Count: LongInt; _p: array[0..11] of Byte; end;     // 16
  TCargoGoodsEntry = packed record Count, TotalCost, PurchasedCount, PurchasedTotalCost: LongInt; end; // 16 (aShip.pas:115)
  TDominatorResearchEntry = packed record Progress: Single; Material: LongInt; end; // 8 (aGalaxy.pas:243)
  TStarDist   = record _p0: LongInt; Star: TStar; end;                    // 8
  { X,Y guaranteed contiguous (record field order), unlike separate locals --
    needed for out-params the engine fills as one 8-byte TPointF write. }
  TVec2 = record X, Y: Single; end;
  { TStar.CombatEvents element, verified via Stage 8 disasm (AllocEC(0x14)
    writes: +0=StepIndex +4=CombatGroup +8=Attacker +0xC=Target +0x10=Weapon) }
  PStarCombatEvent = ^TStarCombatEvent;
  TStarCombatEvent = record
    StepIndex, CombatGroup: LongInt;
    Attacker, Target, Weapon: Pointer;
  end;

  { engine TList / TObjectList: FList@+4, FCount@+8 }
  TEngineList = class(TObject)
    function GetCount: LongInt;
    function Get(i: LongInt): Pointer;
    procedure Put(i: LongInt; Item: Pointer);
    function IndexOf(Item: Pointer): LongInt;
    procedure Add(Item: Pointer);
    procedure Delete(i: LongInt);
    procedure Clear;                       // virtual, VMT+8 (decompile: (**list+8)())
    procedure Insert(i: LongInt; Item: Pointer);
    property Count: LongInt read GetCount;
    property Items[i: LongInt]: Pointer read Get write Put; default;
  end;

  THull = class(TObject)
    _g04: array[0..$13] of Byte;   Weight: LongInt;        // +18
    OwnerId: Byte;                                          // +1C (TItem.OwnerId, aItem.pas:113)
    _g1D: array[0..$42] of Byte;   HullPoints: LongInt;    // +60
    _g64: array[0..$0E] of Byte;   InterceptorsEnabled: Byte; // +73
                                   Energy: LongInt;            // +74
                                   EnergyMax: LongInt;         // +78
                                   InterceptorTarget: Pointer; // +7C
  end;

  TShip = class(TObject)
    Id: LongInt;                   // +04
    _g08: array[0..$07] of Byte;   TypeId: Byte;                    // +10 (0=stKling 1=stRanger 2=stTransport 3=stPirate)
                                   OwnerId: Byte;                    // +11
    _g12: array[0..$01] of Byte;   PositionX: Single;                // +14
                                   PositionY: Single;                // +18
                                   CurrentPlanet: TPlanet;          // +1C
                                   DockedTo: TShip;                  // +20 (verified vs GAMESOURCE aShip.pas)
                                   CurrentStar: TStar;              // +24
    TransitOriginStar: TStar;      // +28 (aShip.pas:141)
    HomePlanet: TPlanet;           // +2C (aShip.pas:142)
    CargoGoods: array[0..7] of TCargoGoodsEntry; // +30 (aShip.pas:143)
                                   Wealth: LongInt;                 // +B0
    _gB4: array[0..$07] of Byte;   StrengthInBestRanger: Single;    // +BC
                                   StrengthInAverageRanger: Single;  // +C0
                                   Speed: LongInt;                  // +C4
    _gC8: array[0..$13] of Byte;   CargoFreeSpace: LongInt;         // +DC
                                   Seed: LongWord;                  // +E0
                                   RandomState: LongWord;           // +E4
    _gE8: array[0..$03] of Byte;   LastProcessedTurn: LongInt;      // +EC
                                   Money: LongInt;                  // +F0
    _gF4: array[0..$37] of Byte;   WeaponCount: Byte;               // +12C
                                                                     // Weapons[1..5] @+118 -- see ShipWeapon()
    _g12D: array[0..$27A] of Byte; TotalExperience: LongInt;        // +3A8
    _g3AC: array[0..$03] of Byte;  DaysSincePlayerSeen: LongInt;    // +3B0
    _g3B4: Byte;                   AfterburnerActive: Byte;         // +3B5
    _g3B6: array[0..$01] of Byte;  Inventory: TEngineList;          // +3B8 (aShip.pas:190)
                                   Artefacts: TEngineList;          // +3BC
    _g3C0: array[0..$0B] of Byte;  ScriptShip: Pointer;             // +3CC
                                   LiberationGroup: Pointer;         // +3D0
    _g3D4: array[0..$03] of Byte;  PickupTargets: TEngineList;      // +3D8
    _g3DC: array[0..$03] of Byte;  PickupPathUpdatesAllowed: Byte;  // +3E0 (aShip.pas:200)
    _g3E1: array[0..$12] of Byte;  EnemyShip: Pointer;              // +3F4
                                   TruceShip: Pointer;               // +3F8
                                   PartnerShip: Pointer;             // +3FC
                                   PartnershipDaysRemaining: LongInt;// +400
    _g404: array[0..$03] of Byte;  PilotRace: Byte;                 // +408 (Stage-29097 leech-color
                                                                     //  RaceToOwner(PilotRace) call)
    _g409: array[0..$06] of Byte;  MovementSpeed: Double;           // +410
    _g418: array[0..$07] of Byte;  MovementDirection: Double;       // +420
                                   Order: Byte;                     // +428 (TShipOrder: soNone=0 soMove=1
                                                                     //  soLand=2 soJump=3 soJumpHole=4
                                                                     //  soTakeoff=5 soFollowShip=6 soTeleport=7)
    _g429: array[0..$02] of Byte;  OrderStateData: LongInt;         // +42C
                                   OrderTarget: Pointer;             // +430 (Pointer in source: needs
                                                                     //  TObject(x) cast before `is`/`as`)
                                   OrderDestinationX: Single;        // +434
                                   OrderDestinationY: Single;        // +438
                                   OrderAbsolute: Byte;              // +43C
    _g43D: array[0..$02] of Byte;  MovementPath: Pointer;           // +440
    _g444: array[0..$03] of Byte;  ConsecutiveDockedDays: LongInt;  // +448
    _g44C: array[0..$03] of Byte;  Graphic: Pointer;                // +450 (aShip.pas:230, TObjectSE)
    _g454: array[0..$04] of Byte;  InHyperspace: Byte;              // +459
    _g45A: array[0..$05] of Byte;  DestroyQueued: Byte;             // +460 (aShip.pas:236)
    _g461: array[0..$1A] of Byte;  RepulsionPositionX: Single;      // +47C
                                   RepulsionPositionY: Single;      // +480
    _g484: array[0..$07] of Byte;  FilmAlphaStep: Single;           // +48C
    _g490: array[0..$03] of Byte;  FilmObject: LongInt;             // +494 (Stage-2905 explosion
                                                                     //  effect endpoints: Ship.FilmObject)
    _g498: array[0..$07] of Byte;  InterceptorPassesRemaining: LongInt; // +4A0 (aShip.pas:258)
                                   InterceptorSourceShip: TShip;    // +4A4 (aShip.pas:259)
                                   InterceptorGraphic: Pointer;     // +4A8 (aShip.pas:260, TObjectSE)
                                   AuxiliaryFilmObject: LongInt;    // +4AC (aShip.pas:261)
                                   CurrentStanding: Byte;           // +4B0 (aShip.pas:262)
    _g4B1: array[0..$02] of Byte;  SmoothedSpeed: LongInt;          // +4B4
                                   SmoothedEnemySpeed: LongInt;     // +4B8
                                   SmoothedEquipmentEffectiveness: Single; // +4BC
                                   SmoothedWealth: LongInt;         // +4C0
                                   SmoothedMoneyFraction: Single;   // +4C4
                                   SmoothedFreeCapacityFraction: Single; // +4C8
                                   EquipmentPriceSensitivity: Single; // +4CC (aShip.pas:270); TShip size = 4D0
    function GetHull: THull;
    function RepairHullAtLocation: Boolean;
    procedure OrderTakeoff;
    procedure BuyEquipmentAtLocation(GoodsToo: Boolean);
    procedure RefreshDerivedStats(Full: Boolean);
    procedure SetMoney(NewMoney: LongInt);
    procedure RestoreEssentialEquipment;
    procedure GenerateExtraWeapon;
    procedure ImproveRandomEquipment(Full: Boolean);
    procedure GainExperience(Amount, Kind: LongInt);
    function IsInPrison: Boolean;
    procedure TrainSkillsAutomatically;      // engine FreePointsToSkill
    procedure OrderNone(Silent: Boolean);    // @0x76C434, verified vs aShip.pas
    procedure OpenKellerMissionHole;         // @0x5ECD28, verified vs aKling.pas:1666
    function IsOutsideStarSpace: Boolean;    // @0x752A78 (old label "CheckViability")
    function GetAttackMultiplier: LongInt;   // @0x75FE40 (old label "ProcessEngine")
    function InNormalSpace: Boolean;         // @0x7529F0 (old label "CanAct")
    function IsHealthEffectActive(Kind: LongInt): Boolean; // @0x77C5A0 (old label "IsInfection")
    procedure ApplyItemDegradation(Item: Pointer; Kind: Byte; Amount: Double); // @0x769100
    procedure BuildOrderMovementPath(StepCount: LongInt); // @0x7719F4 (old label "CalcRoute")
    procedure ClearMovementPath;             // @0x774104 (old label "OnArriveAtStar")
    function GetEffectiveFollowMode: LongInt; // @0x760AB0
    function CalculateFollowRadius: LongInt; // @0x7608A0 (old label "CalcFollowRadius")
    function IsOnPlanet: Boolean;            // @0x752AE0 (old label "MB_PlayerOnPlanet")
    function IsDockedToShip: Boolean;        // @0x752AFC (old label "Player_HasTradeContracts2")
    function IsItemInPickupRange(Item: Pointer): Boolean; // @0x76B8EC (old label "ProcessInventory")
    function CanFollowOwnerInCurrentStar: Boolean; // @0x65D9B8 (old label "TShip_ProcessCargo";
                                              //  Self must be a TTranclucator instance)
    procedure RebuildMovePath;               // @0x0077181C (old comment said "sub_7221DC" but
                                              //  the actual patched address is 0x77181C -- trust the code)
    procedure AppendTurningPath(const P: TVec2; Absolute: Boolean; ASpeed: LongInt); // @0x772D04
    procedure AppendHyperspaceTransitionPath(Progress: Single); // @0x7738AC
    function GetRadar: Pointer;              // @0x75E680 (old label "TShip_GetPosition")
    function IsEquipmentUsable(Item: Pointer): Boolean; // @0x75E980 (old label "TShip_GetSpeed")
    function GetRadarRange: LongInt;         // @0x75F744 (old label "TShip_RadarRange")
    procedure RepelFollowingShips;           // @0x771208 (old label "A_sub_721BC8")
    procedure LaunchInterceptors;             // @0x77D520 (old label "sub_72DEE0")
    function GetEngine: Pointer;              // @0x75E664
    function GetSlotCount(SlotKind: Byte): LongInt; // @0x77411C (old label "OnArrive2")
    procedure ApplyAfterburnerItemDegradation; // @0x769068 (old label "sub_719A24")
    procedure PrepareTurnMovement(StepIndex: LongInt; RecordFilm: Boolean); // @0x76D098 (old label "StepDayMain")
    function GetCargoHook: Pointer;           // @0x75E6D4
    procedure ClearPickupTargets;             // @0x76BE28 (old label "ProcessUndock" -- wrong,
                                               //  confirmed by cross-check against Stage 28 logic)
    function ScriptItemsAct(ActionType: Byte; Item, Missile: Pointer; Arg4: LongInt): LongInt; // @0x77E910
    function IsHullDestroyed: Boolean;        // @0x74FDEC (old label "TShip_IsDead" -- name kept
                                               //  as-is; matches GAMESOURCE's IsHullDestroyed usage)
    { ---- TShip.NextDay (aShip.pas:2466) body + trampolines (ship_nextday.inc) ---- }
    procedure CancelInvalidTravelOrder;       // @0x752B8C (old "TShip_CheckViability_OrDie")
    procedure ClearCombatStatusEffects;       // @0x77DDC0 (old "TKling_ClearActiveEffects")
    procedure ClearRecentlyDroppedItems;      // @0x76C364
    procedure RefreshTechKnowledgeAtLocation; // @0x74DFF4 (old "..OnLanding_NotifyEquipmentIssues")
    procedure SimulateNpcHealthEffects;       // @0x77C5D8 (old "TPlayer_UpdateCombatTick")
    procedure AutoEquipInventory;             // @0x76616C
    procedure AutoEquipArtefacts;             // @0x761AB8
    procedure DropCargoUntilNotOverloaded;    // @0x766550
    procedure ReloadWeaponAmmo;               // @0x768CA4
    procedure ApplyRepairDroidHealing;        // @0x75F8FC
    function GetHullEnergyRegeneration: LongInt; // @0x77D75C
    procedure ProcessBrokenFuelTankLeak;      // @0x74DCD4 (old "TShip_DailyFuelBurn")
    function GetFuelTanks: Pointer;           // @0x75E648 (old "TShip_GetNavData")
    procedure ApplyNanoArtefactRepair;        // @0x776890
    function GetScanner: Pointer;             // @0x75E69C
    function GetDefGenerator: Pointer;        // @0x75E6F0
    function CalculateMass: LongInt;          // @0x75EC0C (old "TShip_GetCargoVolume")
    function GetFuelLimitedJumpRange: LongInt; // @0x75F1DC (old "TShip_GetGiperJumpRange")
    procedure OrderMove(Destination: Pointer; Absolute: Boolean); // @0x76C480
    procedure ApplyArtefactUseDegradation(Amount: Double);        // @0x768F9C
    procedure SynchronizeDockedLocation;      // @0x75293C (old "TShip_OnRuins_UpdateNpcList")
    function EstimateOrderTravelTurns: LongInt; // @0x753E00
    procedure DecayCombatStatusEffects;       // @0x77DE1C (old "TKling_TickActiveEffects")
    procedure UpdateSpeedTrackingMetrics;     // @0x764230 (old "TShip_TickAvgHullCalc")
    function HasScriptControl: Boolean;       // @0x77D8B4 (old "MB_TShip_IsMissionValid")
    function CanBoostArtefact(Kind: Byte; Item: Pointer; Flag: Boolean): Boolean; // @0x775D0C
    function CountActiveArtefacts(Kind: Byte): LongInt;           // @0x775AC8
    function GetRelationLevelToShip(Other: Pointer): LongInt;     // @0x75BE58
    function GetHullIntegrityPercent: LongInt;          // @0x75EEC0
    function HasCargoGoods: Boolean;                    // @0x74FFA0 (old "IsInSafeState")
    function JettisonCargoGoodsTowardTargetValue(TargetValue: LongInt): Boolean; // @0x767D40, AL = anything jettisoned
    procedure RefreshCurrentStanding;                    // VMT+0xC4 (virtual, subtype-overridable --
                                                           //  named wrapper around VCall(Self, $C4);
                                                           //  matches aGalaxy.pas:14696 `Ship.RefreshCurrentStanding`)
  end;

  TNormalShipKills = record Pirate: Word; _p: array[0..1] of Byte; end;

  { Ship.CaptainHealth[1..24] / RadiationHealth[1] element (24 bytes). }
  PCaptainHealthState = ^TCaptainHealthState;
  TCaptainHealthState = record
    Progress: Double;             // +00
    AppliedTurn: LongInt;         // +08
    ExpireTurn: LongInt;          // +0C
    ApplicationCount: LongInt;    // +10
    _p14: LongInt;                // +14
  end;

  { TPlayer = TShip -> TNormalShip -> TRanger -> TPlayer (lens; offsets from the IDB). }
  TPlayer = class(TShip)
    _g4D0: array[0..$BB] of Byte;                       // +4D0 .. +58B
    ScriptShipBindings: TEngineList;                    // +58C
    _g590: array[0..$2B] of Byte;                       // +590 .. +5BB
    MedicalPolicyTicks: LongInt;                        // +5BC
    PirateLicenseTicks: LongInt;                        // +5C0
    PirateLicenseCash: LongInt;                         // +5C4
    PendingPirateLicenseCash: LongInt;                  // +5C8
    _g5CC: array[0..$33] of Byte;                       // +5CC .. +5FF
    StatusEffectSourceNames: array[1..24] of Pointer;   // +600 (engine-owned BSTRs)
    DiseaseImmunity: Byte;                              // +660
    _g661: array[0..$4C] of Byte;                       // +661 .. +6AD
    DiseaseContractionCount: Word;                      // +6AE
    _g6B0: array[0..$70B] of Byte;                      // +6B0 .. +DBB
    AchievementStats: Pointer;                          // +DBC (object; StarFuelCollected @+24h)
    _gDC0: array[0..$27] of Byte;
    BombKillsThisTurn: LongInt;                         // +DE8 (Stage 0/43; achievement counter)
    { ---- TPlayer.NextDay (aPlayer.pas:1807) body + trampolines (player_nextday.inc) ---- }
  end;

  TStar = class(TObject)
    Id: LongInt;                                              // +04
    GenerationSeed: LongWord;                                 // +08
    RandomState: LongWord;                                    // +0C (RandRange's &state arg,
                                                                //  confirmed @Stage2905's chain-reaction
                                                                //  roll: `lea ecx,[Star+0Ch]` -> RandRange)
    _g10: array[0..$03] of Byte;   PositionX: Single;         // +14 (star's map X/Y; used by
                                   PositionY: Single;          // +18  Stage 30/40 film position calls)
    _g1C: array[0..$03] of Byte;   MapDiameter: LongInt;      // +20
                                   Planets: TEngineList;       // +24
                                   Asteroids: TEngineList;    // +28 (verified: NOT "Orbitals")
                                   Ships: TEngineList;         // +2C
                                   Items: TEngineList;          // +30
                                   MovingDropItems: TEngineList; // +34
                                   Missiles: TEngineList;      // +38
    SystemProcessName: Pointer;                               // +3C (Stage 6 film SystemProcessName)
    _g40: array[0..$01] of Byte;   ControlFaction: Byte;      // +42
    _g43: Byte;                    CustomFaction: WideString; // +44
                                   Battle: Byte;              // +48
    _g49: array[0..$12] of Byte;   SafeRadius: Single;        // +5C
                                   DamageRadius: Single;      // +60
    _g64: array[0..$03] of Byte;   Radius: LongInt;           // +68 (Stage-2910 near-star asteroid
                                                               //  cleanup threshold: Sqr(Radius*0.7))
                                   Graphic: Pointer;          // +6C
                                   DaysSincePlayerVisit: LongInt;    // +70
                                   DaysSinceLastNpcShipSpawn: LongInt; // +74
                                   PlayerPresenceLevel: LongInt;     // +78 (clamp 0..90)
    BackgroundImage: LongInt;                                 // +7C (Stage 6/43 film sprite object)
    _g80: array[0..$0B] of Byte;
    LastLiberationRewardsTurn: LongInt;                       // +8C (Stage 41)
    LiberationRewardsPending: Byte;                           // +90 (Stage 41)
    _g91: array[0..$02] of Byte;   StarDistances: array of TStarDist; // +94 (dyn-array ptr)
                                   ShipTypeCounts: array[0..7] of LongInt; // +98
    _gB8: array[0..$17] of Byte;   Constellation: Pointer;    // +D0
    _gD4: array[0..$13] of Byte;   CurrentStepIndex: LongInt; // +E8
                                   SimulationStepCount: LongInt; // +EC
                                   RecordingTurnFilm: Byte;   // +F0
                                   PlayerCombatOccurred: Byte; // +F1
                                   InterruptLongTravel: Byte;  // +F2
                                   KeepFilmRunning: Byte;      // +F3
                                   CombatEvents: TEngineList;  // +F4
                                   PendingFilmObjectRemovals: TEngineList; // +F8
                                   ReferencedItems: TEngineList; // +FC (Stage-2905 chain-reaction
                                                                  //  candidate list, .Add(OtherItem))
                                   PlayerFilmPath: Pointer;   // +100
                                   MovementStepCount: LongInt; // +104
                                   MovementStepScale: Extended; // +108 (10-byte x87, native FPC type)
    function CountEligibleRangersInSpace: LongInt;
    function CountPirateForces(Activ: Boolean; out Strength: Extended;
                               CalcClan, CalcIndependent: Boolean): LongInt;
    procedure RefreshMovementStepParameters;        // @0x7C41A8, verified vs aGalaxy.pas:13469
    procedure TryGenerateSystemNews;                // @0x7C591C, verified vs aGalaxy.pas:14121
                                                     // (old IDA label "TPlanet_PreStepDayCalc" was WRONG)
    function ProcessItemScripts(TurnPhase: LongInt): LongInt;  // @0x7B1FB8
    procedure AvoidShipPathCollisions;       // @0x7B0E78 (old label "TStar_ProcessSpecial")
    function ComputeMapDiameter: LongInt;    // @0x7C4228 (old label "TStar_CreateArrivalAnimation")
    procedure MarkConnectedCombatEvents(Events: Pointer; Item: Pointer; Group: LongInt); // @0x7AF548
                                              // (old label "TStar_TraverseTaskGraph_Recursive")
    procedure ClearItemReferences(Item: Pointer); // @0x7B0418 (old label "A_CalcWeaponHit" -- wrong,
                                              //  confirmed structurally against Stage 27 logic)
    function DropMinerals(Quantity: LongInt; const Position: TVec2; Seed: LongWord): LongInt; // @0x7AF5EC
                                              // (old label "TStar_CalcDamage" -- wrong)
    procedure ClearTargetReferences(Asteroid: Pointer); // @0x7AFE80 (old label
                              //  "TStar_CleanupShipReferences" -- wrong; distinct from
                              //  ClearItemReferences, used for TAsteroid targets specifically,
                              //  confirmed @Stage-2907's real call site)
    procedure ProcessPlayerAsteroidKill(MineralValue: LongInt; const Position: TVec2;
                                        AsteroidId: LongWord); // @0x7AFA44 (old label
                              //  "TStar_AsteroidKill_HandleReward" -- wrong)
  end;

  TGalaxy = class(TObject)
    _g04: array[0..$27] of Byte;   Stars: TEngineList;        // +2C
                                   Holes: TEngineList;         // +30
    _g34: array[0..$07] of Byte;   Rangers: TEngineList;      // +3C
                                   PirateCount: LongInt;      // +40
                                   PirateClanCount: LongInt;  // +44
                                   TransportCount: LongInt;   // +48
                                   CurrentTurn: LongInt;      // +4C
                                   DifficultyLevels: array[0..3] of Byte; // +50
    _g54: array[0..$03] of Byte;   GenerationSeed: LongWord;  // +58
                                   RandomState: LongWord;      // +5C
    _g60: array[0..$03] of Byte;   MaxRangerWealth: LongInt;  // +64
    _g68: array[0..$5F] of Byte;   KellerTargetStar: TStar;   // +C8
                                   KellerMissionState: LongInt; // +CC
    _gD0: array[0..$03] of Byte;   DominatorResearch: array[0..2] of TDominatorResearchEntry; // +D4 (aGalaxy.pas:287)
    _gEC: array[0..$03] of Byte;   TechLevel: Byte;           // +F0
    _gF1: array[0..$02] of Byte;   WarDeltaWin: array[0..2] of LongInt; // +F4
                                   RangerSpawnQuotas: array[0..4] of LongInt; // +100 (aGalaxy.pas:292, 5 elements -- was wrongly [0..8], see below)
                                   TerronWeaponLockTurn: LongInt;  // +114 (aGalaxy.pas:293)
                                   TerronGrowLockTurn: LongInt;    // +118 (aGalaxy.pas:294)
                                   TerronLandingLockTurn: LongInt; // +11C (aGalaxy.pas:295)
                                   TerronToStarTurn: LongInt;      // +120 (aGalaxy.pas:296)
                                   KellerLeaveTurn: LongInt;       // +124 (aGalaxy.pas:297) -- previously an unnamed gap
                                   KellerResearchTargetStarId: LongInt;       // +128
    _g12C: array[0..$17] of Byte;  PirateWinType: LongInt;    // +144
                                   CoalitionDefeatedTurn: LongInt; // +148
    _g14C: array[0..$03] of Byte;  Scripts: TEngineList;      // +150
                                   LiberationGroups: TEngineList; // +154
                                   JumpGates: TEngineList;    // +158
    _g15C: array[0..$22] of Byte;  AmmoModEnabled: Byte;      // +17F (Stage-2931 ammo spend gate)
                                   GodModEnabled: Byte;       // +180 (Stage-2905 explosion-damage
                                                               //  candidate gate, aGalaxy.pas:15618)
    _g181: array[0..$4E] of Byte;
    ScoreScreenDismissed: Byte;                                // +1D0 (Stage 37 score-screen wait loop)
    _g1D1: array[0..$06] of Byte;  SpecialSimulationMode: Byte;    // +1D8
    function CountFactionStars(Faction: LongInt): LongInt;
    function GetExtraRangerCount: LongInt;
    function CountEligibleRangers: LongInt;
    function GetFactionControlPercent(Faction: LongInt): LongInt;
    function GetCoalitionToPirateSystemRatio: Double;
    function FindHoleInStarByKind(Star: TStar; HoleKind: LongInt): Pointer; // @0x7A689C
    { ---- TGalaxy.NextDay (aGalaxy.pas:2903) body + trampolines (galaxy_nextday.inc) ---- }
    function GetCoalitionToPirateSystemRatioX: Extended;   // @0x7C1744 (x87 ST0 kept undisturbed)
    function GetTurnsBetweenLiberationGroups: LongInt;     // @0x7C1A4C (old "CalcNPCSpawnInterval")
    procedure TryCreateLiberationGroup;                    // @0x7BFA1C
    procedure ProcessStationSpawning;                      // @0x7BDE78
    procedure UpdateConstellationMilitaryStats;            // @0x7BB7FC
    procedure ComputeGlobalGoodsPriceBands;                // @0x7BBD50 (old "YearlyUpdate")
    procedure ComputeRangerSpawnQuotas;                    // @0x7C13E0
    procedure ApplyWingmanLeadershipPenalty;               // @0x7C0E6C
    procedure PruneExpiredGalaxyEvents;                    // @0x7C16E0 (old "PrepareDayData_new2")
    procedure RefreshTechLevel;                            // @0x7BB904 (old "RecalcTechLevel")
    procedure TryDispatchMilitaryBaseToEnemyStar;          // @0x7C00DC (old "..FindSuitableStar")
    procedure RefreshRangerWealthStats;                    // @0x7BA5AC (old "CalcRangersCapital")
    procedure RefreshRangerStrengthStats;                  // @0x7BA790
    procedure RefreshRangerRatingPlaces;                   // @0x7BA96C
    procedure PrunePlanetNews;                             // @0x7BB748
  end;

  TConstellation = class(TObject) Id: LongInt; end;           // +04

  TPlanet = class(TObject)
    Id: Cardinal;                                             // +04
    GenerationSeed: Cardinal;                                 // +08
    RandomState: Cardinal;                                    // +0C
    _g10: array[0..$07] of Byte;   CurrentStar: TStar;        // +18
    _g1C: array[0..$03] of Byte;   Orbit: TPolarPoint;        // +20
    _g30: array[0..$07] of Byte;   Radius: LongInt;           // +38
    _g3C: array[0..$2B] of Byte;   Population: LongInt;       // +68
                                   Economy: Byte;             // +6C
    _g6D: array[0..$02] of Byte;   Money: LongInt;            // +70
                                   OwnerId: Byte;             // +74
    _g75: Byte;                    RaceId: Byte;              // +76
                                   Government: Byte;          // +77
                                   Goods: array[0..7] of TGoodsEntry; // +78
    _gF8: array[0..$1B] of Byte;   Warriors: TEngineList;     // +114
    _g118: array[0..$03] of Byte;  HomeTransportCount: LongInt; // +11C
    _g120: array[0..$1F] of Byte;  GraphicRadius: LongInt;    // +140 (aPlanet.pas:107)
    _g144: array[0..$19] of Byte;  NoAutomaticShipSpawning: Byte; // +15E
                                   NoRandomEvents: Byte;      // +15F
                                   IsMainPiratePlanet: Byte;  // +160
    { trampolines }
    function CalculateBasePopulation: LongInt;
    procedure TryTriggerEconomicEvent;
    procedure UpdateMarketState;
    procedure AdvanceInventionProgress;
    procedure RefreshEquipmentShopInventory;
    function BuyRanger(MoneyPercent: LongInt): Pointer;
    function SpawnTransport(Kind, MoneyPercent: LongInt): Pointer;
    function BuyPirate(MoneyPercent: LongInt): Pointer;
    function BuyWarrior(MoneyPercent: LongInt): Pointer;
    function BuyFlagship(MoneyPercent: LongInt): Pointer;
    function HasHostileShipsInSystem: Boolean;
    function TrySpawnDominator: Pointer;
    procedure ChangeRelationToRanger(Ranger: Pointer; Amount: LongInt);
    procedure TryDispatchPirateAttacks;
    procedure TrySpawnPirateBaseRaid;
    function TryResetSurfaceLootAfterLongAbsence: Boolean;
    procedure PredictPosition(StepsAhead: LongInt; out Pos: TVec2); // @0x78C9F0 (old label "GetFutureOrbit")
    procedure GetPosition(out Pos: TVec2);   // @0x78F218 (old label "GetCurrentOrbit")
    procedure InitializeFilmState(StepIndex: LongInt; RecordFilm: Boolean); // @0x78C518 (old label "TPlanetStepStart")
  end;

  { ---- Stage 29 shadow-record retrofit (2026-09-20): TItem/TGoods/
    TEquipment/TCistern/TAsteroid/TMissile/TWeaponInfo, cross-checked field by
    field against GAMESOURCE aItem.pas/aAsteroid.pas/aMissile.pas/aConst.pas.
    Every offset below was independently confirmed against an ALREADY-in-use
    raw offset from star_nextday_part1.inc's pre-retrofit Stage 2900-2908
    (the two agree byte-for-byte), so this is not a fresh guess -- see memory
    fpc_reimpl_pilot_addr_audit.md for the full cross-check. ---------------- }

  { TItem (aItem.pas:106): base of the Goods/Equipment/Artefact/Cistern/etc.
    hierarchy. GraphObject is a 4-byte embedded TObjectSE handle -- its
    ADDRESS is what ReleaseSpaceObject wants (var-param, same convention as
    TStar.Graphic / TShip.FilmObject), never a value to dereference. }
  TItem = class(TObject)
    GraphObject: Pointer;                                     // +04 (aItem.pas:107)
    Id: LongInt;                                               // +08 (aItem.pas:108)
    ItemType: Byte;                                            // +0C (aItem.pas:109, TItemType)
    _g0D: array[0..$02] of Byte;
    PositionX: Single;                                         // +10 (aItem.pas:111, TPointF.X)
    PositionY: Single;                                         // +14 (aItem.pas:111, TPointF.Y)
    Weight: LongInt;                                           // +18 (aItem.pas:112)
    OwnerId: Byte;                                             // +1C (aItem.pas:113)
    _g1D: array[0..$02] of Byte;
    Cost: LongInt;                                             // +20 (aItem.pas:115)
    NameOverride: Pointer;                                     // +24 (aItem.pas:116, WideString)
    FilmObject: LongInt;                                       // +28 (aItem.pas:117)
    ScriptItem: Pointer;                                       // +2C (aItem.pas:118)
    DestroyFlag: LongInt;                                      // +30 (aItem.pas:119)
    NoDropFlag: Byte;                                          // +34 (aItem.pas:120)
    _g35: array[0..$02] of Byte;
  end;                                                          // size +38 (aItem.pas:106-142)

  { TGoods = class(TItem) (aItem.pas:476) }
  TGoods = class(TItem)
    Quantity: LongInt;                                         // +38 (aItem.pas:477)
    NaturalFlag: Byte;                                         // +3C (aItem.pas:478)
  end;

  { TEquipment = class(TItem) (aItem.pas:144); only ConfigBlockName (needed
    for the "ExampleAsteroid" TUselessItem check) is named -- the rest of the
    0x28-byte block stays gap so TCistern's own field below lands correctly. }
  TEquipment = class(TItem)
    ConfigBlockName: WideString;                               // +38 (aItem.pas:145)
    CustomFaction: Pointer;                                     // +3C (aItem.pas:146, WideString)
    ConditionPercent: Double;                                   // +40 (aItem.pas:147)
    BrokenFlag: Byte;                                           // +48 (aItem.pas:148)
    EquippedFlag: Byte;                                         // +49 (aItem.pas:149)
    _g4A: array[0..$01] of Byte;
    AssignedSlotData: LongWord;                                 // +4C (aItem.pas:151)
    MicroModuleIndex: LongInt;                                  // +50 (aItem.pas:152)
    SpecialModuleIndex: LongInt;                                // +54 (aItem.pas:153)
    ExtraSpecials: Pointer;                                     // +58 (aItem.pas:154, TList)
    DominatorSeries: Byte;                                      // +5C (aItem.pas:155)
    DetailImprovement: Byte;                                    // +5D (aItem.pas:156)
    _g5E: array[0..$01] of Byte;
  end;                                                          // size +60

  { TWeapon = class(TEquipment) (aItem.pas:409) }
  TWeapon = class(TEquipment)
    TechLevel: Byte;                                            // +60 (aItem.pas:410)
    _g61: array[0..$02] of Byte;
    Range: LongInt;                                             // +64 (aItem.pas:412)
    MinDamage: LongInt;                                         // +68 (aItem.pas:413)
    MaxDamage: LongInt;                                         // +6C (aItem.pas:414)
    Target: Pointer;                                            // +70 (aItem.pas:415)
    LoadedTargetKind: Byte;                                     // +74 (aItem.pas:416)
    _g75: array[0..$02] of Byte;
    Ammo: LongInt;                                              // +78 (aItem.pas:418)
    AmmoCapacity: LongInt;                                      // +7C (aItem.pas:419)
  end;

  { TEquipmentWithActCode (aItem.pas:514) -> TArtefact (aItem.pas:623) ->
    TArtefactTranclucator (aItem.pas:648) }
  TEquipmentWithActCode = class(TEquipment)
    ActionCode: Pointer;                                        // +60 (aItem.pas:515)
    ActCodeInitialized: Byte;                                   // +64 (aItem.pas:516)
    DisplayAsArtefact: Byte;                                    // +65 (aItem.pas:517)
    _g66: array[0..$01] of Byte;
  end;                                                          // size +68

  TArtefactTranclucator = class(TEquipmentWithActCode)
    Ship: Pointer;                                              // +68 (aItem.pas:649)
  end;

  { TCistern = class(TEquipment) (aItem.pas:548). NB: the pre-retrofit code's
    own comment guessed this +60 field was "LeakAmount" -- the real
    GAMESOURCE field is Fuel; renamed to match. }
  TCistern = class(TEquipment)
    Fuel: LongInt;                                              // +60 (aItem.pas:549)
  end;

  { TAsteroid (aAsteroid.pas:18) -- a separate TObjectEx hierarchy, NOT
    TItem-derived (confirmed by its disjoint field offsets). }
  TAsteroid = class(TObject)
    Id: LongInt;                                                // +04 (aAsteroid.pas:19, Cardinal)
    _g08: array[0..$03] of Byte;
    PositionX: Single;                                          // +0C (aAsteroid.pas:21, TPointF.X)
    PositionY: Single;                                          // +10 (aAsteroid.pas:21, TPointF.Y)
    _g14: array[0..$1B] of Byte;
    MineralCount: LongInt;                                      // +30 (aAsteroid.pas:27)
  end;

  { TMissile (aMissile.pas:24). Graphic is a 4-byte embedded TObjectSE
    handle, same ReleaseSpaceObject convention as TItem.GraphObject. }
  TMissile = class(TObject)
    Graphic: Pointer;                                          // +04 (aMissile.pas:25)
    Id: LongWord;                                               // +08 (aMissile.pas:26)
    WeaponId: LongInt;                                          // +0C (aMissile.pas:27)
    ItemType: Byte;                                             // +10 (aMissile.pas:28)
    TechLevel: Byte;                                            // +11 (aMissile.pas:29)
    _g12: array[0..$01] of Byte;
    MinDamage: LongInt;                                         // +14 (aMissile.pas:31)
    MaxDamage: LongInt;                                         // +18 (aMissile.pas:32)
    MicroModuleIndex: LongInt;                                  // +1C (aMissile.pas:33)
    SpecialModuleIndex: LongInt;                                // +20 (aMissile.pas:34)
    PositionX: Single;                                          // +24 (aMissile.pas:35, TPointF.X)
    PositionY: Single;                                          // +28 (aMissile.pas:35, TPointF.Y)
    Direction: Single;                                          // +2C (aMissile.pas:36)
    Speed: Single;                                              // +30 (aMissile.pas:37)
    MaximumSpeed: Single;                                       // +34 (aMissile.pas:38)
    CurrentStar: TStar;                                         // +38 (aMissile.pas:39)
    OwnerShip: TShip;                                          // +3C (aMissile.pas:40)
    Target: Pointer;                                            // +40 (aMissile.pas:41)
    PreviousTarget: Pointer;                                    // +44 (aMissile.pas:42)
    ShotIndex: LongInt;                                         // +48 (aMissile.pas:43)
    TurnDirection: Single;                                      // +4C (aMissile.pas:44)
    SourceHeading: Single;                                      // +50 (aMissile.pas:45)
    FlightTicks: LongInt;                                       // +54 (aMissile.pas:46)
    DestroyQueued: Byte;                                        // +58 (aMissile.pas:47)
    _g59: array[0..$02] of Byte;
    FilmObject: LongInt;                                        // +5C (aMissile.pas:49)
  end;

  { TSPath / TSPathNode (aPath.pas:21-33) -- TShip.MovementPath. }
  PSPathNode = ^TSPathNode;
  TSPathNode = packed record
    Prev: PSPathNode;                                           // +00 (aPath.pas:22)
    Next: PSPathNode;                                           // +04 (aPath.pas:23)
    PositionX: Single;                                          // +08 (aPath.pas:24, TPointF.X)
    PositionY: Single;                                          // +0C (aPath.pas:24, TPointF.Y)
    Heading: Single;                                            // +10 (aPath.pas:25)
  end;

  TSPath = class(TObject)
    ActiveHead: PSPathNode;                                     // +04 (aPath.pas:29)
    ActiveTail: PSPathNode;                                     // +08 (aPath.pas:30)
    FreeHead: PSPathNode;                                       // +0C (aPath.pas:31)
    FreeTail: PSPathNode;                                       // +10 (aPath.pas:32)
    NodeCount: LongInt;                                         // +14 (aPath.pas:33)
  end;

  { THole (aGalaxy.pas:633) -- Galaxy.Holes elements. }
  THole = class(TObject)
    Id: LongWord;                                               // +04 (aGalaxy.pas:634)
    Star1: TStar;                                               // +08 (aGalaxy.pas:635)
    Position1X: Single;                                         // +0C (aGalaxy.pas:636, TPointF.X)
    Position1Y: Single;                                         // +10
    Star2: TStar;                                               // +14 (aGalaxy.pas:637)
    Position2X: Single;                                         // +18 (aGalaxy.pas:638)
    Position2Y: Single;                                         // +1C
    CreatedTurn: LongInt;                                       // +20 (aGalaxy.pas:639)
    HoleType: LongInt;                                          // +24 (aGalaxy.pas:640)
    Graphic: Pointer;                                           // +28 (aGalaxy.pas:641, TObjectSE)
    FilmObjectId: LongInt;                                      // +2C (aGalaxy.pas:642, PtrUInt)
    ArcadeMapName: Pointer;                                     // +30 (aGalaxy.pas:643, WideString)
  end;

  { TJumpGateEntry (aGalaxy.pas:182) -- EC-allocated packed record. }
  PJumpGateEntry = ^TJumpGateEntry;
  TJumpGateEntry = packed record
    Gate: Pointer;                                              // +00 (aGalaxy.pas:183, TObjectSE)
    UsedThisTurn: Byte;                                         // +04 (aGalaxy.pas:184)
    _g5: array[0..$02] of Byte;
    GateFilmId: LongInt;                                        // +08 (aGalaxy.pas:186)
    Effect: Pointer;                                            // +0C (aGalaxy.pas:187, TObjectSE)
    EffectFilmId: LongInt;                                      // +10 (aGalaxy.pas:188)
  end;

  { TEFilm (aEFilm.pas:219) -- PrimaryFilm; only the fields Stage 40/42 use are named. }
  TEFilm = class(TObject)
    _g04: array[0..$33] of Byte;
    Turn: LongInt;                                              // +38 (aEFilm.pas:233)
    PlayerCombatRecorded: Byte;                                 // +3C (aEFilm.pas:234)
    _g3D: array[0..$02] of Byte;
    BackgroundImage: LongInt;                                   // +40 (aEFilm.pas:236)
    StarGenerationSeed: LongWord;                               // +44 (aEFilm.pas:237)
    InitialActivity: LongInt;                                   // +48 (aEFilm.pas:238)
    FinalActivity: LongInt;                                     // +4C (aEFilm.pas:239)
  end;

  { TObjectSE (SE_Space.pas:35) -- only GraphKey named (Stage 43 star sprite swap). }
  TObjectSE = class(TObject)
    Prev: Pointer;                                              // +04 (SE_Space.pas:36)
    Next: Pointer;                                              // +08
    ProcessPrev: Pointer;                                       // +0C
    ProcessNext: Pointer;                                       // +10
    Space: Pointer;                                             // +14
    GraphKey: WideString;                                       // +18 (SE_Space.pas:41)
  end;

  { TScriptShip (aScript.pas:226) -- Ship.ScriptShip target; only Script named. }
  TScriptShip = class(TObject)
    Script: Pointer;                                            // +04 (aScript.pas:227)
  end;

  { TEngine = class(TEquipment) (aItem.pas:273) }
  TEngine = class(TEquipment)
    TechLevel: Byte;                                            // +60 (aItem.pas:274)
    _g61: array[0..$02] of Byte;
    Speed: LongInt;                                             // +64 (aItem.pas:276)
    JumpRange: ShortInt;                                        // +68 (aItem.pas:277)
    OutputPercent: Byte;                                        // +69 (aItem.pas:278)
  end;

  { TCountableItem = class(TEquipment) (aItem.pas:489) }
  TCountableItem = class(TEquipment)
    StackCount: LongInt;                                        // +60 (aItem.pas:490)
    DropFlag: Byte;                                             // +64 (aItem.pas:491)
  end;

  { TRuins = class(TShip) (aRuins.pas:46); TWarrior = class(TNormalShip) (aWarrior.pas:30)
    -- subclass overlays on TShip, pick by the real runtime class. }
  TRuins = class(TShip)
    EquipmentShop: TEngineList;                                 // +4D0 (aRuins.pas:47)
    ShopGoods: array[0..7] of TGoodsEntry;                      // +4D4 (aRuins.pas:48)
  end;

  TWarrior = class(TShip)
    _g4D0: array[0..$3F] of Byte;                               // TNormalShip fields (aNormalShip.pas:32-49)
    WarriorType: Byte;                                          // +510 (aWarrior.pas:31)
  end;

  { TKling = class(TShip) (aKling.pas:19); TTranclucator = class(TShip)
    (aTranclucator.pas:33). Subclass fields start at TShip's end (+4D0), so the
    two overlay each other -- pick by the real runtime class. }
  TKling = class(TShip)
    KlingType: Byte;                                            // +4D0 (aKling.pas:20)
    DominatorSeries: Byte;                                      // +4D1 (aKling.pas:21, dsBlazer=0)
    _g4D2: array[0..$01] of Byte;
    ActiveProgramAppliedTurn: LongInt;                          // +4D4 (aKling.pas:23)
    ActiveProgramId: Byte;                                      // +4D8 (aKling.pas:24)
    AuraEffectShownThisTurn: Byte;                              // +4D9 (aKling.pas:25)
    _g4DA: array[0..$01] of Byte;
  end;

  TTranclucator = class(TShip)
    ArtefactSize: LongInt;                                      // +4D0 (aTranclucator.pas:34)
    ArtefactSystemName: Pointer;                                // +4D4 (aTranclucator.pas:35, WideString)
    OwnerShip: TShip;                                           // +4D8 (aTranclucator.pas:36)
    FollowOwner: Byte;                                          // +4DC (aTranclucator.pas:37)
    SeekItems: Byte;                                            // +4DD (aTranclucator.pas:38)
    AutoArrange: Byte;                                          // +4DE (aTranclucator.pas:39)
    StoreOnLanding: Byte;                                       // +4DF (aTranclucator.pas:40)
  end;

  { TWeaponInfo (aConst.pas:2009): packed record, no VMT -- returned by
    TMissile.GetWeaponInfo (VMT+0x0C) as a raw pointer. Total size 0x78
    confirmed both by IDA and by counting every GAMESOURCE field through the
    trailing TypeHash. Only the fields this pass reads are named; AreaSE
    stays a raw Pointer (WideString handle passed straight into
    CreateFilmEffect, never string-compared here), matching how the
    pre-retrofit code already treated it. }
  PWeaponInfo = ^TWeaponInfo;
  TWeaponInfo = packed record
    _g00: array[0..$34] of Byte;
    ShotType: Byte;                                             // +35 (aConst.pas:2027, TWeaponShotType)
    _g36: array[0..$01] of Byte;
    SecondaryDamageRadius: Single;                              // +38 (aConst.pas:2030)
    MiningFactor: Single;                                       // +3C (aConst.pas:2031)
    _g40: array[0..$27] of Byte;
    AreaSE: Pointer;                                            // +68 (aConst.pas:2035, WideString)
  end;

{ ============================================================================
  engine data pointers / globals
  ============================================================================ }


const
  satOnMissileHittingObject = 23;  { TScriptActionType, aConst.pas -- action code
                                      confirmed from the Stage-2902 call site's
                                      literal immediate operand (23) passed to
                                      TShip.ScriptItemsAct. }
  satOnItemHit = 22;               { ditto, confirmed from Stage-2903's DL=16h
                                      immediate before the RunActionCode calls. }
  t_ArtefactBomb = 24;             { TItemType ordinal, confirmed from the
                                      `cmp byte ptr [Item+0Ch], 18h` compares
                                      used throughout Stage 2903-2906. }

{ ---- Pure math, copied verbatim from aMyFunction.pas (no RNG, no engine
       calls) -- literal constant 3.1415926 (NOT System.Pi) matches source
       exactly, this is a deliberately lower-precision constant the game
       itself uses. ------------------------------------------------------- }
const
  { exe's own 80-bit literals: 3.1415926/180 @0x872A14, 180/3.1415926 @0x8729C0,
    2*Pi @0x7D08E0, 0.1 @0x7D08F0 (FPC would fold these as Double -> different last bit) }
  Ext2Pi: array[0..9] of Byte = ($35,$C2,$68,$21,$A2,$DA,$0F,$C9,$01,$40);
  ExtRadPerDeg: array[0..9] of Byte = ($8C,$C0,$C8,$A9,$E9,$34,$FA,$8E,$F9,$3F);
  ExtDegPerRad: array[0..9] of Byte = ($AB,$53,$FD,$B4,$14,$E1,$2E,$E5,$04,$40);
  ExtTenth: array[0..9] of Byte = ($CD,$CC,$CC,$CC,$CC,$CC,$CC,$CC,$FB,$3F);

{ ================= Stage 2930-2935: weapon-fire execution ================== }
const
  cseWeaponBlock = 3;          { combat-status-effect kind, DL immediate at the call sites }
  t_ArtFastRacks = 41;         { TItemType ordinal, DL=0x29 at CountActiveArtefacts/CanBoostArtefact }
  satOnMissileShot = 2;        { DL=2 at the ScriptItemsAct call after a shot is created }

{ ================= Stage 2970-2978: per-ship loop ============================ }
const
  satOnDeath = 61;          { DL immediate at ScriptItemsAct(...61,...) death hooks }
  t_ArtPDTurret = 40;
  ktBoss = 0;
  ktBertor = 6;
  BaseMovementStepsPerTurn = 200;
  GameTwoPi = 6.2831852;
  TerronTransformationFlag = 1073741824;
  heBitterPelenosia = 10;
  fmFollowNear = 0;
  dsBlazer = 0;
  dsTerron = 2;
  idkUse = 1;
  idkForce = 2;
  cseShock = 0;

{ ================= CompleteItemPickup (nested proc of TStar.NextDay) ========== }
const
  stTranclucator = 5;
  satOnItemPickUp = 15;   { DL=0Fh at the ScriptItemsAct call in CompleteItemPickup }

const
  soJumpHole = 4;

{ ================= Stage 29999 - 44: end-of-turn cleanup ======================= }
const
  satOnTrancPacking = 46;

type
  Tfloat0 = function: Double; register;

const
  t_Minerals = 4;  { TItemType ordinal, confirmed from Stage-2910's TGoods.Init(t_Minerals,...) call site }

{ NB: AllocEC is already declared above (same 0x86E598 EC-heap allocator,
  originally documented for TStarCombatEvent records -- also 0x14 bytes,
  coincidentally the same size as TMovingDropItem below). Reused as-is. }

{ ---- SeededRandomUnitFloat(Seed): EAX=Seed -> ST(0)=result in [0,1).
       Old label "RndFloat_0_1". ------------------------------------------- }

{ ---- TMovingDropItem record, AllocEC'd (20 bytes): Payload@0, Destination
       (TVec2)@+4, SourceShipId@+0xC, InsertedIntoStar@+0x10, DeployTranclucator@+0x11.
       Confirmed field-by-field from the Stage-2910 asteroid-impact mineral
       drop's init sequence. ------------------------------------------------ }
type
  PMovingDropItem = ^TMovingDropItem;
  TMovingDropItem = packed record
    Payload: Pointer;             // +0
    Destination: TVec2;           // +4
    SourceShipId: LongInt;        // +C
    InsertedIntoStar: Byte;       // +10
    DeployTranclucator: Byte;                // +11
    _pad: array[0..1] of Byte;    // +12
  end;

{ ---- TStar.ProcessPlayerAsteroidKill(MineralValue,Position,AsteroidId):
       EAX=Star,EDX=MineralValue,ECX=&Position,[stack]=AsteroidId. --------- }

{ TShip.GetCombatStatusStrength(kind) @0x77E29C, result left in ST0 as Extended }
type TExtKindFn = function(Self: Pointer; Kind: LongInt): Extended; register;

{ ============================================================================
  TKling.NextDay / NextDayLogic / Mini-boss / Blazer / Keller / Terron support
  (aKling.pas:887-1315). Full disasm of 0x5EA254, 0x5EA50C, 0x5EABD0, 0x5EB140,
  0x5EB568, 0x5EB9F0. NB IDA's g_Blazer/g_Terron globals are swapped: real
  BlazerShip variable = 0x88A9F0 (IDA "g_Terron"), TerronShip = 0x88A9F8.
  ============================================================================ }
type TExtSelfFn = function(Self: Pointer): Extended; register;
{ TRuins.EvaluateLocalForceBalance(Position) @0x718D1C: EAX=Self, EDX=&Position, ST0 }
type TExtSelfPtrFn = function(Self, Pos: Pointer): Extended; register;

{ ============================================================================
  TGalaxy.NextDay / TShip.NextDay support: trampolines + x87/ABI helpers.
  Every address below was verified against the live IDB (retn N of each
  callee == number of stack args pushed by its helper; all others retn 0).
  ============================================================================ }
type
  Trndx = function(seed: Pointer): Extended; register;   { ST0 kept as Extended }

{ ---- Extended constants copied BYTE-FOR-BYTE from the exe's data (Delphi's
       compile-time literal conversion is not always the correctly rounded value,
       e.g. 0.1 = ...CC not ...CD); VerifyLayout compares them to the exe. ------ }
const
  Ext01Bytes: array[0..9] of Byte = ($CD,$CC,$CC,$CC,$CC,$CC,$CC,$CC,$FB,$3F); { @0x74EFD4 }
  Ext03Bytes: array[0..9] of Byte = ($9A,$99,$99,$99,$99,$99,$99,$99,$FD,$3F); { @0x74EFC8 }
  Ext08Bytes: array[0..9] of Byte = ($CD,$CC,$CC,$CC,$CC,$CC,$CC,$CC,$FE,$3F); { @0x7A4528 }
  Ext066Bytes: array[0..9] of Byte = ($C3,$F5,$28,$5C,$8F,$C2,$F5,$A8,$FE,$3F); { @0x7A4534 }

{ ---- TGalaxy method trampolines ------------------------------------------- }
type
  Tgalfx = function(g: Pointer): Extended; register;

{ ---- routines ---- }
function SWeaponNoGraph: Pointer; inline;
function SWeaponAsteroid: Pointer; inline;
function SWeaponAuraEffect: Pointer; inline;
function SWeaponStar: Pointer; inline;
function SWeaponShock: Pointer; inline;
function SWeaponKamikaze: Pointer; inline;
function SWeaponRadialEffect: Pointer; inline;
function SWeaponPDTurret: Pointer; inline;
function Galaxy: TGalaxy; inline;
function GetPlayer: TShip; inline;
function KellerShip: TShip; inline;
function TerronShip: TShip; inline;
function PlayerStar: TStar; inline;
function PlanetRacePirateFactor(RaceId: LongInt): Single; inline;
function EngineIsClass(obj, classRef: Pointer): Boolean; inline;
function EngineAsClass(obj, classRef: Pointer): Pointer; inline;
function TShipClassRef: Pointer; inline;
function TNormalShipClassRef: Pointer; inline;
function TItemClassRef: Pointer; inline;
function TAsteroidClassRef: Pointer; inline;
function TMissileClassRef: Pointer; inline;
function TKlingClassRef: Pointer; inline;
function TTranclucatorClassRef: Pointer; inline;
function ShipWeapon(Ship: Pointer; Index: LongInt): Pointer; inline;
function AllocEC(Size: LongInt): Pointer; inline;
function WeaponGetShotDelayFactor(Weapon: Pointer): Double; inline;
function PointDistance(ax, ay, bx, by: Single): Double; inline;
function PointDistanceSquared_Vec(const A, B: TVec2): Single; inline;
function TWeaponAttackCount(Weapon: Pointer): LongInt; inline;
function VCall(obj: Pointer; vtOffset: LongInt): LongInt; register;
function VCall1(obj: Pointer; vtOffset: LongInt; arg: LongInt): LongInt; register;
function StasisModEnabled: Boolean; inline;
function PlayerStarDayPrepared: Boolean; inline;
function EnsureWingmenPendingLeadershipPenalty: Pointer; inline;
procedure nd_call_cl_edx(objPtr: Pointer; flagByte: Byte; edxVal: LongInt; target: Pointer); cdecl;
procedure nd_WStrAsg(destAddr: Pointer; source: Pointer); cdecl;
function PrimaryFilm: Pointer; inline;
procedure nd_film_call4(filmObj: Pointer; frame, obj, stkVal: LongInt; target: Pointer); cdecl;
function nd_film_call3(filmObj: Pointer; frame, obj: LongInt; target: Pointer): LongInt; cdecl;
function nd_film_addobject(filmObj: Pointer; arg1: LongInt; arg2: Pointer): LongInt; cdecl;
function FilmAddObject(Id: LongInt; Graphic: Pointer): LongInt; inline;
procedure FilmSetObjectPosition(Frame, Obj: LongInt; const P: TVec2); inline;
procedure FilmSetObjectAngle(Frame, Obj, Angle: LongInt); inline;
procedure FilmSetGateSize(Frame, Obj, SizeX: LongInt); inline;
procedure FilmSetGateState(Frame, Obj, State: LongInt); inline;
procedure FilmCloseGate(Frame, Obj: LongInt); inline;
procedure FilmSetObjectText(Frame, Obj: LongInt; Text: Pointer); inline;
function nd_vcall_wstr(obj: Pointer; vtOffset: LongInt; resultAddr: Pointer): LongInt; cdecl;
procedure FilmSetObjectTextVirt(Frame, Obj: LongInt; textObj: Pointer; vtOffset: LongInt);
procedure FilmSetHoleState(Frame, Obj, State: LongInt); inline;
procedure FilmAttachObject(Frame, Obj: LongInt); inline;
function TEObjInfoClassRef: Pointer; inline;
procedure FilmObjectInfoLoadFromStar(Star: Pointer); inline;
procedure FilmAdvanceObjects(Frame: LongInt); inline;
function ItemGetGraphObject(item: Pointer): Pointer; inline;
procedure ReleaseSpaceObject(graphObjFieldAddr: Pointer); inline;
procedure ObjectFree(obj: Pointer); inline;
procedure nd_film_call2(filmObj: Pointer; frame, obj, a, b: LongInt; target: Pointer); cdecl;
procedure nd_film_call4x(filmObj: Pointer; frame, obj, a, b, c, d: LongInt; target: Pointer); cdecl;
procedure FilmSetWeaponEndpoints(Frame, Obj, FromObj, ToObj: LongInt); inline;
procedure FilmSetWeaponHit(Frame, Obj, Color, Damage: LongInt; Hit1, Hit2: Boolean); inline;
function TWeaponSEClassRef: Pointer; inline;
function nd_weaponse_create(cls: Pointer; ecxval: Pointer; pt: Pointer; mid: LongInt): Pointer; cdecl;
function CreateFilmEffect(NameAddr: Pointer; Mid: LongInt): LongInt; inline;
function TSPathClassRef: Pointer; inline;
function TSPathCreate: Pointer; inline;
procedure nd_spath_addpoint(path, pos: Pointer; frame: LongInt); cdecl;
procedure SPathAppendWaypoint(path: Pointer; const Pos: TVec2; Frame: LongInt); inline;
procedure nd_missile_prepare(miss: Pointer; recordFilmByte: Byte; stepIdx: LongInt); cdecl;
procedure FilmDetachObject(Frame, Obj: LongInt); inline;
procedure FilmSetDestructionEffect(Frame, Obj, Kind: LongInt); inline;
function MissileGetShotVisual(miss: Pointer): LongInt; inline;
function MissileStepDay(miss: Pointer; recordFilmByte: Byte; stepIdx: LongInt): Pointer; cdecl;
function TGoodsClassRef: Pointer; inline;
function MissileGetWeaponInfo(miss: Pointer): Pointer; inline;
function TEquipmentWithActCodeClassRef: Pointer; inline;
function TCisternClassRef: Pointer; inline;
function TUselessItemClassRef: Pointer; inline;
function nd_RunActionCode(self_: Pointer; actionCode: Byte; ship, missile, star: Pointer; prevResult: LongInt): LongInt; cdecl;
function nd_RunItemConfigActionCode(item: Pointer; actionCode: Byte; ship, missile, star: Pointer; prevResult: LongInt): LongInt; cdecl;
function nd_ApplyExplosionDamage(ship, ownerShip, item: Pointer; actionResult: LongInt; missile: Pointer): LongInt; cdecl;
function Rnd(MinV, MaxV: LongInt; Seed: LongWord): LongInt; inline;
function RandRangeState(MinV, MaxV: LongInt; StateAddr: Pointer): LongInt; inline;
function ItemExplosionRadiusSquared: LongInt; inline;
function BombDamageRadius: LongInt; inline;
function CurrentScreenId: Byte; inline;
procedure FilmSetObjectAlpha(Frame, Obj, Alpha: LongInt); inline;
procedure PlanetAdvanceOrbitStep(planet: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
procedure AsteroidAdvanceOrbitStep(asteroid: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
function nd_pack_rgb(pf: Pointer; r, g, b: Byte): LongInt; cdecl;
function PackRgbBytes(R, G, B: Byte): LongInt; inline;
function nd_ScriptItemsAct(self_: Pointer; actionType: Byte; item, missile: Pointer; arg4: LongInt): LongInt; cdecl;
function nd_DropMinerals(star: Pointer; quantity: LongInt; pos: Pointer; seed: LongWord): LongInt; cdecl;
function IsAttachedToSpace(obj: Pointer): Boolean; inline;
procedure AsteroidPrepareTurnMovement(obj: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
procedure AsteroidRespawnIfOutsideSystem(obj: Pointer); inline;
function NextRandomUnitFloat(var Seed: Cardinal): Double; inline;
function WrapHeadingDegrees(a: Double): Double; cdecl;
function RemapClamped(val, a, b, c, d: Double): Double; cdecl;
function ExtC(const B): Extended; inline;
function HeadingDegreesToRadians(Angle: Double): Double;
function RadiansToHeadingDegrees(Angle: Double): Double;
function HeadingDifferenceDegrees(FromHeading, ToHeading: Double): Double;
function MakeVec2(X, Y: Single): TVec2; inline;
function nd_CalcSegCircle(A, B, O: Pointer; R: Single): Boolean; cdecl;
function RayIntersectsOriginCircle(const StartPoint, ThroughPoint: TVec2; out Intersection: TVec2; Radius: Single): Boolean;
procedure nd_AppendTurningPath(sh, pPos: Pointer; absFlag, aSpeed: LongInt); cdecl;
procedure nd_AppendHyperspaceTransitionPath(sh: Pointer; progress: Single); cdecl;
procedure nd_ApplyItemDegradation(Ship, Item: Pointer; Kind: Byte; Amount: Double); cdecl;
procedure nd_MarkConnectedCombatEvents(star, events, item: Pointer; group: LongInt); cdecl;
function CntPow(star: Pointer; activ: LongInt; pStr: Pointer; calcClan, calcIndep: LongInt): LongInt; cdecl;
function nd_ApplyMissileHit(ship, missile: Pointer; colorAddr, hitFlagsAddr: Pointer): LongInt; cdecl;
function nd_owner_to_film_color(ownerId: Byte): LongInt; cdecl;
function nd_race_to_owner(pilotRace: Byte): LongInt; cdecl;
function nd_power(base_, exp_: Single): Single; cdecl;
procedure nd_planet_orbit_pos(planet, outPos: Pointer); cdecl;
function PlanetGetPosition(planet: Pointer): TVec2; inline;
procedure PlanetHandleAsteroidImpact(planet, asteroid: Pointer); inline;
function TArtefactTranclucatorClassRef: Pointer; inline;
function TCustomWeaponClassRef: Pointer; inline;
function TCustomMissileClassRef: Pointer; inline;
function nd_combat_status_strength(ship: Pointer; kind: Byte): Double; cdecl;
procedure nd_reduce_combat_status(ship: Pointer; kind: Byte; amountBits: LongWord); cdecl;
procedure ShipReduceCombatStatusStrength(ship: Pointer; kind: Byte; Amount: Single); inline;
function ShipGetWeaponActionRange(ship, weapon: Pointer): LongInt; inline;
function ShipGetWeaponRange(ship, weapon: Pointer): LongInt; inline;
function WeaponGetShotCount(weapon: Pointer): LongInt; inline;
function KlingHasNearbyBertorAura(kling: Pointer): Boolean; inline;
function ShipCountActiveArtefacts(ship: Pointer; kind: Byte): LongInt; inline;
function nd_can_boost_artefact(ship: Pointer; kind: Byte; weapon: Pointer; flag: LongInt): LongInt; cdecl;
function ExtraMissileChance: Single; inline;
function nd_missile_init_shot(miss, star, attacker, weapon, target: Pointer; index: LongInt; addr: Pointer): LongInt; cdecl;
procedure nd_missile_prepare_flag(miss: Pointer; recordFilmByte: Byte; stepIdx, flag: LongInt); cdecl;
procedure nd_fire_weapon_at(ship, weapon, target: Pointer; recordFilmByte: Byte; addr: Pointer); cdecl;
function TamperObject: Pointer; inline;
function TamperDetected: Boolean; inline;
procedure SetTamperDetected(V: Boolean); inline;
function TEquipmentClassRef: Pointer; inline;
function TRuinsClassRef: Pointer; inline;
function PointDefensePassCount: LongInt; inline;
function PointDefenseBaseRange: LongInt; inline;
function PointDefenseBonusRange: LongInt; inline;
procedure PlayerProcessShipDestructionQuests(player, ship: Pointer); inline;
procedure StarClearShipReferences(star, ship: Pointer); inline;
function ShipApplyStarHeatDamage(ship: Pointer): LongInt; inline;
function ShipApplyInterceptorDamage(ship: Pointer; colorAddr: Pointer): LongInt; inline;
function ShipApplyShockStatusDamage(ship: Pointer; colorAddr: Pointer): LongInt; inline;
function KlingShouldKamikaze(kling: Pointer): Boolean; inline;
function ShipGetRelationLevelToShip(self_, other: Pointer): LongInt; inline;
procedure nd_film_camera(film: Pointer; step: LongInt; pos1, pos2: Pointer; value: LongInt); cdecl;
procedure FilmAddCameraEvent(Step: LongInt; Pos1, Pos2: Pointer; Value: LongInt); inline;
function TArtefactClassRef: Pointer; inline;
function TCountableItemClassRef: Pointer; inline;
function TWarriorClassRef: Pointer; inline;
function PlayerAutomaticControl: Boolean; inline;
procedure ItemReleaseGraphObject(item: Pointer); inline;
function CountableCanMerge(item, other: Pointer): Boolean; inline;
procedure CountableMerge(target, other: Pointer); inline;
function UselessItemIsDominatorRemains(item: Pointer): Boolean; inline;
function GalaxyIsDominatorSeriesUnresolved(Series: Byte): Boolean; inline;
procedure ShipClearUnequippedWeaponTargets(ship: Pointer); inline;
procedure ShipRemovePickupTarget(ship, target: Pointer); inline;
function nd_ship_process_movement(ship: Pointer; recordFilmByte: Byte; stepIdx: LongInt): LongInt; cdecl;
procedure FilmPlayPickupSound(Frame, Obj: LongInt); inline;
procedure FilmReleaseObject(Frame, Obj: LongInt); inline;
procedure SPathClear(path: Pointer); inline;
function ShipGetCargoHookRange(ship: Pointer): LongInt; inline;
function ShipGetCargoHookMaxPullSpeed(ship: Pointer): Double; inline;
function ShipGetCargoHookMinPullSpeed(ship: Pointer): Double; inline;
function SeededRandomFloatRange(Seed: LongWord; MinV, MaxV: Double): Double; cdecl;
function GalaxyScaleIntByTechLevel(MinV, MaxV: LongInt): LongInt; inline;
function TRangerClassRef: Pointer; inline;
function TScriptShipClassRef: Pointer; inline;
function CameraSpeed: LongInt; inline;
function FastCameraSpeed: LongInt; inline;
function AutoBattleShip: Pointer; inline;
procedure SetAutoBattleShip(V: Pointer); inline;
function ScoreScreenObj: Pointer; inline;
function MainConfigRoot: Pointer; inline;
function FilmHistoryObj: Pointer; inline;
function PreviousFilmActivityPtr: PLongWord; inline;
procedure SetSimulationContext(V: Byte); inline;
procedure StarPruneWeaponTargetsAfterTurn(star: Pointer); inline;
procedure StarRefreshDerivedStats(star: Pointer); inline;
procedure StarHandleObjectLeavingStar(star, ship: Pointer); inline;
procedure ShipClearCompletedTakeoffOrHoleOrder(ship: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
procedure ShipClearIncomingInterceptors(ship: Pointer); inline;
procedure ShipTryRelocateUnseenShip(ship: Pointer); inline;
procedure PlayerRefreshStorageBubbles(player: Pointer); inline;
procedure ScriptUnbindShip(script, ship: Pointer); inline;
procedure TranclucatorTransferUnequippedCargo(tranc, owner: Pointer); inline;
procedure PlayerProcessSystemLiberationRewards(player, star: Pointer); inline;
procedure CheckTranclucatorFleetAchievement; inline;
procedure FreeEC(p: Pointer); inline;
function EstimatePlayerTravelTurns: Double; inline;
procedure ScoreScreenRecordPlayerResult(Won: Boolean); inline;
function GalaxyAddEventPlayerDeath: Pointer; inline;
procedure GalaxyEventAddTextDataStationDestroyed(ev: Pointer); inline;
procedure FilmBeginTrailingEffects(Frame: LongInt); inline;
procedure FilmReleaseWeaponEffects(Frame: LongInt); inline;
function FilmContainsObject(Obj: LongInt): Boolean; inline;
procedure FilmHistoryAddFilm; inline;
procedure nd_init_tranclucator(art: Pointer; hullOwnerId: Byte; ownerShip, tranc: Pointer); cdecl;
procedure CheckBomberAchievement(stats: Pointer; BombKills: LongInt); inline;
function BlockPathGet(root: Pointer; const Path: WideString): Pointer; inline;
function ShipHasScriptStateText(ship: Pointer): Boolean; inline;
function nd_apply_asteroid_impact_damage(ship, asteroid, colorAddr: Pointer): LongInt; cdecl;
function GoodsCreate: Pointer; inline;
function nd_goods_init(goods: Pointer; itemType: Byte; quantity: LongInt): LongInt; cdecl;
function SeededRandomUnitFloat(Seed: LongWord): Extended; inline;
procedure nd_ProcessPlayerAsteroidKill(star: Pointer; mineralValue: LongInt; pos: Pointer; asteroidId: LongWord); cdecl;
procedure AsteroidRespawn(asteroid: Pointer); inline;
function KillsPirate(Ship: TShip): LongInt; inline;
function WarriorType(Ship: TShip): LongInt; inline;
function ExcludedFromRating(Ship: TShip): Boolean; inline;
function IsHomePatrolTurn(Ship: TShip): Boolean; inline;
procedure ReassignFlagshipHomePlanet(Ship: TShip); inline;
procedure ResetCurrentSystemKills(Ship: TShip); inline;
function PendingLiberationCeremonyPlanet(Ship: TShip): Pointer; inline;
procedure NormalShipCollectLiberationRewards(Ship: TShip); inline;
procedure RecomputeFearState(Ship: TShip); inline;
function ProcessPendingPlayerFollowTargeting(Player: Pointer): Boolean; inline;
function TurnsSinceLastShipMessage: LongWord; inline;
procedure NormalShipSelectSituationalMessage( Ship: TShip; Automatic: Boolean; out Msg: WideString); inline;
procedure ShowMessageToPlayer(Ship: TShip; const Msg: WideString); inline;
procedure NormalShipUpdateRelationsForNearbyCombat(Ship: TShip); inline;
function PirateType(Ship: TShip): LongInt; inline;
function PrisonTermRemaining(Ship: TShip): LongWord; inline;
function RaidPressure(Ship: TShip): Single; inline;
procedure SetRaidPressure(Ship: TShip; Value: Single); inline;
function StarDominion(Star: Pointer): Pointer; inline;
function PirateProcessImprisonment(Ship: TShip): Boolean; inline;
procedure PirateSellAllCargoGoods(Ship: TShip); inline;
procedure OptimizeInventory(Ship: TShip); inline;
procedure ProcessUnseenProgression(Ship: TShip); inline;
procedure AutoApplyMicroModules(Ship: TShip); inline;
procedure PirateTryOfferRansomToPursuer(Ship: TShip); inline;
procedure ReviewPartnership(Ship: TShip); inline;
function TryRetreatFromSystem(Ship: TShip): Boolean; inline;
procedure QueueItemsWithinPickupRange(Ship: TShip); inline;
function TryMirrorPartnerTravelOrders(Ship: TShip): Boolean; inline;
function TryCollectBestFloatingItem(Ship: TShip; Range: LongInt): Boolean; inline;
function TryDockAtStation(Ship: TShip; TypeMask: Word): Boolean; inline;
function SelectNearestQueuedPlanet(Ship: TShip): Pointer; inline;
function FindNearestDockableStation(Ship: TShip; TypeMask: Word): Pointer; inline;
procedure OrderLanding(Ship: TShip; Target: Pointer; Silent: Boolean); inline;
procedure TryJumpToNearbyBattle(Ship: TShip; Arg: Byte); inline;
procedure NavigateToServicePlanet(Ship: TShip; Silent: Boolean); inline;
function HasHullDamageOrBrokenEquippedItems(Ship: TShip): Boolean; inline;
procedure SelectIncidentalEnemy(Ship: TShip); inline;
procedure MoveToRandomPlanetOrbit(Ship: TShip); inline;
procedure OrderRandomFreeFlightMove(Ship: TShip); inline;
function NonTargetableStationMaskPirates: Word; inline;
function OwnerInPirateClanMask(OwnerId: Byte): Boolean; inline;
function TPirateClassRef: Pointer; inline;
procedure ScriptNextDay(Ship: TShip); inline;
procedure NavigateToEscapePlanet(Ship: TShip; Silent: Boolean); inline;
procedure NavigateToQueuedPlanet(Ship: TShip; Silent: Boolean); inline;
procedure NotifyFearCargoDrop(Ship: TShip; Enemy: Pointer); inline;
procedure OrderJump(Ship: TShip; Target: Pointer; Absolute: Boolean); inline;
function IsFemaleHumanPilot(Ship: Pointer): Boolean; inline;
procedure RangerProcessCareerActivityAndEminentProgress(Ship: TShip); inline;
procedure RangerProcessQuestTimersAndOutcomes(Ship: TShip); inline;
function RangerProcessPrisonAndHostileCheck(Ship: TShip): Boolean; inline;
procedure ClearPlayerEquipmentBrokenThisTurn; inline;
procedure RangerTryTurnInQuests(Ship: TShip); inline;
procedure RangerSellCargoGoods(Ship: TShip); inline;
function ScanForCollectableItems(Ship: TShip): Boolean; inline;
function NeedsWealthCatchup(Ship: TShip): Boolean; inline;
function CountWingmen(Ship: TShip): LongInt; inline;
procedure BuyProfitableGoods(Ship: TShip); inline;
procedure SimulateUnseenProgression(Ship: TShip); inline;
procedure DepositCarriedNodes(Ship: TShip); inline;
procedure TryPromoteRank(Ship: TShip); inline;
function GalaxyFindMilitaryBaseInTransit: Pointer; inline;
procedure RangerTryOfferRansomToPursuer(Ship: TShip); inline;
procedure CheckForPartnershipBreakup(Ship: TShip); inline;
procedure TryRecruitWingman(Ship: TShip); inline;
function GetCarriedNodeCount(Ship: TShip): LongInt; inline;
procedure TryOrderTravelToShipTypeLocation(Ship: TShip; ShipType: Byte); inline;
procedure SelectNearestReachableDestination(Ship: TShip); inline;
procedure SelectAlternateReachableDestination(Ship: TShip); inline;
procedure OrderBestQueuedTradePlanet(Ship: TShip); inline;
procedure SelectIdleFreeFlightDestination(Ship: TShip; Arg: Byte); inline;
function SelectBestTradePlanetFromQueue(Ship: TShip): Pointer; inline;
function SelectRandomPlanetFromQueue(Ship: TShip): Pointer; inline;
function CanRefuel(Ship: TShip): Boolean; inline;
function CanPromoteRank(Ship: TShip): Boolean; inline;
function GetCarriedItemWeight(Ship: TShip): LongInt; inline;
function BlazerShip: TShip; inline;
procedure TransportProcessTrading(Ship: TShip); inline;
procedure TransportOnLandingQuestBonus(Ship: TShip); inline;
procedure TransportTryOfferRansomToPursuer(Ship: TShip); inline;
function TransportSelectRepairOrTradePlanet(Ship: TShip): Pointer; inline;
function ShipGetEffectiveSkillLevel(Ship: TShip; Skill: Byte): LongInt; inline;
function TransportTradeExperience(Ship: TShip): LongInt; inline;
function OwnerInCoalitionMask(OwnerId: Byte): Boolean; inline;
procedure WarriorProcessUnseenProgression(Ship: TShip); inline;
procedure ProcessLiberationGroupRoute(Ship: TShip); inline;
procedure WarriorMoveToRandomPlanetOrbit(Ship: TShip); inline;
function NavigateToHomePlanet(Ship: TShip): Boolean; inline;
procedure MoveToRandomPatrolPoint(Ship: TShip); inline;
procedure ManeuverFlagship(Ship: TShip); inline;
procedure ShipConsumeNodes(Ship: TShip; Count: LongInt); inline;
function ShipCanRepairEquipmentTech(Ship: TShip; Item: Pointer): Boolean; inline;
function ItemCalculateRepairCost(Item: Pointer): LongInt; inline;
function TWeaponClassRef: Pointer; inline;
function TEFilmEndClassRef: Pointer; inline;
function RemapClampedX(val, a, b, c, d: Double): Extended; cdecl;
function ShipCombatStatusStrengthX(Ship: TShip; Kind: Byte): Extended; inline;
procedure nd_add_combat_status_strength(ship: Pointer; kind: Byte; amount: Single); cdecl;
procedure nd_weaponse_sethit(eff: Pointer; color, damage: LongInt; hit1, hit2: LongInt); cdecl;
procedure WarriorSpawnRepairEffect(Ship: TShip; Restored: LongInt);
procedure KlingCalculateStrength(Ship: TShip); inline;
function KlingIsProgramActive(Ship: TShip; Program_: Byte): Boolean; inline;
procedure KlingMoveToRandomPatrolPoint(Ship: TShip); inline;
function HasIndependentScriptFaction(Ship: TShip): Boolean; inline;
procedure KlingLandOnRandomFriendlyPlanet(Ship: TShip; Silent: Boolean); inline;
function KlingSelectBertorLeader(Ship: TShip): Pointer; inline;
procedure KlingRelocateBertorWithinConstellation(Ship: TShip); inline;
function KlingSpawnEscortShips(Ship: TShip; KlingType: Byte; Count: LongInt): LongInt; inline;
procedure KlingRetreatToReinforcedStar(Ship: TShip); inline;
function KlingRetreatIfHullCritical(Ship: TShip): Boolean; inline;
procedure KlingCoordinateSeriesInvasions(Ship: TShip; Series: Byte); inline;
procedure KlingSelectKellerMission(Ship: TShip); inline;
procedure KlingSelectKellerReinforcementMission(Ship: TShip); inline;
procedure KlingMoveNearKellerMissionHole(Ship: TShip); inline;
procedure OrderJumpHole(Ship: TShip; Hole: Pointer; Absolute: Boolean); inline;
procedure nd_order_follow_ship(ship, target: Pointer; mode: LongInt; flag: LongInt); cdecl;
function GalaxyIdToPlanet(Id: LongWord): Pointer; inline;
function GalaxyGetEffectiveDifficultyLevel: LongInt; inline;
function GalaxyTerronToStarTurn: LongInt; inline;
function GalaxyTerronWeaponLockTurn: LongInt; inline;
function GalaxyBlazerLandingPlanetId: LongWord; inline;
procedure TranclucatorEquipEssentialInventory(Ship: TShip); inline;
function TranclucatorConvertToStoredArtefact(Ship: TShip): Boolean; inline;
procedure TranclucatorUnloadCargoForPlayerOwner(Ship: TShip); inline;
function TranclucatorTryCollectPreferredFloatingLoot(Ship: TShip; Range: LongInt): Boolean; inline;
function TranclucatorTryLandForStorage(Ship: TShip): Boolean; inline;
procedure TranclucatorUpdateFreeFlightOrder(Ship: TShip); inline;
function ShipIsDocked(Ship: TShip): Boolean; inline;
procedure RuinsReloadWeapons(Ship: TShip); inline;
function GalaxyIsStationShopUpdateEnabled: Boolean; inline;
function GalaxyHasUnresolvedDominatorSeries(Mask: Byte): Boolean; inline;
procedure RuinsApplyInventoryMicroModulesToShopItems(Ship: TShip); inline;
function RuinsTryRelocateToPirateStar(Ship: TShip): Boolean; inline;
function RuinsTryStartAbductionCycle(Ship: TShip): Boolean; inline;
procedure RuinsTryRepositionInStar(Ship: TShip); inline;
function StarCachedFactionStrengthX(Star: Pointer; Faction: Byte): Extended; inline;
function RuinsEvaluateLocalForceBalanceX(Ship: TShip): Extended; inline;
procedure RuinsRegenerateSatelliteOffer(Ship: TShip); inline;
procedure RuinsRefreshShopInventory(Ship: TShip); inline;
procedure RuinsUpdateGoodsMarketState(Ship: TShip); inline;
procedure RuinsSelectTeleportArrivalPoint(Ship, Star, Pt: Pointer); inline;
procedure nd_order_teleport(ship, star, pt: Pointer; speed, absolute: LongInt); cdecl;
function ComputeScaledMiniMoney(OwnerId: Byte): LongInt; inline;
function NextRandomUnitFloatX(var Seed: Cardinal): Extended; inline;
function EngineRandom(N: LongInt): LongInt; inline;
function nd_rand_float_range(state: Pointer; minV, maxV: Double): Double; cdecl;
procedure nd_artefact_use_degradation(ship: Pointer; amount: Double); cdecl;
function nd_post_bubble(kind: Byte; turn: LongInt; text, text2: Pointer): Pointer; cdecl;
function AddOrUpdatePlayerBubble(Kind: Byte; Turn: LongInt; const Text, Text2: WideString): Pointer;
procedure nd_localized_text(path: Pointer; resultAddr: Pointer); cdecl;
function LocalizedText(const Path: WideString): WideString;
procedure nd_format_text1(text, colorTag, token, replacement, resultAddr: Pointer); cdecl;
function FormatText1(const Text, ColorTag, Token, Replacement: WideString): WideString;
function Ext01: Extended; inline;
function Ext03: Extended; inline;
function Ext08: Extended; inline;
function Ext066: Extended; inline;
function WearMassMin: LongInt; inline;
function WearMassMax: LongInt; inline;
function FuelArtefactBase: LongInt; inline;
function FuelArtefactBoost: LongInt; inline;
function EngineArtefactBase: LongInt; inline;
function EngineArtefactBoost: LongInt; inline;
function ProgramDuration(Id: LongInt): LongInt; inline;
function DifficultyFactor34(Level: Byte): Single; inline;
function ScriptTemplates: TEngineList; inline;
function TStarClassRef: Pointer; inline;
function ItemOutputPercent(Item: Pointer): PByte; inline;
function ItemBrokenFlag(Item: Pointer): PByte; inline;
function ItemConditionPercent(Item: Pointer): PDouble; inline;
function FuelTankFuel(Item: Pointer): PLongInt; inline;
function FuelTankCapacity(Item: Pointer): PByte; inline;
procedure CheckPlatformModules;
procedure CheckMemoryUsage;
procedure GroupNextDay(Group: Pointer);
procedure ScriptRunTurnCode(Script: Pointer);
function EtherIdsGetCount(Ether: Pointer): LongInt;
procedure EtherIdsGetTextAt(Ether: Pointer; Index: LongInt; var Text: WideString);
function FindPlayerBubbleByKey(const Key: WideString; SkipLock: Boolean): Pointer;
procedure PlayerRebuildEquipmentCache(Player: Pointer);

implementation

function SWeaponNoGraph: Pointer; inline;
begin Result := Pointer(D_SWeaponNoGraph); end;

function SWeaponAsteroid: Pointer; inline;
begin Result := Pointer(D_SWeaponAsteroid); end;

function SWeaponAuraEffect: Pointer; inline;
begin Result := Pointer(D_SWeaponAuraEffect); end;

function SWeaponStar: Pointer; inline;
begin Result := Pointer(D_SWeaponStar); end;

function SWeaponShock: Pointer; inline;
begin Result := Pointer(D_SWeaponShock); end;

function SWeaponKamikaze: Pointer; inline;
begin Result := Pointer(D_SWeaponKamikaze); end;

function SWeaponRadialEffect: Pointer; inline;
begin Result := Pointer(D_SWeaponRadialEffect); end;

function SWeaponPDTurret: Pointer; inline;
begin Result := Pointer(D_SWeaponPDTurret); end;


function Galaxy: TGalaxy; inline;
begin Result := TGalaxy(PPointer(Pointer(G_Galaxy))^); end;

function GetPlayer: TShip; inline;
begin Result := TShip(Tply(Pointer(F_GetPlayer))()); end;

{ Keller_p @0x883AFC is a SLOT holding &variable (0x88A9F4); the ship is the
  variable's value -- disasm at every use: `mov eax, Keller_p; mov eax,[eax]`.
  (Fixed 2026-09-19: this used to return the slot's content, i.e. the address of
  the variable, which is never nil -- wrong for planet_nextday.inc/star ports.) }
function KellerShip: TShip; inline;
begin Result := TShip(PPointer(PPointer(Pointer(G_KellerShip))^)^); end;
{ Terron_p @0x883488 -> var 0x88A9F8 (same slot-of-slot layout) }
function TerronShip: TShip; inline;
begin Result := TShip(PPointer(PPointer(Pointer(G_TerronShip))^)^); end;

function PlayerStar: TStar; inline;
begin Result := TStar(PPointer(Pointer(G_PlayerStar))^); end;

function PlanetRacePirateFactor(RaceId: LongInt): Single; inline;
var tbl: PtrUInt;
begin
  tbl := PtrUInt(PPointer(Pointer(G_PlanetRacePirateFactor))^);
  Result := PSingle(tbl + PtrUInt(RaceId) * $A8 + $98)^;
end;

{ ---- generic IsClass/AsClass: EDX = class-ref value (already single-deref'd
       from its global slot, e.g. TShipClassRef below) -------------------- }
function EngineIsClass(obj, classRef: Pointer): Boolean; inline;
begin
  Result := (Tcedr(Pointer(F_EngineIsClass))(obj, LongInt(classRef)) and $FF) <> 0;
end;

function EngineAsClass(obj, classRef: Pointer): Pointer; inline;
begin
  Result := Pointer(Tcedr(Pointer(F_EngineAsClass))(obj, LongInt(classRef)));
end;

function TShipClassRef: Pointer; inline;
begin
  Result := PPointer(Pointer(CR_TShip))^;
end;

{ slot @0x73D7BC -> VMT 0x73D808 (class name "TNormalShip"), as used by TPlanet.NextDay @0x78AABE }
function TNormalShipClassRef: Pointer; inline;
begin
  Result := PPointer(Pointer(CR_TNormalShip))^;
end;

{ ---- class-refs verified via TStar.NextDay Stage 8 disasm (0x7C7837-0x7C7895) }
function TItemClassRef: Pointer; inline;     begin Result := PPointer(Pointer(CR_TItem))^; end;
function TAsteroidClassRef: Pointer; inline; begin Result := PPointer(Pointer(CR_TAsteroid))^; end;
function TMissileClassRef: Pointer; inline;  begin Result := PPointer(Pointer(CR_TMissile))^; end;
function TKlingClassRef: Pointer; inline;    begin Result := PPointer(Pointer(CR_TKling))^; end;
function TTranclucatorClassRef: Pointer; inline; begin Result := PPointer(Pointer(CR_TTranclucator))^; end;

{ ---- Ship.Weapons[Index], 1-based (Index=1..Ship.WeaponCount), @+0x118.. ---- }
function ShipWeapon(Ship: Pointer; Index: LongInt): Pointer; inline;
begin
  Result := PPointer(PtrUInt(Ship) + PtrUInt(Index) * 4 + $114)^;
end;

{ ---- AllocEC(Size): EAX=Size -> EAX=ptr (used for TStarCombatEvent records:
       StepIndex:Integer@0; CombatGroup:Integer@4; Attacker,Target,Weapon:
       Pointer@8/12/16 -- size 0x14) ------------------------------------------ }
function AllocEC(Size: LongInt): Pointer; inline;
begin
  Result := Pointer(Tce(Pointer(F_AllocEC))(Pointer(Size)));
end;

{ ---- Weapon.GetShotDelayFactor: EAX=Weapon -> ST0 (Double) ---------------- }
function WeaponGetShotDelayFactor(Weapon: Pointer): Double; inline;
begin
  Result := Tgalf(Pointer(F_WeaponGetShotDelayFactor))(Weapon);
end;

{ ---- PointDistance(a,b): pure math (aMyFunction.pas:778), no RNG/branching,
       reimplemented directly per established project convention -- FPC's
       Sqrt/subtraction match the source's own System.Sqrt bit-for-bit. ----- }
function PointDistance(ax, ay, bx, by: Single): Double; inline;
var dx, dy: Single;
begin
  dx := ax - bx; dy := ay - by;
  Result := Sqrt(dx * dx + dy * dy);
end;

{ ---- PointDistanceSquared (aMyFunction.pas:769), same convention -------- }
function PointDistanceSquared_Vec(const A, B: TVec2): Single; inline;
var dx, dy: Single;
begin
  dx := A.X - B.X; dy := A.Y - B.Y;
  Result := dx * dx + dy * dy;
end;

{ ---- Weapon.GetAttackCount: EAX=Weapon -> EAX ----------------------------- }
function TWeaponAttackCount(Weapon: Pointer): LongInt; inline;
begin
  Result := Tce(Pointer(F_TWeaponAttackCount))(Weapon);
end;

{ ---- generic VMT call: reads obj's VMT ptr, calls [VMT+vtOffset](Self=obj),
       register convention, no extra args, result in EAX --------------------- }
function VCall(obj: Pointer; vtOffset: LongInt): LongInt; register;
var vmt, fn: Pointer;
begin
  vmt := PPointer(obj)^;
  fn := PPointer(PtrUInt(vmt) + vtOffset)^;
  Result := Tce(fn)(obj);
end;

{ ---- VMT call with ONE extra register arg (EDX): EAX=obj, EDX=arg ---------- }
function VCall1(obj: Pointer; vtOffset: LongInt; arg: LongInt): LongInt; register;
var vmt, fn: Pointer;
begin
  vmt := PPointer(obj)^;
  fn := PPointer(PtrUInt(vmt) + vtOffset)^;
  Result := Tcedr(fn)(obj, arg);
end;

{ ---- Galaxy.StasisModEnabled@+0x182 -- verified via TStar.NextDay Stage 2
       decompile vs aGalaxy.pas: "<>1" gate matches disasm exactly ---------- }
function StasisModEnabled: Boolean; inline;
begin
  Result := PByte(PtrUInt(Galaxy) + $182)^ = 1;
end;

{ ---- Globals.PlayerStarDayPrepared = **(char**)0x883D5C. Old code called
       this "loadflag"; confirmed by decompile-vs-source (Stage 1 gate) to be
       the real Globals.PlayerStarDayPrepared flag, not save-load related. -- }
function PlayerStarDayPrepared: Boolean; inline;
var p: Pointer;
begin
  p := PPointer(Pointer(G_PlayerStarDayPrepared))^;
  if p = nil then Result := False
  else Result := PByte(p)^ <> 0;
end;

{ ---- WingmenPendingLeadershipPenalty @0x88B0F8: lazily-created scratch TList
       (old code called this "g_TempShipList"; verified name+role vs Stage 3).
       TList class-ref slot @0x413F74, single deref -> class-ref value;
       ctor DL=1.
       REVERTED 2026-09-20: a prior fix (based on the C++ reference
       nextday.cpp:519-522, which comments `if (slot==0) create; else
       Clear(slot)`) added an `else Clear` here to stop what looked like
       unbounded growth. Cross-checked against the actual GAMESOURCE Delphi
       (aGalaxy.pas:14688-14690, TStar.NextDay Stage 3): the real source does
       ONLY `if WingmenPendingLeadershipPenalty = nil then ... := TList.Create`
       -- no Clear at star level, ever. The C++ reference was wrong here (or
       its comment described a different call site). The real per-day reset
       happens ONCE at TGalaxy.NextDay level, BEFORE the star loop
       (aGalaxy.pas:120-124, ported 1:1 in galaxy_nextday.inc) -- the list is
       meant to accumulate wingmen across every star processed THAT DAY, then
       get consumed (each ship removes itself, see aShip.pas ~1098-1101) by
       the real engine's TGalaxy.ApplyWingmanLeadershipPenalty (called via
       live VMT, not reimplemented) and reset again next day. Clearing it on
       every star call (the previous "fix") silently discarded every star's
       contribution except the last one processed each day -- a real
       behavior bug (leadership penalty almost never applied), not a memory
       fix; the daily Galaxy-level Clear already bounds this list, so it
       cannot leak unboundedly through this path. The EOutOfMemory crash that
       recurred after that "fix" was deployed confirms it was never the (or
       not the only) real cause -- see fpc_reimpl_pilot_wingmen_leak_bug.md
       for the ongoing hunt (TraceStageStar instrumentation). -------------- }
function EnsureWingmenPendingLeadershipPenalty: Pointer; inline;
var slot: PPointer;
begin
  slot := PPointer(Pointer(G_WingmenPendingLeadershipPenaltyList));
  if slot^ = nil then
    slot^ := Pointer(Tcedr(Pointer(F_TObject_Create))(PPointer(Pointer(D_data_413F74))^, 1));
  Result := slot^;
end;

{ ---- generic EAX=obj,CL=flagByte,EDX=edxVal shim (Delphi register conv with
       a byte-in-CL argument alongside a full EDX one) -- used by the several
       "StepStart(StepIndex, RecordFilm)"-shaped calls in Stages 19/20/22/23. }
procedure nd_call_cl_edx(objPtr: Pointer; flagByte: Byte; edxVal: LongInt; target: Pointer); cdecl; assembler;
asm
  push  ebx
  mov eax, objPtr
  mov cl, flagByte
  mov edx, edxVal
  mov ebx, target
  call ebx
  pop   ebx
end;

{ ---- WStrAsg(var Dest: WideString; Source: WideString): EAX=&Dest,EDX=Source ---- }
procedure nd_WStrAsg(destAddr: Pointer; source: Pointer); cdecl; assembler;
asm
  push  ebx
  mov eax, destAddr
  mov edx, source
  mov ebx, F_nd_WStrAsg
  call ebx
  pop   ebx
end;

{ ---- PrimaryFilm global: double-deref (matches nextday.cpp's own FILM()
       macro: *(void**)*(void**)0x883D74). --------------------------------- }
function PrimaryFilm: Pointer; inline;
begin
  Result := PPointer(PPointer(Pointer(G_CurrentFilm))^)^;
end;

{ ---- TFilm command-queue calling convention (reverse-engineered in
       nextday.cpp's phases 11/12/0x1D against many real call sites, reused
       here as an address+ABI reference -- NOT a body reimplementation).
       EAX=film,EDX=frame(StepIndex),ECX=obj,+optional [stack]=value. ------ }
procedure nd_film_call4(filmObj: Pointer; frame, obj, stkVal: LongInt; target: Pointer); cdecl; assembler;
asm
  push  ebx
  push stkVal
  mov  eax, filmObj
  mov  edx, frame
  mov  ecx, obj
  mov  ebx, target
  call ebx
  pop   ebx
end;

function nd_film_call3(filmObj: Pointer; frame, obj: LongInt; target: Pointer): LongInt; cdecl; assembler;
asm
  push  ebx
  mov  eax, filmObj
  mov  edx, frame
  mov  ecx, obj
  mov  ebx, target
  call ebx
  pop   ebx
end;

{ ---- TFilm.AddObject(Id,Graphic): EAX=film,EDX=Id,ECX=Graphic,
       [stack: push 0, push 0] (2 unused optional args); ret 8. ------------ }
function nd_film_addobject(filmObj: Pointer; arg1: LongInt; arg2: Pointer): LongInt; cdecl; assembler;
asm
  push  ebx
  push dword 0
  push dword 0
  mov  eax, filmObj
  mov  edx, arg1
  mov  ecx, arg2
  mov  ebx, F_nd_film_addobject
  call ebx
  pop   ebx
end;

function FilmAddObject(Id: LongInt; Graphic: Pointer): LongInt; inline;
begin Result := nd_film_addobject(PrimaryFilm, Id, Graphic); end;

procedure FilmSetObjectPosition(Frame, Obj: LongInt; const P: TVec2); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, LongInt(@P), Pointer(F_FilmSetObjectPosition)); end;

procedure FilmSetObjectAngle(Frame, Obj, Angle: LongInt); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, Angle, Pointer(F_FilmSetObjectAngle)); end;

procedure FilmSetGateSize(Frame, Obj, SizeX: LongInt); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, SizeX, Pointer(F_FilmSetGateSize)); end;

procedure FilmSetGateState(Frame, Obj, State: LongInt); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, State, Pointer(F_FilmSetGateState)); end;

procedure FilmCloseGate(Frame, Obj: LongInt); inline;
begin nd_film_call3(PrimaryFilm, Frame, Obj, Pointer(F_FilmCloseGate)); end;

procedure FilmSetObjectText(Frame, Obj: LongInt; Text: Pointer); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, LongInt(Text), Pointer(F_FilmSetObjectText)); end;

{ ---- virtual method that RETURNS A WideString (e.g. TGateSE.GetText, VMT+$30):
       Delphi register convention = EAX=Self, EDX=&Result (hidden var param),
       so a plain VCall (which leaves EDX = the VMT offset) makes the callee
       write its Result to address <offset> -> AV read/write of 0x30. Seen as
       `EXC in TStar.NextDay id=3 stage=17 eip=$405d54 ... Read of address 0x30`.
       The BSTR the callee stores into r is ours to free (FPC does it). ------- }
function nd_vcall_wstr(obj: Pointer; vtOffset: LongInt; resultAddr: Pointer): LongInt; cdecl; assembler;
asm
  push  ebx
  mov   eax, obj
  mov   ecx, vtOffset
  mov   ebx, [eax]
  mov   ebx, [ebx+ecx]
  mov   edx, resultAddr
  call  ebx
  pop   ebx
end;

procedure FilmSetObjectTextVirt(Frame, Obj: LongInt; textObj: Pointer; vtOffset: LongInt);
var r: WideString;
begin
  nd_vcall_wstr(textObj, vtOffset, @r);
  FilmSetObjectText(Frame, Obj, Pointer(r));
end;

procedure FilmSetHoleState(Frame, Obj, State: LongInt); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, State, Pointer(F_FilmSetHoleState)); end;

procedure FilmAttachObject(Frame, Obj: LongInt); inline;
begin nd_film_call3(PrimaryFilm, Frame, Obj, Pointer(F_FilmAttachObject)); end;

{ ---- TEObjInfo.LoadFromStar(Star): EAX=obj,EDX=Star. PrimaryFilm.ObjectInfo
       is at film+0x5C, needs AsClass(TEObjInfoClassRef) first. ------------ }
function TEObjInfoClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TEObjInfo))^; end;

procedure FilmObjectInfoLoadFromStar(Star: Pointer); inline;
var infoObj: Pointer;
begin
  infoObj := PPointer(PtrUInt(PrimaryFilm) + $5C)^;
  infoObj := EngineAsClass(infoObj, TEObjInfoClassRef);
  Tcedr(Pointer(F_FilmObjectInfoLoadFromStar))(infoObj, LongInt(Star));
end;

{ ---- TFilm.AdvanceObjects(Frame): EAX=film,EDX=Frame ---------------------- }
procedure FilmAdvanceObjects(Frame: LongInt); inline;
begin Tcedr(Pointer(F_FilmAdvanceObjects))(PrimaryFilm, Frame); end;

{ ---- TItem.GetGraphObject: EAX=item -> EAX -------------------------------- }
function ItemGetGraphObject(item: Pointer): Pointer; inline;
begin Result := Pointer(Tce(Pointer(F_ItemGetGraphObject))(item)); end;

{ ---- ReleaseSpaceObject(var GraphObj): EAX=&GraphObj (var-param, nulls it) - }
procedure ReleaseSpaceObject(graphObjFieldAddr: Pointer); inline;
begin Tcev(Pointer(F_ReleaseSpaceObject))(graphObjFieldAddr); end;

{ ---- TObject.Free: EAX=obj -------------------------------------------- }
procedure ObjectFree(obj: Pointer); inline;
begin Tcev(Pointer(F_ObjectFree))(obj); end;

{ ---- TFilm command-queue calls with 2 or 4 stack args (SetWeaponEndpoints/
       SetWeaponHit): EAX=film,EDX=frame,ECX=obj,+stack args in source order. }
{ NB: pushes MUST be in chronological a,b[,c,d] order (matching nextday.cpp's
  already-validated c_film_091C/c_film_0894 naked thunks) so the FINAL stack
  layout is [esp]=b[,c,d]..=a -- a real bug here (b,a / d,c,b,a push order)
  was found and fixed by cross-checking a fresh disasm read of a real call
  site (Stage 27's SetWeaponEndpoints/SetWeaponHit) against those thunks. }
procedure nd_film_call2(filmObj: Pointer; frame, obj, a, b: LongInt; target: Pointer); cdecl; assembler;
asm
  push  ebx
  push a
  push b
  mov  eax, filmObj
  mov  edx, frame
  mov  ecx, obj
  mov  ebx, target
  call ebx
  pop   ebx
end;

procedure nd_film_call4x(filmObj: Pointer; frame, obj, a, b, c, d: LongInt; target: Pointer); cdecl; assembler;
asm
  push  ebx
  push a
  push b
  push c
  push d
  mov  eax, filmObj
  mov  edx, frame
  mov  ecx, obj
  mov  ebx, target
  call ebx
  pop   ebx
end;

procedure FilmSetWeaponEndpoints(Frame, Obj, FromObj, ToObj: LongInt); inline;
begin nd_film_call2(PrimaryFilm, Frame, Obj, FromObj, ToObj, Pointer(F_FilmSetWeaponEndpoints)); end;

{ NB: GAMESOURCE's OWN call sites always write (..., Color, Damage, Hit1, Hit2)
  -- Color BEFORE Damage -- confirmed via direct disasm push-order read at
  Stage 2905's per-ship explosion effect (DamageColor pushed first/farthest,
  Damage second). Parameter names below match that real order; earlier calls
  in this file happened to pass (0,0) so a Color/Damage swap would have been
  invisible -- keep this order for any NEW call site. }
procedure FilmSetWeaponHit(Frame, Obj, Color, Damage: LongInt; Hit1, Hit2: Boolean); inline;
begin nd_film_call4x(PrimaryFilm, Frame, Obj, Color, Damage, Ord(Hit1), Ord(Hit2), Pointer(F_FilmSetWeaponHit)); end;

{ ---- TWeaponSE.Create(AreaSE,Point,ShotVisual,-1): EAX=classref,DL=1,
       ECX=ecxval(text/field),[stack:&pt,mid,-1]; ret 0Ch. -------------------- }
function TWeaponSEClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TWeaponSE))^; end;

{ NB: pushes MUST be pt,mid,-1 in that chronological order (matching
  nextday.cpp's c_weaponse_create naked thunk exactly) -- same class of bug
  as nd_film_call2/4x above, fixed by the same cross-check. }
{ NB: the class reference is a PARAMETER (cls). An earlier version did
  `mov eax, TWeaponSEClassRef` inside the asm block -- in FPC that loads the
  ADDRESS of the Pascal function TWeaponSEClassRef, not its result, so
  TWeaponSE.Create ran _ClassCreate on a "class" that was really our own code
  bytes -> garbage NewInstance (EOutOfMemory or a jump to a garbage EIP) the
  first time any film effect was created (recordFilm=1). Seen as
  `EXC in TStar.NextDay id=3 stage=29105 eip=$5dec89f0`. }
function nd_weaponse_create(cls: Pointer; ecxval: Pointer; pt: Pointer; mid: LongInt): Pointer; cdecl; assembler;
asm
  push  ebx
  push pt
  push mid
  push dword -1
  mov  eax, cls
  mov  ecx, ecxval
  mov  dl, 1
  mov  ebx, F_TWeaponSE_Create
  call ebx
  pop   ebx
end;

{ ---- CreateFilmEffect(Name,Mid): combines TWeaponSE.Create + AddObject,
       matching the GAMESOURCE wrapper's (Name,X,out Effect,out EffectFilm)
       call shape -- verified field-by-field against nextday.cpp's own
       already-validated P1B/Stage27 pattern. ------------------------------ }
function CreateFilmEffect(NameAddr: Pointer; Mid: LongInt): LongInt; inline;
var zero: TVec2; se: Pointer;
begin
  zero.X := 0.0; zero.Y := 0.0;
  se := nd_weaponse_create(TWeaponSEClassRef, NameAddr, @zero, Mid);
  Result := FilmAddObject(0, se);
end;

{ ---- TSPath.Create/AppendWaypoint -------------------------------------- }
function TSPathClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TSPath))^; end;

function TSPathCreate: Pointer; inline;
begin Result := Pointer(Tcedr(Pointer(F_TSPathCreate))(TSPathClassRef, 1)); end;

{ ---- TSPath.AppendWaypoint(Pos,Frame): EAX=path,EDX=&Pos,[stack]=(float)Frame }
procedure nd_spath_addpoint(path, pos: Pointer; frame: LongInt); cdecl; assembler;
asm
  push  ebx
  sub  esp, 4
  fild dword ptr frame
  fstp dword ptr [esp]
  mov  eax, path
  mov  edx, pos
  mov  ebx, F_nd_spath_addpoint
  call ebx
  pop   ebx
end;

procedure SPathAppendWaypoint(path: Pointer; const Pos: TVec2; Frame: LongInt); inline;
begin nd_spath_addpoint(path, @Pos, Frame); end;

{ ---- TMissile.PrepareTurnMovement(StepIndex,RecordFilm,False):
       EAX=miss,CL=RecordFilm,EDX=StepIndex,[stack: Ord(False)]; ret4. ------ }
procedure nd_missile_prepare(miss: Pointer; recordFilmByte: Byte; stepIdx: LongInt); cdecl; assembler;
asm
  push  ebx
  push dword 0
  mov  eax, miss
  mov  cl,  recordFilmByte
  mov  edx, stepIdx
  mov  ebx, F_nd_missile_prepare
  call ebx
  pop   ebx
end;

{ ---- TFilm.DetachObject: EAX=film,EDX=frame,ECX=obj (same shape as
       AttachObject, new address -- not in nextday.cpp at all). ------------ }
procedure FilmDetachObject(Frame, Obj: LongInt); inline;
begin nd_film_call3(PrimaryFilm, Frame, Obj, Pointer(F_FilmDetachObject)); end;

{ ---- TFilm.SetDestructionEffect(Frame,Obj,Kind): 1 stack arg, same shape
       as FilmSetGateState/SetObjectAngle. Confirmed @Stage2903's RecordFilm
       block (ArtefactBomb/Cistern-with-fuel destruction visual). --------- }
procedure FilmSetDestructionEffect(Frame, Obj, Kind: LongInt); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, Kind, Pointer(F_FilmSetDestructionEffect)); end;

{ ---- TMissile.GetShotVisual: EAX=miss -> EAX (old label "GetSEGraphParam") }
function MissileGetShotVisual(miss: Pointer): LongInt; inline;
begin Result := Tce(Pointer(F_MissileGetShotVisual))(miss); end;

{ ---- TMissile.StepDay(StepIndex,RecordFilm): EAX=miss,CL=RecordFilm,
       EDX=StepIndex -> EAX=Target. ---------------------------------------- }
function MissileStepDay(miss: Pointer; recordFilmByte: Byte; stepIdx: LongInt): Pointer; cdecl; assembler;
asm
  push  ebx
  mov  eax, miss
  mov  cl,  recordFilmByte
  mov  edx, stepIdx
  mov  ebx, F_MissileStepDay
  call ebx
  pop   ebx
end;

function TGoodsClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TGoods))^; end;

{ ---- TMissile.GetWeaponInfo: VIRTUAL call, VMT+0x0C, EAX=miss -> EAX=&TWeaponInfo.
       Confirmed via decompile of the Stage-2902 call site itself: the returned
       pointer's +0x3C is read as a Single (MiningFactor) and +0x68 as a pointer
       (AreaSE WideString) in the SAME formula GAMESOURCE uses
       (Quantity*0.8/Missile.GetWeaponInfo^.MiningFactor and ...AreaSE), and the
       struct's overall size (120 = 0x78 bytes, from IDA's TWeaponInfo) matches
       byte-for-byte counting aConst.pas's real `TWeaponInfo = packed record`. --- }
function MissileGetWeaponInfo(miss: Pointer): Pointer; inline;
begin Result := Pointer(VCall(miss, $0C)); end;

function TEquipmentWithActCodeClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TEquipmentWithActCode))^; end;

function TCisternClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TCistern))^; end;

function TUselessItemClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TUselessItem))^; end;

{ ---- TScriptItem.RunActionCode(ActionCode,Ship,Missile,Star,PrevResult):
       EAX=Self(ScriptItem),DL=ActionCode,ECX=Ship,[stack: Missile,Star,
       PrevResult] chronological (old label "TShip_AccumWeaponDamageFlags_A"
       -- WRONG, verified against Stage-2903's real call site: EAX comes from
       Item.ScriptItem@+0x2C, not from any TShip). ------------------------- }
function nd_RunActionCode(self_: Pointer; actionCode: Byte; ship, missile, star: Pointer; prevResult: LongInt): LongInt; cdecl; assembler;
asm
  push  ebx
  push missile
  push star
  push prevResult
  mov  eax, self_
  mov  dl,  actionCode
  mov  ecx, ship
  mov  ebx, F_TShip_AccumWeaponDamageFlags_A
  call ebx
  pop   ebx
end;

{ ---- RunItemConfigActionCode(Item,ActionCode,Ship,Missile,Star,PrevResult):
       EAX=Item,DL=ActionCode,ECX=Ship,[stack: Missile,Star,PrevResult]
       chronological (old label "TShip_AccumWeaponDamageFlags_B" -- WRONG,
       same class of stale-name issue as above). --------------------------- }
function nd_RunItemConfigActionCode(item: Pointer; actionCode: Byte; ship, missile, star: Pointer; prevResult: LongInt): LongInt; cdecl; assembler;
asm
  push  ebx
  push missile
  push star
  push prevResult
  mov  eax, item
  mov  dl,  actionCode
  mov  ecx, ship
  mov  ebx, F_TShip_AccumWeaponDamageFlags_B
  call ebx
  pop   ebx
end;

{ ---- TShip.ApplyExplosionDamage(OwnerShip,Item,ActionResult,Missile):
       EAX=Self(Ship),EDX=OwnerShip,ECX=Item,[stack: ActionResult,Missile]
       chronological (old label "TShip_TakeWeaponDamage_ApplyHit" -- WRONG,
       verified against Stage-2905's per-ship explosion-damage loop). ------ }
function nd_ApplyExplosionDamage(ship, ownerShip, item: Pointer; actionResult: LongInt; missile: Pointer): LongInt; cdecl; assembler;
asm
  push  ebx
  push actionResult
  push missile
  mov  eax, ship
  mov  edx, ownerShip
  mov  ecx, item
  mov  ebx, F_nd_ApplyExplosionDamage
  call ebx
  pop   ebx
end;

{ ---- Rnd(Min,Max,Seed): seeded pseudo-random int in [Min,Max]. EAX=Min,
       EDX=Max,ECX=Seed -> EAX. (aConst.pas SeededRandomIntRange) --------- }
function Rnd(MinV, MaxV: LongInt; Seed: LongWord): LongInt; inline;
begin Result := Tcedc(Pointer(F_Rnd))(Pointer(MinV), MaxV, LongInt(Seed)); end;

{ ---- RandRange(Min,Max,var State): stateful pseudo-random int in [Min,Max].
       EAX=Min,EDX=Max,ECX=&State -> EAX. (aConst.pas NextRandomIntRange) -- }
function RandRangeState(MinV, MaxV: LongInt; StateAddr: Pointer): LongInt; inline;
begin Result := Tcedc(Pointer(F_RandRangeState))(Pointer(MinV), MaxV, LongInt(StateAddr)); end;

{ ---- aConst.ItemExplosionRadiusSquared: Integer, reached via a POINTER slot
       @0x88351C (disasm: `mov eax,[0x88351C]; fild dword ptr [eax]` -- double
       deref; IDB static value of the slot is 0x88B314, i.e. a pointer, not the
       number. An earlier version of this helper read the slot directly and
       returned the pointer's bits -- fixed.) ---------------------------------- }
function ItemExplosionRadiusSquared: LongInt; inline;
begin Result := PLongInt(PPointer(Pointer(G_ItemExplosionRadiusSquared))^)^; end;

{ ---- aConst.BombDamageRadius: Integer via pointer slot @0x8837F4
       (decompile: `*gvar[0] * *gvar[0]`). ---------------------------------------- }
function BombDamageRadius: LongInt; inline;
begin Result := PLongInt(PPointer(Pointer(G_BombDamageRadius))^)^; end;

{ ---- Globals.CurrentScreenId: Byte via pointer slot @0x883BF4. ---------------- }
function CurrentScreenId: Byte; inline;
begin Result := PByte(PPointer(Pointer(G_CurrentScreenId))^)^; end;

{ ---- TFilm.SetObjectAlpha(Frame,Obj,Alpha): same shape as SetObjectAngle. ----- }
procedure FilmSetObjectAlpha(Frame, Obj, Alpha: LongInt); inline;
begin nd_film_call4(PrimaryFilm, Frame, Obj, Alpha, Pointer(F_FilmSetObjectAlpha)); end;

{ ---- Planet/Asteroid AdvanceOrbitStep(StepIndex,RecordFilm): EAX=obj,EDX=Step,
       CL=RecordFilm. (old labels TPlanet_StepDayStart_new / sub_7972B4) ------- }
procedure PlanetAdvanceOrbitStep(planet: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
begin nd_call_cl_edx(planet, Ord(RecordFilm), StepIndex, Pointer(F_PlanetAdvanceOrbitStep)); end;
procedure AsteroidAdvanceOrbitStep(asteroid: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
begin nd_call_cl_edx(asteroid, Ord(RecordFilm), StepIndex, Pointer(F_AsteroidAdvanceOrbitStep)); end;

{ ---- GR_Main.CurrentPixelFormat.PackRgbBytes(R,G,B): EAX=PixelFormat,
       EDX=R,ECX=G,[stack]=B -> EAX (low word = packed color). PixelFormat
       is reached via a double-indirect global @0x882D08. ----------------- }
function nd_pack_rgb(pf: Pointer; r, g, b: Byte): LongInt; cdecl; assembler;
asm
  push  ebx
  movzx eax, b
  push  eax
  mov   eax, pf
  mov   edx, r
  mov   ecx, g
  mov   ebx, F_nd_pack_rgb
  call  ebx
  pop   ebx
end;

function PackRgbBytes(R, G, B: Byte): LongInt; inline;
var pf: Pointer;
begin
  pf := PPointer(PPointer(Pointer(G_CurrentPixelFormat))^)^;
  Result := nd_pack_rgb(pf, R, G, B) and $FFFF;
end;

{ ---- TShip.ScriptItemsAct(ActionType,Item,Missile,Arg4):
       EAX=Self,DL=ActionType,ECX=Item,[stack: Missile,Arg4] chronological
       (verified against a real call site, not nextday.cpp -- that file only
       used this address under the misleading old label "A_ProcMissileHit"). }
function nd_ScriptItemsAct(self_: Pointer; actionType: Byte; item, missile: Pointer; arg4: LongInt): LongInt; cdecl; assembler;
asm
  push  ebx
  push missile
  push arg4
  mov  eax, self_
  mov  dl,  actionType
  mov  ecx, item
  mov  ebx, F_nd_ScriptItemsAct
  call ebx
  pop   ebx
end;

{ ---- TStar.DropMinerals(Quantity,Position,Seed): EAX=star,EDX=Quantity,
       ECX=&Position,[stack]=Seed -> EAX=Integer. (old label "TStar_CalcDamage") }
function nd_DropMinerals(star: Pointer; quantity: LongInt; pos: Pointer; seed: LongWord): LongInt; cdecl; assembler;
asm
  push  ebx
  push seed
  mov  eax, star
  mov  edx, quantity
  mov  ecx, pos
  mov  ebx, F_nd_DropMinerals
  call ebx
  pop   ebx
end;

{ ---- TObjectSE.IsAttachedToSpace: EAX=obj -> AL (old label "sub_7D4068") - }
function IsAttachedToSpace(obj: Pointer): Boolean; inline;
begin Result := (Tce(Pointer(F_IsAttachedToSpace))(obj) and $FF) <> 0; end;

{ ---- TAsteroid.PrepareTurnMovement(StepIndex,RecordFilm)@0x797248 -------- }
procedure AsteroidPrepareTurnMovement(obj: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
begin nd_call_cl_edx(obj, Ord(RecordFilm), StepIndex, Pointer(F_AsteroidPrepareTurnMovement)); end;

{ ---- TAsteroid.RespawnIfOutsideSystem@0x797200: EAX=asteroid, no result.
       Old code called this "TOrbitalObject_StepDay" (stale IDA label);
       verified via decompile vs aAsteroid.pas:130 (Pos^2 > MapDiameter^2). - }
procedure AsteroidRespawnIfOutsideSystem(obj: Pointer); inline;
begin
  Tcev(Pointer(F_AsteroidRespawnIfOutsideSystem))(obj);
end;

{ ---- RNG (engine-identical) --------------------------------------------- }
function NextRandomUnitFloat(var Seed: Cardinal): Double; inline;
begin Result := Trnd(Pointer(F_NextRandomUnitFloat))(@Seed); end;

{ ---- orbit-angle wrap: engine takes a 4-byte float arg (ret 4), ST0 out --- }
function WrapHeadingDegrees(a: Double): Double; cdecl; assembler;
asm
  fld  qword ptr a
  sub  esp, 4
  fstp dword ptr [esp]
  mov  eax, F_WrapHeadingDegrees
  call eax
end;

{ ---- RemapClamped(val,a,b,c,d): 5 doubles on stack, callee ret 40 -------- }
function RemapClamped(val, a, b, c, d: Double): Double; cdecl; assembler;
asm
  sub esp, 40
  fld qword ptr val; fstp qword ptr [esp+32]
  fld qword ptr a;   fstp qword ptr [esp+24]
  fld qword ptr b;   fstp qword ptr [esp+16]
  fld qword ptr c;   fstp qword ptr [esp+8]
  fld qword ptr d;   fstp qword ptr [esp]
  mov eax, F_RemapClamped
  call eax
end;

function ExtC(const B): Extended; inline;
begin Result := Extended(B); end;

{ @0x8729D4: Double stores exactly where the exe stores (var_8). }
function HeadingDegreesToRadians(Angle: Double): Double;
begin
  if Angle > 180 then Angle := Angle - 360;
  Result := ExtC(ExtRadPerDeg) * Angle;
end;

{ @0x872988 }
function RadiansToHeadingDegrees(Angle: Double): Double;
begin
  Result := ExtC(ExtDegPerRad) * Angle;
  if Result < 0 then Result := 360 + Result;
end;

function HeadingDifferenceDegrees(FromHeading, ToHeading: Double): Double;
begin
  Result := ToHeading - FromHeading;
  if FromHeading < 180 then
  begin
    if Result > 180 then Result := Result - 360;
  end
  else if Result < -180 then Result := 360 + Result;
end;

function MakeVec2(X, Y: Single): TVec2; inline;
begin
  Result.X := X; Result.Y := Y;
end;

{ ---- RayIntersectsOriginCircle, copied verbatim from aMyFunction.pas ----- }
{ Engine CalcSegmentCircleIntersect @0x873458 (EAX=Start, EDX=Through, ECX=Out, [stack]=Radius;
  callee pops 4). Single variables + x87 temporaries: called instead of re-deriving the
  Single/Extended mixed evaluation, so the result is bit-identical to the exe. }
function nd_CalcSegCircle(A, B, O: Pointer; R: Single): Boolean; cdecl; assembler;
asm
  push ebx
  push dword ptr R
  mov  eax, A
  mov  edx, B
  mov  ecx, O
  mov  ebx, dword ptr [F_CalcSegCircle]
  call ebx
  pop  ebx
end;

function RayIntersectsOriginCircle(const StartPoint, ThroughPoint: TVec2;
  out Intersection: TVec2; Radius: Single): Boolean;
begin
  if F_CalcSegCircle = 0 then Exit(False);   { symbol not resolved: no intersection }
  Result := nd_CalcSegCircle(@StartPoint, @ThroughPoint, @Intersection, Radius);
end;


{ ---- Ship.AppendTurningPath(Point,Absolute,Speed): EAX=Ship,EDX=&Point,
       ECX=Ord(Absolute),[stack]=Speed ---------------------------------------- }
procedure nd_AppendTurningPath(sh, pPos: Pointer; absFlag, aSpeed: LongInt); cdecl; assembler;
asm
  push  ebx
  push aSpeed
  mov  eax, sh
  mov  edx, pPos
  mov  ecx, absFlag
  mov  ebx, F_nd_AppendTurningPath
  call ebx
  pop   ebx
end;

{ ---- Ship.AppendHyperspaceTransitionPath(Progress): EAX=Ship,[stack]=Single - }
procedure nd_AppendHyperspaceTransitionPath(sh: Pointer; progress: Single); cdecl; assembler;
asm
  push  ebx
  sub  esp, 4
  fld  dword ptr progress
  fstp dword ptr [esp]
  mov  eax, sh
  mov  ebx, F_nd_AppendHyperspaceTransitionPath
  call ebx
  pop   ebx
end;

{ ---- Ship.ApplyItemDegradation(Item,Kind,Amount): EAX=Ship,EDX=Item,CL=Kind,
       [stack]=Amount(double); callee does `ret 8` (cleans the pushed double) - }
procedure nd_ApplyItemDegradation(Ship, Item: Pointer; Kind: Byte; Amount: Double); cdecl; assembler;
asm
  push  ebx
  sub esp, 8
  fld  qword ptr Amount
  fstp qword ptr [esp]
  mov  eax, Ship
  mov  edx, Item
  mov  cl, Kind
  mov  ebx, F_nd_ApplyItemDegradation
  call ebx
  pop   ebx
end;

{ ---- TStar.MarkConnectedCombatEvents(Events,Item,Group):
       EAX=star,EDX=Events,ECX=Item,[stack]=Group. ---------------------------- }
procedure nd_MarkConnectedCombatEvents(star, events, item: Pointer; group: LongInt); cdecl; assembler;
asm
  push  ebx
  push group
  mov  eax, star
  mov  edx, events
  mov  ecx, item
  mov  ebx, F_nd_MarkConnectedCombatEvents
  call ebx
  pop   ebx
end;

{ ---- CountPirateForces: EAX=star,EDX=activ,ECX=@Strength,[stk]=clan,indep - }
function CntPow(star: Pointer; activ: LongInt; pStr: Pointer;
                calcClan, calcIndep: LongInt): LongInt; cdecl; assembler;
asm
  push ebx
  push calcIndep
  push calcClan
  mov  eax, star
  mov  edx, activ
  mov  ecx, pStr
  mov  ebx, F_TStar_CntPowerPirate
  call ebx
  pop  ebx
end;

{ ---- TShip.ApplyMissileHit(Missile; out Color; out HitFlags): EAX=Ship,
       EDX=Missile,ECX=&Color(out LongInt),[stack]=&HitFlags(out LongInt)
       -> EAX=Damage. Old label "TShip_RollMissileDamage". Bit 0x20 of
       HitFlags[0] (low byte) marks a "drain" hit (leech weapon). --------- }
function nd_ApplyMissileHit(ship, missile: Pointer; colorAddr, hitFlagsAddr: Pointer): LongInt; cdecl; assembler;
asm
  push  ebx
  push hitFlagsAddr
  mov  eax, ship
  mov  edx, missile
  mov  ecx, colorAddr
  mov  ebx, F_TShip_RollMissileDamage
  call ebx
  pop   ebx
end;

{ ---- TShip.RefreshDerivedStats(Full): EAX=Ship,DL=Ord(Full). Old label
       "TShip_CalcParam". ------------------------------------------------- }

{ ---- OwnerToFilmColor(OwnerId): only AL is set by the real call site (the
       callee ignores the rest of EAX) -> EAX=color. ----------------------- }
function nd_owner_to_film_color(ownerId: Byte): LongInt; cdecl; assembler;
asm
  push  ebx
  mov  al, ownerId
  mov  ebx, F_nd_owner_to_film_color
  call ebx
  pop   ebx
end;

{ ---- RaceToOwner(PilotRace): only AL is set -> EAX=Owner. ---------------- }
function nd_race_to_owner(pilotRace: Byte): LongInt; cdecl; assembler;
asm
  push  ebx
  mov  al, pilotRace
  mov  ebx, F_nd_race_to_owner
  call ebx
  pop   ebx
end;

{ ---- Math.Power(Base,Exp): both Single, pushed chronologically (Base
       first/farthest, Exp second/closest, confirmed @Stage-29094's splash-
       radius check: `push SecondaryDamageRadius; push 2.0`); result in
       ST(0). Old label "CalcSplashRadius" (misleading -- it is plain
       Power, not splash-radius-specific). ------------------------------- }
function nd_power(base_, exp_: Single): Single; cdecl; assembler;
asm
  push  ebx
  push dword ptr base_
  push dword ptr exp_
  mov  ebx, F_nd_power
  call ebx
  pop   ebx
end;

{ ---- TPlanet.GetCurrentOrbitPos: EAX=Planet,EDX=&OutPosition (writes
       *EDX). GAMESOURCE calls this "Planet.GetPosition". -------------------- }
procedure nd_planet_orbit_pos(planet, outPos: Pointer); cdecl; assembler;
asm
  push  ebx
  mov  eax, planet
  mov  edx, outPos
  mov  ebx, F_TPlanet_GetPosition
  call ebx
  pop   ebx
end;

function PlanetGetPosition(planet: Pointer): TVec2; inline;
begin nd_planet_orbit_pos(planet, @Result); end;

{ ---- TPlanet.HandleAsteroidImpact(Asteroid): EAX=Planet,EDX=Asteroid. ---- }
procedure PlanetHandleAsteroidImpact(planet, asteroid: Pointer); inline;
begin Tced(Pointer(F_PlanetHandleAsteroidImpact))(planet, LongInt(asteroid)); end;

function TArtefactTranclucatorClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TArtefactTranclucator))^; end;   { .Ship@+0x68 }

function TCustomWeaponClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TCustomWeapon))^; end;
function TCustomMissileClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TCustomMissile))^; end;

{ ---- TShip.GetCombatStatusStrength(kind): EAX=Ship,DL=kind -> ST0.
       (old label "TShip_CalcMisfireChance") ------------------------------------- }
function nd_combat_status_strength(ship: Pointer; kind: Byte): Double; cdecl; assembler;
asm
  push  ebx
  mov  eax, ship
  mov  dl,  kind
  mov  ebx, F_nd_combat_status_strength
  call ebx
  pop   ebx
end;

{ ---- TShip.ReduceCombatStatusStrength(kind,Amount:Single): EAX=Ship,DL=kind,
       [stack]=Amount(float bits). (old label "TShip_OnWeaponFired") --------------- }
procedure nd_reduce_combat_status(ship: Pointer; kind: Byte; amountBits: LongWord); cdecl; assembler;
asm
  push  ebx
  push amountBits
  mov  eax, ship
  mov  dl,  kind
  mov  ebx, F_nd_reduce_combat_status
  call ebx
  pop   ebx
end;

procedure ShipReduceCombatStatusStrength(ship: Pointer; kind: Byte; Amount: Single); inline;
begin nd_reduce_combat_status(ship, kind, PLongWord(@Amount)^); end;

{ ---- TShip.GetWeaponActionRange(Weapon) (old "TShip_WeaponFireRangeBase") and
       TShip.GetWeaponRange(Weapon) (old "TShip_WeaponEffectiveRange"):
       EAX=Ship,EDX=Weapon -> EAX. ---------------------------------------------------- }
function ShipGetWeaponActionRange(ship, weapon: Pointer): LongInt; inline;
begin Result := Tcedr(Pointer(F_ShipGetWeaponActionRange))(ship, LongInt(weapon)); end;
function ShipGetWeaponRange(ship, weapon: Pointer): LongInt; inline;
begin Result := Tcedr(Pointer(F_ShipGetWeaponRange))(ship, LongInt(weapon)); end;

function WeaponGetShotCount(weapon: Pointer): LongInt; inline;
begin Result := Tce(Pointer(F_WeaponGetShotCount))(weapon); end;

function KlingHasNearbyBertorAura(kling: Pointer): Boolean; inline;
begin Result := (Tce(Pointer(F_KlingHasNearbyBertorAura))(kling) and $FF) <> 0; end;

{ ---- TShip.CountActiveArtefacts(kind): EAX=Ship,DL=kind -> EAX. (old "SkillCur_new") }
function ShipCountActiveArtefacts(ship: Pointer; kind: Byte): LongInt; inline;
begin Result := Tcedr(Pointer(F_ShipCountActiveArtefacts))(ship, kind); end;

{ ---- TShip.CanBoostArtefact(kind,Weapon,Flag): EAX=Ship,DL=kind,ECX=Weapon,
       [stack]=Flag -> AL. (old "TShip_ArtefactExBoost") ------------------------------ }
function nd_can_boost_artefact(ship: Pointer; kind: Byte; weapon: Pointer; flag: LongInt): LongInt; cdecl; assembler;
asm
  push  ebx
  push flag
  mov  eax, ship
  mov  dl,  kind
  mov  ecx, weapon
  mov  ebx, F_nd_can_boost_artefact
  call ebx
  pop   ebx
end;

{ ---- aConst.ExtraMissileChance: Single reached via pointer slot @0x8840AC. -- }
function ExtraMissileChance: Single; inline;
begin Result := PSingle(PPointer(Pointer(G_ExtraMissileChance))^)^; end;

{ ---- TMissile(.Create)+InitializeShot(Star,Attacker,Weapon,Target,Index):
       EAX=Missile,EDX=Star,ECX=Attacker,[stack: Weapon,Target,Index]
       chronological. 0x4F0164 = plain TMissile, 0x4F04A8 = TCustomMissile. --- }
function nd_missile_init_shot(miss, star, attacker, weapon, target: Pointer; index: LongInt; addr: Pointer): LongInt; cdecl; assembler;
asm
  push  ebx
  push weapon
  push target
  push index
  mov  eax, miss
  mov  edx, star
  mov  ecx, attacker
  mov  ebx, addr
  call ebx
  pop   ebx
end;

{ ---- TMissile.PrepareTurnMovement(StepIndex,RecordFilm,Flag): the existing
       nd_missile_prepare hard-codes Flag=False; this takes it. ------------------ }
procedure nd_missile_prepare_flag(miss: Pointer; recordFilmByte: Byte; stepIdx, flag: LongInt); cdecl; assembler;
asm
  push  ebx
  push flag
  mov  eax, miss
  mov  cl,  recordFilmByte
  mov  edx, stepIdx
  mov  ebx, F_nd_missile_prepare
  call ebx
  pop   ebx
end;

{ ---- Ship.FireWeaponAt[Missile|Ship|Item|Asteroid](Weapon,Target,RecordFilm):
       EAX=Ship,EDX=Weapon,ECX=Target,[stack]=RecordFilm. Old labels
       SE_FireWeapon_LaunchProjectile(0x7571AC)/_CalcTrajectory(0x757D20)/
       _ProcessMissile(0x7590FC)/TShip_OnHitAsteroid_Mine(0x7597E4). ------------------ }
procedure nd_fire_weapon_at(ship, weapon, target: Pointer; recordFilmByte: Byte; addr: Pointer); cdecl; assembler;
asm
  push  ebx
  movzx eax, recordFilmByte
  push eax
  mov  eax, ship
  mov  edx, weapon
  mov  ecx, target
  mov  ebx, addr
  call ebx
  pop   ebx
end;

{ ---- Sleep(1) + engine tamper-flag: EAX=obj,DL=1 (Set) / EAX=obj->AL (Get),
       obj = **(0x883218). ---------------------------------------------------------- }
function TamperObject: Pointer; inline;
begin Result := PPointer(PPointer(Pointer(G_TamperObject))^)^; end;
function TamperDetected: Boolean; inline;
begin Result := (Tce(Pointer(F_TamperDetected))(TamperObject) and $FF) <> 0; end;
procedure SetTamperDetected(V: Boolean); inline;
begin Tced(Pointer(F_sub_4C75AC))(TamperObject, Ord(V)); end;

function TEquipmentClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TEquipment))^; end;
function TRuinsClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TRuins))^; end;

{ ---- aConst point-defense integers: pointer slots -> table @0x88B310.. ------ }
function PointDefensePassCount: LongInt; inline;
begin Result := PLongInt(PPointer(Pointer(G_PointDefensePassCount))^)^; end;
function PointDefenseBaseRange: LongInt; inline;
begin Result := PLongInt(PPointer(Pointer(G_PointDefenseBaseRange))^)^; end;
function PointDefenseBonusRange: LongInt; inline;
begin Result := PLongInt(PPointer(Pointer(G_PointDefenseBonusRange))^)^; end;

{ ---- Player.ProcessShipDestructionQuests(Ship): EAX=Player,EDX=Ship
       (old label "main_quests_new"). ------------------------------------------ }
procedure PlayerProcessShipDestructionQuests(player, ship: Pointer); inline;
begin Tced(Pointer(F_PlayerProcessShipDestructionQuests))(player, LongInt(ship)); end;

{ ---- TStar.ClearShipReferences(Ship): EAX=Star,EDX=Ship
       (old label "TStar_CalcWeaponHit_0"). ------------------------------------- }
procedure StarClearShipReferences(star, ship: Pointer); inline;
begin Tced(Pointer(F_StarClearShipReferences))(star, LongInt(ship)); end;

{ ---- TShip.ApplyStarHeatDamage: EAX=Ship -> EAX=Damage (old "sub_75A474"). --- }
function ShipApplyStarHeatDamage(ship: Pointer): LongInt; inline;
begin Result := Tce(Pointer(F_ShipApplyStarHeatDamage))(ship); end;

{ ---- TShip.ApplyInterceptorDamage(out Color) / ApplyShockStatusDamage(out
       Color): EAX=Ship,EDX=&Color -> EAX=Damage. --------------------------------- }
function ShipApplyInterceptorDamage(ship: Pointer; colorAddr: Pointer): LongInt; inline;
begin Result := Tcedr(Pointer(F_ShipApplyInterceptorDamage))(ship, LongInt(colorAddr)); end;
function ShipApplyShockStatusDamage(ship: Pointer; colorAddr: Pointer): LongInt; inline;
begin Result := Tcedr(Pointer(F_ShipApplyShockStatusDamage))(ship, LongInt(colorAddr)); end;

function KlingShouldKamikaze(kling: Pointer): Boolean; inline;
begin Result := (Tce(Pointer(F_KlingShouldKamikaze))(kling) and $FF) <> 0; end;

{ ---- TShip.GetRelationLevelToShip(Other): EAX=Self,EDX=Other -> AL (0=rlHostile..4)
       (old label "Ship_GetRelationToPlayer"). ------------------------------------ }
function ShipGetRelationLevelToShip(self_, other: Pointer): LongInt; inline;
begin Result := Tcedr(Pointer(F_ShipGetRelationLevelToShip))(self_, LongInt(other)) and $FF; end;

{ ---- TFilm.AddCameraEvent(Step,&Pos1,&Pos2,Value): EAX=film,EDX=Step,ECX=&Pos1,
       [stack: &Pos2, Value] chronological. (old "sub_80D31C") ------------------ }
procedure nd_film_camera(film: Pointer; step: LongInt; pos1, pos2: Pointer; value: LongInt); cdecl; assembler;
asm
  push  ebx
  push pos2
  push value
  mov  eax, film
  mov  edx, step
  mov  ecx, pos1
  mov  ebx, F_nd_film_camera
  call ebx
  pop   ebx
end;
procedure FilmAddCameraEvent(Step: LongInt; Pos1, Pos2: Pointer; Value: LongInt); inline;
begin nd_film_camera(PrimaryFilm, Step, Pos1, Pos2, Value); end;

function TArtefactClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TArtefact))^; end;
function TCountableItemClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TCountableItem))^; end;
function TWarriorClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TWarrior))^; end;

{ ---- Globals.PlayerAutomaticControl: Byte via pointer slot @0x883804. ------- }
function PlayerAutomaticControl: Boolean; inline;
begin Result := PByte(PPointer(Pointer(G_PlayerAutomaticControl))^)^ <> 0; end;

{ ---- TItem.ReleaseGraphObject: EAX=Item. ----------------------------------- }
procedure ItemReleaseGraphObject(item: Pointer); inline;
begin Tcev(Pointer(F_ItemReleaseGraphObject))(item); end;

{ ---- TCountableItem.CanMerge(Other)->AL / Merge(Other): EAX=Self,EDX=Other. }
function CountableCanMerge(item, other: Pointer): Boolean; inline;
begin Result := (Tcedr(Pointer(F_CountableCanMerge))(item, LongInt(other)) and $FF) <> 0; end;
procedure CountableMerge(target, other: Pointer); inline;
begin Tced(Pointer(F_CountableMerge))(target, LongInt(other)); end;

{ ---- TUselessItem.IsDominatorRemains: EAX=Item -> AL (OwnerId=5 and the
       ConfigBlockName starts with the engine's own literal). ------------------ }
function UselessItemIsDominatorRemains(item: Pointer): Boolean; inline;
begin Result := (Tce(Pointer(F_UselessItemIsDominatorRemains))(item) and $FF) <> 0; end;

{ ---- TShip.SetMoney(Amount): EAX=Ship,EDX=Amount. --------------------------- }

{ ---- TGalaxy.IsDominatorSeriesUnresolved(Series): EAX=Galaxy,DL=Series->AL
       (old label "TPlanet_IsTerrainTypeFullyExplored" -- wrong). ---------------- }
function GalaxyIsDominatorSeriesUnresolved(Series: Byte): Boolean; inline;
begin Result := (Tcedr(Pointer(F_GalaxyIsDominatorSeriesUnresolved))(Pointer(Galaxy), Series) and $FF) <> 0; end;

{ ---- TShip.ClearUnequippedWeaponTargets / AutoEquipInventory /
       DropCargoUntilNotOverloaded: EAX=Ship. ---------------------------------- }
procedure ShipClearUnequippedWeaponTargets(ship: Pointer); inline;
begin Tcev(Pointer(F_ShipClearUnequippedWeaponTargets))(ship); end;

{ ---- TShip.RemovePickupTarget(Target): EAX=Ship,EDX=Target. ------------------ }
procedure ShipRemovePickupTarget(ship, target: Pointer); inline;
begin Tced(Pointer(F_ShipRemovePickupTarget))(ship, LongInt(target)); end;

{ ---- TShip.ProcessMovementStep(StepIndex,RecordFilm): EAX=Ship,EDX=Step,
       CL=RecordFilm -> AL. (old "TShip_StepDay_MoveProcessor") ---------------- }
function nd_ship_process_movement(ship: Pointer; recordFilmByte: Byte; stepIdx: LongInt): LongInt; cdecl; assembler;
asm
  push  ebx
  mov  eax, ship
  mov  cl,  recordFilmByte
  mov  edx, stepIdx
  mov  ebx, F_nd_ship_process_movement
  call ebx
  pop   ebx
end;

{ ---- Film PlayPickupSound / ReleaseObject (Step,Obj): same shape as
       DetachObject (EAX=film,EDX=Step,ECX=Obj). -------------------------------- }
procedure FilmPlayPickupSound(Frame, Obj: LongInt); inline;
begin nd_film_call3(PrimaryFilm, Frame, Obj, Pointer(F_FilmPlayPickupSound)); end;
procedure FilmReleaseObject(Frame, Obj: LongInt); inline;
begin nd_film_call3(PrimaryFilm, Frame, Obj, Pointer(F_FilmReleaseObject)); end;

{ ---- TSPath.Clear: EAX=path. -------------------------------------------------- }
procedure SPathClear(path: Pointer); inline;
begin Tcev(Pointer(F_SPathClear))(path); end;

{ ---- TShip.GetCargoHookRange -> EAX (old "TShip_CargoHookRadius"); the two
       pull-speed getters return ST0 (old sub_75FC30 = MaxPullSpeed,
       sub_75FB54 = MinPullSpeed, order confirmed by their use order in the
       RemapClamped call). ---------------------------------------------------- }
function ShipGetCargoHookRange(ship: Pointer): LongInt; inline;
begin Result := Tce(Pointer(F_ShipGetCargoHookRange))(ship); end;
function ShipGetCargoHookMaxPullSpeed(ship: Pointer): Double; inline;
begin Result := Tgalf(Pointer(F_ShipGetCargoHookMaxPullSpeed))(ship); end;
function ShipGetCargoHookMinPullSpeed(ship: Pointer): Double; inline;
begin Result := Tgalf(Pointer(F_ShipGetCargoHookMinPullSpeed))(ship); end;

{ ---- SeededRandomFloatRange(Seed,Min,Max): EAX=Seed,[stack: Min,Max as
       Double] -> ST0 (old label "RndFloat"). Doubles pushed chronologically
       (Min first). ------------------------------------------------------------- }
function SeededRandomFloatRange(Seed: LongWord; MinV, MaxV: Double): Double; cdecl; assembler;
asm
  push  ebx
  push dword ptr [MinV+4]
  push dword ptr [MinV]
  push dword ptr [MaxV+4]
  push dword ptr [MaxV]
  mov  eax, Seed
  mov  ebx, F_SeededRandomFloatRange
  call ebx
  pop   ebx
end;

{ ---- TGalaxy.ScaleIntByTechLevel(Min,Max): EAX=Galaxy,EDX=Min,ECX=Max -> EAX
       (old label "Galaxy_ScaleByGTL"). ---------------------------------------- }
function GalaxyScaleIntByTechLevel(MinV, MaxV: LongInt): LongInt; inline;
begin Result := Tcedc(Pointer(F_GalaxyScaleIntByTechLevel))(Pointer(Galaxy), MinV, MaxV); end;

function TRangerClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TRanger))^; end;
function TScriptShipClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TScriptShip))^; end;

{ ---- aCameraSpeed / FastCameraSpeed: plain Integer globals (used by the
       PlayerFilmPath smoothing in Stage 30). Mapping settled from the
       decompile's branch structure vs the source's two branches. -------------- }
function CameraSpeed: LongInt; inline;
begin Result := PLongInt(Pointer(G_CameraSpeed))^; end;
function FastCameraSpeed: LongInt; inline;
begin Result := PLongInt(Pointer(G_FastCameraSpeed))^; end;

{ ---- Globals reached through pointer slots (slot -> variable). ------------------ }
function AutoBattleShip: Pointer; inline;
begin Result := PPointer(PPointer(Pointer(G_AutoBattleShip))^)^; end;
procedure SetAutoBattleShip(V: Pointer); inline;
begin PPointer(PPointer(Pointer(G_AutoBattleShip))^)^ := V; end;
function ScoreScreenObj: Pointer; inline;
begin Result := PPointer(PPointer(Pointer(G_ScoreScreenObj))^)^; end;
function MainConfigRoot: Pointer; inline;
begin Result := PPointer(PPointer(Pointer(G_MainConfigRoot))^)^; end;
function FilmHistoryObj: Pointer; inline;
begin Result := PPointer(PPointer(Pointer(G_FilmHistoryObj))^)^; end;
function PreviousFilmActivityPtr: PLongWord; inline;
begin Result := PLongWord(PPointer(Pointer(G_PreviousFilmActivityPtr))^); end;
procedure SetSimulationContext(V: Byte); inline;
begin PByte(PPointer(Pointer(G_SetSimulationContext))^)^ := V; end;

procedure StarPruneWeaponTargetsAfterTurn(star: Pointer); inline;
begin Tcev(Pointer(F_StarPruneWeaponTargetsAfterTurn))(star); end;
procedure StarRefreshDerivedStats(star: Pointer); inline;
begin Tcev(Pointer(F_StarRefreshDerivedStats))(star); end;
procedure StarHandleObjectLeavingStar(star, ship: Pointer); inline;
begin Tced(Pointer(F_StarHandleObjectLeavingStar))(star, LongInt(ship)); end;
procedure ShipClearCompletedTakeoffOrHoleOrder(ship: Pointer; StepIndex: LongInt; RecordFilm: Boolean); inline;
begin nd_call_cl_edx(ship, Ord(RecordFilm), StepIndex, Pointer(F_ShipClearCompletedTakeoffOrHoleOrder)); end;
procedure ShipClearIncomingInterceptors(ship: Pointer); inline;
begin Tcev(Pointer(F_ShipClearIncomingInterceptors))(ship); end;
procedure ShipTryRelocateUnseenShip(ship: Pointer); inline;
begin Tcev(Pointer(F_ShipTryRelocateUnseenShip))(ship); end;
procedure PlayerRefreshStorageBubbles(player: Pointer); inline;
begin Tcev(Pointer(F_PlayerRefreshStorageBubbles))(player); end;
procedure ScriptUnbindShip(script, ship: Pointer); inline;
begin Tced(Pointer(F_ScriptUnbindShip))(script, LongInt(ship)); end;
procedure TranclucatorTransferUnequippedCargo(tranc, owner: Pointer); inline;
begin Tced(Pointer(F_TranclucatorTransferUnequippedCargo))(tranc, LongInt(owner)); end;
procedure PlayerProcessSystemLiberationRewards(player, star: Pointer); inline;
begin Tced(Pointer(F_PlayerProcessSystemLiberationRewards))(player, LongInt(star)); end;
{ TAchievementStats.CheckTranclucatorFleetAchievement: EAX=Player.AchievementStats (@+0xDBC) }
procedure CheckTranclucatorFleetAchievement; inline;
begin Tcev(Pointer(F_TAchievementStats_CheckTranclucatorFleetAchievement))(PPointer(PtrUInt(GetPlayer) + $DBC)^); end;
procedure FreeEC(p: Pointer); inline;
begin Tcev(Pointer(F_FreeEC))(p); end;
function EstimatePlayerTravelTurns: Double; inline;
begin Result := Tfloat0(Pointer(F_EstimatePlayerTravelTurns))(); end;

procedure ScoreScreenRecordPlayerResult(Won: Boolean); inline;
begin Tced(Pointer(F_ScoreScreenRecordPlayerResult))(ScoreScreenObj, Ord(Won)); end;
function GalaxyAddEventPlayerDeath: Pointer; inline;
begin Result := Pointer(Tcedr(Pointer(F_Galaxy_AddEvent))(Pointer(D_aPlayerdeath_6), 0)); end;       { "PlayerDeath" }
procedure GalaxyEventAddTextDataStationDestroyed(ev: Pointer); inline;
begin Tced(Pointer(F_sub_4F35F0))(ev, LongInt(D_aStationdestroy)); end;                        { "StationDestroyed" }

{ ---- TFilm.BeginTrailingEffects / ReleaseWeaponEffects(Frame): EAX=film,EDX=frame }
procedure FilmBeginTrailingEffects(Frame: LongInt); inline;
begin Tced(Pointer(F_FilmBeginTrailingEffects))(PrimaryFilm, Frame); end;
procedure FilmReleaseWeaponEffects(Frame: LongInt); inline;
begin Tced(Pointer(F_FilmReleaseWeaponEffects))(PrimaryFilm, Frame); end;
function FilmContainsObject(Obj: LongInt): Boolean; inline;
begin Result := (Tcedr(Pointer(F_FilmContainsObject))(PrimaryFilm, Obj) and $FF) <> 0; end;
procedure FilmHistoryAddFilm; inline;
begin Tced(Pointer(F_FilmHistoryAddFilm))(FilmHistoryObj, LongInt(PrimaryFilm)); end;

{ ---- TArtefactTranclucator.InitTranclucator(HullOwnerId,OwnerShip,Tranc):
       EAX=Artefact,EDX=HullOwnerId,ECX=OwnerShip,[stack]=Tranc. ---------------- }
procedure nd_init_tranclucator(art: Pointer; hullOwnerId: Byte; ownerShip, tranc: Pointer); cdecl; assembler;
asm
  push  ebx
  push tranc
  mov  eax, art
  movzx edx, hullOwnerId
  mov  ecx, ownerShip
  mov  ebx, F_nd_init_tranclucator
  call ebx
  pop   ebx
end;

{ ---- Player.AchievementStats(+0xDBC).CheckBomberAchievement(BombKills):
       EAX=Stats,EDX=BombKills. ------------------------------------------------- }
procedure CheckBomberAchievement(stats: Pointer; BombKills: LongInt); inline;
begin Tced(Pointer(F_CheckBomberAchievement))(stats, BombKills); end;

{ ---- TBlockParEC.BlockPath_Get(Path): EAX=root,EDX=path(WideString) -> block. -- }
function BlockPathGet(root: Pointer; const Path: WideString): Pointer; inline;
begin Result := Pointer(Tcedr(Pointer(F_BlockPathGet))(root, LongInt(PWideChar(Path)))); end;

{ ---- TShip.HasScriptStateText: EAX=Ship -> AL=Boolean. ------------------ }
function ShipHasScriptStateText(ship: Pointer): Boolean; inline;
begin Result := (Tce(Pointer(F_ShipHasScriptStateText))(ship) and $FF) <> 0; end;

{ ---- TShip.ApplyAsteroidImpactDamage(Asteroid; out Color): EAX=Ship,
       EDX=Asteroid,ECX=&Color(out) -> EAX=Damage. ------------------------ }
function nd_apply_asteroid_impact_damage(ship, asteroid, colorAddr: Pointer): LongInt; cdecl; assembler;
asm
  push  ebx
  mov  eax, ship
  mov  edx, asteroid
  mov  ecx, colorAddr
  mov  ebx, F_nd_apply_asteroid_impact_damage
  call ebx
  pop   ebx
end;

{ ---- TGoods.Create: EAX=classref,DL=1 -> EAX=new instance. -------------- }
function GoodsCreate: Pointer; inline;
begin Result := Pointer(Tcedr(Pointer(F_GoodsCreate))(TGoodsClassRef, 1)); end;

{ ---- TGoods.Init(ItemType,Quantity): EAX=Goods,ECX=Quantity,DL=ItemType.
       Old label "GoodsDrop_PlaceInSpace" -- wrong. -------------------------- }
function nd_goods_init(goods: Pointer; itemType: Byte; quantity: LongInt): LongInt; cdecl; assembler;
asm
  push  ebx
  mov  eax, goods
  mov  ecx, quantity
  mov  dl,  itemType
  mov  ebx, F_GoodsDrop_PlaceInSpace
  call ebx
  pop   ebx
end;
function SeededRandomUnitFloat(Seed: LongWord): Extended; inline;
begin Result := Trnd(Pointer(F_SeededRandomUnitFloatX))(Pointer(Seed)); end;
procedure nd_ProcessPlayerAsteroidKill(star: Pointer; mineralValue: LongInt; pos: Pointer; asteroidId: LongWord); cdecl; assembler;
asm
  push  ebx
  push asteroidId
  mov  eax, star
  mov  edx, mineralValue
  mov  ecx, pos
  mov  ebx, F_nd_ProcessPlayerAsteroidKill
  call ebx
  pop   ebx
end;

{ ---- TAsteroid.Respawn: EAX=Asteroid, no other args/return used. --------- }
procedure AsteroidRespawn(asteroid: Pointer); inline;
begin Tcev(Pointer(F_AsteroidRespawn))(asteroid); end;

{ helper: TNormalShip.CurrentSystemKills.Pirate @ +0x4F4 (word) }
function KillsPirate(Ship: TShip): LongInt; inline;
begin Result := PWord(PtrUInt(Ship) + $4F4)^; end;
{ helper: TWarrior.WarriorType @ +0x510 ; TRanger.ExcludedFromRating @ +0x512 }
function WarriorType(Ship: TShip): LongInt; inline;
begin Result := PByte(PtrUInt(Ship) + $510)^; end;
function ExcludedFromRating(Ship: TShip): Boolean; inline;
begin Result := PByte(PtrUInt(Ship) + $512)^ <> 0; end;
function IsHomePatrolTurn(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_IsHomePatrolTurn))(Ship) and $FF) <> 0; end;
procedure ReassignFlagshipHomePlanet(Ship: TShip); inline;
begin Tcev(Pointer(F_ReassignFlagshipHomePlanet))(Ship); end;

{ ============================================================================
  TNormalShip.NextDay support (aNormalShip.pas:266-318). All field offsets and
  ABIs below verified against live disasm of 0x73E328 (TNormalShip.NextDay,
  was misnamed MB_TNormalShip_PreDaySetup, fixed in IDA). See
  [[fpc_reimpl_pilot_ship_subclass_nextday]] memory for the address-discovery
  trail (VMT-slot layout, IDA stale/swapped-name fixes) behind this whole
  batch of subclass NextDay ports.
  ============================================================================ }

{ TNormalShip.CurrentSystemKills: Normal@+4F0 Dominator@+4F2 Pirate@+4F4
  Custom@+4F6 (all Word) -- confirmed by disasm: InHyperspace branch zeroes
  all 4 words individually, same offsets as IDA's TNormalShip type info. }
procedure ResetCurrentSystemKills(Ship: TShip); inline;
begin
  PWord(PtrUInt(Ship) + $4F0)^ := 0;
  PWord(PtrUInt(Ship) + $4F2)^ := 0;
  PWord(PtrUInt(Ship) + $4F4)^ := 0;
  PWord(PtrUInt(Ship) + $4F6)^ := 0;
end;
function PendingLiberationCeremonyPlanet(Ship: TShip): Pointer; inline;
begin Result := PPointer(PtrUInt(Ship) + $4F8)^; end;

{ TNormalShip.CollectLiberationRewards @0x73E710: EAX=Self, EDX=out WideString.
  Result is discarded by NextDay (called as a statement) -- kept as an out-only
  call, no return-value plumbing needed. }
procedure NormalShipCollectLiberationRewards(Ship: TShip); inline;
var Dummy: WideString;
begin Tced(Pointer(F_NormalShipCollectLiberationRewards))(Ship, LongInt(@Dummy)); end;

{ RecomputeFearState: virtual, VMT+0x84 (confirmed: disasm shows
  `mov edx,[eax]; call [edx+84h]` right at TNormalShip.NextDay's Stage 1,
  and independently via TPirate's VMT slot 0x50CBD4 minus its NextDay-derived
  VMT base 0x50CB50 = 0x84). Dispatch is genuinely virtual (each subclass has
  its own override), so this MUST stay a VCall, never a hardcoded address. }
procedure RecomputeFearState(Ship: TShip); inline;
begin VCall(Ship, $84); end;

{ TPlayer.ProcessPendingPlayerFollowTargeting @0x7277F8 (old IDA name
  "TPlayer_AutoBattleAndEquip_Tick" -- stale, not renamed in IDA yet since
  TPlayer.NextDay's own port doesn't reference it by this name). EAX=Self,
  AL=Boolean result. }
function ProcessPendingPlayerFollowTargeting(Player: Pointer): Boolean; inline;
begin Result := (Tce(Pointer(F_ProcessPendingPlayerFollowTargeting))(Player) and $FF) <> 0; end;

{ Globals.TurnsSinceLastShipMessage (aGalaxy.pas:835, Cardinal, unit-level
  var not a Galaxy field) -- plain global at a fixed address, single deref
  (confirmed via disasm: `mov eax, 883EF0h; cmp dword ptr [eax],5`, NOT the
  slot-of-slot pattern used by e.g. PlayerStarDayPrepared). }
function TurnsSinceLastShipMessage: LongWord; inline;
begin Result := PLongWord(PPointer(Pointer(G_TurnsSinceLastShipMessage))^)^; end;
{ CORRECTION (found while porting TRanger): the slot @0x883EF0 holds a POINTER
  (0x87CCE4), and the disasm form `mov eax, off_883EF0; cmp [eax],5` is a memory
  load followed by a deref, i.e. slot-of-slot like PlayerStarDayPrepared -- the
  earlier "single deref" note was wrong. }

{ TNormalShip.SelectSituationalMessage(Automatic: Boolean): WideString
  @0x74414C (old IDA name "NormalShip_GetGreetingKey" -- stale, fixed).
  EAX=Self, DL=Automatic, ECX=out WideString. (The 4th "EDI" parameter
  Hex-Rays' decompile speculated is a decompiler artifact -- confirmed by
  disasm of the caller: only EAX/DL/ECX are ever loaded before the call.) }
procedure NormalShipSelectSituationalMessage(
    Ship: TShip; Automatic: Boolean; out Msg: WideString); inline;
begin Tcedc(Pointer(F_NormalShipSelectSituationalMessage))(Ship, Ord(Automatic), LongInt(@Msg)); end;

{ ShowMessageToPlayer @0x778E14: EAX=Ship (the "source" ship for the bubble/
  log context), EDX=Message (WideString value, not address-of -- confirmed:
  caller does `mov edx,[var_8]`, loading the string pointer itself). }
procedure ShowMessageToPlayer(Ship: TShip; const Msg: WideString); inline;
begin Tced(Pointer(F_ShowMessageToPlayer))(Ship, LongInt(Pointer(Msg))); end;

{ TNormalShip.UpdateRelationsForNearbyCombat @0x742FFC: EAX=Self only (the
  decompile's spurious ST0 arg is dead, confirmed by disasm -- plain
  `mov eax,[eax0]; call ...` with nothing else loaded first). }
procedure NormalShipUpdateRelationsForNearbyCombat(Ship: TShip); inline;
begin Tcev(Pointer(F_TNormalShip_UpdateRelationsForNearbyCombat))(Ship); end;

{ ============================================================================
  TPirate.NextDay / NextDayLogic support (aPirate.pas:360-681). Addresses
  mapped POSITIONALLY against a full disasm of 0x50D938 (TPirate.NextDayLogic,
  910 instructions) cross-checked 1:1 against the GAMESOURCE call sequence --
  faster and just as reliable as decompiling every callee individually (each
  Stage-N marker in the disasm's `var_14:=N` writes lines up with the
  source's own `Stage:=N`). See [[fpc_reimpl_pilot_ship_subclass_nextday]]
  for the discovery trail. Several of these were caught with IDA names that
  are generic/wrong (decompiler heuristics, not verified Delphi names) --
  trusted the call's POSITION and field-offset evidence over the label.
  ============================================================================ }

{ TPirate fields (aPirate.pas:23-26): PrisonTermRemaining@+0x510 (Cardinal),
  PirateType@+0x514 (Byte), RaidPressure@+0x518 (Single). }
function PirateType(Ship: TShip): LongInt; inline;
begin Result := PByte(PtrUInt(Ship) + $514)^; end;
function PrisonTermRemaining(Ship: TShip): LongWord; inline;
begin Result := PLongWord(PtrUInt(Ship) + $510)^; end;
function RaidPressure(Ship: TShip): Single; inline;
begin Result := PSingle(PtrUInt(Ship) + $518)^; end;
procedure SetRaidPressure(Ship: TShip; Value: Single); inline;
begin PSingle(PtrUInt(Ship) + $518)^ := Value; end;

{ TStar.Dominion @+0xDC (TShip* -- the station/ship that "owns"/dominates a
  contested system; confirmed by disasm field pattern matching TRuins checks
  via CurrentStar.Dominion in aPirate.pas:627-666). }
function StarDominion(Star: Pointer): Pointer; inline;
begin Result := PPointer(PtrUInt(Star) + $DC)^; end;

{ TPirate.ProcessImprisonment (real per-day tick; aPirate.pas:1495) @0x5112F0
  (was misnamed TPirate_AI_AmbushTick; a DIFFERENT, already-correctly-named
  function 0x72D6BC also claims "TPirate.ProcessImprisonment" in IDA -- that
  one is almost certainly the nested "Imprison" sub-procedure's compiled
  form, not the outer per-day check; left as-is, not this port's concern).
  EAX=Self only, AL=Boolean (True while still serving time). }
function PirateProcessImprisonment(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_PirateProcessImprisonment))(Ship) and $FF) <> 0; end;

{ TPirate.SellAllCargoGoods @0x50F108 (was "TPirate_AI_OnStation_StockUp").
  EAX=Self only. }
procedure PirateSellAllCargoGoods(Ship: TShip); inline;
begin Tcev(Pointer(F_PirateSellAllCargoGoods))(Ship); end;

{ TShip/TNormalShip.OptimizeInventory @0x768578 (was "sub_768578" -- also
  called from base TShip.NextDay's stage 5 region under the same raw
  address, confirmed same call appears in TWarrior/TKling paths too, i.e.
  genuinely shared, not Pirate-specific). EAX=Self only. }
procedure OptimizeInventory(Ship: TShip); inline;
begin Tcev(Pointer(F_OptimizeInventory))(Ship); end;

{ TPirate.ProcessUnseenProgression @0x50F720 (was "TPirate_AI_BuyMissingEquipment"
  -- confirmed by position: called exactly where source has
  `ProcessUnseenProgression` both in the CurrentPlanet and DockedTo branches;
  decompiled body matches "catch-up while unseen" semantics: DaysSincePlayerSeen
  >= 60 gate, rank/equipment/quest-reward rolls). EAX=Self only. }
procedure ProcessUnseenProgression(Ship: TShip); inline;
begin Tcev(Pointer(F_ProcessUnseenProgression))(Ship); end;

{ TPirate.AutoApplyMicroModules @0x765ECC (was "sub_765ECC"). EAX=Self only.
  (Decompiled body: iterates Inventory for TMicroModule-class items, applies
  the best one, matches AutoApplyMicroModules semantics.) }
procedure AutoApplyMicroModules(Ship: TShip); inline;
begin Tcev(Pointer(F_AutoApplyMicroModules))(Ship); end;

{ TPirate.TryOfferRansomToPursuer @0x510A50 (was "TPirate_AI_TryMoneyRansom" --
  VMT+0xA8 also names a "TPirate.TryOfferRansomToPursuer" override, but THIS
  address is what's actually called at this position in NextDayLogic, gated
  by `if RecomputeFearState then ...`, matching source exactly). EAX=Self
  only. }
procedure PirateTryOfferRansomToPursuer(Ship: TShip); inline;
begin Tcev(Pointer(F_PirateTryOfferRansomToPursuer))(Ship); end;

{ TPirate.ReviewPartnership @0x514C58 (was "sub_514C58"). EAX=Self only. }
procedure ReviewPartnership(Ship: TShip); inline;
begin Tcev(Pointer(F_ReviewPartnership))(Ship); end;

{ TPirate.TryRetreatFromSystem @0x515024 (was "TNormalShip_AI_FleeIfOutgunned"
  -- decompiled body: compares faction power/strength, orders land/approach
  away from threat, matches "retreat from system" semantics). EAX=Self,
  AL=Boolean result. }
function TryRetreatFromSystem(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_TryRetreatFromSystem))(Ship) and $FF) <> 0; end;

{ TPirate.QueueItemsWithinPickupRange @0x76B3D4 (was "sub_76B3D4"). EAX=Self
  only. }
procedure QueueItemsWithinPickupRange(Ship: TShip); inline;
begin Tcev(Pointer(F_QueueItemsWithinPickupRange))(Ship); end;

{ TPirate.TryMirrorPartnerTravelOrders @0x752FFC (was "sub_752FFC"). EAX=Self,
  AL=Boolean. }
function TryMirrorPartnerTravelOrders(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_TryMirrorPartnerTravelOrders))(Ship) and $FF) <> 0; end;

{ TPirate.TryCollectBestFloatingItem(Range) @0x76B490 (was "sub_76B490").
  EAX=Self, EDX=Range(LongInt), AL=Boolean. }
function TryCollectBestFloatingItem(Ship: TShip; Range: LongInt): Boolean; inline;
begin Result := (Tcedr(Pointer(F_TryCollectBestFloatingItem))(Ship, Range) and $FF) <> 0; end;

{ TPirate.TryDockAtStation(TypeMask) @0x50EB40 (was "TPirate_AI_LandToShipTypeMask"
  -- decompiled body: scans CurrentStar.Ships for TypeId in mask, CanAct,
  InNormalSpace(VMT+50), OrderLandToTarget -- matches "dock at a station of
  one of these types" semantics). EAX=Self, DX=TypeMask(Word bitmask, bit N
  = station type N), AL=Boolean (found+ordered). }
function TryDockAtStation(Ship: TShip; TypeMask: Word): Boolean; inline;
begin Result := (Tcedr(Pointer(F_TryDockAtStation))(Ship, TypeMask) and $FF) <> 0; end;

{ TPirate.SelectNearestQueuedPlanet @0x752C50 (was "TShip_FindFriendlyStation_Same"
  -- misleading name: the returned object's own +0x18 field is checked
  against Self.CurrentStar, and TPlanet.CurrentStar is @+0x18 (TShip's own
  CurrentStar is @+0x24) -- so this returns a TPlanet, matching
  SelectNearestQueuedPlanet, not a "friendly station"). EAX=Self only,
  returns Pointer (TPlanet or nil). }
function SelectNearestQueuedPlanet(Ship: TShip): Pointer; inline;
begin Result := Pointer(Tce(Pointer(F_SelectNearestQueuedPlanet))(Ship)); end;

{ TShip.FindNearestDockableStation(TypeMask) @0x752D3C (was
  "TShip_FindStationTypeInGalaxy"). EAX=Self, DX=TypeMask(Word bitmask),
  returns Pointer (station TShip or nil). Shared across Pirate/Warrior (both
  call it with their own NonTargetableStationStandingMasks[faction] word). }
function FindNearestDockableStation(Ship: TShip; TypeMask: Word): Pointer; inline;
begin Result := Pointer(Tcedr(Pointer(F_FindNearestDockableStation))(Ship, TypeMask)); end;

{ TShip.OrderLanding(Target,Silent) @0x76C8B4 (was "TShip_OrderLandToTarget"
  -- this name is likely correct as-is, kept). EAX=Self, EDX=Target(Pointer),
  CL=Silent(Byte). }
procedure OrderLanding(Ship: TShip; Target: Pointer; Silent: Boolean); inline;
begin Tcedc(Pointer(F_OrderLanding))(Ship, LongInt(Target), Ord(Silent)); end;

{ TPirate.TryJumpToNearbyBattle(Arg) @0x50EA34 (was "TPirate_AI_JumpToFreshSystem"
  -- called exactly where source has `TryJumpToNearbyBattle(0)`). EAX=Self,
  DL=Arg(Byte, always 0 from this call site). }
procedure TryJumpToNearbyBattle(Ship: TShip; Arg: Byte); inline;
begin Tced(Pointer(F_TryJumpToNearbyBattle))(Ship, Arg); end;

{ TPirate.NavigateToServicePlanet(Silent) @0x50E6C0 (was
  "TPirate_AI_PursueAggroTarget" -- called at both source call sites of
  NavigateToServicePlanet(False), matches position both times). EAX=Self,
  DL=Silent(Byte, always 0/False from these call sites). }
procedure NavigateToServicePlanet(Ship: TShip; Silent: Boolean); inline;
begin Tced(Pointer(F_NavigateToServicePlanet))(Ship, Ord(Silent)); end;

{ TShip.HasHullDamageOrBrokenEquippedItems @0x7500B0 (was
  "TKling_Minion_HasValidTarget" -- generic bool check, matches position of
  `HasHullDamageOrBrokenEquippedItems` exactly). EAX=Self, AL=Boolean. }
function HasHullDamageOrBrokenEquippedItems(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_HasHullDamageOrBrokenEquippedItems))(Ship) and $FF) <> 0; end;

{ TPirate.SelectIncidentalEnemy @0x5123F8 (was "TNormalShip_AI_PickAggroTarget").
  EAX=Self only. }
procedure SelectIncidentalEnemy(Ship: TShip); inline;
begin Tcev(Pointer(F_SelectIncidentalEnemy))(Ship); end;

{ TShip.MoveToRandomPlanetOrbit @0x514F3C (was "sub_514F3C"). EAX=Self only. }
procedure MoveToRandomPlanetOrbit(Ship: TShip); inline;
begin Tcev(Pointer(F_MoveToRandomPlanetOrbit))(Ship); end;

{ TShip.OrderRandomFreeFlightMove @0x75367C (was "sub_75367C"). EAX=Self only. }
procedure OrderRandomFreeFlightMove(Ship: TShip); inline;
begin Tcev(Pointer(F_OrderRandomFreeFlightMove))(Ship); end;

{ Globals.NonTargetableStationStandingMasks[sfPirates] -- Word bitmask
  constant table @0x8837FC (slot), +4 = sfPirates(=1) entry (confirmed:
  every TPirate call site that needs "station types this pirate may dock
  at" reads this exact slot+4, both for TryDockAtStation's own internal
  scan and for FindNearestDockableStation's TypeMask argument). }
function NonTargetableStationMaskPirates: Word; inline;
begin Result := PWord(PtrUInt(PPointer(Pointer(G_NonTargetableStationMaskPirates))^) + 4)^; end;

{ g_PerOwnerBitmask @0x883840: per-owner-id bitmask table used by
  `OwnerId in TOwnerMask(PlanetOwnerMasks.<x>)`-style source checks; +2 =
  the PirateClan mask (confirmed by disasm: `mov edx,g_PerOwnerBitmask;
  ...; and eax,7Fh; bt [edx+2],eax` with eax=OwnerId, guarding TPirate's
  planet-docking check `ClanShip and not (OwnerId in PlanetOwnerMasks.PirateClan)`). }
function OwnerInPirateClanMask(OwnerId: Byte): Boolean; inline;
begin
  { G_OwnerInCoalitionMask is the VARIABLE g_PerOwnerBitmask holding a POINTER to the mask table (disasm:
    `mov edx,g_PerOwnerBitmask; bt [edx+2],eax`): dereference it first. Reading the variable's own bytes
    (the old code) gave the pointer's low bytes 0x58/0x87 instead of the table's 0x1F/.../0x80. }
  Result := (OwnerId <= 7)
      and (((PByte(PtrUInt(PPointer(Pointer(G_OwnerInCoalitionMask))^) + 2)^ shr OwnerId) and 1) <> 0);
end;

{ TPirate classref slot @0x50CB04 (immediately precedes TPirate's own VMT
  base 0x50CB50, same "classref right before VMT" layout as every other
  classref in this file). }
function TPirateClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TPirate))^; end;

{ TShip.ScriptNextDay @0x77B05C (was "MB_TShip_CancelCurrentMission" -- this
  is exactly the call TPirate.NextDay makes both times source says
  `ScriptNextDay`, confirmed by disasm position; the OLD name is wrong).
  EAX=Self only. }
procedure ScriptNextDay(Ship: TShip); inline;
begin Tcev(Pointer(F_ScriptNextDay))(Ship); end;

{ TPirate.NavigateToEscapePlanet(Silent) @0x752F18 (was
  "TShip_OrderLand_OnDestStation"). EAX=Self, DL=Silent(Byte). }
procedure NavigateToEscapePlanet(Ship: TShip; Silent: Boolean); inline;
begin Tced(Pointer(F_NavigateToEscapePlanet))(Ship, Ord(Silent)); end;

{ TPirate.NavigateToQueuedPlanet(Silent) @0x752E88 (was
  "TShip_OrderLand_OnNearbyStation"). EAX=Self, DL=Silent(Byte). }
procedure NavigateToQueuedPlanet(Ship: TShip; Silent: Boolean); inline;
begin Tced(Pointer(F_NavigateToQueuedPlanet))(Ship, Ord(Silent)); end;

{ TPirate.NotifyFearCargoDrop(EnemyShip) @0x7777F4 (was "TShip_PostMessage_GaveRansom"
  -- called exactly where source has `NotifyFearCargoDrop(EnemyShip)`).
  EAX=Self, EDX=EnemyShip(Pointer). }
procedure NotifyFearCargoDrop(Ship: TShip; Enemy: Pointer); inline;
begin Tced(Pointer(F_NotifyFearCargoDrop))(Ship, LongInt(Enemy)); end;

{ ============================================================================
  TRanger.NextDay / NextDayLogic support (aRanger.pas:780-1101). Addresses
  from the full disasm of 0x726648 / 0x7268B8 (NextDayLogic is 0xEB0 bytes;
  linear listing via py_eval idc.GetDisasm over the range -- the mcp disasm
  tool's offset paging stops early on this function). Names are the source's;
  IDA labels (TRanger_AI_*, MB_*, sub_*) are stale/heuristic.
  ============================================================================ }
{ TShip.OrderJump(Star,Absolute) @0x76C6F8 (IDA: TShip_OrderApproachTarget).
  EAX=Self, EDX=Star, CL=Absolute -- used exactly where source says OrderJump. }
procedure OrderJump(Ship: TShip; Target: Pointer; Absolute: Boolean); inline;
begin Tcedc(Pointer(F_OrderJump))(Ship, LongInt(Target), Ord(Absolute)); end;
function IsFemaleHumanPilot(Ship: Pointer): Boolean; inline;   { @0x77D09C }
begin Result := (Tce(Pointer(F_IsFemaleHumanPilot))(Ship) and $FF) <> 0; end;
procedure RangerProcessCareerActivityAndEminentProgress(Ship: TShip); inline; { @0x729498 }
begin Tcev(Pointer(F_RangerProcessCareerActivityAndEminentProgress))(Ship); end;
procedure RangerProcessQuestTimersAndOutcomes(Ship: TShip); inline; { @0x733EF0 }
begin Tcev(Pointer(F_RangerProcessQuestTimersAndOutcomes))(Ship); end;
function RangerProcessPrisonAndHostileCheck(Ship: TShip): Boolean; inline; { @0x72DAEC }
begin Result := (Tce(Pointer(F_RangerProcessPrisonAndHostileCheck))(Ship) and $FF) <> 0; end;
{ Globals.PlayerEquipmentBrokenThisTurn: plain byte global @0x87C368 (direct store) }
procedure ClearPlayerEquipmentBrokenThisTurn; inline;
begin PByte(Pointer(G_ClearPlayerEquipmentBrokenThisTurn))^ := 0; end;
procedure RangerTryTurnInQuests(Ship: TShip); inline; begin Tcev(Pointer(F_RangerTryTurnInQuests))(Ship); end;
procedure RangerSellCargoGoods(Ship: TShip); inline; begin Tcev(Pointer(F_RangerSellCargoGoods))(Ship); end;
function ScanForCollectableItems(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_ScanForCollectableItems))(Ship) and $FF) <> 0; end;
function NeedsWealthCatchup(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_NeedsWealthCatchup))(Ship) and $FF) <> 0; end;
function CountWingmen(Ship: TShip): LongInt; inline;
begin Result := Tce(Pointer(F_CountWingmen))(Ship); end;
procedure BuyProfitableGoods(Ship: TShip); inline; begin Tcev(Pointer(F_BuyProfitableGoods))(Ship); end;
procedure SimulateUnseenProgression(Ship: TShip); inline; begin Tcev(Pointer(F_SimulateUnseenProgression))(Ship); end;
procedure DepositCarriedNodes(Ship: TShip); inline; begin Tcev(Pointer(F_DepositCarriedNodes))(Ship); end;
procedure TryPromoteRank(Ship: TShip); inline; begin Tcev(Pointer(F_TryPromoteRank))(Ship); end;
function GalaxyFindMilitaryBaseInTransit: Pointer; inline;  { @0x7C077C, EAX=Galaxy }
begin Result := Pointer(Tce(Pointer(F_GalaxyFindMilitaryBaseInTransit))(Pointer(Galaxy))); end;
procedure RangerTryOfferRansomToPursuer(Ship: TShip); inline; begin Tcev(Pointer(F_RangerTryOfferRansomToPursuer))(Ship); end;
procedure CheckForPartnershipBreakup(Ship: TShip); inline; begin Tcev(Pointer(F_CheckForPartnershipBreakup))(Ship); end;
procedure TryRecruitWingman(Ship: TShip); inline; begin Tcev(Pointer(F_TryRecruitWingman))(Ship); end;
function GetCarriedNodeCount(Ship: TShip): LongInt; inline; { @0x750010 (old Player_GetBaseProgramCost) }
begin Result := Tce(Pointer(F_GetCarriedNodeCount))(Ship); end;
procedure TryOrderTravelToShipTypeLocation(Ship: TShip; ShipType: Byte); inline; { @0x72A89C }
begin Tced(Pointer(F_TryOrderTravelToShipTypeLocation))(Ship, ShipType); end;
procedure SelectNearestReachableDestination(Ship: TShip); inline; { @0x72AA44 }
begin Tcev(Pointer(F_SelectNearestReachableDestination))(Ship); end;
procedure SelectAlternateReachableDestination(Ship: TShip); inline; { @0x72AF44 }
begin Tcev(Pointer(F_SelectAlternateReachableDestination))(Ship); end;
procedure OrderBestQueuedTradePlanet(Ship: TShip); inline; { @0x729EE4 }
begin Tcev(Pointer(F_OrderBestQueuedTradePlanet))(Ship); end;
procedure SelectIdleFreeFlightDestination(Ship: TShip; Arg: Byte); inline; { @0x72A408 }
begin Tced(Pointer(F_SelectIdleFreeFlightDestination))(Ship, Arg); end;
function SelectBestTradePlanetFromQueue(Ship: TShip): Pointer; inline; { @0x729F3C }
begin Result := Pointer(Tce(Pointer(F_SelectBestTradePlanetFromQueue))(Ship)); end;
function SelectRandomPlanetFromQueue(Ship: TShip): Pointer; inline; { @0x72A220 }
begin Result := Pointer(Tce(Pointer(F_SelectRandomPlanetFromQueue))(Ship)); end;
function CanRefuel(Ship: TShip): Boolean; inline; { @0x750134 }
begin Result := (Tce(Pointer(F_CanRefuel))(Ship) and $FF) <> 0; end;
function CanPromoteRank(Ship: TShip): Boolean; inline; { @0x743B90 }
begin Result := (Tce(Pointer(F_CanPromoteRank))(Ship) and $FF) <> 0; end;
function GetCarriedItemWeight(Ship: TShip): LongInt; inline; { @0x7607D0 }
begin Result := Tce(Pointer(F_GetCarriedItemWeight))(Ship); end;
{ Globals.BlazerShip: slot @0x883BAC -> variable @0x88A9F0 (slot-of-slot) }
function BlazerShip: TShip; inline;
begin Result := TShip(PPointer(PPointer(Pointer(G_BlazerShip))^)^); end;

{ ============================================================================
  TTransport.NextDay / NextDayLogic support (aTransport.pas:351-486);
  addresses from full disasm of 0x71F07C / 0x71F2F0.
  ============================================================================ }
procedure TransportProcessTrading(Ship: TShip); inline; { @0x71FC34 }
begin Tcev(Pointer(F_TransportProcessTrading))(Ship); end;
{ call at ProcessUnseenProgression's position, @0x720554 (IDA "OnLanding_QuestBonus") }
procedure TransportOnLandingQuestBonus(Ship: TShip); inline;
begin Tcev(Pointer(F_TransportOnLandingQuestBonus))(Ship); end;
procedure TransportTryOfferRansomToPursuer(Ship: TShip); inline; { @0x720E2C }
begin Tcev(Pointer(F_TransportTryOfferRansomToPursuer))(Ship); end;
function TransportSelectRepairOrTradePlanet(Ship: TShip): Pointer; inline; { @0x71F8D0 }
begin Result := Pointer(Tce(Pointer(F_TransportSelectRepairOrTradePlanet))(Ship)); end;
{ TShip.GetEffectiveSkillLevel(Skill) @0x77BAA0: EAX=Self, DL=Skill, ECX=0, AL=level }
function ShipGetEffectiveSkillLevel(Ship: TShip; Skill: Byte): LongInt; inline;
begin Result := Tcedc(Pointer(F_ShipGetEffectiveSkillLevel))(Ship, Skill, 0) and $FF; end;
function TransportTradeExperience(Ship: TShip): LongInt; inline;
begin Result := PLongInt(PtrUInt(Ship) + $398)^; end;

{ ============================================================================
  TWarrior.NextDay / NextDayLogic / NextDayFlagshipLogic support
  (aWarrior.pas:400-889). Addresses from full disasm of 0x51837C, 0x5185F0,
  0x519250 and the two nested procedures 0x518C80 (RepairHullWithNodes) and
  0x518F6C (RepairEquipmentWithNodes) -- the nested procs are TRANSCRIBED (they
  rely on the parent's frame as static link, so the engine copies can't be
  called directly), the flagship/Logic bodies call the engine helpers below.
  ============================================================================ }
function OwnerInCoalitionMask(OwnerId: Byte): Boolean; inline;   { g_PerOwnerBitmask+0 }
begin Result := (OwnerId <= 7) and (((PByte(PPointer(Pointer(G_OwnerInCoalitionMask))^)^ shr OwnerId) and 1) <> 0); end;   { dereference the pointer variable, see OwnerInPirateClanMask }
procedure WarriorProcessUnseenProgression(Ship: TShip); inline; begin Tcev(Pointer(F_WarriorProcessUnseenProgression))(Ship); end;
procedure ProcessLiberationGroupRoute(Ship: TShip); inline; begin Tcev(Pointer(F_ProcessLiberationGroupRoute))(Ship); end;
procedure WarriorMoveToRandomPlanetOrbit(Ship: TShip); inline; begin Tcev(Pointer(F_WarriorMoveToRandomPlanetOrbit))(Ship); end;
function NavigateToHomePlanet(Ship: TShip): Boolean; inline;
begin Result := (Tce(Pointer(F_NavigateToHomePlanet))(Ship) and $FF) <> 0; end;
procedure MoveToRandomPatrolPoint(Ship: TShip); inline; begin Tcev(Pointer(F_MoveToRandomPatrolPoint))(Ship); end;
procedure ManeuverFlagship(Ship: TShip); inline; begin Tcev(Pointer(F_ManeuverFlagship))(Ship); end;
procedure ShipConsumeNodes(Ship: TShip; Count: LongInt); inline; { @0x51F450 }
begin Tced(Pointer(F_ShipConsumeNodes))(Ship, Count); end;
function ShipCanRepairEquipmentTech(Ship: TShip; Item: Pointer): Boolean; inline; { @0x75E880 }
begin Result := (Tcedr(Pointer(F_ShipCanRepairEquipmentTech))(Ship, LongInt(Item)) and $FF) <> 0; end;
function ItemCalculateRepairCost(Item: Pointer): LongInt; inline; { @0x7F147C }
begin Result := Tce(Pointer(F_ItemCalculateRepairCost))(Item); end;
function TWeaponClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TWeapon))^; end;
function TEFilmEndClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TEFilmEnd))^; end;

{ RemapClamped that keeps the result as Extended (the engine feeds ST0 straight
  into Ceil/Round without a Double store in several of these expressions) }
function RemapClampedX(val, a, b, c, d: Double): Extended; cdecl; assembler;
asm
  sub esp, 40
  fld qword ptr val; fstp qword ptr [esp+32]
  fld qword ptr a;   fstp qword ptr [esp+24]
  fld qword ptr b;   fstp qword ptr [esp+16]
  fld qword ptr c;   fstp qword ptr [esp+8]
  fld qword ptr d;   fstp qword ptr [esp]
  mov eax, F_RemapClamped
  call eax
end;
function ShipCombatStatusStrengthX(Ship: TShip; Kind: Byte): Extended; inline;
begin Result := TExtKindFn(Pointer(F_nd_combat_status_strength))(Ship, Kind); end;

{ TShip.AddCombatStatusStrength(kind, amount: Single, nil) @0x77DBA4:
  EAX=Self, DL=kind, ECX=nil, [stack]=Single, callee pops 4 }
procedure nd_add_combat_status_strength(ship: Pointer; kind: Byte; amount: Single); cdecl; assembler;
asm
  push ebx
  push dword ptr amount
  mov  eax, ship
  movzx edx, byte ptr kind
  xor  ecx, ecx
  mov  ebx, F_nd_add_combat_status_strength
  call ebx
  pop  ebx
end;

{ TWeaponSE.SetHit(Color,Damage,Hit1,Hit2) @0x69F5A8: EAX=effect, EDX=Color,
  ECX=Damage, [stack: Hit1, Hit2 pushed in that order], callee pops 8 }
procedure nd_weaponse_sethit(eff: Pointer; color, damage: LongInt; hit1, hit2: LongInt); cdecl; assembler;
asm
  push ebx
  push hit1
  push hit2
  mov  eax, eff
  mov  edx, color
  mov  ecx, damage
  mov  ebx, F_nd_weaponse_sethit
  call ebx
  pop  ebx
end;

{ The repair-with-nodes visual (aWarrior.pas:633-641): a "Weapon.NoGraph"
  TWeaponSE from the ship's Graphic, hit colour = owner colour, damage =
  -Restored, attached to the space through TrailingFilmEffects (TEFilmEnd) }
procedure WarriorSpawnRepairEffect(Ship: TShip; Restored: LongInt);
var
  zero: TVec2; eff, varSlot, entry, sceneObj, space: Pointer;
begin
  zero.X := 0.0; zero.Y := 0.0;
  eff := nd_weaponse_create(TWeaponSEClassRef, SWeaponNoGraph, @zero, 0);
  Tcedc(Pointer(F_sub_69F5E4))(eff, 0, LongInt(PPointer(PtrUInt(Ship) + $450)^)); { SetEndpoints(nil, Graphic) }
  nd_weaponse_sethit(eff, nd_owner_to_film_color(Ship.OwnerId), -Restored, 0, 1);
  varSlot := PPointer(Pointer(G_data_8838C0))^;             { &TrailingFilmEffects }
  if PPointer(varSlot)^ = nil then
    PPointer(varSlot)^ := Pointer(Tcedr(Pointer(F_sub_6A162C))(TEFilmEndClassRef, 1));
  entry := Pointer(Tce(Pointer(F_sub_6A16D0))(PPointer(varSlot)^));     { AppendEntry }
  Tced(Pointer(F_sub_838FD4))(Pointer(PtrUInt(entry) + 8), LongInt(eff));   { RetainSpaceObject }
  Tced(Pointer(F_sub_838FD4))(Pointer(PtrUInt(entry) + $C), 0);
  space := PPointer(PtrUInt(PPointer(PPointer(Pointer(G_data_8831E8))^)^) + 4)^;  { SpaceProcess.Space }
  sceneObj := PPointer(PtrUInt(entry) + 8)^;
  VCall1(sceneObj, 4, LongInt(space));                  { AttachToSpace }
end;
procedure KlingCalculateStrength(Ship: TShip); inline;   { @0x7507B4, leaves a float in ST0 }
begin TExtSelfFn(Pointer(F_KlingCalculateStrength))(Ship); end;
function KlingIsProgramActive(Ship: TShip; Program_: Byte): Boolean; inline;   { @0x5EE81C }
begin Result := (Tcedr(Pointer(F_KlingIsProgramActive))(Ship, Program_) and $FF) <> 0; end;
procedure KlingMoveToRandomPatrolPoint(Ship: TShip); inline; { @0x5EE370 (IDA OrbitMoveToFirstShip) }
begin Tcev(Pointer(F_KlingMoveToRandomPatrolPoint))(Ship); end;
function HasIndependentScriptFaction(Ship: TShip): Boolean; inline; { @0x77E758 }
begin Result := (Tce(Pointer(F_HasIndependentScriptFaction))(Ship) and $FF) <> 0; end;
procedure KlingLandOnRandomFriendlyPlanet(Ship: TShip; Silent: Boolean); inline; { @0x5EC024 }
begin Tced(Pointer(F_KlingLandOnRandomFriendlyPlanet))(Ship, Ord(Silent)); end;
function KlingSelectBertorLeader(Ship: TShip): Pointer; inline; { @0x5EBD14 }
begin Result := Pointer(Tce(Pointer(F_KlingSelectBertorLeader))(Ship)); end;
procedure KlingRelocateBertorWithinConstellation(Ship: TShip); inline; { @0x5ED070 }
begin Tcev(Pointer(F_KlingRelocateBertorWithinConstellation))(Ship); end;
function KlingSpawnEscortShips(Ship: TShip; KlingType: Byte; Count: LongInt): LongInt; inline; { @0x5ED2E4 }
begin Result := Tcedc(Pointer(F_KlingSpawnEscortShips))(Ship, KlingType, Count); end;
procedure KlingRetreatToReinforcedStar(Ship: TShip); inline; { @0x5EC180 }
begin Tcev(Pointer(F_KlingRetreatToReinforcedStar))(Ship); end;
function KlingRetreatIfHullCritical(Ship: TShip): Boolean; inline; { @0x5EC358 }
begin Result := (Tce(Pointer(F_KlingRetreatIfHullCritical))(Ship) and $FF) <> 0; end;
procedure KlingCoordinateSeriesInvasions(Ship: TShip; Series: Byte); inline; { @0x5EDEC0 }
begin Tced(Pointer(F_KlingCoordinateSeriesInvasions))(Ship, Series); end;
procedure KlingSelectKellerMission(Ship: TShip); inline; begin Tcev(Pointer(F_KlingSelectKellerMission))(Ship); end;
procedure KlingSelectKellerReinforcementMission(Ship: TShip); inline; begin Tcev(Pointer(F_KlingSelectKellerReinforcementMission))(Ship); end;
procedure KlingMoveNearKellerMissionHole(Ship: TShip); inline; begin Tcev(Pointer(F_KlingMoveNearKellerMissionHole))(Ship); end;
procedure OrderJumpHole(Ship: TShip; Hole: Pointer; Absolute: Boolean); inline; { @0x76C7A0 }
begin Tcedc(Pointer(F_OrderJumpHole))(Ship, LongInt(Hole), Ord(Absolute)); end;
{ TShip.OrderFollowShip(Target, Mode: Byte(CL), Flag: Boolean(stack)) @0x76CE94 }
procedure nd_order_follow_ship(ship, target: Pointer; mode: LongInt; flag: LongInt); cdecl; assembler;
asm
  push ebx
  push flag
  mov  eax, ship
  mov  edx, target
  mov  ecx, mode
  mov  ebx, F_nd_order_follow_ship
  call ebx
  pop  ebx
end;
function GalaxyIdToPlanet(Id: LongWord): Pointer; inline; { @0x7A580C, CL=1 }
begin Result := Pointer(Tcedc(Pointer(F_GalaxyIdToPlanet))(Pointer(Galaxy), LongInt(Id), 1)); end;
function GalaxyGetEffectiveDifficultyLevel: LongInt; inline; { @0x7C1794 }
begin Result := Tce(Pointer(F_GalaxyGetEffectiveDifficultyLevel))(Pointer(Galaxy)); end;
function GalaxyTerronToStarTurn: LongInt; inline; begin Result := PLongInt(PtrUInt(Galaxy) + $120)^; end;
function GalaxyTerronWeaponLockTurn: LongInt; inline; begin Result := PLongInt(PtrUInt(Galaxy) + $114)^; end;
function GalaxyBlazerLandingPlanetId: LongWord; inline; begin Result := PLongWord(PtrUInt(Galaxy) + $12C)^; end;
{ Globals.BlazerShip (see Ranger block: BlazerShip is defined there) }

{ ============================================================================
  TTranclucator.NextDay / NextDayLogic support (aTranclucator.pas:412-506),
  disasm of 0x65D2B0 / 0x65D318. Fields (TTranclucator): OwnerShip@+4D8,
  FollowOwner@+4DC, SeekItems@+4DD, AutoArrange@+4DE, StoreOnLanding@+4DF.
  ============================================================================ }
procedure TranclucatorEquipEssentialInventory(Ship: TShip); inline; { @0x65E748 }
begin Tcev(Pointer(F_TranclucatorEquipEssentialInventory))(Ship); end;
function TranclucatorConvertToStoredArtefact(Ship: TShip): Boolean; inline; { @0x65E0D0 }
begin Result := (Tce(Pointer(F_TranclucatorConvertToStoredArtefact))(Ship) and $FF) <> 0; end;
procedure TranclucatorUnloadCargoForPlayerOwner(Ship: TShip); inline; { @0x65DE1C, result unused }
begin Tce(Pointer(F_TranclucatorUnloadCargoForPlayerOwner))(Ship); end;
function TranclucatorTryCollectPreferredFloatingLoot(Ship: TShip; Range: LongInt): Boolean; inline; { @0x65E48C }
begin Result := (Tcedr(Pointer(F_TranclucatorTryCollectPreferredFloatingLoot))(Ship, Range) and $FF) <> 0; end;
function TranclucatorTryLandForStorage(Ship: TShip): Boolean; inline; { @0x65DEE4 }
begin Result := (Tce(Pointer(F_TranclucatorTryLandForStorage))(Ship) and $FF) <> 0; end;
procedure TranclucatorUpdateFreeFlightOrder(Ship: TShip); inline; { @0x65E300 }
begin Tcev(Pointer(F_TranclucatorUpdateFreeFlightOrder))(Ship); end;

{ ============================================================================
  TRuins.NextDay / NextDayLogic support (aRuins.pas:849-1031), disasm of
  0x715FD0 / 0x7160D0. Fields (TRuins): RelocationAge@+554, FlyToStar@+558,
  FlyDate@+55C, ModernizationSponsor@+565.
  ============================================================================ }
function ShipIsDocked(Ship: TShip): Boolean; inline; { @0x752B18 }
begin Result := (Tce(Pointer(F_ShipIsDocked))(Ship) and $FF) <> 0; end;
procedure RuinsReloadWeapons(Ship: TShip); inline; { @0x716FA8 (IDA RareTick) }
begin Tcev(Pointer(F_RuinsReloadWeapons))(Ship); end;
function GalaxyIsStationShopUpdateEnabled: Boolean; inline; { @0x7C2200 }
begin Result := (Tce(Pointer(F_GalaxyIsStationShopUpdateEnabled))(Pointer(Galaxy)) and $FF) <> 0; end;
function GalaxyHasUnresolvedDominatorSeries(Mask: Byte): Boolean; inline; { @0x7BCF04, mask [dsBlazer,dsKeller,dsTerron]=7 }
begin Result := (Tcedr(Pointer(F_GalaxyHasUnresolvedDominatorSeries))(Pointer(Galaxy), Mask) and $FF) <> 0; end;
procedure RuinsApplyInventoryMicroModulesToShopItems(Ship: TShip); inline; { @0x71965C }
begin Tcev(Pointer(F_RuinsApplyInventoryMicroModulesToShopItems))(Ship); end;
function RuinsTryRelocateToPirateStar(Ship: TShip): Boolean; inline; { @0x71945C }
begin Result := (Tce(Pointer(F_RuinsTryRelocateToPirateStar))(Ship) and $FF) <> 0; end;
function RuinsTryStartAbductionCycle(Ship: TShip): Boolean; inline; { @0x71842C }
begin Result := (Tce(Pointer(F_RuinsTryStartAbductionCycle))(Ship) and $FF) <> 0; end;
procedure RuinsTryRepositionInStar(Ship: TShip); inline; { @0x719160 }
begin Tcev(Pointer(F_RuinsTryRepositionInStar))(Ship); end;
{ TStar.GetCachedFactionStrength(Faction) @0x7C5088: EAX=Star, DL=Faction, ST0=Extended }
function StarCachedFactionStrengthX(Star: Pointer; Faction: Byte): Extended; inline;
begin Result := TExtKindFn(Pointer(F_StarCachedFactionStrengthX))(Star, Faction); end;
function RuinsEvaluateLocalForceBalanceX(Ship: TShip): Extended; inline;
begin Result := TExtSelfPtrFn(Pointer(F_RuinsEvaluateLocalForceBalanceX))(Ship, Pointer(PtrUInt(Ship) + $14)); end;
procedure RuinsRegenerateSatelliteOffer(Ship: TShip); inline; { @0x716D90 }
begin Tcev(Pointer(F_RuinsRegenerateSatelliteOffer))(Ship); end;
procedure RuinsRefreshShopInventory(Ship: TShip); inline; { @0x717024 }
begin Tcev(Pointer(F_RuinsRefreshShopInventory))(Ship); end;
procedure RuinsUpdateGoodsMarketState(Ship: TShip); inline; { @0x71C0A8 }
begin Tcev(Pointer(F_RuinsUpdateGoodsMarketState))(Ship); end;
{ aRuins.pas:1017  OrderTeleport(FlyToStar, SelectTeleportArrivalPoint(FlyToStar), 10, True).
  Original call site: `push 10; push 1` (OrderTeleport's two stack args, evaluated
  first), then SelectTeleportArrivalPoint(EAX=Self,EDX=Star,ECX=&Pt; retn 0), then
  OrderTeleport(EAX=Self,EDX=Star,ECX=&Pt,[stack Speed,Absolute]; retn 8). }
procedure RuinsSelectTeleportArrivalPoint(Ship, Star, Pt: Pointer); inline; { @0x71A310 }
begin Tcedc(Pointer(F_TRuins_SelectTeleportArrivalPoint))(Ship, LongInt(Star), LongInt(Pt)); end;
procedure nd_order_teleport(ship, star, pt: Pointer; speed, absolute: LongInt); cdecl; assembler;
asm
  push ebx
  push speed
  push absolute
  mov  eax, ship
  mov  edx, star
  mov  ecx, pt
  mov  ebx, F_TShip_OrderTeleport
  call ebx
  pop  ebx
end;

{ TGalaxy.ComputeScaledMiniMoney(OwnerId) @0x7BD3CC (was "GalaxyMoney_Tiny").
  EAX=Galaxy instance, DL=OwnerId(Byte). }
function ComputeScaledMiniMoney(OwnerId: Byte): LongInt; inline;
begin Result := Tcedr(Pointer(F_ComputeScaledMiniMoney))(Pointer(Galaxy), OwnerId); end;

{ RndOut01(&State): NextRandomUnitFloat -- Extended result, no double-rounding }
function NextRandomUnitFloatX(var Seed: Cardinal): Extended; inline;
begin Result := Trndx(Pointer(F_NextRandomUnitFloat))(@Seed); end;

{ System.Random(N) of the ENGINE's Delphi RTL (@RandInt): EAX=N -> EAX. FPC's own
  Random would drive a different generator. }
function EngineRandom(N: LongInt): LongInt; inline;
begin Result := Tce(Pointer(F_EngineRandom))(Pointer(N)); end;

{ NextRandomFloatRange(Min,Max,State): EAX=&State,[stack: Min,Max doubles,
  chronological] callee ret 16 -> ST0. }
function nd_rand_float_range(state: Pointer; minV, maxV: Double): Double; cdecl; assembler;
asm
  push  ebx
  push dword ptr [minV+4]
  push dword ptr [minV]
  push dword ptr [maxV+4]
  push dword ptr [maxV]
  mov  eax, state
  mov  ebx, F_nd_rand_float_range
  call ebx
  pop   ebx
end;

{ TShip.ApplyArtefactUseDegradation(Amount:Double): EAX=Ship,[stack: double] ret 8 }
procedure nd_artefact_use_degradation(ship: Pointer; amount: Double); cdecl; assembler;
asm
  push  ebx
  push dword ptr [amount+4]
  push dword ptr [amount]
  mov  eax, ship
  mov  ebx, F_nd_artefact_use_degradation
  call ebx
  pop   ebx
end;

{ AddOrUpdatePlayerBubble(Kind,Turn,Text,Text2) @0x52D520: AL=Kind,EDX=Turn,
  ECX=Text,[stack]=Text2, ret 4 -> EAX=bubble (TMessagePlayer). }
function nd_post_bubble(kind: Byte; turn: LongInt; text, text2: Pointer): Pointer; cdecl; assembler;
asm
  push  ebx
  push text2
  xor  eax, eax
  mov  al, kind
  mov  edx, turn
  mov  ecx, text
  mov  ebx, F_nd_post_bubble
  call ebx
  pop   ebx
end;

function AddOrUpdatePlayerBubble(Kind: Byte; Turn: LongInt; const Text, Text2: WideString): Pointer;
begin Result := nd_post_bubble(Kind, Turn, Pointer(Text), Pointer(Text2)); end;

{ LocalizedText(Path): EAX=Path(BSTR),EDX=&Result }
procedure nd_localized_text(path: Pointer; resultAddr: Pointer); cdecl; assembler;
asm
  push  ebx
  mov  eax, path
  mov  edx, resultAddr
  mov  ebx, F_nd_localized_text
  call ebx
  pop   ebx
end;

function LocalizedText(const Path: WideString): WideString;
begin
  Result := '';
  nd_localized_text(Pointer(Path), @Result);
end;

{ FormatText1(Text,ColorTag,Token,Replacement): EAX=Text,EDX=ColorTag,ECX=Token,
  [stack chronological: Replacement, &Result] ret 8 }
procedure nd_format_text1(text, colorTag, token, replacement, resultAddr: Pointer); cdecl; assembler;
asm
  push  ebx
  push replacement
  push resultAddr
  mov  eax, text
  mov  edx, colorTag
  mov  ecx, token
  mov  ebx, F_nd_format_text1
  call ebx
  pop   ebx
end;

function FormatText1(const Text, ColorTag, Token, Replacement: WideString): WideString;
begin
  Result := '';
  nd_format_text1(Pointer(Text), Pointer(ColorTag), Pointer(Token), Pointer(Replacement), @Result);
end;

function Ext01: Extended; inline;  begin Result := PExtended(@Ext01Bytes)^; end;
function Ext03: Extended; inline;  begin Result := PExtended(@Ext03Bytes)^; end;
function Ext08: Extended; inline;  begin Result := PExtended(@Ext08Bytes)^; end;
function Ext066: Extended; inline; begin Result := PExtended(@Ext066Bytes)^; end;

{ ---- aConst integers reached through pointer slots (double deref) ---------- }
function WearMassMin: LongInt; inline;        begin Result := PLongInt(PPointer(Pointer(G_WearMassMin))^)^; end;
function WearMassMax: LongInt; inline;        begin Result := PLongInt(PPointer(Pointer(G_WearMassMax))^)^; end;
function FuelArtefactBase: LongInt; inline;   begin Result := PLongInt(PPointer(Pointer(G_FuelArtefactBase))^)^; end;
function FuelArtefactBoost: LongInt; inline;  begin Result := PLongInt(PPointer(Pointer(G_FuelArtefactBoost))^)^; end;
function EngineArtefactBase: LongInt; inline; begin Result := PLongInt(PPointer(Pointer(G_EngineArtefactBase))^)^; end;
function EngineArtefactBoost: LongInt; inline;begin Result := PLongInt(PPointer(Pointer(G_EngineArtefactBoost))^)^; end;
{ aConst.ProgramDuration: slot @0x883908 holds the ARRAY base (single deref) }
function ProgramDuration(Id: LongInt): LongInt; inline;
begin Result := PLongInt(PtrUInt(PPointer(Pointer(G_ProgramDuration))^) + PtrUInt(Id) * 4)^; end;
{ GalaxyDifficultyTuning[Level].DifficultyFactor34: table base in slot @0x8837EC,
  record stride 56, field @+52 (Single) }
function DifficultyFactor34(Level: Byte): Single; inline;
begin Result := PSingle(PtrUInt(PPointer(Pointer(G_DifficultyFactor34))^) + PtrUInt(Level) * 56 + 52)^; end;
{ Globals.ScriptTemplates: slot @0x883AE4 -> variable -> TList }
function ScriptTemplates: TEngineList; inline;
begin Result := TEngineList(PPointer(PPointer(Pointer(G_ScriptTemplates))^)^); end;

function TStarClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TStar))^; end;

{ ---- engine item field accessors (TEquipment engine/fuel-tank layout) ------ }
function ItemOutputPercent(Item: Pointer): PByte; inline;   begin Result := PByte(PtrUInt(Item) + $69); end;
function ItemBrokenFlag(Item: Pointer): PByte; inline;      begin Result := PByte(PtrUInt(Item) + $48); end;
function ItemConditionPercent(Item: Pointer): PDouble; inline; begin Result := PDouble(PtrUInt(Item) + $40); end;
function FuelTankFuel(Item: Pointer): PLongInt; inline;     begin Result := PLongInt(PtrUInt(Item) + $64); end;
function FuelTankCapacity(Item: Pointer): PByte; inline;    begin Result := PByte(PtrUInt(Item) + $68); end;

{ ---- free procedures / script-side objects used by TGalaxy.NextDay ---------- }
procedure CheckPlatformModules;                begin Tcev0(Pointer(F_CheckPlatformModules))(); end;
procedure CheckMemoryUsage;                    begin Tcev0(Pointer(F_CheckMemoryUsage))(); end;
procedure GroupNextDay(Group: Pointer);        begin Tcev(Pointer(F_GroupNextDay))(Group); end;
procedure ScriptRunTurnCode(Script: Pointer);  begin Tcev(Pointer(F_ScriptRunTurnCode))(Script); end;
function EtherIdsGetCount(Ether: Pointer): LongInt; begin Result := Tce(Pointer(F_EtherIdsGetCount))(Ether); end;
procedure EtherIdsGetTextAt(Ether: Pointer; Index: LongInt; var Text: WideString);
begin Tcedcv(Pointer(F_EtherIdsGetTextAt))(Ether, Index, LongInt(@Text)); end;
function FindPlayerBubbleByKey(const Key: WideString; SkipLock: Boolean): Pointer;
begin Result := Pointer(Tcedr(Pointer(F_FindPlayerBubbleByKey))(Pointer(Key), Ord(SkipLock))); end;
procedure PlayerRebuildEquipmentCache(Player: Pointer); begin Tcev(Pointer(F_TPlayer_DailyUpdate))(Player); end;

{ ============================================================================
  trampoline bodies  (each = one Delphi-register call to the engine)
  ============================================================================ }
function TEngineList.GetCount: LongInt;              begin Result := PLongInt(PtrUInt(Self) + 8)^; end;
function TEngineList.Get(i: LongInt): Pointer;       begin Result := PPointer(PtrUInt(PPointer(PtrUInt(Self) + 4)^) + PtrUInt(i) * 4)^; end;
procedure TEngineList.Put(i: LongInt; Item: Pointer); begin PPointer(PtrUInt(PPointer(PtrUInt(Self) + 4)^) + PtrUInt(i) * 4)^ := Item; end;
function TEngineList.IndexOf(Item: Pointer): LongInt;
var entry: PPointer; i, itemCount: LongInt;
begin
  { Stock TList.IndexOf compares pointers from the beginning of the list.
    A detoured method still owns the lookup. }
  if (F_TEngineList_IndexOf <> 0) and (PLongWord(F_TEngineList_IndexOf)^ <> $EBC93353) then
    Exit(Tcedr(Pointer(F_TEngineList_IndexOf))(Self, LongInt(Item)));
  itemCount := GetCount;
  entry := PPointer(PPointer(PtrUInt(Self) + 4)^);
  for i := 0 to itemCount - 1 do
  begin
    if entry^ = Item then Exit(i);
    Inc(entry);
  end;
  Result := -1;
end;
procedure TEngineList.Add(Item: Pointer);            begin Tced(Pointer(F_TEngineList_Add))(Self, LongInt(Item)); end;
procedure TEngineList.Delete(i: LongInt);            begin Tced(Pointer(F_TEngineList_Delete))(Self, i); end;
procedure TEngineList.Clear;                          begin VCall(Self, 8); end;
procedure TEngineList.Insert(i: LongInt; Item: Pointer); begin Tcedc(Pointer(F_TEngineList_Insert))(Self, i, LongInt(Item)); end;

function TShip.GetHull: THull;                       begin Result := THull(Tce(Pointer(F_TShip_GetHull))(Self)); end;
function TShip.RepairHullAtLocation: Boolean;        begin Result := (Tce(Pointer(F_TShip_RepairHullAtLocation))(Self) and $FF) <> 0; end;
procedure TShip.OrderTakeoff;                        begin Tcev(Pointer(F_TShip_OrderTakeoff))(Self); end;
procedure TShip.BuyEquipmentAtLocation(GoodsToo: Boolean); begin Tced(Pointer(F_TShip_BuyEquipmentAtLocation))(Self, Ord(GoodsToo)); end;
procedure TShip.RefreshDerivedStats(Full: Boolean);  begin Tced(Pointer(F_TShip_RefreshDerivedStats))(Self, Ord(Full)); end;
procedure TShip.SetMoney(NewMoney: LongInt);         begin Tced(Pointer(F_TShip_SetMoney))(Self, NewMoney); end;
procedure TShip.RestoreEssentialEquipment;           begin Tcev(Pointer(F_TShip_RestoreEssentialEquipment))(Self); end;
procedure TShip.GenerateExtraWeapon;                 begin Tcev(Pointer(F_TShip_GenerateExtraWeapon))(Self); end;
procedure TShip.ImproveRandomEquipment(Full: Boolean); begin Tced(Pointer(F_TShip_ImproveRandomEquipment))(Self, Ord(Full)); end;
procedure TShip.GainExperience(Amount, Kind: LongInt); begin Tcedc(Pointer(F_TShip_GainExperience))(Self, Amount, Kind); end;
function TShip.IsInPrison: Boolean;                  begin Result := (Tce(Pointer(F_TShip_IsInPrison))(Self) and $FF) <> 0; end;
procedure TShip.TrainSkillsAutomatically;            begin Tcev(Pointer(F_TShip_TrainSkillsAutomatically))(Self); end;
procedure TShip.RefreshCurrentStanding;              begin VCall(Self, $C4); end;

function TStar.CountEligibleRangersInSpace: LongInt; begin Result := Tce(Pointer(F_TStar_CountEligibleRangersInSpace))(Self); end;
function TStar.CountPirateForces(Activ: Boolean; out Strength: Extended;
  CalcClan, CalcIndependent: Boolean): LongInt;
begin Result := CntPow(Self, Ord(Activ), @Strength, Ord(CalcClan), Ord(CalcIndependent)); end;
procedure TStar.RefreshMovementStepParameters;       begin Tcev(Pointer(F_TStar_RefreshMovementStepParameters))(Self); end;
procedure TStar.TryGenerateSystemNews;               begin Tcev(Pointer(F_TStar_TryGenerateSystemNews))(Self); end;
function TStar.ProcessItemScripts(TurnPhase: LongInt): LongInt;
begin Result := Tcedr(Pointer(F_TStar_ProcessItemScripts))(Self, TurnPhase); end;
procedure TStar.AvoidShipPathCollisions;             begin Tcev(Pointer(F_TStar_AvoidShipPathCollisions))(Self); end;
function TStar.ComputeMapDiameter: LongInt;          begin Result := Tce(Pointer(F_TStar_ComputeMapDiameter))(Self); end;
procedure TStar.MarkConnectedCombatEvents(Events, Item: Pointer; Group: LongInt);
begin nd_MarkConnectedCombatEvents(Self, Events, Item, Group); end;
procedure TStar.ClearItemReferences(Item: Pointer);
begin Tcedr(Pointer(F_TStar_ClearItemReferences))(Self, LongInt(Item)); end;
function TStar.DropMinerals(Quantity: LongInt; const Position: TVec2; Seed: LongWord): LongInt;
begin Result := nd_DropMinerals(Self, Quantity, @Position, Seed); end;
procedure TStar.ClearTargetReferences(Asteroid: Pointer);
begin Tcedr(Pointer(F_TStar_ClearTargetReferences))(Self, LongInt(Asteroid)); end;

procedure TStar.ProcessPlayerAsteroidKill(MineralValue: LongInt; const Position: TVec2; AsteroidId: LongWord);
begin nd_ProcessPlayerAsteroidKill(Self, MineralValue, @Position, AsteroidId); end;

procedure TShip.OrderNone(Silent: Boolean);          begin Tced(Pointer(F_TShip_OrderNone))(Self, Ord(Silent)); end;
procedure TShip.OpenKellerMissionHole;               begin Tcev(Pointer(F_TShip_OpenKellerMissionHole))(Self); end;
function TShip.IsOutsideStarSpace: Boolean;          begin Result := (Tce(Pointer(F_TShip_IsOutsideStarSpace))(Self) and $FF) <> 0; end;
function TShip.GetAttackMultiplier: LongInt;         begin Result := Tce(Pointer(F_TShip_GetAttackMultiplier))(Self); end;
function TShip.InNormalSpace: Boolean;               begin Result := (Tce(Pointer(F_TShip_InNormalSpace))(Self) and $FF) <> 0; end;
function TShip.IsHullDestroyed: Boolean;             begin Result := (Tce(Pointer(F_TShip_IsHullDestroyed))(Self) and $FF) <> 0; end;
function TShip.IsHealthEffectActive(Kind: LongInt): Boolean;
begin Result := (Tcedr(Pointer(F_TShip_IsHealthEffectActive))(Self, Kind) and $FF) <> 0; end;
procedure TShip.ApplyItemDegradation(Item: Pointer; Kind: Byte; Amount: Double);
begin nd_ApplyItemDegradation(Self, Item, Kind, Amount); end;
procedure TShip.BuildOrderMovementPath(StepCount: LongInt); begin Tced(Pointer(F_TShip_BuildOrderMovementPath))(Self, StepCount); end;
procedure TShip.ClearMovementPath;                   begin Tcev(Pointer(F_TShip_ClearMovementPath))(Self); end;
function TShip.GetEffectiveFollowMode: LongInt;      begin Result := Tce(Pointer(F_TShip_GetEffectiveFollowMode))(Self) and $FF; end;
function TShip.CalculateFollowRadius: LongInt;       begin Result := Tce(Pointer(F_TShip_CalculateFollowRadius))(Self); end;
function TShip.IsOnPlanet: Boolean;                  begin Result := (Tce(Pointer(F_TShip_IsOnPlanet))(Self) and $FF) <> 0; end;
function TShip.IsDockedToShip: Boolean;              begin Result := (Tce(Pointer(F_TShip_IsDockedToShip))(Self) and $FF) <> 0; end;
function TShip.IsItemInPickupRange(Item: Pointer): Boolean;
begin Result := (Tcedr(Pointer(F_TShip_IsItemInPickupRange))(Self, LongInt(Item)) and $FF) <> 0; end;
function TShip.CanFollowOwnerInCurrentStar: Boolean;
begin Result := (Tce(Pointer(F_TShip_CanFollowOwnerInCurrentStar))(Self) and $FF) <> 0; end;
procedure TShip.RebuildMovePath;                     begin Tcev(Pointer(F_TShip_RebuildMovePath))(Self); end;
procedure TShip.AppendTurningPath(const P: TVec2; Absolute: Boolean; ASpeed: LongInt);
begin nd_AppendTurningPath(Self, @P, Ord(Absolute), ASpeed); end;
procedure TShip.AppendHyperspaceTransitionPath(Progress: Single);
begin nd_AppendHyperspaceTransitionPath(Self, Progress); end;
function TShip.GetRadar: Pointer;                    begin Result := Pointer(Tce(Pointer(F_TShip_GetRadar))(Self)); end;
function TShip.IsEquipmentUsable(Item: Pointer): Boolean;
begin Result := (Tcedr(Pointer(F_TShip_IsEquipmentUsable))(Self, LongInt(Item)) and $FF) <> 0; end;
function TShip.GetRadarRange: LongInt;               begin Result := Tce(Pointer(F_TShip_GetRadarRange))(Self); end;
{ Stage 13 of the TStar port: through the plugin's hook when RepelOptimized=1
  (same route as the engine's patched site 0x7C88BD), else the engine original. }
procedure TShip.RepelFollowingShips;
begin
  if Assigned(RepelFollowingShipsHook) then RepelFollowingShipsHook(Self)
  else Tcev(Pointer(ADDR_TShip_RepelFollowingShips))(Self);
end;
procedure TShip.LaunchInterceptors;                  begin Tcev(Pointer(F_TShip_LaunchInterceptors))(Self); end;
function TShip.GetEngine: Pointer;                   begin Result := Pointer(Tce(Pointer(F_TShip_GetEngine))(Self)); end;
function TShip.GetSlotCount(SlotKind: Byte): LongInt;
begin Result := Tcedr(Pointer(F_TShip_GetSlotCount))(Self, SlotKind); end;
procedure TShip.ApplyAfterburnerItemDegradation;     begin Tcev(Pointer(F_TShip_ApplyAfterburnerItemDegradation))(Self); end;
procedure TShip.PrepareTurnMovement(StepIndex: LongInt; RecordFilm: Boolean);
begin nd_call_cl_edx(Self, Ord(RecordFilm), StepIndex, Pointer(F_TShip_PrepareTurnMovement)); end;
function TShip.GetCargoHook: Pointer;                begin Result := Pointer(Tce(Pointer(F_TShip_GetCargoHook))(Self)); end;
procedure TShip.ClearPickupTargets;                  begin Tcev(Pointer(F_TShip_ClearPickupTargets))(Self); end;
function TShip.ScriptItemsAct(ActionType: Byte; Item, Missile: Pointer; Arg4: LongInt): LongInt;
begin Result := nd_ScriptItemsAct(Self, ActionType, Item, Missile, Arg4); end;

function TGalaxy.CountFactionStars(Faction: LongInt): LongInt;    begin Result := Tcedr(Pointer(F_TGalaxy_CountFactionStars))(Self, Faction); end;
function TGalaxy.GetExtraRangerCount: LongInt;                    begin Result := Tce(Pointer(F_TGalaxy_GetExtraRangerCount))(Self); end;
function TGalaxy.CountEligibleRangers: LongInt;                   begin Result := Tce(Pointer(F_TGalaxy_CountEligibleRangers))(Self); end;
function TGalaxy.GetFactionControlPercent(Faction: LongInt): LongInt; begin Result := Tcedr(Pointer(F_TGalaxy_GetFactionControlPercent))(Self, Faction) and $FF; end;
function TGalaxy.GetCoalitionToPirateSystemRatio: Double;         begin Result := Tgalf(Pointer(F_TGalaxy_GetCoalitionToPirateSystemRatio))(Self); end;
function TGalaxy.FindHoleInStarByKind(Star: TStar; HoleKind: LongInt): Pointer;
begin Result := Pointer(Tcedc(Pointer(F_TGalaxy_FindHoleInStarByKind))(Self, LongInt(Star), HoleKind)); end;

function TPlanet.CalculateBasePopulation: LongInt;   begin Result := Tce(Pointer(F_TPlanet_CalculateBasePopulation))(Self); end;
procedure TPlanet.TryTriggerEconomicEvent;           begin Tcev(Pointer(F_TPlanet_TryTriggerEconomicEvent))(Self); end;
procedure TPlanet.UpdateMarketState;                 begin Tcev(Pointer(F_TPlanet_UpdateMarketState))(Self); end;
procedure TPlanet.AdvanceInventionProgress;          begin Tcev(Pointer(F_TPlanet_AdvanceInventionProgress))(Self); end;
procedure TPlanet.RefreshEquipmentShopInventory;     begin Tcev(Pointer(F_TPlanet_RefreshEquipmentShopInventory))(Self); end;
function TPlanet.BuyRanger(MoneyPercent: LongInt): Pointer;   begin Result := Pointer(Tcedr(Pointer(F_TPlanet_BuyRanger))(Self, MoneyPercent)); end;
function TPlanet.SpawnTransport(Kind, MoneyPercent: LongInt): Pointer; begin Result := Pointer(Tcedc(Pointer(F_TPlanet_SpawnTransport))(Self, Kind, MoneyPercent)); end;
function TPlanet.BuyPirate(MoneyPercent: LongInt): Pointer;   begin Result := Pointer(Tcedr(Pointer(F_TPlanet_BuyPirate))(Self, MoneyPercent)); end;
function TPlanet.BuyWarrior(MoneyPercent: LongInt): Pointer;  begin Result := Pointer(Tcedr(Pointer(F_TPlanet_BuyWarrior))(Self, MoneyPercent)); end;
function TPlanet.BuyFlagship(MoneyPercent: LongInt): Pointer; begin Result := Pointer(Tcedr(Pointer(F_TPlanet_BuyFlagship))(Self, MoneyPercent)); end;
function TPlanet.HasHostileShipsInSystem: Boolean;   begin Result := (Tce(Pointer(F_TPlanet_HasHostileShipsInSystem))(Self) and $FF) <> 0; end;
function TPlanet.TrySpawnDominator: Pointer;         begin Result := Pointer(Tce(Pointer(F_TPlanet_TrySpawnDominator))(Self)); end;
procedure TPlanet.ChangeRelationToRanger(Ranger: Pointer; Amount: LongInt); begin Tcedc(Pointer(F_TPlanet_ChangeRelationToRanger))(Self, LongInt(Ranger), Amount); end;
procedure TPlanet.TryDispatchPirateAttacks;          begin Tcev(Pointer(F_TPlanet_TryDispatchPirateAttacks))(Self); end;
procedure TPlanet.TrySpawnPirateBaseRaid;            begin Tcev(Pointer(F_TPlanet_TrySpawnPirateBaseRaid))(Self); end;
function TPlanet.TryResetSurfaceLootAfterLongAbsence: Boolean; begin Result := (Tce(Pointer(F_TPlanet_TryResetSurfaceLootAfterLongAbsence))(Self) and $FF) <> 0; end;
procedure TPlanet.PredictPosition(StepsAhead: LongInt; out Pos: TVec2);
begin Tcedc(Pointer(F_TPlanet_PredictPosition))(Self, StepsAhead, LongInt(@Pos)); end;
procedure TPlanet.GetPosition(out Pos: TVec2);
begin Tcedr(Pointer(F_TPlanet_GetPosition))(Self, LongInt(@Pos)); end;
procedure TPlanet.InitializeFilmState(StepIndex: LongInt; RecordFilm: Boolean);
begin nd_call_cl_edx(Self, Ord(RecordFilm), StepIndex, Pointer(F_TPlanet_InitializeFilmState)); end;

{ ---- TShip method trampolines --------------------------------------------- }
procedure TShip.CancelInvalidTravelOrder;       begin Tcev(Pointer(F_TShip_CancelInvalidTravelOrder))(Self); end;
procedure TShip.ClearCombatStatusEffects;       begin Tcev(Pointer(F_TShip_ClearCombatStatusEffects))(Self); end;
procedure TShip.ClearRecentlyDroppedItems;      begin Tcev(Pointer(F_TShip_ClearRecentlyDroppedItems))(Self); end;
procedure TShip.RefreshTechKnowledgeAtLocation; begin Tcev(Pointer(F_TShip_RefreshTechKnowledgeAtLocation))(Self); end;
procedure TShip.SimulateNpcHealthEffects;       begin Tcev(Pointer(F_TShip_SimulateNpcHealthEffects))(Self); end;
procedure TShip.AutoEquipInventory;             begin Tcev(Pointer(F_TShip_AutoEquipInventory))(Self); end;
procedure TShip.AutoEquipArtefacts;             begin Tcev(Pointer(F_TShip_AutoEquipArtefacts))(Self); end;
procedure TShip.DropCargoUntilNotOverloaded;    begin Tcev(Pointer(F_TShip_DropCargoUntilNotOverloaded))(Self); end;
procedure TShip.ReloadWeaponAmmo;               begin Tcev(Pointer(F_TShip_ReloadWeaponAmmo))(Self); end;
procedure TShip.ApplyRepairDroidHealing;        begin Tcev(Pointer(F_TShip_ApplyRepairDroidHealing))(Self); end;
function TShip.GetHullEnergyRegeneration: LongInt; begin Result := Tce(Pointer(F_TShip_GetHullEnergyRegeneration))(Self); end;
procedure TShip.ProcessBrokenFuelTankLeak;      begin Tcev(Pointer(F_TShip_ProcessBrokenFuelTankLeak))(Self); end;
function TShip.GetFuelTanks: Pointer;           begin Result := Pointer(Tce(Pointer(F_TShip_GetFuelTanks))(Self)); end;
procedure TShip.ApplyNanoArtefactRepair;        begin Tcev(Pointer(F_TShip_ApplyNanoArtefactRepair))(Self); end;
function TShip.GetScanner: Pointer;             begin Result := Pointer(Tce(Pointer(F_TShip_GetScanner))(Self)); end;
function TShip.GetDefGenerator: Pointer;        begin Result := Pointer(Tce(Pointer(F_TShip_GetDefGenerator))(Self)); end;
function TShip.CalculateMass: LongInt;          begin Result := Tce(Pointer(F_TShip_CalculateMass))(Self); end;
function TShip.GetFuelLimitedJumpRange: LongInt; begin Result := Tce(Pointer(F_TShip_GetFuelLimitedJumpRange))(Self); end;
procedure TShip.OrderMove(Destination: Pointer; Absolute: Boolean);
begin Tcedc(Pointer(F_TShip_OrderMove))(Self, LongInt(Destination), Ord(Absolute)); end;
procedure TShip.ApplyArtefactUseDegradation(Amount: Double); begin nd_artefact_use_degradation(Self, Amount); end;
procedure TShip.SynchronizeDockedLocation;      begin Tcev(Pointer(F_TShip_SynchronizeDockedLocation))(Self); end;
function TShip.EstimateOrderTravelTurns: LongInt; begin Result := Tce(Pointer(F_TShip_EstimateOrderTravelTurns))(Self); end;
procedure TShip.DecayCombatStatusEffects;       begin Tcev(Pointer(F_TShip_DecayCombatStatusEffects))(Self); end;
procedure TShip.UpdateSpeedTrackingMetrics;     begin Tcev(Pointer(F_TShip_UpdateSpeedTrackingMetrics))(Self); end;
function TShip.HasScriptControl: Boolean;       begin Result := (Tce(Pointer(F_TShip_HasScriptControl))(Self) and $FF) <> 0; end;
function TShip.CanBoostArtefact(Kind: Byte; Item: Pointer; Flag: Boolean): Boolean;
begin Result := (nd_can_boost_artefact(Self, Kind, Item, Ord(Flag)) and $FF) <> 0; end;
function TShip.CountActiveArtefacts(Kind: Byte): LongInt; begin Result := ShipCountActiveArtefacts(Self, Kind); end;
function TShip.GetRelationLevelToShip(Other: Pointer): LongInt; begin Result := ShipGetRelationLevelToShip(Self, Other); end;
function TShip.GetHullIntegrityPercent: LongInt; begin Result := Tce(Pointer(F_TShip_GetHullIntegrityPercent))(Self) and $FF; end;
function TShip.HasCargoGoods: Boolean;           begin Result := (Tce(Pointer(F_TShip_HasCargoGoods))(Self) and $FF) <> 0; end;
function TShip.JettisonCargoGoodsTowardTargetValue(TargetValue: LongInt): Boolean;
begin Result := (Tcedr(Pointer(F_TShip_JettisonCargoGoodsTowardTargetValue))(Self, TargetValue) and $FF) <> 0; end;

function TGalaxy.GetCoalitionToPirateSystemRatioX: Extended; begin Result := Tgalfx(Pointer(F_TGalaxy_GetCoalitionToPirateSystemRatio))(Self); end;
function TGalaxy.GetTurnsBetweenLiberationGroups: LongInt;  begin Result := Tce(Pointer(F_TGalaxy_GetTurnsBetweenLiberationGroups))(Self); end;
procedure TGalaxy.TryCreateLiberationGroup;                 begin Tcev(Pointer(F_TGalaxy_TryCreateLiberationGroup))(Self); end;
procedure TGalaxy.ProcessStationSpawning;                   begin Tcev(Pointer(F_TGalaxy_ProcessStationSpawning))(Self); end;
procedure TGalaxy.UpdateConstellationMilitaryStats;         begin Tcev(Pointer(F_TGalaxy_UpdateConstellationMilitaryStats))(Self); end;
procedure TGalaxy.ComputeGlobalGoodsPriceBands;             begin Tcev(Pointer(F_TGalaxy_ComputeGlobalGoodsPriceBands))(Self); end;
procedure TGalaxy.ComputeRangerSpawnQuotas;                 begin Tcev(Pointer(F_TGalaxy_ComputeRangerSpawnQuotas))(Self); end;
procedure TGalaxy.ApplyWingmanLeadershipPenalty;            begin Tcev(Pointer(F_TGalaxy_ApplyWingmanLeadershipPenalty))(Self); end;
procedure TGalaxy.PruneExpiredGalaxyEvents;                 begin Tcev(Pointer(F_TGalaxy_PruneExpiredGalaxyEvents))(Self); end;
procedure TGalaxy.RefreshTechLevel;                         begin Tcev(Pointer(F_TGalaxy_RefreshTechLevel))(Self); end;
procedure TGalaxy.TryDispatchMilitaryBaseToEnemyStar;       begin Tcev(Pointer(F_TGalaxy_TryDispatchMilitaryBaseToEnemyStar))(Self); end;
procedure TGalaxy.RefreshRangerWealthStats;                 begin Tcev(Pointer(F_TGalaxy_RefreshRangerWealthStats))(Self); end;
procedure TGalaxy.RefreshRangerStrengthStats;               begin Tcev(Pointer(F_TGalaxy_RefreshRangerStrengthStats))(Self); end;
procedure TGalaxy.RefreshRangerRatingPlaces;                begin Tcev(Pointer(F_TGalaxy_RefreshRangerRatingPlaces))(Self); end;
procedure TGalaxy.PrunePlanetNews;                          begin Tcev(Pointer(F_TGalaxy_PrunePlanetNews))(Self); end;

end.
