unit sz_hw;
{ ============================================================================
  sz_hw -- HARDWARE back-end of the space zoom (HardwareRenderingEnabled = 1, D3D9 pre-transformed vertices).

  DrawUpdateRects(MapControls) is run once per pass of the plan (parallax layers, then the world), each pass bracketed:
  inside it IDirect3DDevice9::DrawPrimitiveUP scales every TScreenVertexGR about the panel centre by the zoom OF THAT
  PASS, SetScissorRect is mapped the same way and clamped to the panel, and the culling rect handed to the tree is
  widened to the visible world region. The HUD is drawn afterwards, unscaled.

  The D3D device is a runtime object: its vtable is not game code. SolHook patches the slots we read from it.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

uses Windows, Math, gh_types, gh_client, sol_engine, gi_tree, sz_logic, sz_state;

{ install the D3D vtable hooks (needs the live device); False = no hardware zoom }
procedure SzHwReleaseScratch;
function SzHwInit: Boolean;
{ the whole zoomed DrawUpdateRects of MapControls; node = the form's first update-rect node }
procedure SzHwDraw(Self: Pointer; Clip: PRectT; node: Pointer);

implementation

const
  D3D_SLOT_DP        = 81;
  D3D_SLOT_DIP       = 82;
  D3D_SLOT_SETSCISSOR = 75;
  D3D_SLOT_GETSCISSOR = 76;
  D3D_SLOT_DRAWPRIMUP = 83;
  D3D_SLOT_DIPUP     = 84;

type
  TFnDrawUP  = function(Dev: Pointer; PrimType, PrimCount: LongWord; pV: Pointer; Stride: LongWord): LongInt; stdcall;
  TFnScissor = function(Dev: Pointer; R: PRectT): LongInt; stdcall;
  TFnDP    = function(Dev: Pointer; PT, StartV, PC: LongWord): LongInt; stdcall;
  TFnDIP   = function(Dev: Pointer; PT: LongWord; BaseV: LongInt; MinV, NumV, StartI, PC: LongWord): LongInt; stdcall;
  TFnDIPUP = function(Dev: Pointer; PT: LongWord; MinV, NumV, PC: LongWord; pI: Pointer; IFmt: LongWord;
                      pV: Pointer; Stride: LongWord): LongInt; stdcall;

var
  gOrigDrawUP: Pointer = nil;
  gOrigScissor: Pointer = nil;
  gOrigDP, gOrigDIP, gOrigDIPUP: Pointer;
  gHwXf: Boolean = False;          { inside a bracketed pass: transform the draw calls }
  gLayZ: Double = 1.0;             { zoom of the pass being drawn }
  gHwR: TRect;                     { panel rect: the scissor is clamped to it }
  gOffX, gOffY: LongInt;           { pass coordinates x' = screen - (gVx, gVy): zoomed screen = gCx + (x' + gOff) * z }
  gVBuf: Pointer = nil;
  gVBufCap: LongInt = 0;
  gDiagSc: LongInt = 0;
  gDiagDraw: LongInt = 0;
  gDiagWiden: LongInt = 0;
  gDiagOther: LongInt = 0;

procedure SzHwReleaseScratch;
begin
  if gVBuf <> nil then HeapFree(GetProcessHeap, 0, gVBuf);
  gVBuf := nil;
  gVBufCap := 0;
end;

{ ---------------------------------------------------------------- D3D hooks }

{ scale pre-transformed vertices about the panel centre while bracketed }
function HkDrawUP(Dev: Pointer; PrimType, PrimCount: LongWord; pV: Pointer; Stride: LongWord): LongInt; stdcall;
var n, i, need: LongInt; d: PByte; zz: Double;
begin
  if gHwXf and (Stride = 28) and (pV <> nil) then
  begin
    case PrimType of
      1: n := PrimCount;
      2: n := PrimCount * 2;
      3: n := PrimCount + 1;
      4: n := PrimCount * 3;
      5, 6: n := PrimCount + 2;
    else n := 0;
    end;
    if (n > 0) and (n < 100000) then
    begin
      need := n * 28;
      if need > gVBufCap then
      begin
        SzHwReleaseScratch;
        gVBuf := HeapAlloc(GetProcessHeap, 0, need + 4096);
        if gVBuf = nil then
          Exit(TFnDrawUP(gOrigDrawUP)(Dev, PrimType, PrimCount, pV, Stride));
        gVBufCap := need + 4096;
      end;
      Move(pV^, gVBuf^, need);
      zz := gLayZ;
      for i := 0 to n - 1 do
      begin
        d := PByte(gVBuf) + i * 28;
        PSingle(d)[0] := gCx + (PSingle(d)[0] + gOffX) * zz;
        PSingle(d)[1] := gCy + (PSingle(d)[1] + gOffY) * zz;
      end;
      Result := TFnDrawUP(gOrigDrawUP)(Dev, PrimType, PrimCount, gVBuf, Stride);
      Exit;
    end;
  end;
  if gDiag and gHwXf and (gDiagDraw < 24) then
  begin
    Inc(gDiagDraw);
    GeLogNum('SpaceZoom', 'SPZ_DRAW_RAW', Stride, PrimType);
  end;
  Result := TFnDrawUP(gOrigDrawUP)(Dev, PrimType, PrimCount, pV, Stride);
end;

function HkScissor(Dev: Pointer; R: PRectT): LongInt; stdcall;
var r2: TRect; zz: Double;
begin
  if gHwXf and (R <> nil) then
  begin
    r2 := R^;
    if gDiag and (gDiagSc < 12) then
    begin
      Inc(gDiagSc);
      GeLogNum('SpaceZoom', 'SPZ_SC_LT', r2.Left, r2.Top);
      GeLogNum('SpaceZoom', 'SPZ_SC_RB', r2.Right, r2.Bottom);
    end;
    { the engine's clip rects are in the pass coordinates: map them like the vertices }
    zz := gLayZ;
    r2.Left := gCx + Floor((r2.Left + gOffX) * zz);
    r2.Top := gCy + Floor((r2.Top + gOffY) * zz);
    r2.Right := gCx + Ceil((r2.Right + gOffX) * zz);
    r2.Bottom := gCy + Ceil((r2.Bottom + gOffY) * zz);
    if r2.Left < gHwR.Left then r2.Left := gHwR.Left;
    if r2.Top < gHwR.Top then r2.Top := gHwR.Top;
    if r2.Right > gHwR.Right then r2.Right := gHwR.Right;
    if r2.Bottom > gHwR.Bottom then r2.Bottom := gHwR.Bottom;
    if (r2.Right < r2.Left) or (r2.Bottom < r2.Top) then r2 := MkRect(0, 0, 0, 0);
    Result := TFnScissor(gOrigScissor)(Dev, @r2);
  end
  else
    Result := TFnScissor(gOrigScissor)(Dev, R);
end;

{ ---- diagnostics (Lang SpaceZoom.Diag=1): which other draw calls run inside the bracket (they are NOT scaled) ---- }

procedure SzDiagOther(slot: LongInt; pt, pc: LongWord);
begin
  if gHwXf and (gDiagOther < 24) then
  begin
    Inc(gDiagOther);
    GeLogNum('SpaceZoom', 'SPZ_OTHER_DRAW', slot * 100 + LongInt(pt), LongInt(pc));
  end;
end;

function HkDP(Dev: Pointer; PT, StartV, PC: LongWord): LongInt; stdcall;
begin
  SzDiagOther(D3D_SLOT_DP, PT, PC);
  Result := TFnDP(gOrigDP)(Dev, PT, StartV, PC);
end;

function HkDIP(Dev: Pointer; PT: LongWord; BaseV: LongInt; MinV, NumV, StartI, PC: LongWord): LongInt; stdcall;
begin
  SzDiagOther(D3D_SLOT_DIP, PT, PC);
  Result := TFnDIP(gOrigDIP)(Dev, PT, BaseV, MinV, NumV, StartI, PC);
end;

function HkDIPUP(Dev: Pointer; PT: LongWord; MinV, NumV, PC: LongWord; pI: Pointer; IFmt: LongWord;
                 pV: Pointer; Stride: LongWord): LongInt; stdcall;
begin
  SzDiagOther(D3D_SLOT_DIPUP, PT, PC);
  Result := TFnDIPUP(gOrigDIPUP)(Dev, PT, MinV, NumV, PC, pI, IFmt, pV, Stride);
end;

function SzHwInit: Boolean;
var p: Pointer; dev: Pointer; vt: PPointer; a1, a2: PtrUInt;
begin
  Result := False;
  p := PPointer(gCellDevice)^;
  if not GiValid(p) then Exit;
  dev := PPointer(p)^;
  if not GiValid(dev) then Exit;
  vt := PPointer(PPointer(dev)^);
  if not GiValid(vt) then Exit;
  a1 := PtrUInt(vt) + D3D_SLOT_DRAWPRIMUP * 4;
  a2 := PtrUInt(vt) + D3D_SLOT_SETSCISSOR * 4;
  gOrigDrawUP := PPointer(a1)^;
  gOrigScissor := PPointer(a2)^;
  if (not GiValid(gOrigDrawUP)) or (not GiValid(gOrigScissor)) then
  begin gOrigDrawUP := nil; gOrigScissor := nil; Exit; end;
  if SolHookPtr(Api, 'SpaceZoom.D3D.DrawPrimitiveUP', GE_OWNER, a1, PtrUInt(gOrigDrawUP),
                @HkDrawUP, @gOrigDrawUP) <> GH_OK then Exit;
  if SolHookPtr(Api, 'SpaceZoom.D3D.SetScissorRect', GE_OWNER, a2, PtrUInt(gOrigScissor),
                @HkScissor, @gOrigScissor) <> GH_OK then Exit;
  if gDiag then
  begin
    a1 := PtrUInt(vt) + D3D_SLOT_DP * 4;  gOrigDP := PPointer(a1)^;
    if GiValid(gOrigDP) then
      SolHookPtr(Api, 'SpaceZoom.D3D.DrawPrimitive', GE_OWNER, a1, PtrUInt(gOrigDP), @HkDP, @gOrigDP);
    a1 := PtrUInt(vt) + D3D_SLOT_DIP * 4;  gOrigDIP := PPointer(a1)^;
    if GiValid(gOrigDIP) then
      SolHookPtr(Api, 'SpaceZoom.D3D.DrawIndexedPrimitive', GE_OWNER, a1, PtrUInt(gOrigDIP), @HkDIP, @gOrigDIP);
    a1 := PtrUInt(vt) + D3D_SLOT_DIPUP * 4;  gOrigDIPUP := PPointer(a1)^;
    if GiValid(gOrigDIPUP) then
      SolHookPtr(Api, 'SpaceZoom.D3D.DrawIndexedPrimitiveUP', GE_OWNER, a1, PtrUInt(gOrigDIPUP), @HkDIPUP, @gOrigDIPUP);
  end;
  Result := True;
end;

{ ---------------------------------------------------------------- passes }

{ one bracketed pass of a layer group at its own zoom zl }
procedure SzHwPass(Self: Pointer; node: Pointer; group: LongInt; zl: Double);
var sb, saveHit, clipV, oldSc: TRect; sn: Pointer; dev: Pointer; vt: PPointer;
    getSc: TFnScissor; L: TGiMask; WL: TGiWiden; saveScroll: TPoint;
begin
  SzPassGeometry(zl);
  { the region becomes the pass's own screen (0,0)-(gVw,gVh): every sprite then lies where the engine's own screen culls
    (TRotateImage*.Draw: HitTestBounds against 0..GameScreenWidth/Height) let it through, however far the zoom-out reaches }
  clipV := MkRect(0, 0, gVw, gVh);
  gOffX := gVx - gCx;
  gOffY := gVy - gCy;
  saveHit := PRectT(PtrUInt(Self) + GI_OFS_HITB)^;
  saveScroll := GiScroll(Self)^;
  Inc(GiScroll(Self)^.X, gVx);
  Inc(GiScroll(Self)^.Y, gVy);
  SzUpdateSubtree(Self);
  SzMaskToGroup(Self, group, L);
  SzWidenWorld(Self, clipV, WL);
  if gDiag and (gDiagWiden < 3) then begin Inc(gDiagWiden); GeLogNum('SpaceZoom', 'SPZ_WIDEN', WL.n, gVw); end;
  PRectT(PtrUInt(Self) + GI_OFS_HITB)^ := clipV;
  sb := PRectT(PtrUInt(node) + 12)^;
  sn := PPointer(PtrUInt(node) + 8)^;
  PRectT(PtrUInt(node) + 12)^ := clipV;
  PPointer(PtrUInt(node) + 8)^ := nil;
  dev := PPointer(PPointer(gCellDevice)^)^;
  vt := PPointer(dev);
  vt := PPointer(vt^);
  getSc := TFnScissor(PPointer(PtrUInt(vt) + D3D_SLOT_GETSCISSOR * 4)^);
  oldSc := MkRect(0, 0, 0, 0);
  getSc(dev, @oldSc);
  gHwR := gR;
  gLayZ := zl;
  gHwXf := True;
  gCtx := True;
  SzScreenLimitsEnter(gVw, gVh);
  try
    TFnScissor(gOrigScissor)(dev, @gHwR);
    TFnRect(gOrigDUR)(Self, @clipV);
  finally
    SzScreenLimitsLeave;
    gHwXf := False;
    gCtx := False;
    TFnScissor(gOrigScissor)(dev, @oldSc);
    PRectT(PtrUInt(node) + 12)^ := sb;
    PPointer(PtrUInt(node) + 8)^ := sn;
    GiUnwiden(WL);
    GiUnmask(L);
    GiScroll(Self)^ := saveScroll;
    SzUpdateSubtree(Self);
    PRectT(PtrUInt(Self) + GI_OFS_HITB)^ := saveHit;
  end;
end;

procedure SzHwDraw(Self: Pointer; Clip: PRectT; node: Pointer);
var L: TGiMask; i: LongInt;
begin
  { the plan: parallax layers back to front, the world last }
  for i := 0 to gPlan.n - 1 do
    SzHwPass(Self, node, gPlan.group[i], gPlan.zoom[i]);
  SzPassGeometry(gZoomF);
  { HUD pass: unscaled, world layers masked, on top of the zoomed world }
  SzMaskHud(Self, False, L);
  try
    TFnRect(gOrigDUR)(Self, Clip);
  finally
    GiUnmask(L);
  end;
end;

end.
