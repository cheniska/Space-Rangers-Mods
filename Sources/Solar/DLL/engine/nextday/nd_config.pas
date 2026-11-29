unit nd_config;
{ ============================================================================
  nd_config -- run-time configuration of the NextDay ports from Lang DLLSettings.NextDay (vanilla by default: an absent
  key = off). Keys (0/1 unless noted): Planet Star Galaxy Ship Player ShipSubclasses RepelOptimized(0/1/3) RepelCull(0/1/2) RepelRandom(0/1/2)
  StatBonusFast(0..3) StarOptimized DayProfile Timing GameLog ExceptionTrace TransitDiag Sampler SamplerIntervalMs
  SamplerReportDays SamplerTarget (0 turn thread / 1 DrawFrame thread) and the per-fast-path modes
  (0 original / 1 fast / 2 verify). Re-read when the Lang root pointer
  changes and once per game day. Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, sol_lang, nd_syms, nd_core, nd_log;

const
  ND_LANG = 'DLLSettings.NextDay.';

type
  THookKind = (hkPlanet, hkStar, hkGalaxy, hkShip, hkPlayer, hkShipSub, hkRepel);

var
  gTiming: Boolean = False;
  gExcTrace: Boolean = True;
  gRepelMode: LongInt = 1;        { RepelOptimized: 1 = lazy-speed copy, 3 = original through the hook }
  gRepelCullMode: LongInt = 0;    { RepelCull: 0 off, 1 skip distant pairs, 2 verify while keeping full calculation }
  gRepelRandomMode: LongInt = 0;  { RepelRandom: 0 original, 1 defer unused seeded draws, 2 verify }

function NdInt(root: Pointer; const key: WideString; def: LongInt): LongInt;
procedure NdRefresh;

var
  gOn: array[THookKind] of Boolean;
  gStatOn: Boolean = False;
  gCfgRoot: Pointer = nil;
  gCfgInit: Boolean = False;
  gTransitDiag: Boolean = False;
  gSampOn: Boolean = False;
  gSampTarget: LongInt = 0;         { 0 calculation thread, 1 map DrawFrame thread }
  gAbTest: Boolean = False;
  gPirNameMode: LongInt = 0;            { Lang PirateNameFast: 0 original, 1 fast, 2 verify }
  gPirNameVerified: LongInt = 0;
  gPirNameMismatches: LongInt = 0;
  gAstMode: LongInt = 0;               { Lang AsteroidScanFast: 0 original, 1 fast, 2 verify }
  gAstVerified: LongInt = 0;
  gAstMismatches: LongInt = 0;
  gPosMode: LongInt = 0;               { Lang PlanetPosCache: 0 original, 1 fast, 2 verify }
  gPosVerified: LongInt = 0;
  gPosMismatches: LongInt = 0;
  gPosHits: LongInt = 0;
  gPosMisses: LongInt = 0;
  gEffMode: LongInt = 0;               { Lang EvalEffOnce: 0 original, 1 fast, 2 verify }
  gEffVerified: LongInt = 0;
  gEffMismatches: LongInt = 0;
  gSklMode: LongInt = 0;               { Lang SkillLevelFast: 0 original, 1 fast, 2 verify }
  gSklVerified: LongInt = 0;
  gSklMismatches: LongInt = 0;
  gSklTramp: Pointer = nil;
  gFrdMode: LongInt = 0;               { Lang FollowRadiusFast: 0 original, 1 fast, 2 verify }
  gFrdTramp: Pointer = nil;
  gTrwMode: LongInt = 0;               { Lang RecruitWingmanFast: 0 original, 1 fast, 2 verify }
  gTrwTramp: Pointer = nil;
  gTrwCalls, gTrwSkipped, gTrwMismatches: LongInt;
  gFrdHits, gFrdVerified, gFrdMismatches: LongInt;
  gFrdTab: array[0..1023] of record S, V, C: LongWord; end;
  gAeqMode: LongInt = 0;               { Lang AutoEquipDiag=1: observe AutoEquipInventory, behaviour unchanged }
  gAeqTramp: Pointer = nil;
  gAeqCalls, gAeqNoop, gAeqSame, gAeqSameNoop, gAeqSameChg: LongInt;
  gAeqCyc: Int64;
  gEvcMode: LongInt = 0;               { Lang EvalItemDiag=1: classify TShip.EvaluateItem calls (needs DayProfile=1) }
  gEvcTramp: Pointer = nil;
  gEvsMode: LongInt = 0;               { Lang EvalItemSkip: 0 original, 1 skip, 2 verify (state bytes unchanged) }
  gEvsHits, gEvsChaotic, gEvsBig, gEvsMismatches: LongInt;
  gEvcCnt: array[0..7] of Int64;
  gEvcCyc: array[0..7] of Int64;
  gEvcCallers: array[0..15] of record Addr: LongWord; Cnt: Int64; Cyc: Int64; end;
  gAeqTab: array[0..4095] of record Ship: Pointer; Hash: LongWord; end;
  gAeqCallers: array[0..31] of record Addr: LongWord; Calls, Noop, Same, SameNoop: LongInt; Cyc: Int64; end;
  gDomFlee: Boolean = False;         { Lang DominionFleeDominators=1: a CB sitting in a Dominator-controlled star relocates to the nearest free pirate star }
  gSampMs: LongInt = 1;
  gSampDays: LongInt = 50;
{ StarDigest output (kr_engine.gDigestWrite): per-run file star_digest_<port|orig>.log,
  truncated on the first write of the process. With -dSCOV also dumps the
  TStar.NextDay-port branch coverage (star_cov.txt: '0'/'1' per scov_map id). }
var gDigFirst: Boolean = True;

procedure DigestWriteCb(P: PAnsiChar; N: LongInt; Final: Boolean);
procedure NdReadLang(root: Pointer);

implementation

uses nd_statbonus, nd_star_digest;

function NdInt(root: Pointer; const key: WideString; def: LongInt): LongInt;
begin
  Result := LangGetInt(ND_LANG + key, def);   { root is the cache key only; the value comes from the live Lang }
end;

procedure NdRefresh;
var r: Pointer;
begin
  r := LangRoot;
  if gCfgInit and (r = gCfgRoot) then Exit;
  gCfgInit := True; gCfgRoot := r;
  NdReadLang(r);
end;


procedure DigestWriteCb(P: PAnsiChar; N: LongInt; Final: Boolean);
var h: THandle; nw: DWORD; pathW: array[0..259] of WideChar; disp: DWORD;
begin
  if gOn[hkStar] then BuildRootPathW(@pathW[0], Length(pathW), 'star_digest_port.log')
  else BuildRootPathW(@pathW[0], Length(pathW), 'star_digest_orig.log');
  if gDigFirst then disp := CREATE_ALWAYS else disp := OPEN_ALWAYS;
  gDigFirst := False;
  h := CreateFileW(@pathW[0], GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE, nil,
                   disp, FILE_ATTRIBUTE_NORMAL, 0);
  if h <> INVALID_HANDLE_VALUE then
  begin
    SetFilePointer(h, 0, nil, FILE_END);
    if N > 0 then WriteFile(h, P^, DWORD(N), nw, nil);
    CloseHandle(h);
  end;
end;

procedure NdReadLang(root: Pointer);
var k: THookKind; v, digestLevel: LongInt;
begin
  digestLevel := 0;
  if root <> nil then digestLevel := NdInt(root, 'StarDigest', 0);
  if digestLevel = 0 then SetDigestOutput(nil);
  for k := Low(THookKind) to High(THookKind) do gOn[k] := False;
  gDomFlee := False;
  gStatOn := False; gClanWarriorK := 0; gClanRaidPreference := False; gStatBonusMode := 3; gAttackMode := 0; gSelectMode := 0; gPirNameMode := 0; gAstMode := 0; gPosMode := 0; gEffMode := 0; gSklMode := 0; gFrdMode := 0; gTrwMode := 0; gEvsMode := 0;
  gProfile := False; gTiming := False; gExcTrace := False; gTransitDiag := False; gRepelCullMode := 0; gRepelRandomMode := 0;
  gSampOn := False; gSampTarget := 0; gStarUseOptimized := False; gStarDigest := False;
  if root = nil then
  begin
    SetMemoDiagMode(0);
    Exit;
  end;
  gDomFlee := NdInt(root, 'DominionFleeDominators', 0) <> 0;
  gOn[hkPlanet] := NdInt(root, 'Planet', 0) <> 0;
  gOn[hkStar]   := NdInt(root, 'Star', 0) <> 0;
  gDigestLevel := digestLevel;
  gStarDigest := gDigestLevel <> 0;
  if gStarDigest then SetDigestOutput(@DigestWriteCb);
  gOn[hkGalaxy] := NdInt(root, 'Galaxy', 0) <> 0;
  gOn[hkShip]   := NdInt(root, 'Ship', 0) <> 0;
  gOn[hkPlayer] := NdInt(root, 'Player', 0) <> 0;
  gOn[hkShipSub] := (NdInt(root, 'ShipSubclasses', 0) <> 0) and gOn[hkShip];
  v := NdInt(root, 'RepelOptimized', 0);
  gOn[hkRepel] := v <> 0;
  if v = 3 then gRepelMode := 3 else gRepelMode := 1;
  v := NdInt(root, 'RepelCull', 0);
  if (v >= 1) and (v <= 2) then gRepelCullMode := v;
  v := NdInt(root, 'RepelRandom', 0);
  if (v >= 1) and (v <= 2) then gRepelRandomMode := v;
  v := NdInt(root, 'StatBonusFast', 0);
  gStatOn := v <> 0;
  if (v < 1) or (v > 3) then gStatBonusMode := 3 else gStatBonusMode := v;
  gStarUseOptimized := NdInt(root, 'StarOptimized', 0) <> 0;
  v := NdInt(root, 'AttackStrengthFast', 0);
  if (v >= 1) and (v <= 2) then gAttackMode := v;
  gAbTest := NdInt(root, 'ABTest', 0) <> 0;
  gClanWarriorK := NdInt(root, 'ClanWarriorK', 0);
  if gClanWarriorK < 0 then gClanWarriorK := 0;
  gClanRaidPreference := NdInt(root, 'ClanRaidPreference', 0) <> 0;
  v := NdInt(root, 'SelectBestFast', 0);
  if (v >= 1) and (v <= 2) then gSelectMode := v;
  v := NdInt(root, 'PirateNameFast', 0);
  if (v >= 1) and (v <= 2) then gPirNameMode := v;
  v := NdInt(root, 'AsteroidScanFast', 0);
  if (v >= 1) and (v <= 2) then gAstMode := v;
  v := NdInt(root, 'PlanetPosCache', 0);
  if (v >= 1) and (v <= 2) then gPosMode := v;
  v := NdInt(root, 'EvalEffOnce', 0);
  if (v >= 1) and (v <= 2) then gEffMode := v;
  v := NdInt(root, 'SkillLevelFast', 0);
  if (v >= 1) and (v <= 2) then gSklMode := v;
  v := NdInt(root, 'FollowRadiusFast', 0);
  if (v >= 1) and (v <= 2) then gFrdMode := v;
  v := NdInt(root, 'RecruitWingmanFast', 0);
  if (v >= 1) and (v <= 2) then gTrwMode := v;
  SetMemoDiagMode(NdInt(root, 'StatMemoDiag', 0));
  gAeqMode := NdInt(root, 'AutoEquipDiag', 0);
  gEvcMode := NdInt(root, 'EvalItemDiag', 0);
  v := NdInt(root, 'EvalItemSkip', 0);
  if (v >= 1) and (v <= 2) then gEvsMode := v;
  gProfile := NdInt(root, 'DayProfile', 0) <> 0;
  gTiming := NdInt(root, 'Timing', 0) <> 0;
  gGameLog := NdInt(root, 'GameLog', 0) <> 0;
  gExcTrace := NdInt(root, 'ExceptionTrace', 0) <> 0;
  gTransitDiag := NdInt(root, 'TransitDiag', 0) <> 0;
  gSampOn := NdInt(root, 'Sampler', 0) <> 0;
  if NdInt(root, 'SamplerTarget', 0) = 1 then gSampTarget := 1;
  gSampMs := NdInt(root, 'SamplerIntervalMs', 1);
  if gSampMs < 1 then gSampMs := 1;
  gSampDays := NdInt(root, 'SamplerReportDays', 50);
end;

end.
