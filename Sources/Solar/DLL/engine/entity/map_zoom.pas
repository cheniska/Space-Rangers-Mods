unit map_zoom;
{ ============================================================================
  map_zoom -- galaxy-map ZOOM / PAN (Lang DLLSettings.Galaxy.MapZoom=1, default OFF): wheel zoom around the
  cursor, arrow-key / screen-edge pan (same inputs/speed as the space camera), C = centre on the player,
  Home = reset; the closed/open sector background pictures are re-sampled as a bilinear crop of the zoomed
  window, star-link lines are clipped to the Map panel, and the jump destination survives the refresh.
  OFF => nothing is patched (the first frame decides). ON => the wheel + timer VMT slots of TfGalaxy2 and three
  call sites inside OnOpen are replaced and map_view's window modifier narrows the world span by the zoom
  around a camera centre; zoom=1 reproduces the vanilla view bit-for-bit.
  Transcribed from the legacy GalaxyGrowth.pas; the dead ConfigJumpHook (never installed there) is dropped.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

function MapZoom_Install: Boolean;

{ test builds only: the patch step without a Lang config }
function MapZoom_TestInstall: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, gg_syms, gg_types, gg_calls, arms_config,
     cluster_view, map_view;

const
  OFF_GI_ABSPOS = $70;    { TObjectGI.AbsolutePosition (TPoint) }

var
  gWantBg: Boolean = True;
  gAddLineOrig: Pointer = nil;
  gOrigWheel: Pointer = nil;      { the vanilla wheel handler is an empty stub: SolHook returns it, we never call it }

{ ---- galaxy-map zoom / pan (Main `GalaxyMapZoom`=1, default OFF) ---------------
  OFF => gZoomMode=0: nothing is patched, ApplyFix's only extra work is one
  integer compare. ON => the wheel + timer VMT slots of TfGalaxy2 are replaced
  (see GgZoomInit below) and ApplyFix narrows the world span by gZoom around
  a camera centre. gZoom=1 reproduces the vanilla view bit-for-bit. }
var
  gZoomMode: LongInt = -1;          { -1 unchecked, 0 off, 1 on }
  gZoomLangRoot: Pointer = nil;           { Lang root at the OFF decision: a reloaded config (new game / mods changed) re-checks }
  gZoom: Double = 1.0;
  gZoomMax: Double = 6.0;
  gHaveCam: Boolean = False;
  gCamX: Double = 0.0;
  gCamY: Double = 0.0;
  { zoom/camera kept between openings of the map (Lang MapZoomRemember, def 1): a render the game starts
    (map opened) resets the live zoom as before, but stashes it here first; the first timer tick of the
    opened form re-applies it through a normal zoomed refresh }
  gRemember: Boolean = True;
  gPending: Boolean = False;
  gSavZoom: Double = 1.0;
  gSavCamX: Double = 0.0;
  gSavCamY: Double = 0.0;
  gSavCluster: LongInt = -1;


{ keep the view inside the viewed cluster's [x0, x0+GX] x [0, GY] box; a view
  at least as wide/tall as the box is pinned to its centre. }
procedure GgZoomClamp(var cx, cy: Double; vW, vH, x0, GX, GY: Double);
var lo, hi: Double;
begin
  lo := x0 + vW * 0.5; hi := x0 + GX - vW * 0.5;
  if lo > hi then cx := x0 + GX * 0.5
  else begin if cx < lo then cx := lo; if cx > hi then cx := hi; end;
  lo := vH * 0.5; hi := GY - vH * 0.5;
  if lo > hi then cy := GY * 0.5
  else begin if cy < lo then cy := lo; if cy > hi then cy := hi; end;
end;

{ called from ApplyFix with the vanilla letterbox result; rewrites it only
  while zoomed. A render NOT triggered by us (map just opened, cluster
  switched by script) resets the zoom. }
procedure GgZoomApply(var wW, wH, f0, f4: Extended; GX, GY, x0: Double);
var cx, cy, vW, vH: Double;
begin
  if not MapRefreshing then
  begin
    if gRemember and (gZoom > 1.0) and gHaveCam then
    begin
      gSavZoom := gZoom; gSavCamX := gCamX; gSavCamY := gCamY;
      gSavCluster := GgViewClusterIdx;
      gPending := True;
    end;
    gZoom := 1.0; gHaveCam := False;
  end;
  if gZoom <= 1.0 then Exit;
  vW := wW / gZoom; vH := wH / gZoom;
  if gHaveCam then begin cx := gCamX; cy := gCamY; end
  else begin cx := f0 + wW * 0.5; cy := f4 + wH * 0.5; end;
  GgZoomClamp(cx, cy, vW, vH, x0, GX, GY);
  gCamX := cx; gCamY := cy; gHaveCam := True;
  f0 := cx - vW * 0.5; f4 := cy - vH * 0.5;
  wW := vW; wH := vH;
end;

{ ---- galaxy-map zoom / pan: hooks (installed ONLY when Main GalaxyMapZoom=1) ---- }
type
  TFnSelf = procedure(Self: Pointer); register;
var
  gOrigTimers: Pointer = nil;
  gEdgeScroll: Boolean = True;
  gTickLast: LongWord = 0;
  gRefreshLast: LongWord = 0;
  gDirty: Boolean = False;
  gKeyC: Boolean = False;
  gKeyHome: Boolean = False;
  gDragPan: Boolean = True;       { right-button drag pans the zoomed map }
  gDragOn: Boolean = False;
  gDragX, gDragY: LongInt;

const
  MAX_SAVED_ROUTE = 64;
type
  TFnListAdd  = function(list, item: Pointer): LongInt; register;
  TFnDisable  = procedure(btn: Pointer; flag: Byte); register;
  TFnPlayer   = function: Pointer; register;
  TFnRebuild  = procedure(form: Pointer); register;
var
  { the jump destination (SelectedJumpStar @form+0x100, RouteStars TList @+0x104)
    is wiped by OnOpen -> ConfigureJumpSelection; kept across our own refresh }
  gSavedStar: Pointer = nil;
  gSavedRoute: array[0..MAX_SAVED_ROUTE-1] of Pointer;
  gSavedRouteN: LongInt = 0;
  gClipForm: Pointer = nil;   { non-nil only while a zoomed refresh builds the star-link lines }

procedure GgSaveJumpState(form: Pointer);
var lst, arr: Pointer; n, i: LongInt;
begin
  gSavedStar := PPointer(PtrUInt(form) + $100)^;
  lst := PPointer(PtrUInt(form) + $104)^;
  if PtrUInt(lst) > $10000 then GeLogNum('map_zoom', 'ZSAVE', LongInt(PtrUInt(gSavedStar)), PLongInt(PtrUInt(lst) + 8)^)
  else GeLogNum('map_zoom', 'ZSAVE_NOLIST', LongInt(PtrUInt(gSavedStar)), 0);
  gSavedRouteN := 0;
  lst := PPointer(PtrUInt(form) + $104)^;
  if PtrUInt(lst) < $10000 then Exit;
  n := PLongInt(PtrUInt(lst) + 8)^;
  arr := PPointer(PtrUInt(lst) + 4)^;
  if (n <= 0) or (PtrUInt(arr) < $10000) then Exit;
  if n > MAX_SAVED_ROUTE then n := MAX_SAVED_ROUTE;
  for i := 0 to n - 1 do gSavedRoute[i] := PPointer(PtrUInt(arr) + PtrUInt(i) * 4)^;
  gSavedRouteN := n;
end;

{ runs right after the vanilla ConfigureJumpSelection of a zoom refresh:
  puts the previously chosen destination (+ waypoints) back and redraws the
  path/button the same way the vanilla function does }
procedure GgRestoreJumpState(form: Pointer); register;
var player, lst: Pointer; i: LongInt; dis: Byte;
begin
  GeLogNum('map_zoom', 'ZREST_ENTER', Ord(MapRefreshing), LongInt(PtrUInt(gSavedStar)));
  if (not MapRefreshing) or (PtrUInt(gSavedStar) < $10000) then Exit;
  player := TFnPlayer(Pointer(F_PlayerFn))();
  if PtrUInt(player) < $10000 then Exit;
  GeLogNum('map_zoom', 'ZREST_CUR', LongInt(PtrUInt(PPointer(PtrUInt(player) + $24)^)), LongInt(PtrUInt(PPointer(PtrUInt(form) + $100)^)));
  if gSavedStar = PPointer(PtrUInt(player) + $24)^ then Exit;     { was the current star: nothing chosen }
  PPointer(PtrUInt(form) + $100)^ := gSavedStar;
  lst := PPointer(PtrUInt(form) + $104)^;
  if PtrUInt(lst) > $10000 then
    for i := 0 to gSavedRouteN - 1 do TFnListAdd(Pointer(F_TListAdd))(lst, gSavedRoute[i]);
  TFnRebuild(Pointer(F_RebuildJumpPath))(form);
  dis := 0;
  if (PByte(PtrUInt(form) + $D8)^ = 1) or (PByte(PtrUInt(player) + $DB9)^ <> 0) then dis := 1;
  TFnDisable(Pointer(F_GISetDisabled))(PPointer(PtrUInt(form) + $11C)^, dis);
  GeLogNum('map_zoom', 'ZREST_DONE', gSavedRouteN, dis);
end;


{ star-link polylines: TPolyLineGI.DrawUpdateRects clips to the whole screen,
  so a zoomed link that leaves the Map panel is painted over the frame.
  Clip every link to the panel rect (Liang-Barsky) when it is created; links
  fully outside are parked far off-screen. First/Last are the caller's
  stack temporaries (Map-local coordinates). }
procedure GgClipLine(First, Last: PPoint); register;
var map: Pointer; W, H: LongInt; x0, y0, dx, dy, t0, t1, xmax, ymax: Double; ok: Boolean;
  function Clip(p, q: Double): Boolean;
  var r: Double;
  begin
    Clip := True;
    if p = 0.0 then begin if q < 0.0 then Clip := False; Exit; end;
    r := q / p;
    if p < 0.0 then begin if r > t1 then Clip := False else if r > t0 then t0 := r; end
    else begin if r < t0 then Clip := False else if r < t1 then t1 := r; end;
  end;
begin
  if (PtrUInt(gClipForm) < $10000) or (First = nil) or (Last = nil) then Exit;
  map := PPointer(PtrUInt(gClipForm) + $D4)^;
  if PtrUInt(map) < $10000 then Exit;
  W := PLongInt(PtrUInt(map) + $28)^; H := PLongInt(PtrUInt(map) + $2C)^;
  if (W <= 0) or (H <= 0) then Exit;
  xmax := W - 1; ymax := H - 1;
  x0 := First^.X; y0 := First^.Y; dx := Last^.X - x0; dy := Last^.Y - y0;
  t0 := 0.0; t1 := 1.0;
  ok := Clip(-dx, x0) and Clip(dx, xmax - x0) and Clip(-dy, y0) and Clip(dy, ymax - y0);
  if ok and (t0 <= t1) then
  begin
    First^.X := Round(x0 + t0 * dx); First^.Y := Round(y0 + t0 * dy);
    Last^.X  := Round(x0 + t1 * dx); Last^.Y  := Round(y0 + t1 * dy);
  end
  else begin
    First^.X := -30000; First^.Y := -30000; Last^.X := -30000; Last^.Y := -30000;
  end;
end;

{ replaces `call TPolyLineGI.AddParentLine` for the star links; clips the
  point pair then tail-jumps into the original with registers/stack intact }
procedure AddLineClipHook; assembler; nostackframe;
asm
  push eax
  push edx
  push ecx
  mov  eax, edx
  mov  edx, ecx
  call GgClipLine
  pop  ecx
  pop  edx
  pop  eax
  jmp  dword ptr [gAddLineOrig]
end;

{ ---- background textures (Main GalaxyMapZoomBackground, default 0) -------------
  Two static pictures sit behind the zoomed map: the closed-sector texture that
  OnOpen loads into HideBuf (then punches holes into) and the open-sector
  picture `Bm.FormGalaxy2.*bg` (a centred TImageGI behind everything). Both are
  re-sampled as a bilinear crop of the zoomed window:
    HideBuf -> call-site hook right after its LoadBitmapPathAsRgba,
    bg      -> the TImageGI is switched to a GraphBuf child holding the crop
               (restored to its own path at zoom 1 / when the map reopens).
  Everything fail-closed: unexpected pixel format / layout => left as vanilla. }
type
  TFnLoadRgba = procedure(buf: Pointer; const path: WideString); register;
  TFnSetImgPath = procedure(img: Pointer; const path: WideString); register;
var
  gBgZoom: Boolean = False;
  gHideLoadOk: Boolean = False;     { the HideLoad call-site hook is installed (gBgZoom gates its work) }
  gZoomPatched: Boolean = False;    { VMT slots / call sites are patched once; the flags below are re-read on every Lang reload }
  gXfOk: Boolean = False;                 { crop transform of the render being built }
  gXfK, gXfAX, gXfAY: Double;
  gBgSwapped: Boolean = False;
  gBgImg: Pointer = nil;
  gBgPath: WideString = '';
  gLoadOrig: Pointer = nil;

{ re-sample TGraphBufGR `buf` (RGBA/BGRA, 4 bytes/px, any channel order) so the
  box coordinate u shows what was at u*k + a (box W x H, buffer centred in it) }
function GgCropScale(buf: Pointer; W, H: LongInt; k, ax, ay: Double): Boolean;
var pix, src, s0, s1, d: PByte;
    bw, bh, pitch, offx, offy, x, y, c, y0, y1, wy, wx: LongInt;
    xs0, xs1, xw, ys0, ys1, yw: array of LongInt;
    sourceLeft, sourceTop, sourcePitch: LongInt;
    fx: Double;
begin
  Result := False;
  if PtrUInt(buf) < $10000 then Exit;
  pix := PPointer(PtrUInt(buf) + $10)^;
  bw := PLongInt(PtrUInt(buf) + 4)^; bh := PLongInt(PtrUInt(buf) + 8)^;
  pitch := PLongInt(PtrUInt(buf) + $C)^;
  if (pix = nil) or (PLongInt(PtrUInt(buf) + $1C)^ <> 4) then begin GeLogNum('map_zoom', 'ZBG_FMT', bw, PLongInt(PtrUInt(buf) + $1C)^); Exit; end;
  if (bw < 2) or (bh < 2) or (bw > 4096) or (bh > 4096) or (pitch < bw * 4) or (pitch > 16384) then Exit;
  if (W <= 0) or (H <= 0) or (k <= 0.0) or (k > 1.0001) then Exit;
  src := nil;
  try
    offx := (bw - W) div 2; offy := (bh - H) div 2;
    SetLength(xs0, bw); SetLength(xs1, bw); SetLength(xw, bw);
    for x := 0 to bw - 1 do
    begin
      fx := ((x - offx) + 0.5) * k + ax + offx - 0.5;
      if fx < 0.0 then fx := 0.0;
      if fx > bw - 1 then fx := bw - 1;
      c := Trunc(fx);
      xs0[x] := c * 4;
      if c < bw - 1 then xs1[x] := (c + 1) * 4 else xs1[x] := c * 4;
      xw[x] := Trunc((fx - c) * 256.0);
    end;
    SetLength(ys0, bh); SetLength(ys1, bh); SetLength(yw, bh);
    for y := 0 to bh - 1 do
    begin
      fx := ((y - offy) + 0.5) * k + ay + offy - 0.5;
      if fx < 0.0 then fx := 0.0;
      if fx > bh - 1 then fx := bh - 1;
      y0 := Trunc(fx);
      if y0 < bh - 1 then y1 := y0 + 1 else y1 := y0;
      ys0[y] := y0; ys1[y] := y1;
      yw[y] := Trunc((fx - y0) * 256.0);
    end;
    sourceLeft := xs0[0]; sourceTop := ys0[0];
    sourcePitch := xs1[bw - 1] - sourceLeft + 4;
    src := HeapAlloc(GetProcessHeap, 0, sourcePitch * (ys1[bh - 1] - sourceTop + 1));
    if src = nil then Exit;
    for y := sourceTop to ys1[bh - 1] do
      Move((pix + y * pitch + sourceLeft)^, (src + (y - sourceTop) * sourcePitch)^, sourcePitch);
    for x := 0 to bw - 1 do
    begin
      Dec(xs0[x], sourceLeft); Dec(xs1[x], sourceLeft);
    end;
    for y := 0 to bh - 1 do
    begin
      wy := yw[y];
      s0 := src + (ys0[y] - sourceTop) * sourcePitch;
      s1 := src + (ys1[y] - sourceTop) * sourcePitch;
      d := pix + y * pitch;
      for x := 0 to bw - 1 do
      begin
        wx := xw[x];
        for c := 0 to 3 do
          d[x * 4 + c] :=
            ( ((s0[xs0[x] + c] * (256 - wx) + s0[xs1[x] + c] * wx) * (256 - wy)
             + (s1[xs0[x] + c] * (256 - wx) + s1[xs1[x] + c] * wx) * wy) ) shr 16;
      end;
    end;
    Result := True;
  finally
    if src <> nil then HeapFree(GetProcessHeap, 0, src);
  end;
end;

{ the picture TImageGI: depth 1000 child of HideBuf's parent, path
  `GI,Bm.FormGalaxy2.<n>bg` (or `GraphBuf` once we swapped it) }
function GgFindBgImage(hb: Pointer): Pointer;
var par, c, p: Pointer; ws: PWideChar; n: LongInt; s: WideString;
begin
  Result := nil;
  par := PPointer(PtrUInt(hb) + $14)^;
  if PtrUInt(par) < $10000 then Exit;
  c := PPointer(PtrUInt(par) + 4)^;
  n := 0;
  while (PtrUInt(c) > $10000) and (n < 256) do
  begin
    Inc(n);
    if (c <> hb) and (PDouble(PtrUInt(c) + $38)^ = 1000.0)
       and (PLongInt(PtrUInt(c) + $28)^ = PLongInt(PtrUInt(hb) + $28)^)
       and (PLongInt(PtrUInt(c) + $2C)^ = PLongInt(PtrUInt(hb) + $2C)^) then
    begin
      p := PPointer(PtrUInt(c) + $13C)^;
      if (PtrUInt(p) > $10000) and (not IsBadReadPtr(Pointer(PtrUInt(p) - 4), 8)) then
      begin
        ws := PWideChar(p);
        if (PLongInt(PtrUInt(p) - 4)^ >= 16) and (PLongInt(PtrUInt(p) - 4)^ <= 160)
           and (not IsBadReadPtr(p, PLongInt(PtrUInt(p) - 4)^)) then
        begin
          SetString(s, ws, PLongInt(PtrUInt(p) - 4)^ div 2);
          if (s = 'GraphBuf') and gBgSwapped and (c = gBgImg) then begin Result := c; Exit; end;
          if (Copy(s, 1, 18) = 'GI,Bm.FormGalaxy2.') and (Copy(s, Length(s) - 1, 2) = 'bg') then begin Result := c; Exit; end;
        end;
      end;
    end;
    c := PPointer(PtrUInt(c) + $10)^;
  end;
end;

procedure GgBgRestore(hb: Pointer);
var img: Pointer;
begin
  if not gBgSwapped then Exit;
  gBgSwapped := False;
  img := GgFindBgImage(hb);
  if (img = nil) or (gBgPath = '') then begin GeLogNum('map_zoom', 'ZBG_RESTORE_LOST', 0, 0); gBgImg := nil; Exit; end;
  gBgImg := nil;
  TFnSetImgPath(Pointer(F_ImageSetPath))(img, gBgPath);
  GeLogNum('map_zoom', 'ZBG_RESTORED', 0, 0);
end;

procedure GgBgZoom(hb: Pointer);
var img, gb: Pointer; ok: Boolean; p: Pointer; bmp: WideString;
begin
  img := GgFindBgImage(hb);
  if img = nil then begin GeLogNum('map_zoom', 'ZBG_NOIMG', 0, 0); Exit; end;
  if not gBgSwapped then
  begin
    p := PPointer(PtrUInt(img) + $13C)^;
    gBgPath := PWideChar(p);
    TFnSetImgPath(Pointer(F_ImageSetPath))(img, 'GraphBuf');
    gBgImg := img; gBgSwapped := True;
  end;
  gb := PPointer(PtrUInt(img) + $138)^;
  if PtrUInt(gb) < $10000 then begin GeLogNum('map_zoom', 'ZBG_NOGB', 0, 0); GgBgRestore(hb); Exit; end;
  bmp := Copy(gBgPath, 4, Length(gBgPath)) + '?RGBA';   { drop "GI," }
  ok := False;
  try
    TFnLoadRgba(Pointer(F_LoadBitmapRgba))(gb, bmp);
    ok := GgCropScale(PPointer(PtrUInt(gb) + $120)^, PLongInt(PtrUInt(img) + $28)^, PLongInt(PtrUInt(img) + $2C)^, gXfK, gXfAX, gXfAY);
  except
    ok := False;
  end;
  if not ok then begin GeLogNum('map_zoom', 'ZBG_FAIL', 0, 0); GgBgRestore(hb); end;
end;

{ runs right after HideBuffer.LoadBitmapPathAsRgba inside OnOpen }
procedure GgHideLoaded(hb: Pointer); register;
begin
  if (not gBgZoom) or (PtrUInt(hb) < $10000) then Exit;
  if not MapRefreshing then begin GgBgRestore(hb); Exit; end;   { map (re)opened by the game }
  if (gZoom <= 1.0) or (not gXfOk) then Exit;
  if GgCropScale(PPointer(PtrUInt(hb) + $120)^, PLongInt(PtrUInt(hb) + $28)^, PLongInt(PtrUInt(hb) + $2C)^, gXfK, gXfAX, gXfAY) then
    GeLogNum('map_zoom', 'ZHIDE_CROP', Round(gXfK * 1000), Round(gXfAX))
  else GeLogNum('map_zoom', 'ZHIDE_FAIL', 0, 0);
end;

procedure HideLoadHook; assembler; nostackframe;
asm
  push eax
  call dword ptr [gLoadOrig]
  pop  eax
  push ecx
  push edx
  call GgHideLoaded
  pop  edx
  pop  ecx
  ret
end;

{ the crop transform the NEXT render will use: same window math as ApplyFix
  (the screen rect OnOpen builds is (0,0)-(Map.ClientSize)) }
procedure GgPredictCrop(form: Pointer);
var map: Pointer; W, H: LongInt; f0, f4, wW, wH, b0, b4, bW, bH: Extended; spanX, spanY: Double;
begin
  gXfOk := False;
  map := PPointer(PtrUInt(form) + $D4)^;
  if PtrUInt(map) < $10000 then Exit;
  W := PLongInt(PtrUInt(map) + $28)^; H := PLongInt(PtrUInt(map) + $2C)^;
  if not GgViewCompute(form, 0, 0, W, H, f0, f4, wW, wH, b0, b4, bW, bH) then Exit;
  if (bW <= 0.0) or (bH <= 0.0) or (wW <= 0.0) then Exit;
  spanX := W + 1; spanY := H + 1;
  gXfK := wW / bW;
  gXfAX := (f0 - b0) / bW * spanX;
  gXfAY := (f4 - b4) / bH * spanY;
  gXfOk := True;
end;

{ re-run the form's own OnOpen (same sequence StarMapSwitchGalaxy uses) so
  every icon/label/line/circle is rebuilt through the transform ApplyFix set }
procedure GgZoomRefresh(form: Pointer);
var hb: Pointer;
begin
  if MapRefreshing then begin GeLogNum('map_zoom', 'ZREFRESH_SKIPNEST', 0, 0); Exit; end;
  GeLogNum('map_zoom', 'ZREFRESH', Round(gZoom * 100), PByte(PtrUInt(form) + $D8)^);
  GgSaveJumpState(form);
  gClipForm := form;
  MapRefreshing := True;
  if gBgZoom and (gZoom > 1.0) then GgPredictCrop(form) else gXfOk := False;
  GgClearMapChildren(form);
  GgRenderMap(form);
  GgRestoreJumpState(form);     { direct call: the OnOpen call-site hook was never reached }
  if gBgZoom then
  begin
    hb := PPointer(PtrUInt(form) + $DC)^;
    if PtrUInt(hb) > $10000 then
    begin
      if gXfOk then GgBgZoom(hb) else GgBgRestore(hb);
    end;
  end;
  MapRefreshing := False;
  gClipForm := nil;
  gSavedStar := nil;
  gRefreshLast := GetTickCount;
  gDirty := False;
end;

function GgZoomKeyDown(vk: LongInt): Boolean; inline;
begin Result := (GetAsyncKeyState(vk) and $8000) <> 0; end;

{ mouse wheel over the galaxy map: zoom by x1.25 per notch around the cursor }
procedure GgWheelHook(Self: Pointer; KeyState: LongWord; Pt: PPoint; Delta: LongInt); register;
var map: Pointer; E0, E4, E8, EC: LongInt;
    spanX, spanY, lx, ly, fx, fy, wx, wy, nz, nW, nH, f0, f4, wW, wH: Double;
begin
  if (gZoomMode <> 1) or MapRefreshing or (PtrUInt(Self) < $10000) or (Delta = 0) then Exit;
  E0 := PLongInt(PtrUInt(Self) + $E0)^; E4 := PLongInt(PtrUInt(Self) + $E4)^;
  E8 := PLongInt(PtrUInt(Self) + $E8)^; EC := PLongInt(PtrUInt(Self) + $EC)^;
  spanX := E8 - E0 + 1; spanY := EC - E4 + 1;
  if (spanX <= 0.0) or (spanY <= 0.0) then Exit;
  f0 := PSingle(PtrUInt(Self) + $F0)^; f4 := PSingle(PtrUInt(Self) + $F4)^;
  wW := PSingle(PtrUInt(Self) + $F8)^;  wH := PSingle(PtrUInt(Self) + $FC)^;
  if (wW <= 0.0) or (wH <= 0.0) then Exit;

  if Delta > 0 then nz := gZoom * 1.25 else nz := gZoom / 1.25;
  if nz < 1.0001 then nz := 1.0;
  if nz > gZoomMax then nz := gZoomMax;
  if Abs(nz - gZoom) < 0.0001 then Exit;

  { cursor -> pixel inside the map rect (panel-local = absolute - panel.AbsolutePosition) }
  fx := 0.5; fy := 0.5;
  map := PPointer(PtrUInt(Self) + $D4)^;
  if (PtrUInt(map) > $10000) and (Pt <> nil) then
  begin
    lx := Pt^.X - PLongInt(PtrUInt(map) + OFF_GI_ABSPOS)^ - E0;
    ly := Pt^.Y - PLongInt(PtrUInt(map) + OFF_GI_ABSPOS + 4)^ - E4;
    if (lx >= 0.0) and (lx < spanX) and (ly >= 0.0) and (ly < spanY) then
    begin fx := lx / spanX; fy := ly / spanY; end;
  end;
  wx := f0 + fx * wW; wy := f4 + fy * wH;            { galaxy point under the cursor }
  nW := wW * gZoom / nz; nH := wH * gZoom / nz;      { new visible span }
  gCamX := wx - fx * nW + nW * 0.5;                  { keep that point under the cursor }
  gCamY := wy - fy * nH + nH * 0.5;
  gZoom := nz;
  gHaveCam := nz > 1.0;
  GeLogNum('map_zoom', 'ZWHEEL', Delta, Round(nz * 100));
  GgZoomRefresh(Self);
end;

{ per-frame pan, same inputs/speed as the space camera (TfStarMap.ScrollMap):
  arrow keys + screen-edge, step = user ScrollStep px, edge margin = ScrollSense. }
procedure GgZoomTick(form: Pointer);
var now, el: LongWord; hw: HWND; step, sense, W, H, nx, ny: LongInt;
    pt: TPoint; rc: TRect; cell: Pointer; star: Pointer;
    wpp, spanX, vW, vH, cx, cy, ox, oy, x0, GX, GY: Double;
    E0, E4, E8, EC, idx: LongInt; c, hm, rb: Boolean; map: Pointer; dx, dy: LongInt;
begin
  now := GetTickCount;
  el := now - gTickLast;
  if el >= 20 then
  begin
    gTickLast := now;
    if el > 100 then el := 100;
    cell := PPointer(P_GameHwndCell)^;
    if PtrUInt(cell) > $10000 then hw := HWND(PPointer(cell)^) else hw := 0;
    if (hw <> 0) and (GetForegroundWindow = hw) then
    begin
      step := 5; sense := 1;
      cell := PPointer(P_ScrollStepCell)^;  if PtrUInt(cell) > $10000 then step := PLongInt(cell)^;
      cell := PPointer(P_ScrollSenseCell)^; if PtrUInt(cell) > $10000 then sense := PLongInt(cell)^;
      if (step < 1) or (step > 100) then step := 5;
      nx := 0; ny := 0;
      if GgZoomKeyDown(VK_LEFT)  then Dec(nx);
      if GgZoomKeyDown(VK_RIGHT) then Inc(nx);
      if GgZoomKeyDown(VK_UP)    then Dec(ny);
      if GgZoomKeyDown(VK_DOWN)  then Inc(ny);
      if gEdgeScroll and GetCursorPos(pt) and ScreenToClient(hw, pt) and GetClientRect(hw, rc) then
      begin
        W := rc.Right; H := rc.Bottom;
        if (pt.X >= -30) and (pt.X <= W + 30) then
        begin
          if pt.X < sense then Dec(nx);
          if pt.X > W - sense - 1 then Inc(nx);
        end;
        if (pt.Y >= -30) and (pt.Y <= H + 30) then
        begin
          if pt.Y < sense then Dec(ny);
          if pt.Y > H - sense - 1 then Inc(ny);
        end;
      end;

      E0 := PLongInt(PtrUInt(form) + $E0)^; E8 := PLongInt(PtrUInt(form) + $E8)^;
      spanX := E8 - E0 + 1;
      vW := PSingle(PtrUInt(form) + $F8)^; vH := PSingle(PtrUInt(form) + $FC)^;
      cx := PSingle(PtrUInt(form) + $F0)^ + vW * 0.5;
      cy := PSingle(PtrUInt(form) + $F4)^ + vH * 0.5;
      if gHaveCam then begin cx := gCamX; cy := gCamY; end;
      ox := cx; oy := cy;                          { camera before this tick's input }
      GX := MAPXVal; GY := MAPYVal; x0 := 0.0;
      idx := GgViewClusterIdx;
      if idx > 0 then begin
        x0 := GgArmOriginX(idx, MAPXVal);
        GX := GgGetArmSizeX(idx, MAPXVal);
        GY := GgGetArmSizeY(idx, MAPYVal);
      end;

      { right button held on the map: grab and drag (the vanilla right-down only shows the star info) }
      dx := 0; dy := 0;
      rb := gDragPan and GgZoomKeyDown(VK_RBUTTON) and GetCursorPos(pt) and ScreenToClient(hw, pt);
      if rb then
      begin
        if not gDragOn then
        begin
          E4 := PLongInt(PtrUInt(form) + $E4)^; EC := PLongInt(PtrUInt(form) + $EC)^;
          map := PPointer(PtrUInt(form) + $D4)^;
          if PtrUInt(map) > $10000 then
          begin
            ox := pt.X - PLongInt(PtrUInt(map) + OFF_GI_ABSPOS)^ - E0;
            oy := pt.Y - PLongInt(PtrUInt(map) + OFF_GI_ABSPOS + 4)^ - E4;
            gDragOn := (ox >= 0.0) and (ox < spanX) and (oy >= 0.0) and (oy < EC - E4 + 1);
          end;
          gDragX := pt.X; gDragY := pt.Y;
        end
        else begin dx := pt.X - gDragX; dy := pt.Y - gDragY; gDragX := pt.X; gDragY := pt.Y; end;
      end
      else gDragOn := False;
      ox := cx; oy := cy;
      { C = centre on the player's star, Home = back to the whole map }
      c := GgZoomKeyDown(Ord('C')); hm := GgZoomKeyDown(VK_HOME);
      if c and not gKeyC then
      begin
        star := PPointer(P_PlayerStar)^;
        if PtrUInt(star) > $10000 then begin cx := StarXP(star)^; cy := StarYP(star)^; gDirty := True; end;
      end;
      gKeyC := c;
      if hm and not gKeyHome then
      begin
        gKeyHome := hm;
        gZoom := 1.0; gHaveCam := False;
        GgZoomRefresh(form);
        Exit;
      end;
      gKeyHome := hm;

      if (spanX > 0.0) and (vW > 0.0) and ((nx <> 0) or (ny <> 0)) then
      begin
        wpp := vW / spanX;                         { galaxy units per screen pixel (uniform) }
        cx := cx + nx * step * wpp * (el / 20.0);
        cy := cy + ny * step * wpp * (el / 20.0);
      end;
      if gDragOn and (spanX > 0.0) and (vW > 0.0) and ((dx <> 0) or (dy <> 0)) then
      begin
        wpp := vW / spanX;
        cx := cx - dx * wpp;
        cy := cy - dy * wpp;
      end;
      GgZoomClamp(cx, cy, vW, vH, x0, GX, GY);
      if (Abs(cx - ox) > 0.0001) or (Abs(cy - oy) > 0.0001) or gDirty then
      begin gCamX := cx; gCamY := cy; gHaveCam := True; gDirty := True; end;
    end;
  end;
  { rebuilding the whole map is heavy: at most ~16/s while panning }
  if gDirty and (now - gRefreshLast >= 60) then GgZoomRefresh(form);
end;

{ first tick after the map was opened: put the remembered zoom/camera back (same cluster only) }
procedure GgZoomRestore(form: Pointer);
begin
  gPending := False;
  if (not gRemember) or (gSavZoom <= 1.0) or (GgViewClusterIdx <> gSavCluster) then Exit;
  gZoom := gSavZoom;
  if gZoom > gZoomMax then gZoom := gZoomMax;
  gCamX := gSavCamX; gCamY := gSavCamY; gHaveCam := True;
  GeLogNum('map_zoom', 'ZRESTORE', Round(gZoom * 100), gSavCluster);
  GgZoomRefresh(form);
end;

procedure GgTimersHook(Self: Pointer); register;
begin
  if gOrigTimers <> nil then TFnSelf(gOrigTimers)(Self);
  if (gZoomMode = 1) and gPending and (not MapRefreshing) and (PtrUInt(Self) > $10000) then begin GgZoomRestore(Self); Exit; end;
  { never re-enter while our own OnOpen re-run is in progress: a nested refresh
    would overwrite the saved jump destination with the already-reset one }
  if (gZoomMode = 1) and (gZoom > 1.0) and (not MapRefreshing) and (PtrUInt(Self) > $10000) then GgZoomTick(Self);
end;

{ the patch step of the zoom: byte-verified, all through SolHook. Needs the config values already set. }
function GgZoomInstallPatches: Boolean;
var r: LongInt;
begin
  Result := False;
  { both TfGalaxy2 VMT slots must still hold the vanilla values, or nothing is touched }
  if PPointer(VMT_GALMAP_TIMERS_SLOT)^ <> Pointer(VMT_GALMAP_TIMERS_ORIG) then begin GeLogNum('map_zoom', 'ZINIT_VMT_TIMERS', 0, 0); Exit; end;
  if PPointer(VMT_GALMAP_WHEEL_SLOT)^  <> Pointer(VMT_GALMAP_WHEEL_ORIG)  then begin GeLogNum('map_zoom', 'ZINIT_VMT_WHEEL', 0, 0); Exit; end;
  { call-site retargets inside OnOpen (byte-verified); both stay inert unless MapRefreshing }
  if SolHookCallSite(Api, 'MapZoom.AddLineClip', GE_OWNER, CALL_ADDPARENTLINE_AT, F_AddParentLine,
                     @AddLineClipHook, @gAddLineOrig) <> GH_OK then begin GeLogNum('map_zoom', 'ZINIT_CALL_ADDLINE', 0, 0); Exit; end;
  gLoadOrig := Pointer(F_LoadBitmapRgba);
  if SolHookCallSite(Api, 'MapZoom.HideLoad', GE_OWNER, CALL_HIDELOAD_AT, F_LoadBitmapRgba,
                     @HideLoadHook, @gLoadOrig) = GH_OK then gHideLoadOk := True
  else GeLogNum('map_zoom', 'ZINIT_CALL_HIDELOAD', 0, 0);
  r := SolHookPtr(Api, 'MapZoom.TfGalaxy2.Timers', GE_OWNER, VMT_GALMAP_TIMERS_SLOT, VMT_GALMAP_TIMERS_ORIG,
                  @GgTimersHook, @gOrigTimers);
  if r <> GH_OK then Exit;
  r := SolHookPtr(Api, 'MapZoom.TfGalaxy2.Wheel', GE_OWNER, VMT_GALMAP_WHEEL_SLOT, VMT_GALMAP_WHEEL_ORIG,
                  @GgWheelHook, @gOrigWheel);
  if r <> GH_OK then Exit;
  gZoomPatched := True;
  Result := True;
end;

{ one-shot, from the first galaxy-map frame (the config is loaded by then). Reads Lang DLLSettings.Galaxy:
    MapZoom=1 (default 0 = feature absent), MapZoomMax (2..16, def 6), MapZoomEdgeScroll (def 0),
    MapZoomBackground (def 0). Fail-closed. }
procedure GgZoomInit;
var mx: LongInt; was: Boolean;
begin
  was := gZoomMode = 1;
  gZoomMode := 0; gZoomLangRoot := LangRoot;
  gBgZoom := False; MapView_Modifier := nil;
  if was then begin gZoom := 1.0; gHaveCam := False; end;
  if LangGetInt('DLLSettings.Galaxy.MapZoom', 0) <= 0 then begin GeLogNum('map_zoom', 'ZINIT_OFF', 0, 0); Exit; end;
  mx := LangGetInt('DLLSettings.Galaxy.MapZoomMax', 6);
  if mx < 2 then mx := 2;
  if mx > 16 then mx := 16;
  gZoomMax := mx;
  gEdgeScroll := LangGetInt('DLLSettings.Galaxy.MapZoomEdgeScroll', 0) <> 0;
  gDragPan := LangGetInt('DLLSettings.Galaxy.MapZoomDrag', 1) <> 0;
  gWantBg := LangGetInt('DLLSettings.Galaxy.MapZoomBackground', 0) <> 0;
  gRemember := LangGetInt('DLLSettings.Galaxy.MapZoomRemember', 1) <> 0;
  gPending := False; gSavZoom := 1.0;
  if (not gZoomPatched) and (not GgZoomInstallPatches) then Exit;
  gBgZoom := gWantBg and gHideLoadOk;
  MapView_Modifier := @GgZoomApply;
  gZoomMode := 1;
  GeLogNum('map_zoom', 'ZINIT_ON', Round(gZoomMax), Ord(gEdgeScroll));
end;

procedure ZoomFrame(form: Pointer);
begin
  if (gZoomMode < 0) or (LangRoot <> gZoomLangRoot) then GgZoomInit;
end;

procedure ZoomFrameEvent(arg1, arg2: PtrUInt); cdecl;
begin
  ZoomFrame(Pointer(arg1));
end;

function MapZoom_TestInstall: Boolean;
begin
  gEdgeScroll := True; gWantBg := True; gZoomMax := 6;
  Result := GgZoomInstallPatches;
end;

function MapZoom_Install: Boolean;
begin
  Result := False;
  if not GgSymsResolve(['CALL_ADDPARENTLINE_AT', 'CALL_HIDELOAD_AT', 'F_AddParentLine',
    'F_GISetDisabled', 'F_ImageSetPath', 'F_LoadBitmapRgba', 'F_Player', 'F_RebuildJumpPath',
    'F_TListAdd', 'P_GameHwndCell', 'P_Galaxy', 'P_LangMapX', 'P_LangMapY', 'P_PlayerStar',
    'P_ScrollSenseCell', 'P_ScrollStepCell', 'VMT_GALMAP_TIMERS_ORIG',
    'VMT_GALMAP_TIMERS_SLOT', 'VMT_GALMAP_WHEEL_ORIG', 'VMT_GALMAP_WHEEL_SLOT']) then
  begin GeLog('map_zoom: symbols missing -> no galaxy-map zoom'); Exit; end;
  GeOn(EV_MAP_FRAME, @ZoomFrameEvent);
  Result := True;
end;

end.
