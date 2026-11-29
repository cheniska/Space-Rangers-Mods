unit gov_rulers;
(* ============================================================================
  gov_rulers -- rulers and backgrounds of the planet "government" screen (form 'Gov', TfGov) for CONTENT.

  Vanilla shows ONE ruler per race: the panel Gov<Race> of the form holds two animations per resolution (Anim0 = idle,
  Anim1 = talking), its background (BG) and its dialog tables. This unit lets a mod add more panels. All of it is declared
  by content the vanilla way and switched on by the mod's Lang (DLLSettings.GovRulers.*, absent / 0 = off: every hook below
  is a pass-through).

  1. PANELS.  Lang DLLSettings.GovRulers.Panels = 1.
     A mod adds ruler panels to the form in ITS OWN section of the main panel
         ML.Gov.Panel.<Mod>.Panel   x N       (Gov.Panel is MainPanel; <Mod> is only a config key, it keeps the
                                               panels of different mods apart when the mod Mains are merged; in the
                                               form the panels are plain children of MainPanel, like the vanilla ones)
     A panel is a full vanilla-style panel named Gov<Name>: GAI Gov_Anim0/1 + GovHD_Anim0/1, Image BG / Table / Table2.
     WHICH panel a planet shows is decided by the NAME SOURCES (faction_logic.PanelNames, pure and host-tested), tried in
     order; the first name that has a panel in the form wins:
       * tags      the planet's CustomFaction tag, then its star's (faction_info.TagCandidates): tag <Tag> shows "Gov<Tag>"
                   ("GovSubFactionIntel...").
       * pirates   Lang DLLSettings.GovRulers.PiratePanels = 1 as well: a pirate planet (owner 7, not the main one) of race
                   <R> shows "GovPirate<R>" ("GovPirateFei") instead of the vanilla Gov<R>.
       * race      the VANILLA rulers too: a planet of race <R> (any owner, not the main pirate planet) may show one of
                   "Gov<R>_1", "Gov<R>_2" ... besides the vanilla "Gov<R>": the vanilla ruler and the variants are an
                   equal-chance pool. A mod needs nothing but its Main (the extra panels) and the Lang flag. The BG of such
                   a panel is set by the vanilla routine (race / pirate background), as for the vanilla ruler.
       A new rule (an owner, a script assignment ...) is one more branch in PanelNames (+ its test).
       Several panels of one name are an equal-chance pool: "Gov<Name>", "Gov<Name>_1", "Gov<Name>_2" ... (any number, gaps
       allowed; the name is compared whole: "GovShit_1" belongs to "Shit", never to "SubFactionShit"); the pick is
       deterministic per planet (id + generation seed, faction_logic.PickIndex), so a planet keeps its ruler across sessions
       and saves.
     No panel for the planet = the vanilla ruler.
     HOW it is woven into the vanilla TfGov.OnOpen: the vanilla routine runs COMPLETELY (hide the eight panels, take
     PortraitPanel, Table / Table2, BG, FirstFrameOnly + PrimeImageCaches, UpdatePortraitAnimation); only its two lookups
     are redirected -- the call that fetches the panel by name ('Gov' + race) returns the mod panel, and the three calls that
     set the BG are skipped for a mod panel (it keeps the BG of its own config: the faction background, the vanilla pirate one).
     Before the vanilla routine every mod panel is hidden, because vanilla hides only its own eight. The panels of the form
     are collected ONCE per OnOpen / InitializeLayout (the cache lives only inside that hook) and every lookup reads it.
     Vanilla's InitializeLayout lays out only those eight panels too (it adapts size and position to the screen
     resolution), so the same vanilla routine (TfGov.LayoutPortrait) is run for the mod panels, once per InitializeLayout.
     That routine is nested: it is called with a fake parent frame (CallLayout), which is only valid for the routine this was
     written for, so its first bytes are compared at install and the layout is left off when they differ.

  2. CITY BACKGROUND.  The planet / shop / hangar / info screens take their background from the planet's race. A mod gives
     a faction its own in its Main:   GovCity ^{ <Tag>=Bm.<Mod>.<Key> }   (a Bm resource key of a GI).
     No entry for the planet's tags = vanilla. DenDynamicBG substitutes a race tag for the race, so a faction can get several
     backgrounds there later (DynamicBG entries with race=<Tag>).

  3. LOG.  Channel GovRulers of the family Factions (sol_log): Lang DLLSettings.Log.GovRulers / .Factions / .All = 1 writes
     what was decided on every open, = 2 every lookup / found / not found, to SolHook.log. Problems are always written.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function GovRulers_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, gg_types, faction_keys, faction_logic, faction_info, panel_tree, equip_variant;

const
  { struct layout of this build (the symbol table's build gate vouches for it; the control tree: panel_tree) }
  PLAYER_OFS_PLANET   = $1C;    { TShip.CurrentPlanet }
  SCREEN_STARMAP      = 16;     { screenStarMap; RequestedScreenId is the byte behind P_GFormNext }
  FORM_CLOSE_RESULT_OFF = $60;  { TMessageLoopGI.RequestClose(form, v): [form+60h] := v }

  SITE_BG: array[0..2] of AnsiString = ('SITE_GOV_BG_PIRATEMAIN', 'SITE_GOV_BG_PIRATE', 'SITE_GOV_BG_RACE');

  { TfGov.LayoutPortrait, the shape CallLayout was written for (nested routine: EAX = name, EDX = form, the parent frame is the
    first stack argument, read at [fp-4] = half width and [fp-8] = Self; plain RETN): push ebp; mov ebp,esp; add esp,imm8; push ebx.
    The frame size and the pushes behind that differ per build (2026-10-06 O+ also saves esi/edi): only the opening is pinned. }
  LayoutPattern = '55 8B EC 83 C4 ?? 53';

type
  TFnSelf     = procedure(Self: Pointer); register;
  TFnPlayer   = function: Pointer; register;
  TFnFindPath = function(form, path: Pointer): Pointer; register;
  TFnGetByName = function(form, name: Pointer): Pointer; register;
  TFnSetPath  = procedure(img, path: Pointer); register;

var
  gOrigOpen: Pointer = nil;
  gOrigInit: Pointer = nil;
  gOrigGetByName: Pointer = nil;
  gOrigSetPath: Pointer = nil;
  gCityOrig: Pointer = nil;       { SolHook trampoline: the vanilla TPlanet.GetGovernmentBackground }
  gLog: PLogChannel = nil;
  { one OnOpen: PortraitByName (the panel lookup) sets it when it hands out a mod panel, BackgroundPath (the BG calls that
    come after it in the same vanilla routine) reads it; HkOnOpen clears it before and after the vanilla routine }
  gModChosen: Boolean = False;
  gLayout, gFindPath, gPlayer, gAddrFormNext: PtrUInt;
  gScreenWidthCell, gScreenHeightCell: PtrUInt;
  gLayoutOk: Boolean = False;      { LayoutPortrait is the routine CallLayout was written for (bytes checked at install) }
  gPanels: TPanelEntries;               { the portrait panels of the form (collected once per hook call) }
  gPanelNames: TWideList;               { gPanels[i].Name, for PoolPick }
  gPanelsForm: Pointer = nil;           { the form gPanels was collected for; nil = no cache }

{ ---- helpers -------------------------------------------------------------------------------------------------------- }

function PtrS(p: Pointer): AnsiString;
begin
  if p = nil then Result := 'nil' else Result := '$' + AnsiString(HexStr(PtrUInt(p), 8));
end;

function IntS(v: LongInt): AnsiString;
begin
  Result := AnsiString(GeIntToWS(v));
end;

function MainStr(const path: WideString): WideString;
var p: Pointer;
begin
  p := MainDataGetStr(path);
  if p = nil then Result := '' else Result := WideString(PWideChar(p));
end;

function UseHdBackground: Boolean;
var w, h: Pointer;
begin
  Result := False;
  if (gScreenWidthCell = 0) or (gScreenHeightCell = 0) then Exit;
  w := PPointer(gScreenWidthCell)^;
  h := PPointer(gScreenHeightCell)^;
  if not IsObj(w) or not IsObj(h) then Exit;
  { GI is drawn at its native pixel size. The low background is 1365x768. }
  Result := (PLongInt(w)^ > 1365) or (PLongInt(h)^ > 768);
end;

function Enabled(const key: AnsiString): Boolean;
begin
  Result := LangGetInt(WideString(key), 0) <> 0;
end;

function CurrentPlanet: Pointer;
var pl: Pointer;
begin
  Result := nil;
  pl := TFnPlayer(Pointer(gPlayer))();
  if pl <> nil then Result := PPointer(PtrUInt(pl) + PLAYER_OFS_PLANET)^;
end;

{ ---- the portrait panels -------------------------------------------------------------------------------------------- }

{ is the panel one of the eight the vanilla InitializeLayout / OnOpen know (Gov + OwnerInfo[i].InternalName) }
function IsVanillaName(const nm: WideString): Boolean;
var i: LongInt;
begin
  Result := False;
  for i := 0 to OWNER_COUNT - 1 do
    if nm = 'Gov' + OwnerInternalName(i) then begin Result := True; Exit; end;
end;

procedure DropPanels;
begin
  SetLength(gPanels, 0);
  SetLength(gPanelNames, 0);
  gPanelsForm := nil;
end;

{ the panels of this form: collected on the first call of a hook, kept until the hook returns (DropPanels) }
procedure EnsurePanels(form: Pointer);
begin
  if gPanelsForm = form then Exit;
  DropPanels;
  CollectPortraitPanels(PPointer(PtrUInt(form) + FORM_OFS_ROOT)^, 'Gov', 'Gov_Anim0', 'GovHD_Anim0', @IsVanillaName, gPanels);
  gPanelNames := EntryNames(gPanels);
  gPanelsForm := form;
  LogAt(gLog, LV_TRACE, 'panels of the form: ' + IntS(Length(gPanels)));
end;

{ one panel of the pool of `base` by the planet hash (equal chance), nil = none; vanilla = it is one of the eight vanilla panels }
function PickPanel(form, planet: Pointer; const base: WideString; out vanilla: Boolean): Pointer;
var k, n: LongInt;
begin
  Result := nil;
  vanilla := False;
  if not TagUsable(base) then
  begin
    LogProblem(gLog, 'the name "' + AnsiString(base) + '" cannot key a panel -> ignored');
    Exit;
  end;
  EnsurePanels(form);
  k := PoolPick(gPanelNames, base, PlanetIdP(planet)^, PlanetSeedP(planet)^, n);
  if k < 0 then begin LogAt(gLog, LV_TRACE, 'panel "Gov' + AnsiString(base) + '" not in the form'); Exit; end;
  Result := gPanels[k].Obj;
  vanilla := gPanels[k].Vanilla;
  LogAt(gLog, LV_TRACE, 'pool of ' + IntS(n) + ', picked ' + ObjLogName(Result));
end;

{ the mod panel for this planet, nil = vanilla; ownBG = it keeps the BG of its config }
function ModPanel(form, planet: Pointer; out ownBG: Boolean): Pointer;
var tags: TTagList; ownerNames: array[0..OWNER_COUNT - 1] of WideString; list: TPanelNames; i: LongInt; vanilla: Boolean;
begin
  Result := nil;
  ownBG := True;
  tags := TagCandidates(planet);
  for i := 0 to OWNER_COUNT - 1 do ownerNames[i] := OwnerInternalName(i);
  list := PanelNames(tags, PlanetOwnerP(planet)^, PlanetRaceP(planet)^, PlanetMainPirateP(planet)^, Enabled(KEY_GOV_PIRATE), ownerNames);
  for i := 0 to High(list) do
  begin
    LogAt(gLog, LV_TRACE, 'source ' + IntS(list[i].Source) + ' name "' + AnsiString(list[i].Name) + '"');
    Result := PickPanel(form, planet, list[i].Name, vanilla);
    if Result <> nil then
    begin
      ownBG := SourceOwnBG(list[i].Source) and not vanilla;       { a vanilla panel keeps the vanilla BG logic }
      Exit;
    end;
  end;
end;

{ TfGov.OnOpen: `Self.PortraitPanel := GetByName('Gov' + race)`. eax = form, edx = the name. A mod panel for the planet, else
  the vanilla lookup }
function PortraitByName(form, name: Pointer): Pointer; register;
var planet, panel: Pointer; ownBG: Boolean;
begin
  gModChosen := False;
  panel := nil;
  ownBG := True;
  if Enabled(KEY_GOV_PANELS) then
  begin
    planet := CurrentPlanet;
    if IsObj(planet) then panel := ModPanel(form, planet, ownBG);
  end;
  if panel <> nil then
  begin
    gModChosen := ownBG;
    LogAt(gLog, LV_INFO, 'portrait panel ' + ObjLogName(panel) + ' instead of the vanilla ' + AnsiString(WideString(PWideChar(name))));
    Result := panel;
  end
  else
    Result := TFnGetByName(gOrigGetByName)(form, name);
end;

{ TfGov.OnOpen: the three `BG.SetImagePath(...)` calls (main pirate / pirate / race). eax = the BG image, edx = the path.
  A mod panel keeps the BG of its own config }
procedure BackgroundPath(img, path: Pointer); register;
var tags: TTagList; i: LongInt; bg: WideString;
begin
  if gModChosen then
  begin
    tags := TagCandidates(CurrentPlanet);
    for i := 0 to High(tags) do
    begin
      bg := '';
      if UseHdBackground then bg := MainStr('GovBGHD.' + tags[i]);
      if bg = '' then bg := MainStr('GovBG.' + tags[i]);
      if bg <> '' then
      begin
        bg := 'GI,' + bg;
        TFnSetPath(gOrigSetPath)(img, Pointer(bg));
        Exit;
      end;
    end;
    LogAt(gLog, LV_TRACE, 'BG of the mod panel is kept');
    Exit;
  end;
  TFnSetPath(gOrigSetPath)(img, path);
end;

{ TfGov.OnOpen (virtual, EAX=Self): hide the mod panels, then the vanilla routine (which asks PortraitByName) }
procedure HkOnOpen(Self: Pointer); register;
var planet: Pointer; i: LongInt;
begin
  { the vanilla routine dereferences the player's planet unconditionally (AV at 006C8599 when the player is not landed,
    e.g. a landing state dropped around the prison quest on a dominator planet): leave for the star map instead of crashing }
  if not IsObj(CurrentPlanet) then
  begin
    LogProblem(gLog, 'TfGov.OnOpen without a landed planet -> back to the star map (vanilla would crash)');
    if gAddrFormNext <> 0 then
    begin
      PByte(PPointer(gAddrFormNext)^)^ := SCREEN_STARMAP;
      PLongInt(PtrUInt(Self) + FORM_CLOSE_RESULT_OFF)^ := 1;     { RequestClose(1) }
      Exit;
    end;
  end;
  { TfGov.OnOpen moves the planet's stock into temporary slots before the
    equipment button is clicked, so variants must be assigned here. }
  EquipVariantShop(CurrentPlanet);
  gModChosen := False;
  DropPanels;
  try
    if Enabled(KEY_GOV_PANELS) then
    begin
      try
        planet := CurrentPlanet;
        if IsObj(planet) and LogOn(gLog, LV_INFO) then
          LogAt(gLog, LV_INFO, 'open: planet id=' + IntS(PlanetIdP(planet)^) + ' planetTag=[' + AnsiString(PlanetTagText(planet)) +
                '] starTag=[' + AnsiString(StarTagText(planet)) + ']');
        EnsurePanels(Self);
        for i := 0 to High(gPanels) do
          if not gPanels[i].Vanilla then ObjSetActive(gPanels[i].Obj, False);
      except
        LogProblem(gLog, 'exception while hiding the mod panels');
      end;
    end;
    TFnSelf(gOrigOpen)(Self);
  finally
    gModChosen := False;
    DropPanels;
  end;
end;

{ ---- layout for the screen resolution ------------------------------------------------------------------------------- }

{ the vanilla layout routine of one panel (nested in InitializeLayout): EAX = name, EDX = form, the parent frame is pushed
  (the caller pops it). The routine only reads HalfWidth at [fp-4] and Self at [fp-8] of that frame, so a frame of two
  words is enough }
procedure CallLayout(name, form, fp, fn: Pointer); assembler; nostackframe;
asm
  push ebx
  mov  ebx, [esp+8]
  push ecx
  call ebx
  pop  ecx
  pop  ebx
  ret  4
end;

{ the vanilla InitializeLayout lays out the eight panels it knows by name; run the same routine for the mod panels, once per
  InitializeLayout (it adds the screen's extra height to positions, so it is not idempotent) }
procedure LayoutModPanels(form: Pointer; half: LongInt);
var fr: array[0..2] of PtrInt; i: LongInt;
begin
  for i := 0 to High(gPanels) do
    if not gPanels[i].Vanilla then
    begin
      fr[0] := PtrInt(form); fr[1] := half; fr[2] := 0;
      CallLayout(Pointer(gPanels[i].Name), form, @fr[2], Pointer(gLayout));
      LogAt(gLog, LV_TRACE, 'layout of the mod panel ' + AnsiString(gPanels[i].Name) + ' (half width ' + IntS(half) + ')');
    end;
end;

{ TfGov.InitializeLayout (virtual, EAX=Self): vanilla first, then the layout of the mod panels }
procedure HkInitLayout(Self: Pointer); register;
var mp: Pointer;
begin
  TFnSelf(gOrigInit)(Self);
  if not (Enabled(KEY_GOV_PANELS) and gLayoutOk) then Exit;
  try
    try
      mp := TFnFindPath(Pointer(gFindPath))(Self, Pointer(WideString('MainPanel')));
      if mp <> nil then
      begin
        DropPanels;
        EnsurePanels(Self);
        LayoutModPanels(Self, PLongInt(PtrUInt(mp) + OBJ_OFS_W)^ div 2);
      end;
    except
      LogProblem(gLog, 'exception while laying out the mod panels -> left as configured');
    end;
  finally
    DropPanels;
  end;
end;

{ ---- city background ------------------------------------------------------------------------------------------------ }

{ TPlanet.GetGovernmentBackground returns the Bm path of the planet's city background (race based); a planet with a
  custom-faction tag (own, else the star's) gets the key its mod names in GovCity. 1 = the result is filled }
function CityBackground(planet, res: Pointer): LongInt; register;
var tags: TTagList; i: LongInt; v: WideString;
begin
  Result := 0;
  if (planet = nil) or (res = nil) then Exit;
  if not Enabled(KEY_GOV_PANELS) then Exit;
  tags := TagCandidates(planet);
  for i := 0 to High(tags) do
  begin
    if UseHdBackground then
    begin
      v := MainStr('GovCityHD.' + tags[i]);
      if v <> '' then
      begin
        PWideString(res)^ := 'GI,' + v;
        Result := 1;
        Exit;
      end;
    end;
    v := MainStr(MAIN_GOV_CITY + tags[i]);
    if v <> '' then
    begin
      PWideString(res)^ := 'GI,' + v;
      LogAt(gLog, LV_TRACE, 'city background of tag ' + AnsiString(tags[i]) + ' -> ' + AnsiString(v));
      Result := 1;
      Exit;
    end;
  end;
end;

{ eax = planet, edx = @result. The vanilla path continues through the SolHook trampoline. }
procedure CityBgTramp; assembler; nostackframe;
asm
  push eax
  push edx
  call CityBackground
  test eax, eax
  pop  edx
  pop  eax
  jz   @orig
  ret
@orig:
  jmp  dword ptr [gCityOrig]
end;

{ ---- install -------------------------------------------------------------------------------------------------------- }

{ masked compare of live bytes with "55 8B ?? 83": ?? = any byte }
function BytesMatchMask(addr: PtrUInt; const pat: AnsiString): Boolean;
var i, n, v: LongInt;

  function Hx(c: AnsiChar): LongInt;
  begin
    case c of
      '0'..'9': Result := Ord(c) - 48;
      'A'..'F': Result := Ord(c) - 55;
      'a'..'f': Result := Ord(c) - 87;
    else Result := 0;
    end;
  end;

begin
  Result := False; n := 0; i := 1;
  while i <= Length(pat) do
  begin
    while (i <= Length(pat)) and (pat[i] = ' ') do Inc(i);
    if i > Length(pat) then Break;
    if pat[i] <> '?' then
    begin
      v := Hx(pat[i]) * 16 + Hx(pat[i + 1]);
      if PByte(addr + PtrUInt(n))^ <> Byte(v) then Exit;
    end;
    Inc(n); Inc(i, 2);
  end;
  Result := True;
end;

function GovRulers_Install: Boolean;
var slot, orig, aCity, getByName, setPath: PtrUInt; i: LongInt;
begin
  Result := False;
  gLog := LogChannel('GovRulers', LOG_FAMILY);
  if not GeSymsOk(['TfGov.OnOpen.slot', 'TfGov.OnOpen', 'TfGov.InitializeLayout.slot', 'TfGov.InitializeLayout',
                   'TfGov.LayoutPortrait', 'TObjectGI.FindByNameRecursive', 'TMessageLoopGI.FindControlByPath',
                   'TMessageLoopGI.GetByName', 'F_ImageSetPath', 'F_Player', 'G_OwnerInfo', 'TPlanet.GetGovernmentBackground',
                   'SITE_GOV_PORTRAIT_GET', 'SITE_GOV_BG_PIRATEMAIN', 'SITE_GOV_BG_PIRATE', 'SITE_GOV_BG_RACE']) then
  begin LogProblem(gLog, 'symbols missing -> vanilla government screen'); Exit; end;
  gPlayer := GeSym('F_Player');
  gScreenWidthCell := GeSym('Gfx.GameScreenWidthCell');
  gScreenHeightCell := GeSym('Gfx.GameScreenHeightCell');
  gAddrFormNext := GeSym('P_GFormNext');     { 0 = unknown: the no-planet guard is then off }
  gFindPath := GeSym('TMessageLoopGI.FindControlByPath');
  gLayout := GeSym('TfGov.LayoutPortrait');

  slot := GeSym('TfGov.OnOpen.slot');
  orig := GeSym('TfGov.OnOpen');
  if PtrUInt(PPointer(slot)^) <> orig then
  begin LogProblem(gLog, 'TfGov.OnOpen VMT slot is not vanilla (foreign hook?) -> not installed'); Exit; end;
  Result := SolHookPtr(Api, 'GovRulers.OnOpen', GE_OWNER, slot, orig, @HkOnOpen, @gOrigOpen) = GH_OK;
  { the lookups inside the vanilla OnOpen }
  getByName := GeSym('TMessageLoopGI.GetByName');
  setPath := GeSym('F_ImageSetPath');
  Result := (SolHookCallSite(Api, 'GovRulers.Portrait', GE_OWNER, GeSym('SITE_GOV_PORTRAIT_GET'), getByName,
                             @PortraitByName, @gOrigGetByName) = GH_OK) and Result;
  for i := Low(SITE_BG) to High(SITE_BG) do
    Result := (SolHookCallSite(Api, 'GovRulers.' + SITE_BG[i], GE_OWNER, GeSym(SITE_BG[i]), setPath,
                               @BackgroundPath, @gOrigSetPath) = GH_OK) and Result;

  gLayoutOk := BytesMatchMask(gLayout, LayoutPattern);
  slot := GeSym('TfGov.InitializeLayout.slot');
  orig := GeSym('TfGov.InitializeLayout');
  if not gLayoutOk then
    LogProblem(gLog, 'TfGov.LayoutPortrait is not the expected routine (bytes differ) -> mod panels are not laid out')
  else if PtrUInt(PPointer(slot)^) <> orig then
    LogProblem(gLog, 'TfGov.InitializeLayout VMT slot is not vanilla (foreign hook?) -> mod panels are not laid out')
  else
    Result := (SolHookPtr(Api, 'GovRulers.InitLayout', GE_OWNER, slot, orig, @HkInitLayout, @gOrigInit) = GH_OK) and Result;

  aCity := GeSym('TPlanet.GetGovernmentBackground');
  Result := (SolHookEntryAuto(Api, 'GovRulers.CityBackground', GE_OWNER, aCity, '', @CityBgTramp, @gCityOrig) = GH_OK) and Result;
end;

end.
