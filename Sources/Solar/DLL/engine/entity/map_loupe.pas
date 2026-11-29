unit map_loupe;
{ ============================================================================
  map_loupe -- the galaxy-map MAGNIFIER (Lang DLLSettings.Galaxy.MapLoupe=1, default OFF): while the key (default
  Shift) is held and the cursor is over the map panel of TfGalaxy2, a square of MapLoupeSize px (default 150)
  centred on the cursor shows the already rendered frame magnified MapLoupeZoom times (nearest). Hooked at the
  `call sub_4D25E0` in TMessageLoopGI.Run (after DrawQueuedUpdateRects, before the frame is presented), so the
  square follows the cursor every frame. Software renderer: a CPU buffer copy; hardware (D3D9): StretchRect of
  the area around the cursor through a temporary render-target surface. Independent of the zoom.
  Transcribed from the legacy GalaxyGrowth.pas.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

function MapLoupe_Install: Boolean;

{ test builds only: the patch step without a Lang config }
function MapLoupe_TestInstall: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, gg_syms, map_view;

var
  gLoopFrameOrig: Pointer = nil;     { the engine's present-frame counter function (original call target) }
  gLoupePatched: Boolean = False;    { the Run call site is retargeted once; the settings are re-read on every Lang reload }
  gLoupeMode: LongInt = -1;          { -1 unchecked, 0 off, 1 on }
  gLoupeLangRoot: Pointer = nil;           { Lang root at the OFF decision: a reloaded config (new game / mods changed) re-checks }

{ ---- galaxy-map magnifier (Lang DLLSettings.Galaxy.MapLoupe=1, default OFF) ----
  While the key (default Shift) is held and the cursor is over the map panel of
  TfGalaxy2, a square of MapLoupeSize px (default 150) centred on the cursor shows
  the already rendered frame magnified MapLoupeZoom times (nearest). Hooked at the
  `call sub_4D25E0` in TMessageLoopGI.Run (after DrawQueuedUpdateRects, before the
  frame is presented), so the square follows the cursor every frame. Software
  renderer only (16/32 bpp CPU buffer). While active a full-form update rect is
  queued so the next frame is drawn clean and the square never leaves a trail. }
const
  LOUPE_MAXSRC = 200;
  OFF_GI_ABSPOS = $70;    { TObjectGI.AbsolutePosition (TPoint) }

type
  TFnQueueRect = procedure(Self, R: Pointer); register;

var
  gLoupeSize: LongInt = 150;
  gLoupeK: LongInt = 2;
  gLoupeVk: LongInt = VK_SHIFT;
  gLoupeSnap: array[0..LOUPE_MAXSRC * LOUPE_MAXSRC - 1] of LongWord;
  gLoupeHwLogged: Boolean = False;

procedure GgLoupeDraw(cx, cy: LongInt);
var scr: Pointer; W, H, pitch, bpp, srcN, dsz, ox, oy, dx0, dy0, x, y, sx, sy, px, py: LongInt;
    pix, row: PByte; v: LongWord; white: LongWord;
begin
  scr := PPointer(G_ScreenBuf)^;
  if PtrUInt(scr) < $10000 then Exit;
  if PByte(PtrUInt(scr) + $21)^ <> 0 then Exit;          { texture-backed buffer: unsupported }
  pix := PPointer(PtrUInt(scr) + $10)^;
  if pix = nil then Exit;
  W := PLongInt(PtrUInt(scr) + 4)^; H := PLongInt(PtrUInt(scr) + 8)^;
  pitch := PLongInt(PtrUInt(scr) + $C)^; bpp := PLongInt(PtrUInt(scr) + $1C)^;
  if (bpp <> 2) and (bpp <> 4) then Exit;
  if (W < 8) or (H < 8) then Exit;
  srcN := gLoupeSize div gLoupeK;
  if srcN > LOUPE_MAXSRC then srcN := LOUPE_MAXSRC;
  if srcN < 4 then Exit;
  dsz := srcN * gLoupeK;
  ox := cx - srcN div 2; oy := cy - srcN div 2;          { source square (clamped to the screen) }
  dx0 := cx - dsz div 2; dy0 := cy - dsz div 2;          { destination square }
  for y := 0 to srcN - 1 do
  begin
    sy := oy + y; if sy < 0 then sy := 0; if sy >= H then sy := H - 1;
    row := pix + sy * pitch;
    for x := 0 to srcN - 1 do
    begin
      sx := ox + x; if sx < 0 then sx := 0; if sx >= W then sx := W - 1;
      if bpp = 2 then gLoupeSnap[y * srcN + x] := PWord(row)[sx]
      else gLoupeSnap[y * srcN + x] := PLongWord(row)[sx];
    end;
  end;
  if bpp = 2 then white := $FFFF else white := $00FFFFFF;
  for y := 0 to dsz - 1 do
  begin
    py := dy0 + y;
    if (py < 0) or (py >= H) then Continue;
    row := pix + py * pitch;
    for x := 0 to dsz - 1 do
    begin
      px := dx0 + x;
      if (px < 0) or (px >= W) then Continue;
      if (x = 0) or (y = 0) or (x = dsz - 1) or (y = dsz - 1) then v := white
      else v := gLoupeSnap[(y div gLoupeK) * srcN + (x div gLoupeK)];
      if bpp = 2 then PWord(row)[px] := Word(v) else PLongWord(row)[px] := v;
    end;
  end;
end;

{ ---- hardware (D3D9) path: copy the area around the cursor from the current render
  target into a temporary RT surface, then StretchRect it back magnified (POINT). ---- }
const
  D3DV_GETRT = 38; D3DV_CREATERT = 28; D3DV_STRETCH = 34; D3DV_COLORFILL = 35;

type
  TFnD3dGetRT   = function(Dev: Pointer; Idx: LongWord; out Surf: Pointer): LongInt; stdcall;
  TFnD3dCreateRT= function(Dev: Pointer; W, H, Fmt, MS, MSQ: LongWord; Lockable: LongBool; out Surf: Pointer; Shared: Pointer): LongInt; stdcall;
  TFnD3dStretch = function(Dev, Src: Pointer; SrcR: PRect; Dst: Pointer; DstR: PRect; Filter: LongWord): LongInt; stdcall;
  TFnD3dFill    = function(Dev, Surf: Pointer; R: PRect; Color: LongWord): LongInt; stdcall;
  TFnD3dGetDesc = function(Surf: Pointer; Desc: PLongWord): LongInt; stdcall;
  TFnD3dRelease = function(Obj: Pointer): LongWord; stdcall;

var
  gLoupeHwErrLogged: Boolean = False;
  gLoupeHwInfoLogged: Boolean = False;

function D3dSlot(obj: Pointer; idx: LongInt): Pointer;
begin Result := PPointer(PtrUInt(PPointer(obj)^) + PtrUInt(idx) * 4)^; end;

procedure GgLoupeDrawHw(cx, cy: LongInt);
var p, dev, rt, temporary: Pointer; desc: array[0..7] of LongWord; bbW, bbH, lw, lh, sN, dsz, ox, oy, dx0, dy0, th: LongInt;
    fx: Double; scr: Pointer; sr, dr, br: TRect; hr: LongInt;

  procedure Fail(code: LongInt);
  begin
    if not gLoupeHwErrLogged then begin gLoupeHwErrLogged := True; GeLogNum('map_loupe', 'LOUPE_HW_FAIL', code, hr); end;
  end;
begin
  hr := 0;
  p := PPointer(C_D3DDevice)^;
  if PtrUInt(p) <= $10000 then Exit;
  dev := PPointer(p)^;
  if PtrUInt(dev) <= $10000 then Exit;
  rt := nil; temporary := nil;
  hr := TFnD3dGetRT(D3dSlot(dev, D3DV_GETRT))(dev, 0, rt);
  if (hr <> 0) or (rt = nil) then begin Fail(1); Exit; end;
  try
    hr := TFnD3dGetDesc(D3dSlot(rt, 12))(rt, @desc[0]);
    if hr <> 0 then begin Fail(2); Exit; end;
    bbW := desc[6]; bbH := desc[7];                     { D3DSURFACE_DESC: Format@0 ... Width@24 Height@28 }
    if (bbW < 64) or (bbH < 64) then Exit;
    lw := bbW; lh := bbH;
    scr := PPointer(G_ScreenBuf)^;
    if PtrUInt(scr) > $10000 then
    begin
      if PLongInt(PtrUInt(scr) + 4)^ > 0 then lw := PLongInt(PtrUInt(scr) + 4)^;
      if PLongInt(PtrUInt(scr) + 8)^ > 0 then lh := PLongInt(PtrUInt(scr) + 8)^;
    end;
    if not gLoupeHwInfoLogged then begin gLoupeHwInfoLogged := True; GeLogNum('map_loupe', 'LOUPE_HW_INFO', bbW, bbH); GeLogNum('map_loupe', 'LOUPE_HW_LOGICAL', lw, lh); GeLogNum('map_loupe', 'LOUPE_HW_FMT', desc[0], desc[4]); end;
    fx := bbW / lw;
    sN := Round((gLoupeSize div gLoupeK) * fx);
    if sN < 4 then Exit;
    if sN * gLoupeK > bbW then sN := bbW div gLoupeK;
    if sN * gLoupeK > bbH then sN := bbH div gLoupeK;
    dsz := sN * gLoupeK;
    cx := Round(cx * fx); cy := Round(cy * (bbH / lh));
    ox := cx - sN div 2;  if ox < 0 then ox := 0;  if ox > bbW - sN then ox := bbW - sN;
    oy := cy - sN div 2;  if oy < 0 then oy := 0;  if oy > bbH - sN then oy := bbH - sN;
    dx0 := cx - dsz div 2; if dx0 < 0 then dx0 := 0; if dx0 > bbW - dsz then dx0 := bbW - dsz;
    dy0 := cy - dsz div 2; if dy0 < 0 then dy0 := 0; if dy0 > bbH - dsz then dy0 := bbH - dsz;
    { Release the default-pool target before returning to the message loop. }
    hr := TFnD3dCreateRT(D3dSlot(dev, D3DV_CREATERT))(dev, sN, sN, desc[0], 0, 0, False, temporary, nil);
    if (hr <> 0) or (temporary = nil) then begin Fail(3); Exit; end;
    sr.Left := ox; sr.Top := oy; sr.Right := ox + sN; sr.Bottom := oy + sN;
    dr.Left := dx0; dr.Top := dy0; dr.Right := dx0 + dsz; dr.Bottom := dy0 + dsz;
    hr := TFnD3dStretch(D3dSlot(dev, D3DV_STRETCH))(dev, rt, @sr, temporary, nil, 0);
    if hr <> 0 then begin Fail(4); Exit; end;
    hr := TFnD3dStretch(D3dSlot(dev, D3DV_STRETCH))(dev, temporary, nil, rt, @dr, 1);
    if hr <> 0 then begin Fail(5); Exit; end;
    th := 2;                                             { 2 px white frame }
    br := dr; br.Bottom := br.Top + th;      TFnD3dFill(D3dSlot(dev, D3DV_COLORFILL))(dev, rt, @br, $FFFFFFFF);
    br := dr; br.Top := br.Bottom - th;      TFnD3dFill(D3dSlot(dev, D3DV_COLORFILL))(dev, rt, @br, $FFFFFFFF);
    br := dr; br.Right := br.Left + th;      TFnD3dFill(D3dSlot(dev, D3DV_COLORFILL))(dev, rt, @br, $FFFFFFFF);
    br := dr; br.Left := br.Right - th;      TFnD3dFill(D3dSlot(dev, D3DV_COLORFILL))(dev, rt, @br, $FFFFFFFF);
  finally
    try
      if temporary <> nil then TFnD3dRelease(D3dSlot(temporary, 2))(temporary);
    finally
      TFnD3dRelease(D3dSlot(rt, 2))(rt);
    end;
  end;
end;

{ stdcall: called from LoupeCallWrap with the TMessageLoopGI.Run Self }
procedure GgLoupeFrame(form: Pointer); stdcall;
var cell, map, hwcell: Pointer; hw: HWND; pt: TPoint; ax, ay, mw, mh: LongInt;
begin
  if (gLoupeMode <> 1) or MapRefreshing or (PtrUInt(form) < $10000) then Exit;
  if PPointer(form)^ <> Pointer(VMT_GALMAP_VMT) then Exit;     { only the galaxy-map form }
  try
    if (GetAsyncKeyState(gLoupeVk) and $8000) = 0 then Exit;
    cell := PPointer(P_GameHwndCell)^;
    if PtrUInt(cell) <= $10000 then Exit;
    hw := HWND(PPointer(cell)^);
    if (hw = 0) or (GetForegroundWindow <> hw) then Exit;
    if not (GetCursorPos(pt) and ScreenToClient(hw, pt)) then Exit;
    map := PPointer(PtrUInt(form) + $D4)^;
    if PtrUInt(map) < $10000 then Exit;
    ax := PLongInt(PtrUInt(map) + OFF_GI_ABSPOS)^; ay := PLongInt(PtrUInt(map) + OFF_GI_ABSPOS + 4)^;
    mw := PLongInt(PtrUInt(map) + $28)^; mh := PLongInt(PtrUInt(map) + $2C)^;
    if (pt.X < ax) or (pt.Y < ay) or (pt.X >= ax + mw) or (pt.Y >= ay + mh) then Exit;
    hwcell := PPointer(C_HwRender)^;
    if (PtrUInt(hwcell) > $10000) and (PByte(hwcell)^ <> 0) then GgLoupeDrawHw(pt.X, pt.Y)
    else GgLoupeDraw(pt.X, pt.Y);
    { redraw the whole form next frame so the square leaves no trail }
    TFnQueueRect(Pointer(F_QueueUpdateRect))(form, Pointer(PtrUInt(form) + $48));
  except
  end;
end;

{ replaces `call sub_4D25E0` (increments the present counter, returns AL=1) in Run }
procedure LoupeCallWrap; assembler; nostackframe;
asm
  push dword ptr [ebp-4]
  call GgLoupeFrame
  jmp dword ptr [gLoopFrameOrig]
end;

procedure GgLoupeInit;
var v: LongInt;
begin
  gLoupeMode := 0; gLoupeLangRoot := LangRoot;
  if LangGetInt('DLLSettings.Galaxy.MapLoupe', 0) <= 0 then begin GeLogNum('map_loupe', 'LOUPE_OFF', 0, 0); Exit; end;
  v := LangGetInt('DLLSettings.Galaxy.MapLoupeSize', 150);  if v < 60 then v := 60;  if v > 400 then v := 400;
  gLoupeSize := v;
  v := LangGetInt('DLLSettings.Galaxy.MapLoupeZoom', 2);    if v < 2 then v := 2;    if v > 8 then v := 8;
  gLoupeK := v;
  gLoupeVk := VK_SHIFT;
  v := LangGetInt('DLLSettings.Galaxy.MapLoupeKey', VK_SHIFT);
  if (v > 0) and (v < 255) then gLoupeVk := v;
  if not gLoupePatched then
  begin
    if SolHookCallSite(Api, 'MapLoupe.Frame', GE_OWNER, CALL_LOOPFRAME_AT, F_LoopFrameFn, @LoupeCallWrap,
                       @gLoopFrameOrig) <> GH_OK then begin GeLogNum('map_loupe', 'LOUPE_PATCH_FAIL', 0, 0); Exit; end;
    gLoupePatched := True;
  end;
  gLoupeMode := 1;
  GeLogNum('map_loupe', 'LOUPE_ON', gLoupeSize, gLoupeK);
end;

procedure LoupeFrame(form: Pointer);
begin
  if (gLoupeMode < 0) or (LangRoot <> gLoupeLangRoot) then GgLoupeInit;
end;

procedure LoupeFrameEvent(arg1, arg2: PtrUInt); cdecl;
begin
  LoupeFrame(Pointer(arg1));
end;

function MapLoupe_TestInstall: Boolean;
begin
  gLoupeMode := -1;
  if SolHookCallSite(Api, 'MapLoupe.Frame', GE_OWNER, CALL_LOOPFRAME_AT, F_LoopFrameFn, @LoupeCallWrap,
                     @gLoopFrameOrig) = GH_OK then begin gLoupePatched := True; gLoupeMode := 1; Result := True; end
  else Result := False;
end;

function MapLoupe_Install: Boolean;
begin
  Result := False;
  if not GgSymsResolve(['CALL_LOOPFRAME_AT', 'F_LoopFrameFn', 'F_QueueUpdateRect',
    'Gfx.D3DDeviceCell', 'Gfx.HardwareRenderingEnabledCell', 'Gfx.ScreenRenderBuffer',
    'P_GameHwndCell', 'P_Galaxy', 'P_LangMapX', 'P_LangMapY', 'VMT_GALMAP_VMT']) then
  begin GeLog('map_loupe: symbols missing -> no galaxy-map magnifier'); Exit; end;
  GeOn(EV_MAP_FRAME, @LoupeFrameEvent);
  Result := True;
end;

end.
