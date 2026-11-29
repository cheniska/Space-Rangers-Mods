unit sz_state;
{ ============================================================================
  sz_state -- state and helpers SHARED by the space-zoom units (entity\ui_spacezoom + spacezoom\sz_*).

    ui_spacezoom : config, patch installation, per-frame setup, wheel, DrawUpdateRects dispatch
    sz_view      : screen <-> zoomed coordinates: mouse, cursor, edge scrolling, minimap rectangle
    sz_soft      : software back-end (scratch buffer, resample)
    sz_hw        : hardware back-end (D3D9 vertex / scissor transform)
    sz_state     : this unit -- the variables they share, the layer classification of the live tree
    sz_logic     : the pure rules (layer table, plan, zoom arithmetic) -- host-tested
    gi_tree      : TObjectGI tree layout and walking

  Rule: a variable lives here only if two or more of those units use it; everything else stays private to its unit.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

uses Windows, gi_tree, sz_logic;

const
  { ---- layout of this build (guarded by the symbol table's build gate) ---- }
  SM_OFF_MAPCTL       = $1F4;           { TfStarMap.MapControls: TPanelGI "MainPanel" }
  SM_OFF_UPDATERECTS  = $5C;            { TMessageLoopGI.UpdateRects: TArrayRectGR (FirstRect at +4) }
  SM_OFF_SAVEDPIX_CNT = $80;            { TMessageLoopGI.SavedPixelCount16 }

type
  PRectT = ^TRect;
  TFnSelf    = procedure(Self: Pointer); register;
  TFnRect    = procedure(Self: Pointer; R: PRectT); register;
  TFnMouse   = procedure(Self: Pointer; Ks: LongWord; Pt: PPoint); register;
  TFnBlocked = function(Self, Sender: Pointer; Pt: PPoint): ByteBool; register;

var
  { symbol-resolved addresses }
  gAddrScreenBuf: PtrUInt = 0;     { TGraphBufGR ScreenRenderBuffer (direct variable) }
  gCellHw: PtrUInt = 0;            { cell -> byte HardwareRenderingEnabled }
  gCellFullFrame: PtrUInt = 0;     { cell -> byte FullFrameRedrawRequested }
  gCellDevice: PtrUInt = 0;        { cell -> IDirect3DDevice9 variable }
  gCellHwnd: PtrUInt = 0;          { cell -> HWND variable }
  gCellScrW: PtrUInt = 0;          { cell -> Integer GameScreenWidth }
  gCellScrH: PtrUInt = 0;          { cell -> Integer GameScreenHeight }
  gFnUpdateAbs: PtrUInt = 0;       { TObjectGI.UpdateAbsolutePosition  EAX=Self }
  gFnUpdateHit: PtrUInt = 0;       { TObjectGI.UpdateSubtreeHitBounds  EAX=Self }

  { config (ui_spacezoom fills it) }
  gCfg: LongInt = 0;               { 0 unread, 1 on, -1 off/failed }
  gMin: Double = 0.4;
  gMax: Double = 3.0;
  gStep: Double = 1.12;
  gResetVk: LongInt = VK_HOME;
  gHw: Boolean = False;
  gDiag: Boolean = False;          { Lang SpaceZoom.Diag=1: extra SPZ_* log lines + draw-call probes (off by default) }
  gLayers: TSzLayers;              { world layer table (Lang SpaceZoom.Layer.*, or the built-in default) }

  { state }
  gZoom: Double = 1.0;             { target, changed by the wheel }
  gZoomF: Double = 1.0;            { snapshot for the frame being drawn }
  gActive: Boolean = False;        { zoomed this frame }
  gWasActive: Boolean = False;
  gForm: Pointer = nil;
  gMapCtl: Pointer = nil;
  gCtx: Boolean = False;           { inside a scratch context / HW bracket }
  gInFrame: Boolean = False;       { inside TfStarMap.DrawFrame }
  gFrameTick: LongWord = 0;        { GetTickCount of the last TfStarMap.DrawFrame }
  gMiniDirty: Boolean = False;     { the minimap rectangle has to be refitted }
  gPlan: TSzPlan;                  { passes of this frame }

  { frame geometry (DrawFrame sets the zoom centre; SzPassGeometry the visible region of one pass) }
  gR: TRect;                       { MapControls HitTestBounds }
  gCx, gCy: LongInt;               { zoom centre (screen) }
  gVw, gVh: LongInt;               { visible world size of the current pass, unzoomed pixels }
  gVx, gVy: LongInt;               { top-left of that region (screen coords) }
  gPassZ: Double = 1.0;            { zoom of the current pass }

  { originals of the TPanelGI virtuals (filled by SolHook) }
  gOrigErase, gOrigPrep, gOrigDUR, gOrigCommit: Pointer;
  gOrigBlocked: Pointer = nil;

function MkRect(l, t, r, b: LongInt): TRect;
function CellByte(cell: PtrUInt): PByte;
function SzHardware: Boolean;
procedure SzSetFullFrame;
{ The sprite classes (TRotateImage*GI.Draw) skip a sprite whose HitTestBounds lie outside 0..GameScreenWidth/Height: a fixed
  screen frame that does not zoom. While a pass draws a region larger than the screen, raise the frame to the region. }
procedure SzScreenLimitsEnter(w, h: LongInt);
procedure SzScreenLimitsLeave;
{ re-run the engine's position / hit-bound propagation for a subtree }
procedure SzUpdateSubtree(obj: Pointer);

{ visible world region of a pass with zoom zl, centred on (gCx, gCy), into gPassZ / gVw / gVh / gVx / gVy }
procedure SzPassGeometry(zl: Double);

{ which pass a child of MapControls belongs to: a layer-table index, SZ_G_MAIN (world) or SZ_G_HUD }
function SzGroupOf(c: Pointer): LongInt;
{ deactivate every active child NOT in `group` (so only that pass is drawn) }
procedure SzMaskToGroup(Self: Pointer; group: LongInt; var L: TGiMask);
{ deactivate the HUD children (hideHud) or the world children (not hideHud) }
procedure SzMaskHud(Self: Pointer; hideHud: Boolean; var L: TGiMask);
{ screen-sized named world layers cull to their own HitTestBounds = the real screen: give them the visible region }
procedure SzWidenWorld(Self: Pointer; const rc: TRect; var W: TGiWiden);
{ Is the raw screen point over an interactive HUD control the engine's IsMapPointBlocked does not know (buttons /
  panels that mods add to MapControls)? Leaf controls of the active HUD subtrees are tested by their bounds;
  screen-sized leaves (backgrounds) are skipped. }
function SzOverModHud(const raw: TPoint): Boolean;

implementation

function MkRect(l, t, r, b: LongInt): TRect;
begin
  Result.Left := l; Result.Top := t; Result.Right := r; Result.Bottom := b;
end;

function CellByte(cell: PtrUInt): PByte;
var p: Pointer;
begin
  Result := nil;
  p := PPointer(cell)^;
  if GiValid(p) then Result := PByte(p);
end;

function SzHardware: Boolean;
var b: PByte;
begin
  b := CellByte(gCellHw);
  Result := (b <> nil) and (b^ <> 0);
end;

var gSaveScrW, gSaveScrH: LongInt; gScrSaved: Boolean = False;

function CellInt(cell: PtrUInt): PLongInt;
var p: Pointer;
begin
  Result := nil;
  if cell = 0 then Exit;
  p := PPointer(cell)^;
  if GiValid(p) then Result := PLongInt(p);
end;

procedure SzScreenLimitsEnter(w, h: LongInt);
var pw, ph: PLongInt;
begin
  pw := CellInt(gCellScrW); ph := CellInt(gCellScrH);
  if (pw = nil) or (ph = nil) or gScrSaved then Exit;
  gSaveScrW := pw^; gSaveScrH := ph^; gScrSaved := True;
  if w > pw^ then pw^ := w;
  if h > ph^ then ph^ := h;
end;

procedure SzScreenLimitsLeave;
var pw, ph: PLongInt;
begin
  if not gScrSaved then Exit;
  pw := CellInt(gCellScrW); ph := CellInt(gCellScrH);
  if pw <> nil then pw^ := gSaveScrW;
  if ph <> nil then ph^ := gSaveScrH;
  gScrSaved := False;
end;

procedure SzSetFullFrame;
var b: PByte;
begin
  b := CellByte(gCellFullFrame);
  if b <> nil then b^ := 1;
end;

procedure SzUpdateSubtree(obj: Pointer);
begin
  TFnSelf(Pointer(gFnUpdateAbs))(obj);
  TFnSelf(Pointer(gFnUpdateHit))(obj);
end;

procedure SzPassGeometry(zl: Double);
begin
  gPassZ := zl;
  gVw := SzVisible(gR.Right - gR.Left, zl);
  gVh := SzVisible(gR.Bottom - gR.Top, zl);
  gVx := gCx - gVw div 2;
  gVy := gCy - gVh div 2;
end;

{ ---------------------------------------------------------------- world / HUD split }
{ The static StarMap layout puts the HUD (PanelMain, PanelSpace, PanelLoad, partner panel, Info* windows, buttons,
  FPS/Mods labels) INSIDE MapControls next to the world layers. Only the world must be zoomed:
    world = every world-anchored child (runtime-created ships, planets, ...) + the named children of the layer table
    HUD   = everything else (unnamed static children and unknown names)
  A table layer with Percent < 100 is its own pass (parallax); the rest is the main world pass. }

function SzGroupOf(c: Pointer): LongInt;
var i: LongInt;
begin
  if GiWorldAnchored(c) then begin Result := SZ_G_MAIN; Exit; end;
  i := SzLayerOf(gLayers, GiName(c));
  if i < 0 then Result := SZ_G_HUD
  else if gLayers.l[i].Percent >= 100 then Result := SZ_G_MAIN
  else Result := i;
end;

function PredNotGroup(c: Pointer; ctx: PtrInt): Boolean;
begin
  Result := SzGroupOf(c) <> ctx;
end;

function PredIsHud(c: Pointer; ctx: PtrInt): Boolean;
begin
  Result := (SzGroupOf(c) = SZ_G_HUD) = (ctx <> 0);
end;

function PredNamedWorld(c: Pointer; ctx: PtrInt): Boolean;
begin
  Result := (not GiWorldAnchored(c)) and (GiName(c) <> nil) and (SzGroupOf(c) <> SZ_G_HUD);
end;

procedure SzMaskToGroup(Self: Pointer; group: LongInt; var L: TGiMask);
begin
  GiMaskIf(Self, @PredNotGroup, group, L);
end;

procedure SzMaskHud(Self: Pointer; hideHud: Boolean; var L: TGiMask);
begin
  GiMaskIf(Self, @PredIsHud, Ord(hideHud), L);
end;

procedure SzWidenWorld(Self: Pointer; const rc: TRect; var W: TGiWiden);
begin
  GiWidenIf(Self, @PredNamedWorld, 0, rc, W);
end;

const
  HUD_MAX_DEPTH = 8;
  HUD_MAX_NODES = 2048;

var gHudNodes: LongInt;

function HudNodeHit(c: Pointer; const raw: TPoint; depth: LongInt): Boolean;
var k: Pointer; guard: LongInt; r: PGiRect; mw, mh: LongInt;
begin
  Result := False;
  if (gHudNodes >= HUD_MAX_NODES) or (not GiActive(c)) or GiWorldAnchored(c) then Exit;
  Inc(gHudNodes);
  if GiValid(GiFirstChild(c)) and (depth < HUD_MAX_DEPTH) then
  begin
    k := GiFirstChild(c);
    guard := 0;
    while GiValid(k) and (guard < GI_MAX_SIBLINGS) and (not Result) do
    begin
      Result := HudNodeHit(k, raw, depth + 1);
      k := GiNextSibling(k);
      Inc(guard);
    end;
    Exit;
  end;
  r := GiHitBounds(c);
  mw := (gR.Right - gR.Left) * 2 div 5;
  mh := (gR.Bottom - gR.Top) * 2 div 5;
  Result := (r^.Right - r^.Left > 0) and (r^.Bottom - r^.Top > 0)
    and (r^.Right - r^.Left < mw) and (r^.Bottom - r^.Top < mh)
    and (raw.X >= r^.Left) and (raw.X < r^.Right) and (raw.Y >= r^.Top) and (raw.Y < r^.Bottom);
end;

function SzOverModHud(const raw: TPoint): Boolean;
var c: Pointer; guard: LongInt;
begin
  Result := False;
  if not GiValid(gMapCtl) then Exit;
  gHudNodes := 0;
  c := GiFirstChild(gMapCtl);
  guard := 0;
  while GiValid(c) and (guard < GI_MAX_SIBLINGS) and (not Result) do
  begin
    if SzGroupOf(c) = SZ_G_HUD then Result := HudNodeHit(c, raw, 1);
    c := GiNextSibling(c);
    Inc(guard);
  end;
end;

end.
