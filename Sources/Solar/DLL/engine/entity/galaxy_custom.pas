unit galaxy_custom;
{ ============================================================================
  galaxy_custom -- the "custom galaxy" CONFIGURATION entity (mod SolCustomGalaxy).
  Owns the user-editable generation numbers (stars, sectors, map X/Y, "keep proportions"), their
  persistence (galaxy_custom.cfg, galaxy_custom_games.cfg) and the three script functions the mod's
  new-game panel uses: SolCgGet / SolCgStep / SolCgRestore. Independent of HOW the galaxy is generated:
  the generator (generator.pas / galaxy_arms.pas) only asks CgSectors() and calls CgRecordGame().
  A loaded galaxy recovers its exact map size from saved constellation
  outlines; the sidecar record remains a fallback for older/unusual maps.
  Transcribed from the legacy GalaxyGrowth.pas; changes: engine addresses by symbol name, logging through
  the engine layer, script functions registered through script_fns.

  Activation: Lang DLLSettings.Galaxy.Custom=1 (carried by the mod's Lang); without it nothing here does
  anything (CgActive = False, CgSectors passes the Lang value through).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

{ new-game thread, before the engine reads the star count / map size (subscribed to ng_stage's start event) }
procedure CgApplyAtGenStart;

{ sector count for the generator: the custom value while a custom generation runs, else langValue }
function CgSectors(langValue: LongInt): LongInt;

{ remember the map size of the galaxy generated now (keyed by its GenSeed) }
procedure CgRecordGame(seed, x, y: LongInt);

{ True = the map size of a generated galaxy must be remembered: the custom galaxy, or one that galaxy_aspect may fit (the save does not
  carry the size, and the fitted one differs from the Lang one) }
function CgRecordWanted: Boolean;

{ the size recorded for the galaxy with this GenSeed (the last record wins); False = no record }
function CgLookupGame(seed: LongInt; out x, y: LongInt): Boolean;
procedure CgRecordArmGame(seed, arm, stars, sectors, sizeX, sizeY: LongInt);
procedure CgRestoreArmGame(seed: LongInt);
function CgRestoreGalaxyGeometry(gal: Pointer): Boolean;

{ register SolCgGet/SolCgStep/SolCgRestore with the script registry }
procedure GalaxyCustom_Install;

implementation

uses Windows, sol_engine, sol_lang, gg_syms, gg_types, gg_calls, script_fns, ng_stage, arms_config, aspect_logic, galaxy_size_infer;

procedure CgLog(const tag: AnsiString; a, b: LongInt);
var sa, sb: ShortString;
begin
  Str(a, sa); Str(b, sb);
  GeLog('galaxy_custom ' + tag + ' ' + AnsiString(sa) + ' ' + AnsiString(sb));
end;

{ tiny int -> WideString (no SysUtils dependency) }
{ ---- custom galaxy (mod SolCustomGalaxy) ---------------------------------
  The "Galaxy" page of the new-game "fine settings" panel (ML in the mod's
  Main) edits four numbers through the script fns SolCgGet/SolCgStep: stars,
  sectors, map X, map Y (+ a "keep proportions" flag that derives the last
  three from the star count). They live here, are mirrored to
  <game root>\galaxy_custom.cfg after every change, and are applied at the
  top of the new-game thread (CgApplyAtGenStart, called from NGFrameSetTramp):
  the engine reads the star count (P_GalCntStars) and the map size
  (P_LangMapX/Y) right after that point, GenHookBody reads CgSectors. The
  lower bounds are vanilla's own numbers (73 stars / 20 sectors / 145x100).
  The mod's Lang carries DLLSettings.Galaxy.Custom=1; without it nothing here
  does anything (other galaxy mods keep their Lang numbers). }
const
  { minimum = vanilla (aConst.pas / aGalaxy.pas): 73 stars (names 0..71 + Terron),
    20 sectors, map 145 x 100; at 300 stars "keep proportions" gives 82 sectors
    and 294 x 203 (the SolBigGalaxy numbers) }
  CG_STARS_MIN = 73;  CG_STARS_MAX = 300; CG_STARS_STEP = 1; CG_STARS_STEP_SHIFT = 10;
  CG_SEC_MIN = 20;    CG_SEC_MAX = 82;
  CG_X_MIN = 145;     CG_X_MAX = 400;
  CG_Y_MIN = 100;     CG_Y_MAX = 280;
  CG_SIZE_STEP = 5;
  CG_CFG_NAME = 'galaxy_custom.cfg';
  { TGalaxy.GenerationSeed / RandomState, aGalaxy.pas and gen_common.pas. }
  CG_GAL_SEED = $58;
  CG_GAL_RANDOM_STATE = $5C;

var
  gCgStars: LongInt = CG_STARS_MIN;
  gCgSec: LongInt = CG_SEC_MIN;
  gCgX: LongInt = CG_X_MIN;
  gCgY: LongInt = CG_Y_MIN;
  gCgProp: LongInt = 1;
  gCgLoaded: Boolean = False;
  gCgNSec: LongInt = 0;      { > 0 while a custom generation is running }
  gCgSeed: LongInt = 0;
  gCgSeedPending: Boolean = False;
  gCgPage: LongInt = 0;

function CgSeedText: WideString;
begin
  if not gCgSeedPending then
  begin
    Randomize;
    gCgSeed := Random(MaxInt - 99999 + 1) + 100000;
    gCgSeedPending := True;
  end;
  Result := GeIntToWS(gCgSeed);
end;

function CgSetSeedText(const value: WideString): WideString;
var
  i: LongInt;
  n: Int64;
  valid: Boolean;
begin
  if not gCgSeedPending then begin Result := ''; Exit; end;
  if (Length(value) > 0) and (Length(value) <= 10) then
  begin
    n := 0;
    valid := True;
    for i := 1 to Length(value) do
    begin
      if (value[i] < '0') or (value[i] > '9') then begin valid := False; Break; end;
      n := n * 10 + Ord(value[i]) - Ord('0');
      if n > MaxInt then begin valid := False; Break; end;
    end;
    if valid then gCgSeed := LongInt(n);
  end;
  Result := GeIntToWS(gCgSeed);
end;

function CgActive: Boolean;
begin
  Result := LangGetInt('DLLSettings.Galaxy.Custom', 0) <> 0;
end;

function CgClamp(v, lo, hi: LongInt): LongInt;
begin
  if v < lo then v := lo;
  if v > hi then v := hi;
  Result := v;
end;

{ the map size fitted to the aspect of the galaxy-map field (Lang DLLSettings.GalaxyAspect.Width/Height, mod SolGalamapFullHD) at the same
  area, as galaxy_aspect does for a non-custom galaxy; no flag = the size as it is }
procedure CgFitAspect;
var w, h, nx, ny: LongInt;
begin
  w := LangGetInt('DLLSettings.GalaxyAspect.Width', 0);
  h := LangGetInt('DLLSettings.GalaxyAspect.Height', 0);
  if (w <= 0) or (h <= 0) then Exit;
  if AspectFit(gCgX, gCgY, w, h, nx, ny) then
  begin gCgX := nx; gCgY := ny; end;
end;

{ clamp / snap the four numbers; with "keep proportions" the sectors and the
  map follow the star count (sectors linearly, the sides with sqrt: constant
  star density and sector size) }
procedure CgNormalize;
var k: Double;
begin
  gCgStars := CgClamp(gCgStars, CG_STARS_MIN, CG_STARS_MAX);
  if gCgProp <> 0 then
  begin
    gCgProp := 1;
    k := gCgStars / CG_STARS_MIN;
    gCgSec := LongInt(Round(CG_SEC_MIN * k));
    gCgX   := LongInt(Round(CG_X_MIN * Sqrt(k)));
    gCgY   := LongInt(Round(CG_Y_MIN * Sqrt(k)));
  end;
  gCgSec := CgClamp(gCgSec, CG_SEC_MIN, CG_SEC_MAX);
  gCgX   := CgClamp(gCgX, CG_X_MIN, CG_X_MAX);
  gCgY   := CgClamp(gCgY, CG_Y_MIN, CG_Y_MAX);
  { after the clamps on purpose: the fitted side may be below the vanilla minimum (145 x 100 -> 166 x 88). A size the player typed by
    hand (proportions off) stays as typed. }
  if gCgProp <> 0 then CgFitAspect;
end;

procedure CgLoad; forward;

function CgArmId(arm: LongInt): WideString;
begin
  Result := GgGetArmId(arm);
  if Result = '' then Result := 'Legacy' + GeIntToWS(arm);
end;

function CgArmFilePath: WideString;
var n: Integer;
begin
  Result := GeGameRoot;
  n := Length(Result);
  if (n > 0) and (Result[n] <> '\') then Result := Result + '\';
  Result := Result + 'galaxy_custom_arms.ini';
end;

function CgArmGamesPath: WideString;
var n: Integer;
begin
  Result := GeGameRoot;
  n := Length(Result);
  if (n > 0) and (Result[n] <> '\') then Result := Result + '\';
  Result := Result + 'galaxy_custom_arm_games.ini';
end;

function CgArmGameSection(seed, arm: LongInt): WideString;
begin
  Result := GeIntToWS(seed) + '.' + CgArmId(arm);
end;

procedure CgRecordArmGame(seed, arm, stars, sectors, sizeX, sizeY: LongInt);
var section, fileName, value: WideString;
  procedure Put(const key: WideString; n: LongInt);
  begin
    value := GeIntToWS(n);
    WritePrivateProfileStringW(PWideChar(section), PWideChar(key), PWideChar(value), PWideChar(fileName));
  end;
begin
  if arm < 1 then Exit;
  section := CgArmGameSection(seed, arm);
  fileName := CgArmGamesPath;
  Put('Stars', stars); Put('Sectors', sectors);
  Put('SizeX', sizeX); Put('SizeY', sizeY);
end;

procedure CgRestoreArmGame(seed: LongInt);
var arm, stars, sectors, sizeX, sizeY: LongInt; section, fileName: WideString;
begin
  GgClearArmOverrides;
  fileName := CgArmGamesPath;
  for arm := 1 to GgGetGalaxyCount - 1 do
  begin
    section := CgArmGameSection(seed, arm);
    stars := GetPrivateProfileIntW(PWideChar(section), 'Stars', -1, PWideChar(fileName));
    sectors := GetPrivateProfileIntW(PWideChar(section), 'Sectors', -1, PWideChar(fileName));
    sizeX := GetPrivateProfileIntW(PWideChar(section), 'SizeX', -1, PWideChar(fileName));
    sizeY := GetPrivateProfileIntW(PWideChar(section), 'SizeY', -1, PWideChar(fileName));
    if (stars >= 20) and (stars <= 2000) and (sectors >= 10) and (sectors <= 128)
      and (sizeX >= 16) and (sizeX <= 4096) and (sizeY >= 16) and (sizeY <= 4096) then
      GgSetArmOverride(arm, stars, sectors, sizeX, sizeY);
  end;
end;

procedure CgArmRead(arm: LongInt; out stars, sectors, sizeX, sizeY, prop: LongInt);
var id, base, fileName: WideString; baseStars, baseSectors, baseX, baseY: LongInt;
    w, h, nx, ny: LongInt; k: Double;
begin
  CgLoad;
  id := CgArmId(arm);
  base := 'Constellations.AddedArms.' + id + '.';
  baseStars := LangGetInt(base + 'GalaxyCountStars', gCgStars);
  baseSectors := LangGetInt(base + 'GalaxyCountConstellations', gCgSec);
  baseX := LangGetInt(base + 'GalaxySizeX', gCgX);
  baseY := LangGetInt(base + 'GalaxySizeY', gCgY);
  if baseStars <= 0 then baseStars := gCgStars;
  if baseSectors <= 0 then baseSectors := gCgSec;
  if baseX <= 0 then baseX := gCgX;
  if baseY <= 0 then baseY := gCgY;
  baseStars := CgClamp(baseStars, 20, 2000);
  baseSectors := CgClamp(baseSectors, 10, 128);
  baseX := CgClamp(baseX, 16, 4096);
  baseY := CgClamp(baseY, 16, 4096);
  fileName := CgArmFilePath;
  stars := GetPrivateProfileIntW(PWideChar(id), 'Stars', baseStars, PWideChar(fileName));
  sectors := GetPrivateProfileIntW(PWideChar(id), 'Sectors', baseSectors, PWideChar(fileName));
  sizeX := GetPrivateProfileIntW(PWideChar(id), 'SizeX', baseX, PWideChar(fileName));
  sizeY := GetPrivateProfileIntW(PWideChar(id), 'SizeY', baseY, PWideChar(fileName));
  prop := GetPrivateProfileIntW(PWideChar(id), 'Proportions', 1, PWideChar(fileName));
  stars := CgClamp(stars, 20, 2000);
  prop := Ord(prop <> 0);
  if prop <> 0 then
  begin
    k := stars / baseStars;
    sectors := Round(baseSectors * k);
    sizeX := Round(baseX * Sqrt(k));
    sizeY := Round(baseY * Sqrt(k));
  end;
  sectors := CgClamp(sectors, 10, 128);
  sizeX := CgClamp(sizeX, 16, 4096);
  sizeY := CgClamp(sizeY, 16, 4096);
  if prop <> 0 then
  begin
    w := LangGetInt('DLLSettings.GalaxyAspect.Width', 0);
    h := LangGetInt('DLLSettings.GalaxyAspect.Height', 0);
    if (w > 0) and (h > 0) and AspectFit(sizeX, sizeY, w, h, nx, ny) then
    begin sizeX := nx; sizeY := ny; end;
  end;
end;

procedure CgArmWrite(arm, stars, sectors, sizeX, sizeY, prop: LongInt);
var id, fileName, value: WideString;
  procedure Put(const key: WideString; n: LongInt);
  begin
    value := GeIntToWS(n);
    WritePrivateProfileStringW(PWideChar(id), PWideChar(key), PWideChar(value), PWideChar(fileName));
  end;
begin
  id := CgArmId(arm); fileName := CgArmFilePath;
  Put('Stars', stars); Put('Sectors', sectors);
  Put('SizeX', sizeX); Put('SizeY', sizeY); Put('Proportions', prop);
end;

function CgFilePath: WideString;
var n: Integer;
begin
  Result := GeGameRoot;
  n := Length(Result);
  if (n > 0) and (Result[n] <> '\') then Result := Result + '\';
  Result := Result + CG_CFG_NAME;
end;

procedure CgLoad;
var h: THandle; buf: array[0..63] of AnsiChar; nr: DWORD; i, k, cur: LongInt;
    have: Boolean; vals: array[0..4] of LongInt;
begin
  if gCgLoaded then Exit;
  gCgLoaded := True;
  h := CreateFileW(PWideChar(CgFilePath), GENERIC_READ, FILE_SHARE_READ, nil,
                   OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if h <> INVALID_HANDLE_VALUE then
  begin
    FillChar(buf, SizeOf(buf), 0);
    nr := 0;
    ReadFile(h, buf, SizeOf(buf) - 1, nr, nil);
    CloseHandle(h);
    k := 0; cur := 0; have := False;
    for i := 0 to LongInt(nr) do
      if (buf[i] >= '0') and (buf[i] <= '9') then
      begin cur := cur * 10 + (Ord(buf[i]) - Ord('0')); have := True; end
      else
      begin
        if have and (k < 5) then begin vals[k] := cur; Inc(k); end;
        cur := 0; have := False;
      end;
    if k >= 5 then
    begin
      gCgStars := vals[0]; gCgSec := vals[1]; gCgX := vals[2]; gCgY := vals[3];
      gCgProp := vals[4];
    end;
  end;
  CgNormalize;
end;

procedure CgSave;
var h: THandle; ws: WideString; buf: array[0..63] of AnsiChar; i, n: Integer; nw: DWORD;
begin
  ws := GeIntToWS(gCgStars) + ' ' + GeIntToWS(gCgSec) + ' ' + GeIntToWS(gCgX) + ' '
      + GeIntToWS(gCgY) + ' ' + GeIntToWS(gCgProp);
  n := Length(ws);
  if n > High(buf) then n := High(buf);
  for i := 1 to n do buf[i - 1] := AnsiChar(Ord(ws[i]) and $7F);
  h := CreateFileW(PWideChar(CgFilePath), GENERIC_WRITE, 0, nil, CREATE_ALWAYS,
                   FILE_ATTRIBUTE_NORMAL, 0);
  if h <> INVALID_HANDLE_VALUE then
  begin
    WriteFile(h, buf, DWORD(n), nw, nil);
    CloseHandle(h);
  end;
end;

{ new-game thread, before the engine reads the star count / map size }
procedure CgApplyAtGenStart;
var gal: Pointer; arm, stars, sectors, sizeX, sizeY, prop: LongInt;
begin
  gCgNSec := 0;
  GgClearArmOverrides;
  if not CgActive then Exit;
  if gCgSeedPending then
  begin
    gal := LiveGalaxy;
    if gal <> nil then
    begin
      PLongInt(PtrUInt(gal) + CG_GAL_SEED)^ := gCgSeed;
      PLongInt(PtrUInt(gal) + CG_GAL_RANDOM_STATE)^ := gCgSeed;
      CgLog('CG_SEED', gCgSeed, 0);
      gCgSeedPending := False;
    end;
  end;
  CgLoad;
  CgNormalize;
  PLongInt(P_GalCntStars)^ := gCgStars;
  PLongInt(P_LangMapX)^ := gCgX;
  PLongInt(P_LangMapY)^ := gCgY;
  gCgNSec := gCgSec;
  for arm := 1 to GgGetGalaxyCount - 1 do
  begin
    CgArmRead(arm, stars, sectors, sizeX, sizeY, prop);
    GgSetArmOverride(arm, stars, sectors, sizeX, sizeY);
    CgLog('CG_ARM_STARS', arm, stars);
    CgLog('CG_ARM_MAP', sizeX, sizeY);
  end;
  CgLog('CG_APPLY', gCgStars, gCgSec);
  CgLog('CG_MAP', gCgX, gCgY);
end;

{ sector count for GenHookBody: the custom value, else the Lang one passed in }
function CgSectors(langValue: LongInt): LongInt;
begin
  if gCgNSec > 0 then Result := gCgNSec else Result := langValue;
end;

{ Name pools of the loaded Lang. The home arm uses numeric Star and
  Constellations.Name keys. Added arms may instead have Star.<text ID> and
  Constellations.Name.<text ID> blocks; each such pool is counted separately. }
function CgCountKeys(const prefix: WideString; first, last: LongInt;
                     pad2: Boolean): LongInt;
var i: LongInt; key: WideString;
begin
  Result := 0;
  for i := first to last do
  begin
    key := GeIntToWS(i);
    if LangGetStr(prefix + key) <> nil then Inc(Result)
    else if pad2 and (i < 10) and (LangGetStr(prefix + '0' + key) <> nil) then Inc(Result)
    else if pad2 and (i < 100) and (LangGetStr(prefix + Copy('00', 1, 3 - Length(key)) + key) <> nil) then Inc(Result);
  end;
end;

function CgMissingStarNames: LongInt;
var have, need, arm, pool, armNeed, sec, sx, sy, prop: LongInt; id: WideString;
begin
  { keys 0..99 are plain ("00".."99"); from 100 the mods use "A000".. so that the
    engine's positional name lookup (block params sort as strings) stays numeric }
  have := CgCountKeys('Star.', 0, 2000, True);
  if LangGetStr('Star.Terron') <> nil then Inc(have);
  need := gCgStars; Result := 0;
  for arm := 1 to GgGetGalaxyCount - 1 do
  begin
    if CgActive then CgArmRead(arm, armNeed, sec, sx, sy, prop)
    else armNeed := GgGetArmStars(arm, gCgStars);
    id := GgGetArmId(arm);
    if (id <> '') and (LangBlock('Star.' + id) <> nil) then
    begin
      pool := CgCountKeys('Star.' + id + '.', 0, 2000, True);
      if pool < armNeed then Inc(Result, armNeed - pool);
    end
    else Inc(need, armNeed);
  end;
  if have < need then Inc(Result, need - have);
end;

function CgMissingSectorNames: LongInt;
var need, arm, pool, armNeed, have, stars, sx, sy, prop: LongInt; id: WideString;
begin
  need := gCgSec; Result := 0;
  for arm := 1 to GgGetGalaxyCount - 1 do
  begin
    if CgActive then CgArmRead(arm, stars, armNeed, sx, sy, prop)
    else armNeed := GgGetArmSectors(arm, gCgSec);
    id := GgGetArmId(arm);
    if (id <> '') and (LangBlock('Constellations.Name.' + id) <> nil) then
    begin
      pool := CgCountKeys('Constellations.Name.' + id + '.', 1, 2000, False);
      if pool < armNeed then Inc(Result, armNeed - pool);
    end
    else Inc(need, armNeed);
  end;
  have := CgCountKeys('Constellations.Name.', 1, 2000, False);
  if have < need then Inc(Result, need - have);
end;

{ SolCgGet(i): 0 stars, 1 sectors, 2 map X, 3 map Y, 4 keep-proportions flag,
  5 = the mod is active (Lang DLLSettings.Galaxy.Custom), 6 = star names
  missing for the current numbers, 7 = sector names missing }
function Handler_CgGet(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var i, r, stars, sectors, sizeX, sizeY, prop: LongInt;
begin
  r := 0;
  if argCount >= 1 then
  begin
    i := SvGet(argArray[1]);
    CgLoad;
    if gCgPage >= GgGetGalaxyCount then gCgPage := 0;
    if (gCgPage > 0) and (i >= 0) and (i <= 4) then
    begin
      CgArmRead(gCgPage, stars, sectors, sizeX, sizeY, prop);
      case i of
        0: r := stars; 1: r := sectors; 2: r := sizeX;
        3: r := sizeY; 4: r := prop;
      end;
      SvSet(argArray[0], r);
      Exit(LongInt(argArray[0]));
    end;
    case i of
      0: r := gCgStars;
      1: r := gCgSec;
      2: r := gCgX;
      3: r := gCgY;
      4: r := gCgProp;
      5: r := Ord(CgActive);
      6: begin CgNormalize; r := CgMissingStarNames; end;
      7: begin CgNormalize; r := CgMissingSectorNames; end;
      8: r := GgGetGalaxyCount;
      9: r := gCgPage;
    end;
  end;
  SvSet(argArray[0], r);
  Result := LongInt(argArray[0]);
end;

function Handler_CgPageStep(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var d, n: LongInt;
begin
  d := 0;
  if argCount >= 1 then d := SvGet(argArray[1]);
  n := GgGetGalaxyCount;
  if n < 1 then n := 1;
  gCgPage := (gCgPage + d + n * 16) mod n;
  SvSet(argArray[0], gCgPage);
  Result := LongInt(argArray[0]);
end;

function Handler_CgPageName(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var name: WideString;
begin
  if gCgPage >= GgGetGalaxyCount then gCgPage := 0;
  if gCgPage = 0 then name := WideString('0: Home')
  else name := GeIntToWS(gCgPage) + ': ' + CgArmId(gCgPage);
  SvSetStr(argArray[0], name);
  Result := LongInt(argArray[0]);
end;

{ SolCgSeedGet() -> the seed shown in the new-game panel. It is generated once
  on first opening and is consumed by the next custom galaxy generation. }
function Handler_CgSeedGet(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  SvSetStr(argArray[0], CgSeedText);
  Result := LongInt(argArray[0]);
end;

{ SolCgSeedSet(text) -> effective decimal seed; invalid text keeps the old one. }
function Handler_CgSeedSet(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var value: WideString;
begin
  value := '';
  if argCount >= 1 then SvGetStr(argArray[1], @value);
  SvSetStr(argArray[0], CgSetSeedText(value));
  Result := LongInt(argArray[0]);
end;

{ SolCgStep(i, dir): dir > 0 up, < 0 down (i = 4 toggles the flag; i = 1..3
  are ignored while proportions are kept). Returns the new value of i. }
function Handler_CgStep(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var i, d, r, stars, sectors, sizeX, sizeY, prop: LongInt;
begin
  r := 0;
  if argCount >= 2 then
  begin
    i := SvGet(argArray[1]);
    d := SvGet(argArray[2]);
    if d > 0 then d := 1 else if d < 0 then d := -1;
    CgLoad;
    if gCgPage >= GgGetGalaxyCount then gCgPage := 0;
    if gCgPage > 0 then
    begin
      CgArmRead(gCgPage, stars, sectors, sizeX, sizeY, prop);
      case i of
        0: if (GetAsyncKeyState($10) and $8000) <> 0 then
             Inc(stars, d * CG_STARS_STEP_SHIFT)
           else Inc(stars, d);
        1: if prop = 0 then Inc(sectors, d);
        2: if prop = 0 then Inc(sizeX, d * CG_SIZE_STEP);
        3: if prop = 0 then Inc(sizeY, d * CG_SIZE_STEP);
        4: prop := 1 - prop;
      end;
      stars := CgClamp(stars, 20, 2000);
      sectors := CgClamp(sectors, 10, 128);
      sizeX := CgClamp(sizeX, 16, 4096);
      sizeY := CgClamp(sizeY, 16, 4096);
      CgArmWrite(gCgPage, stars, sectors, sizeX, sizeY, prop);
      CgArmRead(gCgPage, stars, sectors, sizeX, sizeY, prop);
      case i of
        0: r := stars; 1: r := sectors; 2: r := sizeX;
        3: r := sizeY; 4: r := prop;
      end;
      SvSet(argArray[0], r);
      Exit(LongInt(argArray[0]));
    end;
    case i of
      0: if (GetAsyncKeyState($10) and $8000) <> 0 then      { VK_SHIFT: by 10 }
           gCgStars := gCgStars + d * CG_STARS_STEP_SHIFT
         else gCgStars := gCgStars + d * CG_STARS_STEP;
      1: if gCgProp = 0 then gCgSec := gCgSec + d;
      2: if gCgProp = 0 then gCgX := gCgX + d * CG_SIZE_STEP;
      3: if gCgProp = 0 then gCgY := gCgY + d * CG_SIZE_STEP;
      4: if gCgProp <> 0 then gCgProp := 0 else gCgProp := 1;
    end;
    CgNormalize;
    CgSave;
    case i of
      0: r := gCgStars;
      1: r := gCgSec;
      2: r := gCgX;
      3: r := gCgY;
      4: r := gCgProp;
    end;
  end;
  SvSet(argArray[0], r);
  Result := LongInt(argArray[0]);
end;

{ per-game map size: the map size is a Lang-loaded global that a save does not
  carry, so every custom generation appends "seed x y" (the galaxy's GenSeed is
  stored in the save) to galaxy_custom_games.cfg and BV.OnLoad (SolCgRestore)
  looks the loaded galaxy up there; no record = the Lang numbers. }
function CgGamesPath: WideString;
var n: Integer;
begin
  Result := GeGameRoot;
  n := Length(Result);
  if (n > 0) and (Result[n] <> '\') then Result := Result + '\';
  Result := Result + 'galaxy_custom_games.cfg';
end;

function CgSignedWS(v: LongInt): WideString;
begin
  if v < 0 then Result := '-' + GeIntToWS(-v) else Result := GeIntToWS(v);
end;

function CgRecordWanted: Boolean;
begin
  Result := CgActive or ((LangGetInt('DLLSettings.GalaxyAspect.Width', 0) > 0)
                         and (LangGetInt('DLLSettings.GalaxyAspect.Height', 0) > 0));
end;

procedure CgRecordGame(seed, x, y: LongInt);
var h: THandle; ws: WideString; buf: array[0..95] of AnsiChar; i, n: Integer; nw: DWORD;
begin
  ws := CgSignedWS(seed) + ' ' + GeIntToWS(x) + ' ' + GeIntToWS(y) + #13#10;
  n := Length(ws);
  if n > High(buf) then n := High(buf);
  for i := 1 to n do buf[i - 1] := AnsiChar(Ord(ws[i]) and $7F);
  h := CreateFileW(PWideChar(CgGamesPath), GENERIC_WRITE, FILE_SHARE_READ, nil,
                   OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  if h <> INVALID_HANDLE_VALUE then
  begin
    SetFilePointer(h, 0, nil, FILE_END);
    WriteFile(h, buf, DWORD(n), nw, nil);
    CloseHandle(h);
  end;
  CgLog('CG_GAME', seed, x);
end;

{ the last record for the seed wins }
function CgLookupGame(seed: LongInt; out x, y: LongInt): Boolean;
const MAXB = 262144;
var h: THandle; buf: array of AnsiChar; nr, fsz: DWORD; i, k: LongInt; cur: Int64;
    have, neg: Boolean; vals: array[0..2] of Int64;
begin
  Result := False; x := 0; y := 0;
  h := CreateFileW(PWideChar(CgGamesPath), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE,
                   nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if h = INVALID_HANDLE_VALUE then Exit;
  try
    fsz := GetFileSize(h, nil);
    if (fsz = $FFFFFFFF) or (fsz = 0) then Exit;
    if fsz > MAXB then begin SetFilePointer(h, LongInt(fsz - MAXB), nil, FILE_BEGIN); fsz := MAXB; end;
    SetLength(buf, fsz + 1);
    nr := 0;
    if not ReadFile(h, buf[0], fsz, nr, nil) then Exit;
  finally
    CloseHandle(h);
  end;
  buf[nr] := #0;
  k := 0; cur := 0; have := False; neg := False;
  for i := 0 to LongInt(nr) do
  begin
    if (buf[i] >= '0') and (buf[i] <= '9') then
    begin cur := cur * 10 + (Ord(buf[i]) - Ord('0')); have := True; end
    else if (buf[i] = '-') and (not have) then neg := True
    else
    begin
      if have then
      begin
        if neg then cur := -cur;
        if k < 3 then begin vals[k] := cur; Inc(k); end;
      end;
      cur := 0; have := False; neg := False;
      if (buf[i] = #10) or (buf[i] = #0) then
      begin
        if (k >= 3) and (vals[0] = seed) then
        begin x := LongInt(vals[1]); y := LongInt(vals[2]); Result := True; end;
        k := 0;
      end;
    end;
  end;
end;

{ The saved outlines take precedence. Local records cover layouts whose
  arm boundaries cannot be distinguished from outlines alone. }
function CgRestoreGalaxyGeometry(gal: Pointer): Boolean;
var sizes: TGalaxyArmSizes; seed, sx, sy, arm: LongInt;
begin
  Result := False;
  if PtrUInt(gal) < $10000 then Exit;
  seed := PLongInt(PtrUInt(gal) + CG_GAL_SEED)^;
  CgRestoreArmGame(seed);
  if GgReadGalaxyGeometry(gal, GgGetGalaxyCount, GgGetClusterGap, sizes) then
  begin
    sx := sizes[0].Width; sy := sizes[0].Height;
    for arm := 1 to GgGetGalaxyCount - 1 do
      GgSetArmGeometry(arm, sizes[arm].Width, sizes[arm].Height);
  end
  else if ((not GgInferGalaxySize(gal, sx, sy)) and (not CgLookupGame(seed, sx, sy)))
    or (sx < 16) or (sy < 16) or (sx > 4096) or (sy > 4096) then Exit;
  PLongInt(P_LangMapX)^ := sx;
  PLongInt(P_LangMapY)^ := sy;
  CgLog('CG_RESTORE', sx, sy);
  Result := True;
end;

{ Retained for the existing SolCustomGalaxy BV.OnLoad scripts. }
function Handler_CgRestore(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  CgRestoreGalaxyGeometry(LiveGalaxy);
  SvSet(argArray[0], 0);
  Result := LongInt(argArray[0]);
end;

function CustomRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolCgGet',     @Handler_CgGet);
  RegisterScriptFn(registry, 'SolCgStep',    @Handler_CgStep);
  RegisterScriptFn(registry, 'SolCgPageStep', @Handler_CgPageStep);
  RegisterScriptFn(registry, 'SolCgPageName', @Handler_CgPageName);
  RegisterScriptFn(registry, 'SolCgRestore', @Handler_CgRestore);
  RegisterScriptFn(registry, 'SolCgSeedGet', @Handler_CgSeedGet);
  RegisterScriptFn(registry, 'SolCgSeedSet', @Handler_CgSeedSet);
  Result := 5;
end;

procedure CgApplyAtGenStartEvent(arg1, arg2: PtrUInt); cdecl;
begin
  CgApplyAtGenStart;
end;

procedure GalaxyCustom_Install;
begin
  ScriptFns_AddRegistrar(@CustomRegistrar);
  { apply the custom numbers at the start of the new-game thread, before the engine reads them }
  GeOn(EV_NEWGAME_THREAD, @CgApplyAtGenStartEvent);
end;

end.
