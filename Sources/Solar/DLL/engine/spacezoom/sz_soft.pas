unit sz_soft;
{ ============================================================================
  sz_soft -- SOFTWARE back-end of the space zoom (HardwareRenderingEnabled = 0, 16/32-bit CPU blitters).

  One pass of the plan (a parallax layer or the world) is run in a "scratch context": ScreenRenderBuffer is swapped
  to a private buffer of the size of the visible region of that pass (W/z x H/z) -- the engine does the very same for
  its minimap (TSpaceSE.DrawMinimap) -- and the panel's ScrollOffset is shifted so that buffer pixel (0,0) is the
  top-left of that region. The buffer starts as a copy of the screen (and a second copy is kept untouched); after the
  pass only the pixels the layer CHANGED are resampled onto the screen, so whatever was on the screen before the pass
  (the backdrop picture, the layers of earlier passes) is never stretched -- the same rule as the hardware path.

  The restore-saved-pixels lists record offsets into whichever buffer was active, so while zoomed they are discarded
  (RestoreSavedPixels16 / RestoreSavedLines call sites in TfStarMap.DrawFrame are wrapped).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

uses Windows, Math, gh_types, gh_client, sol_engine, gi_tree, sz_logic, sz_state;

var
  gSkipRestore: Byte = 0;          { read by the asm wrappers: set per frame by DrawFrame }

{ allocate the scratch for the biggest region of this frame's plan; False = cannot zoom in software this frame }
procedure SzSoftReleaseScratch;
function SzSoftPrepare: Boolean;
{ the whole zoomed DrawUpdateRects of MapControls }
procedure SzSoftDraw(Self: Pointer; Clip: PRectT; node: Pointer);
{ the TPanelGI Erase / Prepare / Commit hooks: the world runs in the scratch context, the HUD after it in the real one }
procedure HkErase(Self: Pointer); register;
procedure HkPrep(Self: Pointer); register;
procedure HkCommit(Self: Pointer); register;
{ redirect the two restore-saved-pixels call sites of TfStarMap.DrawFrame }
procedure SzSoftInstall;

implementation

const
  { TGraphBufGR fields }
  GB_W = $04; GB_H = $08; GB_PITCH = $0C; GB_PIXELS = $10;
  GB_BYTESPP = $1C; GB_USETEX = $20; GB_USESTEXSTORE = $21;
  GB_TEXTURE = $24; GB_TEXLOCKED = $28; GB_SIZE = $2C;

var
  gSObj: Pointer = nil;            { the scratch TGraphBufGR (clone of the real one) }
  gSMem: Pointer = nil;            { its pixels }
  gSInit: Pointer = nil;           { pristine copy of the pixels the pass started from }
  gSCap: LongInt = 0;
  gInitCap: LongInt = 0;
  gSampledInit: Boolean = False;
  gSPitch: LongInt = 0;
  gSBpp: LongInt = 0;
  gSaveBuf: Pointer = nil;
  gSaveScroll: TPoint;
  gSaveBounds: TRect;
  gRestorePixOrig: Pointer = nil;      { jumped to by RestorePixWrap }
  gRestoreLinesOrig: Pointer = nil;    { jumped to by RestoreLinesWrap }

{ ---------------------------------------------------------------- scratch buffer }

procedure SzSoftReleaseScratch;
begin
  if gSMem <> nil then HeapFree(GetProcessHeap, 0, gSMem);
  if gSInit <> nil then HeapFree(GetProcessHeap, 0, gSInit);
  if gSObj <> nil then HeapFree(GetProcessHeap, 0, gSObj);
  gSMem := nil; gSInit := nil; gSObj := nil;
  gSCap := 0; gInitCap := 0;
end;

function SzScreenRect(real: Pointer): TRect;
begin
  Result := gR;
  if Result.Left < 0 then Result.Left := 0;
  if Result.Top < 0 then Result.Top := 0;
  if Result.Right > PLongInt(PtrUInt(real) + GB_W)^ then
    Result.Right := PLongInt(PtrUInt(real) + GB_W)^;
  if Result.Bottom > PLongInt(PtrUInt(real) + GB_H)^ then
    Result.Bottom := PLongInt(PtrUInt(real) + GB_H)^;
end;

function SzEnsureScratch(real: Pointer; vw, vh: LongInt): Boolean;
var bpp, pitch, need, initNeed: LongInt; area: Int64; clip: TRect;
begin
  Result := False;
  bpp := PLongInt(PtrUInt(real) + GB_BYTESPP)^;
  if (bpp <> 2) and (bpp <> 4) then Exit;
  pitch := (vw * bpp + 3) and (not 3);
  need := pitch * vh;
  if need <= 0 then Exit;
  clip := SzScreenRect(real);
  area := 0;
  if (clip.Right > clip.Left) and (clip.Bottom > clip.Top) then
    area := Int64(clip.Right - clip.Left) * (clip.Bottom - clip.Top) * bpp;
  gSampledInit := (area > 0) and (area < need);
  if gSampledInit then initNeed := LongInt(area) else initNeed := need;
  if (need > gSCap) or (initNeed > gInitCap) then
  begin
    SzSoftReleaseScratch;
    gSMem := HeapAlloc(GetProcessHeap, 0, need);
    if gSMem <> nil then gSInit := HeapAlloc(GetProcessHeap, 0, initNeed);
    if (gSMem = nil) or (gSInit = nil) then
    begin
      SzSoftReleaseScratch;
      Exit;
    end;
    gSCap := need; gInitCap := initNeed;
  end;
  if gSObj = nil then
  begin
    gSObj := HeapAlloc(GetProcessHeap, 0, $40);
    if gSObj = nil then
    begin
      SzSoftReleaseScratch;
      Exit;
    end;
  end;
  Move(Pointer(real)^, gSObj^, GB_SIZE);       { same class / VMT / format }
  PLongInt(PtrUInt(gSObj) + GB_W)^ := vw;
  PLongInt(PtrUInt(gSObj) + GB_H)^ := vh;
  PLongInt(PtrUInt(gSObj) + GB_PITCH)^ := pitch;
  PPointer(PtrUInt(gSObj) + GB_PIXELS)^ := gSMem;
  PByte(PtrUInt(gSObj) + GB_USETEX)^ := 0;
  PByte(PtrUInt(gSObj) + GB_USESTEXSTORE)^ := 0;
  PPointer(PtrUInt(gSObj) + GB_TEXTURE)^ := nil;   { never released: not counted }
  PByte(PtrUInt(gSObj) + GB_TEXLOCKED)^ := 0;
  gSPitch := pitch; gSBpp := bpp;
  Result := True;
end;

function SzSoftPrepare: Boolean;
var real: Pointer; i, w, h, mw, mh: LongInt;
begin
  Result := False;
  real := PPointer(gAddrScreenBuf)^;
  if (not GiValid(real)) or (PByte(PtrUInt(real) + GB_USESTEXSTORE)^ <> 0)
     or (PPointer(PtrUInt(real) + GB_PIXELS)^ = nil) then Exit;
  mw := 0; mh := 0;
  for i := 0 to gPlan.n - 1 do
  begin
    w := SzVisible(gR.Right - gR.Left, gPlan.zoom[i]);
    h := SzVisible(gR.Bottom - gR.Top, gPlan.zoom[i]);
    if w > mw then mw := w;
    if h > mh then mh := h;
  end;
  Result := SzEnsureScratch(real, mw, mh);
end;

function SzSampleCoordinate(pixel, centre, length: LongInt; inv: Double): LongInt; inline;
begin
  Result := length div 2 + Floor((pixel + 0.5 - centre) * inv);
  if Result < 0 then Result := 0;
  if Result >= length then Result := length - 1;
end;

{ Preserve the values before the pass. At zoom-out only pixels sampled by
  the visible output need a reference copy. }
procedure SzInitScratch(real: Pointer);
var y, sy, x, sx, x0, x1, rw, rh, rpitch, bpp: LongInt;
    rpx, srow, drow, initial: PByte; clip: TRect; inv: Double; cols: array of LongInt;
begin
  bpp := gSBpp;
  rw := PLongInt(PtrUInt(real) + GB_W)^;
  rh := PLongInt(PtrUInt(real) + GB_H)^;
  rpitch := PLongInt(PtrUInt(real) + GB_PITCH)^;
  rpx := PPointer(PtrUInt(real) + GB_PIXELS)^;
  if rpx = nil then Exit;
  x0 := gVx; if x0 < 0 then x0 := 0;
  x1 := gVx + gVw; if x1 > rw then x1 := rw;
  for y := 0 to gVh - 1 do
  begin
    drow := PByte(gSMem) + y * gSPitch;
    sy := gVy + y;
    FillChar(drow^, gSPitch, 0);
    if (sy >= 0) and (sy < rh) and (x1 > x0) then
    begin
      srow := rpx + sy * rpitch + x0 * bpp;
      Move(srow^, (drow + (x0 - gVx) * bpp)^, (x1 - x0) * bpp);
    end;
    if not gSampledInit then
      Move(drow^, (PByte(gSInit) + y * gSPitch)^, gSPitch);
  end;
  if not gSampledInit then Exit;
  clip := SzScreenRect(real);
  inv := 1.0 / gPassZ;
  SetLength(cols, clip.Right - clip.Left);
  for x := 0 to High(cols) do
    cols[x] := SzSampleCoordinate(clip.Left + x, gCx, gVw, inv);
  initial := gSInit;
  for y := clip.Top to clip.Bottom - 1 do
  begin
    sy := SzSampleCoordinate(y, gCy, gVh, inv);
    srow := PByte(gSMem) + sy * gSPitch;
    for x := 0 to High(cols) do
    begin
      sx := cols[x];
      if bpp = 2 then PWord(initial)^ := PWord(srow)[sx]
      else PLongWord(initial)^ := PLongWord(srow)[sx];
      Inc(initial, bpp);
    end;
  end;
end;

{ Scratch -> panel on the real screen. Copy only pixels the pass changed. }
procedure SzScaleToScreen(real: Pointer);
var rpitch, bpp, x, y, sy, n, initialIndex: LongInt;
    rpx, drow, srow, irow: PByte; inv: Double; cols: array of LongInt; clip: TRect;
begin
  bpp := gSBpp;
  rpitch := PLongInt(PtrUInt(real) + GB_PITCH)^;
  rpx := PPointer(PtrUInt(real) + GB_PIXELS)^;
  if rpx = nil then Exit;
  clip := SzScreenRect(real);
  n := clip.Right - clip.Left;
  if (n <= 0) or (clip.Bottom <= clip.Top) then Exit;
  inv := 1.0 / gPassZ;
  SetLength(cols, n);
  for x := 0 to n - 1 do
    cols[x] := SzSampleCoordinate(clip.Left + x, gCx, gVw, inv);
  for y := clip.Top to clip.Bottom - 1 do
  begin
    sy := SzSampleCoordinate(y, gCy, gVh, inv);
    srow := PByte(gSMem) + sy * gSPitch;
    if gSampledInit then irow := PByte(gSInit) + (y - clip.Top) * n * bpp
    else irow := PByte(gSInit) + sy * gSPitch;
    drow := rpx + y * rpitch + clip.Left * bpp;
    for x := 0 to n - 1 do
    begin
      if gSampledInit then initialIndex := x else initialIndex := cols[x];
      if bpp = 2 then
      begin
        if PWord(srow)[cols[x]] <> PWord(irow)[initialIndex] then PWord(drow)[x] := PWord(srow)[cols[x]];
      end
      else if PLongWord(srow)[cols[x]] <> PLongWord(irow)[initialIndex] then
        PLongWord(drow)[x] := PLongWord(srow)[cols[x]];
    end;
  end;
end;

{ ---------------------------------------------------------------- scratch context }

function SzCtxEnter(Self: Pointer): Boolean;
var real: Pointer;
begin
  Result := False;
  real := PPointer(gAddrScreenBuf)^;
  if (real = nil) or (gSObj = nil) or (gSMem = nil) then Exit;
  gSaveBuf := real;
  gSaveScroll := GiScroll(Self)^;
  gSaveBounds := GiHitBounds(Self)^;
  PPointer(gAddrScreenBuf)^ := gSObj;
  try
    Inc(GiScroll(Self)^.X, gVx);
    Inc(GiScroll(Self)^.Y, gVy);
    SzUpdateSubtree(Self);
    GiHitBounds(Self)^ := MkRect(0, 0, gVw, gVh);
    gCtx := True;
    Result := True;
  except
    PPointer(gAddrScreenBuf)^ := real;
    GiScroll(Self)^ := gSaveScroll;
    GiHitBounds(Self)^ := gSaveBounds;
    gCtx := False;
    raise;
  end;
end;

procedure SzCtxLeave(Self: Pointer);
begin
  PPointer(gAddrScreenBuf)^ := gSaveBuf;
  GiScroll(Self)^ := gSaveScroll;
  try
    try
      SzUpdateSubtree(Self);
    except
      GiHitBounds(Self)^ := gSaveBounds;
      raise;
    end;
  finally
    gCtx := False;
  end;
end;

procedure SzSelfHook(Self: Pointer; orig: Pointer);
var L: TGiMask; ok: Boolean; real: Pointer;
begin
  if (Self = gMapCtl) and gActive and gInFrame and (not gHw) and (not gCtx) and (gSObj <> nil) then
  begin
    { world in the scratch context (main geometry), HUD afterwards in the real one }
    ok := False;
    SzPassGeometry(gZoomF);
    real := PPointer(gAddrScreenBuf)^;
    if (real <> nil) and SzEnsureScratch(real, gVw, gVh) then
    begin
      L.n := 0;
      try
        SzMaskHud(Self, True, L);
        ok := SzCtxEnter(Self);
        if ok then
          try
            TFnSelf(orig)(Self);
          finally
            SzCtxLeave(Self);
          end;
      finally
        GiUnmask(L);
      end;
    end;
    if ok then
    begin
      L.n := 0;
      try
        SzMaskHud(Self, False, L);
        TFnSelf(orig)(Self);
      finally
        GiUnmask(L);
      end;
      Exit;
    end;
  end;
  TFnSelf(orig)(Self);
end;

procedure HkErase(Self: Pointer); register;  begin SzSelfHook(Self, gOrigErase);  end;
procedure HkPrep(Self: Pointer); register;   begin SzSelfHook(Self, gOrigPrep);   end;
procedure HkCommit(Self: Pointer); register; begin SzSelfHook(Self, gOrigCommit); end;

{ ---------------------------------------------------------------- passes }

{ one pass of a layer group at its own zoom; False when it could not run }
function SzSoftPass(Self: Pointer; node: Pointer; group: LongInt; zl: Double): Boolean;
var real: Pointer; sb, clipS: TRect; sn: Pointer; L: TGiMask; WL: TGiWiden;
begin
  Result := False;
  SzPassGeometry(zl);
  real := PPointer(gAddrScreenBuf)^;
  if (real = nil) or (not SzEnsureScratch(real, gVw, gVh)) then Exit;
  if not SzCtxEnter(Self) then Exit;
  L.n := 0; WL.n := 0;
  try
    SzMaskToGroup(Self, group, L);
    clipS := MkRect(0, 0, gVw, gVh);
    SzWidenWorld(Self, clipS, WL);
    SzScreenLimitsEnter(gVw, gVh);
    SzInitScratch(real);
    sb := PRectT(PtrUInt(node) + 12)^;
    sn := PPointer(PtrUInt(node) + 8)^;
    PRectT(PtrUInt(node) + 12)^ := clipS;
    PPointer(PtrUInt(node) + 8)^ := nil;
    try
      TFnRect(gOrigDUR)(Self, @clipS);
    finally
      PRectT(PtrUInt(node) + 12)^ := sb;
      PPointer(PtrUInt(node) + 8)^ := sn;
    end;
  finally
    try
      try
        SzScreenLimitsLeave;
      finally
        GiUnwiden(WL);
      end;
    finally
      try
        GiUnmask(L);
      finally
        SzCtxLeave(Self);
      end;
    end;
  end;
  SzScaleToScreen(real);
  Result := True;
end;

procedure SzSoftDraw(Self: Pointer; Clip: PRectT; node: Pointer);
var L: TGiMask; i: LongInt; any: Boolean;
begin
  any := False;
  for i := 0 to gPlan.n - 1 do
    if SzSoftPass(Self, node, gPlan.group[i], gPlan.zoom[i]) then any := True;
  SzPassGeometry(gZoomF);
  if not any then begin TFnRect(gOrigDUR)(Self, Clip); Exit; end;   { nothing could be zoomed: draw it plainly }
  { HUD pass: real screen, real scroll, world layers masked, on top of the zoomed world }
  L.n := 0;
  try
    SzMaskHud(Self, False, L);
    TFnRect(gOrigDUR)(Self, Clip);
  finally
    GiUnmask(L);
  end;
end;

{ ---------------------------------------------------------------- restore wrappers }
{ the call sites are redirected here; the original target is in gRestore*Orig (set by SolHook) }

procedure RestorePixWrap; assembler; nostackframe;
asm
  cmp byte ptr [gSkipRestore], 0
  je @orig
  mov dword ptr [eax + SM_OFF_SAVEDPIX_CNT], 0
  ret
@orig:
  jmp dword ptr [gRestorePixOrig]
end;

procedure RestoreLinesWrap; assembler; nostackframe;
asm
  cmp byte ptr [gSkipRestore], 0
  je @orig
  ret
@orig:
  jmp dword ptr [gRestoreLinesOrig]
end;

procedure SzSoftInstall;
begin
  { the saved-pixel lists hold offsets into whichever buffer was active }
  if SolHookCallSite(Api, 'SpaceZoom.RestorePixels', GE_OWNER, GeSym('TfStarMap.DrawFrame.CallRestorePixels'),
                     GeSym('TMessageLoopGI.RestoreSavedPixels16'), @RestorePixWrap, @gRestorePixOrig) <> GH_OK then
    GeLogNum('SpaceZoom', 'SPZ_RESTORE_PIX_FAIL', 0, 0);
  if SolHookCallSite(Api, 'SpaceZoom.RestoreLines', GE_OWNER, GeSym('TfStarMap.DrawFrame.CallRestoreLines'),
                     GeSym('TMessageLoopGI.RestoreSavedLines'), @RestoreLinesWrap, @gRestoreLinesOrig) <> GH_OK then
    GeLogNum('SpaceZoom', 'SPZ_RESTORE_LINES_FAIL', 0, 0);
end;

end.
