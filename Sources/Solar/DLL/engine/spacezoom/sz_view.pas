unit sz_view;
{ ============================================================================
  sz_view -- how the game SEES the zoomed view: everything that maps between the screen and the zoomed world.

    * mouse     : the panel's Process*(Button/Move) virtuals get the point mapped back to unzoomed coordinates
                  (HUD siblings still get the raw one); TfStarMap.IsMapPointBlocked tests the HUD with the raw point
    * cursor    : the world hit tests read TMessageLoopGI.GetCursorPoint, not the message point -> it reports the
                  unzoomed point too (except over the HUD)
    * scrolling : TfStarMap.ScrollMap (edge scrolling) must see the RAW cursor
    * minimap   : the white viewport rectangle shows ClientSize / zoom

  Back-end independent: it only needs gZoomF / gCx / gCy / gActive from sz_state.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

uses Windows, gh_types, gh_client, sol_engine, gi_tree, sz_logic, sz_state;

type
  TFnMouseVirt = procedure(Self: Pointer; Ks: LongWord; Pt: PPoint); register;

var
  { originals of the TPanelGI mouse virtuals (SolHook fills them through the panel table of ui_spacezoom) }
  gOrigMove, gOrigLDown, gOrigLUp, gOrigRDown, gOrigRUp, gOrigLDbl, gOrigRDbl: Pointer;

{ resolve the symbols this unit needs }
procedure SzViewResolve;
{ install its four detours (all-or-nothing for the first three; the minimap one is optional) }
function SzViewInstall: Boolean;

procedure HkMove(Self: Pointer; Ks: LongWord; Pt: PPoint); register;
procedure HkLDown(Self: Pointer; Ks: LongWord; Pt: PPoint); register;
procedure HkLUp(Self: Pointer; Ks: LongWord; Pt: PPoint); register;
procedure HkRDown(Self: Pointer; Ks: LongWord; Pt: PPoint); register;
procedure HkRUp(Self: Pointer; Ks: LongWord; Pt: PPoint); register;
procedure HkLDbl(Self: Pointer; Ks: LongWord; Pt: PPoint); register;
procedure HkRDbl(Self: Pointer; Ks: LongWord; Pt: PPoint); register;

{ redraw the minimap viewport rectangle now (zoom changed) }
procedure SzRefreshMinimap;

implementation

const
  { TSpaceSE (the minimap owner) }
  SP_OFF_MINISCALE = $18;     { Double MinimapScale }
  SP_OFF_MAPPANEL  = $20;     { the minimap panel }
  SP_OFF_MINICTL   = $24;     { MinimapControl (click target, bound by TProcessSE.BindMinimap) }
  SP_OFF_VIEWFRAME = $28;     { MinimapViewportFrame }
  { the frame / panel: ClientSize and the pivot kept next to it }
  FR_OFF_W = GI_OFS_W;  FR_OFF_H = GI_OFS_H;
  FR_OFF_PIVX = $30;    FR_OFF_PIVY = $34;

type
  TFnObjPt     = function(Self: Pointer; Pt: PPoint): ByteBool; register;
  TFnGetCur    = procedure(Self: Pointer; Res: PPoint); register;
  TFnScrollMap = procedure(Self, Timer: Pointer; UserData: PtrInt); register;

var
  gFnIsOccluded: PtrUInt = 0;        { TObjectGI.IsOccludedAtPoint EAX=Self EDX=@Point }
  gCellInterior: PtrUInt = 0;        { cell -> TRect ScrollInteriorRect (edge-scroll interior) }

  { mouse mapping bookkeeping for IsMapPointBlocked }
  gXfValid: Boolean = False;
  gXfRaw, gXfOut: TPoint;

  { cursor mapping cache (the same raw point is asked many times per frame) }
  gCurValid: Boolean = False;
  gCurRaw, gCurOut: TPoint;
  gCurZoom: Double = 0;
  gCurCx, gCurCy: LongInt;
  gCurMapped: Boolean = False;
  gOrigGetCur: Pointer = nil;
  gNoMap: Boolean = False;           { inside TfStarMap.ScrollMap: it needs the RAW cursor }
  gOrigScrollMap: Pointer = nil;

  gMiniBounds: TRect;                { snapshot, never retain a TSpaceSE across frames }
  gMiniValid: Boolean = False;
  gMiniForm: Pointer = nil;
  gMiniTick: LongWord = 0;           { GetTickCount of the last DrawMinimap call }
  gOrigDrawMini: Pointer = nil;

procedure SzViewResolve;
begin
  gFnIsOccluded := GeSym('TObjectGI.IsOccludedAtPoint');
  gCellInterior := GeSym('Gfx.ScrollInteriorRectCell');
end;

{ ---------------------------------------------------------------- mouse }

{ The minimap control is HUD, but the HUD background test above does not cover it (its area is a hole in the
  background image). With a mapped point TSpaceSE.MinimapMouseDown would scroll to a wrong place at zoom <> 100 %. }
function SzOverMinimap(const raw: TPoint): Boolean;
begin
  Result := False;
  if (not gMiniValid) or (gMiniForm <> gForm) then Exit;
  if LongWord(GetTickCount - gMiniTick) > 400 then Exit;
  Result := (raw.X >= gMiniBounds.Left) and (raw.X < gMiniBounds.Right)
        and (raw.Y >= gMiniBounds.Top) and (raw.Y < gMiniBounds.Bottom);
end;

{ unzoomed screen point -> same screen point seen through the zoom }
procedure SzXform(var q: TPoint);
var raw: TPoint;
begin
  if (not gActive) or (gForm = nil) or (gMapCtl = nil) then Exit;
  raw := q;
  { the HUD must keep seeing the raw point }
  if TFnBlocked(gOrigBlocked)(gForm, nil, @raw) then Exit;
  if SzOverMinimap(raw) or SzOverModHud(raw) then Exit;
  q.X := SzMapAxis(gCx, raw.X, gZoomF);
  q.Y := SzMapAxis(gCy, raw.Y, gZoomF);
  gXfRaw := raw; gXfOut := q; gXfValid := True;
end;

{ The world hit tests (TShip2SE.HitTestCursor, TfStarMap.Find*AtCursor, MapControls.ToLocalPoint(GetCursorPoint)...)
  do not use the point of the mouse message: they read TMessageLoopGI.GetCursorPoint. So that function must report
  the unzoomed point too, except over the HUD (raw point there). Active only while the zoomed star map is on screen. }
procedure SzMapCursor(var p: TPoint);
var raw: TPoint; zz: Double;
begin
  if (not gActive) or gCtx or gNoMap or (gForm = nil) or (gMapCtl = nil) then Exit;
  if LongWord(GetTickCount - gFrameTick) > 400 then Exit;     { the star map is not on screen any more }
  raw := p;
  zz := gZoomF;
  if not (gCurValid and (raw.X = gCurRaw.X) and (raw.Y = gCurRaw.Y) and (zz = gCurZoom)
          and (gCx = gCurCx) and (gCy = gCurCy)) then
  begin
    gCurRaw := raw; gCurZoom := zz; gCurCx := gCx; gCurCy := gCy;
    gCurMapped := (not TFnBlocked(gOrigBlocked)(gForm, nil, @raw)) and (not SzOverMinimap(raw)) and (not SzOverModHud(raw));
    gCurOut.X := SzMapAxis(gCx, raw.X, zz);
    gCurOut.Y := SzMapAxis(gCy, raw.Y, zz);
    gCurValid := True;
  end;
  if gCurMapped then
  begin
    p := gCurOut;
    gXfRaw := gCurRaw; gXfOut := gCurOut; gXfValid := True;
  end;
end;

procedure HkGetCursor(Self: Pointer; Res: PPoint); register;
begin
  TFnGetCur(gOrigGetCur)(Self, Res);
  if (Res <> nil) and (gCfg = 1) then SzMapCursor(Res^);
end;

procedure HkScrollMap(Self, Timer: Pointer; UserData: PtrInt); register;
var wasNoMap: Boolean;
begin
  wasNoMap := gNoMap;
  gNoMap := True;
  try
    TFnScrollMap(gOrigScrollMap)(Self, Timer, UserData);
  finally
    gNoMap := wasNoMap;
  end;
end;

{ TfStarMap.MapMouseMove tests PtInRect(ScrollInteriorRect, Point) with the point it is handed (edge-scroll cursor
  state, hover info). With a mapped point the rect has to be mapped the same way. }
procedure SzMouse(Self: Pointer; Ks: LongWord; Pt: PPoint; orig: Pointer);
var q: TPoint; mapped: Boolean; rp: PRectT; save: TRect;
begin
  q := Pt^;
  mapped := False;
  if (Self = gMapCtl) and gActive and (not gCtx) then
  begin
    gXfValid := False;
    SzXform(q);
    mapped := gXfValid and (q.X = gXfOut.X) and (q.Y = gXfOut.Y);
  end;
  rp := nil;
  if mapped and (gCellInterior <> 0) then
  begin
    rp := PRectT(PPointer(gCellInterior)^);
    if not GiValid(rp) then rp := nil;
  end;
  if rp <> nil then
  begin
    save := rp^;
    rp^.Left := SzMapAxis(gCx, save.Left, gZoomF);
    rp^.Top := SzMapAxis(gCy, save.Top, gZoomF);
    rp^.Right := SzMapAxis(gCx, save.Right, gZoomF);
    rp^.Bottom := SzMapAxis(gCy, save.Bottom, gZoomF);
    try
      TFnMouseVirt(orig)(Self, Ks, @q);
    finally
      rp^ := save;
    end;
  end
  else
    TFnMouseVirt(orig)(Self, Ks, @q);
end;

procedure HkMove(Self: Pointer; Ks: LongWord; Pt: PPoint); register;  begin SzMouse(Self, Ks, Pt, gOrigMove);  end;
procedure HkLDown(Self: Pointer; Ks: LongWord; Pt: PPoint); register; begin SzMouse(Self, Ks, Pt, gOrigLDown); end;
procedure HkLUp(Self: Pointer; Ks: LongWord; Pt: PPoint); register;   begin SzMouse(Self, Ks, Pt, gOrigLUp);   end;
procedure HkRDown(Self: Pointer; Ks: LongWord; Pt: PPoint); register; begin SzMouse(Self, Ks, Pt, gOrigRDown); end;
procedure HkRUp(Self: Pointer; Ks: LongWord; Pt: PPoint); register;   begin SzMouse(Self, Ks, Pt, gOrigRUp);   end;
procedure HkLDbl(Self: Pointer; Ks: LongWord; Pt: PPoint); register;  begin SzMouse(Self, Ks, Pt, gOrigLDbl);  end;
procedure HkRDbl(Self: Pointer; Ks: LongWord; Pt: PPoint); register;  begin SzMouse(Self, Ks, Pt, gOrigRDbl);  end;

{ the map callbacks ask "is this point covered by the HUD?" with the mapped point; answer for the raw one,
  keep the per-object occlusion test on the mapped one }
function HkBlocked(Self, Sender: Pointer; Pt: PPoint): ByteBool; register;
var raw: TPoint;
begin
  if gActive and gXfValid and (Pt^.X = gXfOut.X) and (Pt^.Y = gXfOut.Y) then
  begin
    raw := gXfRaw;
    Result := TFnBlocked(gOrigBlocked)(Self, nil, @raw);
    if (not Result) and (Sender <> nil) then
      Result := TFnObjPt(Pointer(gFnIsOccluded))(Sender, Pt);
  end
  else
    Result := TFnBlocked(gOrigBlocked)(Self, Sender, Pt);
end;

{ ---------------------------------------------------------------- minimap }

{ The white rectangle on the minimap = the visible part of the system: MapPanel.ClientSize * MinimapScale, created once.
  While zoomed it has to show ClientSize / zoom. DrawMinimap draws it, so the size is fitted right before. }
procedure SzFitMiniFrame(space: Pointer);
var fr, mp: Pointer; sc, z: Double; w, h: LongInt;
begin
  fr := PPointer(PtrUInt(space) + SP_OFF_VIEWFRAME)^;
  mp := PPointer(PtrUInt(space) + SP_OFF_MAPPANEL)^;
  if (not GiValid(fr)) or (not GiValid(mp)) then Exit;
  sc := PDouble(PtrUInt(space) + SP_OFF_MINISCALE)^;
  z := 1.0;
  if gCfg = 1 then z := gZoom;
  if z < 0.05 then z := 0.05;
  w := Round(PLongInt(PtrUInt(mp) + FR_OFF_W)^ * sc / z);
  h := Round(PLongInt(PtrUInt(mp) + FR_OFF_H)^ * sc / z);
  if w < 2 then w := 2;
  if h < 2 then h := 2;
  if (PLongInt(PtrUInt(fr) + FR_OFF_W)^ = w) and (PLongInt(PtrUInt(fr) + FR_OFF_H)^ = h) then Exit;
  PLongInt(PtrUInt(fr) + FR_OFF_W)^ := w;
  PLongInt(PtrUInt(fr) + FR_OFF_H)^ := h;
  PLongInt(PtrUInt(fr) + FR_OFF_PIVX)^ := w div 2;
  PLongInt(PtrUInt(fr) + FR_OFF_PIVY)^ := h div 2;
  SzUpdateSubtree(fr);
end;

procedure HkDrawMini(Self: Pointer); register;
var ctl: Pointer; r: PGiRect;
begin
  gMiniValid := False;
  gMiniForm := gForm;
  gMiniTick := GetTickCount;
  SzFitMiniFrame(Self);
  TFnSelf(gOrigDrawMini)(Self);
  ctl := PPointer(PtrUInt(Self) + SP_OFF_MINICTL)^;
  if not GiValid(ctl) then Exit;
  r := GiHitBounds(ctl);
  if r = nil then Exit;
  gMiniBounds := r^;
  gMiniValid := True;
end;

{ The next game-initiated DrawMinimap refits the viewport. A full redraw requests
  presentation meanwhile. Never call DrawMinimap through a cached TSpaceSE: a
  save reload can free that object between redraws. }
procedure SzRefreshMinimap;
begin
  SzSetFullFrame;
end;

{ ---------------------------------------------------------------- install }

function SzViewInstall: Boolean;
begin
  Result := False;

  { HUD blocking test: entry hook, the displaced prologue is relocated by SolHook (whatever this build's prologue is) }
  gOrigBlocked := nil;
  if SolHookEntryAuto(Api, 'SpaceZoom.IsMapPointBlocked', GE_OWNER, GeSym('TfStarMap.IsMapPointBlocked'),
                      '', @HkBlocked, @gOrigBlocked) <> GH_OK then
  begin gOrigBlocked := nil; GeLogNum('SpaceZoom', 'SPZ_BLOCKED_FAIL', 0, 0); Exit; end;

  { the cursor position read by the world hit tests }
  gOrigGetCur := nil;
  if SolHookEntryAuto(Api, 'SpaceZoom.GetCursorPoint', GE_OWNER, GeSym('TMessageLoopGI.GetCursorPoint'),
                      '', @HkGetCursor, @gOrigGetCur) <> GH_OK then
  begin gOrigGetCur := nil; GeLogNum('SpaceZoom', 'SPZ_CURSOR_FAIL', 0, 0); Exit; end;

  { edge scrolling reads the cursor too: it must see the raw one }
  gOrigScrollMap := nil;
  if SolHookEntryAuto(Api, 'SpaceZoom.ScrollMap', GE_OWNER, GeSym('TfStarMap.ScrollMap'),
                      '', @HkScrollMap, @gOrigScrollMap) <> GH_OK then
  begin gOrigScrollMap := nil; GeLogNum('SpaceZoom', 'SPZ_SCROLL_FAIL', 0, 0); Exit; end;

  { minimap viewport rectangle (optional) }
  gOrigDrawMini := nil;
  if GeSym('TSpaceSE.DrawMinimap') <> 0 then
    if SolHookEntryAuto(Api, 'SpaceZoom.DrawMinimap', GE_OWNER, GeSym('TSpaceSE.DrawMinimap'),
                        '', @HkDrawMini, @gOrigDrawMini) <> GH_OK then
    begin gOrigDrawMini := nil; GeLogNum('SpaceZoom', 'SPZ_MINI_FAIL', 0, 0); end;
  Result := True;
end;

end.
