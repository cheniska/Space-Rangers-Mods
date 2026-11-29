unit map_view;
{ ============================================================================
  map_view -- the galaxy-map VIEW hub (was starmap_fix.cpp / GalaxyGrowth.pas "starmap_fix"):
    * the aspect-ratio letterbox: rewrites the map's world window for a UNIFORM pixel scale that frames the
      whole galaxy, centered, then (multi-arm galaxy) slides the origin to the viewed cluster
    * the empty-system crash guard (the name-segment divisor can be 0 for an all-unowned system)
    * the owner/race colour override (Main Race.Color.<Name>)
  It is the hook at the render's transform step (every galaxy-map frame); other map entities plug into it
  instead of being called from it:
    MapView_AddFrameHandler   per-frame callbacks (cluster label, zoom/loupe one-shot init)
    MapView_Modifier          a window modifier applied to the computed view (the zoom)
  Screen rect (form+0xE0..0xEC) is simply whatever the "Map" config panel's own declared Size yields.
  Transcribed from the legacy GalaxyGrowth.pas; the hooks are SolHook detours/call-site replacements.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

type
  TMapViewModifier = procedure(var wW, wH, f0, f4: Extended; GX, GY, x0: Double);

var
  { last galaxy-map form pointer, cached while the map is open (immediate in-place refresh) }
  gMapForm: Pointer = nil;
  { True only while WE re-run the form's OnOpen (zoom refresh, cluster switch) }
  MapRefreshing: Boolean = False;
  MapView_Modifier: TMapViewModifier = nil;

{ the per-frame hook of the other map entities (cluster label, zoom/loupe one-shot init) is the SolHook event
  EV_MAP_FRAME (arg1 = the map form): subscribe with GeOn }

{ world window (origin f0/f4, span wW/wH) of the galaxy map for a screen rect E0..EC. b* = the same window
  BEFORE the modifier step (needed to crop the background textures). False = vanilla would have bailed out. }
function GgViewCompute(form: Pointer; E0, E4, E8, EC: LongInt;
  var f0, f4, wW, wH, bf0, bf4, bW, bH: Extended): Boolean;

{ immediate in-place refresh of the map form (what StarMapSwitchGalaxy and the zoom use) }
procedure GgClearMapChildren(form: Pointer); cdecl;
procedure GgRenderMap(form: Pointer); cdecl;

function MapView_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function MapView_TestActive: LongInt;
function MapView_TestDivisorHook: LongInt;
{$ENDIF}

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, bugfix, gg_syms, gg_types, arms_config, cluster_view, lang_reload;

var
  gEvFrame: LongInt = -1;       { SolHook event Map.Frame }
  gEvView: LongInt = -1;        { SolHook event Map.ViewReady }
  gOrigXform: Pointer = nil;    { SolHook trampoline: the displaced instruction(s) of the render's transform step }
  gDivOrig: Pointer = nil;      { the engine's name-segment divisor function }
  gZeroDivisorLogged: LongInt = 0;
  gMapViewActive: Byte = 0;     { publish only after both hooks and reload subscription succeed }

procedure RunFrameHandlers(form: Pointer);
begin
  SolEventRaiseIfAny(Api, gEvFrame, PtrUInt(form), 0);
end;

var
  gColorSeen: Boolean = False;
  gColorRoot: Pointer = nil;
  gColorTable: Pointer = nil;
  gClustCountCache: LongInt = -1;
  gColBuf: array[0..7] of Pointer;  { our stable BSTRs; the game's colour slots refer to these }
  gColOrig: array[0..7] of PtrUInt;
  gColCurrent: array[0..7] of PtrUInt;
  gColHooked: array[0..7] of Boolean;

function SysAllocString(text: PWideChar): Pointer; stdcall; external 'oleaut32.dll' name 'SysAllocString';
procedure SysFreeString(text: Pointer); stdcall; external 'oleaut32.dll' name 'SysFreeString';

procedure ColorReload;
begin
  gColorSeen := False;
end;

{ FIX (b): owner/race name-segment colours from Main `Race.Color.<Name>`.
  PlanetNone (owner 6) is baked garbage in vanilla; the rest keep their baked
  colour unless a key is present -- see the crash-fix memory note for why
  this matters (an all-unowned system's name divisor was 0). }
procedure ApplyRaceColors;
const
  OwnerKeys: array[0..7] of WideString = (
    'Race.Color.Maloc', 'Race.Color.Peleng', 'Race.Color.People',
    'Race.Color.Fei', 'Race.Color.Gaal', 'Race.Color.Kling',
    'Race.Color.None', 'Race.Color.PirateClan');
var base: Pointer; owner, r, g, b, rc: LongInt; slot: PPointer;
    newText: WideString; newBuf: Pointer; newValue, oldValue: PtrUInt; hookName: AnsiString; num: ShortString;
begin
  base := PPointer(G_OwnerInfo)^;
  if PtrUInt(base) < $10000 then Exit;
  if (gColorTable <> nil) and (gColorTable <> base) then
  begin
    GeLog('map_view: owner colour table changed; registered slots cannot be reused');
    Exit;
  end;
  gColorTable := base;
  for owner := 0 to 7 do
  begin
    slot := PPointer(PtrUInt(base) + LongWord(owner) * $20 + $1C);
    newText := '';
    if (LangRoot <> nil) and MainGetRgb(OwnerKeys[owner], r, g, b) then
      newText := '<color=' + GeIntToWS(r) + ',' + GeIntToWS(g) + ',' + GeIntToWS(b) + '>';
    newBuf := nil;
    if newText <> '' then
    begin
      newBuf := SysAllocString(PWideChar(newText));
      if newBuf = nil then begin GeLog('map_view: colour allocation failed'); Continue; end;
    end;
    Str(owner, num);
    hookName := 'MapView.RaceColor.' + AnsiString(num);
    if gColHooked[owner] then
    begin
      if newBuf <> nil then newValue := PtrUInt(newBuf)
      else newValue := gColOrig[owner];
      oldValue := PtrUInt(slot^);
      if newValue = oldValue then begin if newBuf <> nil then SysFreeString(newBuf); Continue; end;
      rc := SolHookUpdateDataPtr(Api, hookName, GE_OWNER, oldValue, newValue);
      if rc <> GH_OK then begin if newBuf <> nil then SysFreeString(newBuf); GeLog('map_view: colour update refused for owner ' + AnsiString(num)); Continue; end;
      if gColBuf[owner] <> nil then SysFreeString(gColBuf[owner]);
      gColCurrent[owner] := newValue;
      gColBuf[owner] := newBuf;
    end
    else if newBuf <> nil then
    begin
      newValue := PtrUInt(newBuf);
      oldValue := PtrUInt(slot^);
      rc := SolHookDataPtr(Api, hookName, GE_OWNER, PtrUInt(slot), oldValue, Pointer(newValue));
      if rc <> GH_OK then begin SysFreeString(newBuf); GeLog('map_view: colour hook refused for owner ' + AnsiString(num)); Continue; end;
      gColOrig[owner] := oldValue;
      gColCurrent[owner] := newValue;
      gColBuf[owner] := newBuf;
      gColHooked[owner] := True;
    end;
  end;
end;

{ ---- galaxy-map immediate refresh (StarMapSwitchGalaxy) ------------------- }
procedure GgClearMapChildren(form: Pointer); cdecl; assembler;
asm
  push esi
  push edi
  mov  eax, form
  mov  eax, [eax+0D4h]
  mov  esi, [eax+4]
@loop_start:
  test esi, esi
  jz   @done
  mov  edi, [esi+010h]
  xor  edx, edx
  mov  eax, esi
  mov  ecx, [eax]
  call dword ptr [ecx+028h]
  mov  eax, esi
  push ebx
  mov  ebx, dword ptr [F_TObjectFree]
  call ebx
  pop  ebx
  mov  esi, edi
  jmp  @loop_start
@done:
  pop  edi
  pop  esi
end;

procedure GgRenderMap(form: Pointer); cdecl; assembler;
asm
  push ebx
  mov  eax, form
  mov  ebx, dword ptr [F_RenderMap]
  call ebx
  pop  ebx
end;

{ FIX #1 + multi-cluster slide: reads the (already game-set) screen rect and
  rewrites the world origin/span for a UNIFORM pixel scale (square pixels)
  that letterboxes the whole galaxy, centered; then, for a multi-cluster
  galaxy, slides the world origin to the viewed cluster. Called every
  galaxy-map frame with the form pointer. }
{ world window (origin f0/f4, span wW/wH) of the galaxy map for a screen rect
  E0..EC. b* = the same window BEFORE the zoom step (needed to crop the
  background textures). False = vanilla would have bailed out. }
function GgViewCompute(form: Pointer; E0, E4, E8, EC: LongInt;
  var f0, f4, wW, wH, bf0, bf4, bW, bH: Extended): Boolean;
var GX, GY, homeX, homeY: LongInt;
    spanX, spanY, sx, sy, s: Extended;
    idx: LongInt; star: Pointer; camX: Single; x0: Extended;
begin
  Result := False;
  x0 := 0.0;
  homeX := MAPXVal; homeY := MAPYVal;
  GX := homeX; GY := homeY;
  gClustCountCache := GgGetGalaxyCount;
  idx := 0;
  if gClustCountCache > 1 then
  begin
    gMapForm := form;
    if (gViewCluster >= 0) and (gViewCluster < gClustCountCache) then idx := gViewCluster
    else begin
      star := PPointer(P_PlayerStar)^;
      if PtrUInt(star) > $10000 then camX := StarXP(star)^
      else camX := PSingle(P_CamCenter)^;
      idx := GgArmIndexForX(camX, homeX);
    end;
    GX := GgGetArmSizeX(idx, homeX);
    GY := GgGetArmSizeY(idx, homeY);
    x0 := GgArmOriginX(idx, homeX);
  end;

  spanX := E8 - E0 + 1;
  spanY := EC - E4 + 1;
  if (GX <= 0) or (GY <= 0) or (spanX <= 0.0) or (spanY <= 0.0) then Exit;

  sx := spanX / GX;                 { candidate px-per-world if fit by width  }
  sy := spanY / GY;                 { ... by height                           }
  if sx < sy then s := sx else s := sy;      { uniform scale = min => whole galaxy fits }
  wW := spanX / s;                  { world units spanning screen width  (>=GX) }
  wH := spanY / s;                  { world units spanning screen height (>=GY) }
  f0 := x0 + GX * 0.5 - wW * 0.5;   { centre the selected arm }
  f4 := GY * 0.5 - wH * 0.5;        { ... vertically }

  bf0 := f0; bf4 := f4; bW := wW; bH := wH;
  if Assigned(MapView_Modifier) then MapView_Modifier(wW, wH, f0, f4, GX, GY, x0);
  Result := True;
end;

procedure ApplyFix(form: Pointer); register;
var E0, E4, E8, EC: LongInt;
    wW, wH, f0, f4, bf0, bf4, bW, bH: Extended;
begin
  if PtrUInt(form) < $10000 then Exit;

  gMapForm := form;    { an immediate refresh of the open map (cluster switch, map marker) }
  if (not gColorSeen) or (gColorRoot <> LangRoot) then
  begin
    gColorRoot := LangRoot;
    gColorSeen := True;
    ApplyRaceColors;
  end;
  { the other map entities (cluster label, zoom/pan one-shot init, loupe one-shot init) hang here }
  RunFrameHandlers(form);

  { the letterbox is a bug fix (Lang DLLSettings.BugFix.MapLetterbox); the map zoom and a multi-arm galaxy are built on the same
    framing, so they bring it with them }
  if not (BugFixOn(bfMapLetterbox) or Assigned(MapView_Modifier) or (GgGetGalaxyCount > 1)) then Exit;

  E0 := PLongInt(PtrUInt(form) + $E0)^;
  E4 := PLongInt(PtrUInt(form) + $E4)^;
  E8 := PLongInt(PtrUInt(form) + $E8)^;
  EC := PLongInt(PtrUInt(form) + $EC)^;
  if not GgViewCompute(form, E0, E4, E8, EC, f0, f4, wW, wH, bf0, bf4, bW, bH) then Exit;

  PSingle(PtrUInt(form) + $F0)^ := f0;
  PSingle(PtrUInt(form) + $F4)^ := f4;
  PSingle(PtrUInt(form) + $F8)^ := wW;
  PSingle(PtrUInt(form) + $FC)^ := wH;
  SolEventRaiseIfAny(Api, gEvView, PtrUInt(form), 0);
end;


{ The name-segment divisor may be zero for an all-unowned system. The call
  site immediately divides by its result, so zero must always become one;
  a Lang flag cannot safely disable this guard while the hook is installed. }
procedure NoteZeroDivisor; register;
begin
  if InterlockedCompareExchange(gZeroDivisorLogged, 1, 0) <> 0 then Exit;
  if BugFixOn(bfMapEmptySystem) then
    GeLog('map_view: zero faction divisor clamped to 1; MapEmptySystem=1')
  else
    GeLog('map_view: zero faction divisor clamped to 1; MapEmptySystem=0 or Lang unavailable');
end;

procedure DivisorHook; assembler; nostackframe;
asm
  push ebx
  mov  ebx, dword ptr [gDivOrig]
  call ebx                    { EAX = star already in place -> EAX = sub_861940(star) }
  pop  ebx
  test eax, eax
  jnz  @nz
  call NoteZeroDivisor
  mov  eax, 1                 { 0 owner-races -> divide by 1 (whole name) }
@nz:
  ret
end;


{ Mid-function hook @ the render's `mov ecx,[ebx+0D4h]` (TfGalaxy2.OnOpen, right after the transform stores):
  calls ApplyFix(form); the displaced instruction runs in SolHook's trampoline afterwards.
  BUILD-SPECIFIC FACT (2026-10-06, O+): the form (Self) is held in EBX; before that build it was the frame slot [ebp-4]
  (the site then began with `mov eax,[ebp-4]`). The install pattern pins the register. }
procedure StarmapXformHook; assembler; nostackframe;
asm
  pushfd
  cmp  byte ptr [gMapViewActive], 0
  jne  @active
  popfd
  jmp  dword ptr [gOrigXform]
@active:
  popfd
  mov  eax, ebx               { form (Self of OnOpen) }
  pushad
  pushfd
  call ApplyFix                { EAX=form already in place }
  popfd
  popad
  jmp  dword ptr [gOrigXform]
end;

function MapView_Install: Boolean;
const
  XformPattern = '8B 8B D4 00 00 00';     { mov ecx,[ebx+0D4h] }
var r1, r2: LongInt;
begin
  Result := False;
  if gMapViewActive <> 0 then Exit(True);
  if not GgSymsResolve(['DIV_CALL_AT', 'F_RenderMap', 'F_StarFactionCnt', 'F_TObjectFree',
    'G_OwnerInfo', 'P_CamCenter', 'P_LangMapX', 'P_LangMapY', 'P_PlayerStar',
    'SITE_STARMAP_XFORM_ADDR']) then begin GeLog('map_view: symbols missing -> vanilla galaxy map'); Exit; end;
  gEvFrame := SolEventId(Api, EV_MAP_FRAME);
  gEvView := SolEventId(Api, EV_MAP_VIEW);
  r1 := SolHookSiteAuto(Api, 'MapView.StarmapXform', GE_OWNER, SITE_STARMAP_XFORM_ADDR, XformPattern,
                        @StarmapXformHook, @gOrigXform);
  {$IFDEF GE_TESTHOOKS}
  if GetEnvironmentVariableA('SOL_TEST_PARTIAL', nil, 0) > 0 then r2 := GH_E_BADSPEC else
  {$ENDIF}
  r2 := SolHookCallSite(Api, 'MapView.DivisorGuard', GE_OWNER, DIV_CALL_AT, F_StarFactionCnt,
                        @DivisorHook, @gDivOrig);
  if (r1 <> GH_OK) or (r2 <> GH_OK) then Exit;
  if not LangReload_Subscribe(@ColorReload) then Exit;
  gMapViewActive := 1;
  Result := True;
end;

{$IFDEF GE_TESTHOOKS}
function MapView_TestActive: LongInt;
begin Result := gMapViewActive; end;

function TestDivisorZero(star: Pointer): LongInt; register;
begin Result := 0; end;
function TestDivisorSeven(star: Pointer): LongInt; register;
begin Result := 7; end;

function MapView_TestDivisorHook: LongInt;
type TDivisorFn = function(star: Pointer): LongInt; register;
var saved: Pointer;
begin
  Result := 0;
  saved := gDivOrig;
  try
    gDivOrig := @TestDivisorZero;
    if TDivisorFn(@DivisorHook)(nil) <> 1 then Exit(1);
    gDivOrig := @TestDivisorSeven;
    if TDivisorFn(@DivisorHook)(nil) <> 7 then Exit(2);
  finally
    gDivOrig := saved;
  end;
end;
{$ENDIF}

end.
