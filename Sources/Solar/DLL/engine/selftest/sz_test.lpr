program sz_test;
{ Host test of the space-zoom rules that need no game: sz_logic (layer table, plan, zoom arithmetic) and, on a SYNTHETIC
  control tree, gi_tree + sz_state (world / HUD / parallax classification, masking, widening). Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, Windows, gi_tree, sz_logic, sz_state;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

function Near(a, b: Double): Boolean;
begin
  Result := Abs(a - b) < 1e-9;
end;

var
  names: array[0..15] of WideString;   { keeps the name buffers alive }

{ a fake TObjectGI: zeroed block with the fields the tree code reads }
function MkObj(const nm: WideString; slot: LongInt; worldAnchored, active: Boolean): Pointer;
begin
  GetMem(Result, 256);
  FillChar(Result^, 256, 0);
  if nm <> '' then
  begin
    names[slot] := nm;
    PPointer(PtrUInt(Result) + GI_OFS_NAME)^ := PWideChar(names[slot]);
  end;
  PByte(PtrUInt(Result) + GI_OFS_MODEW)^ := Ord(worldAnchored);
  PByte(PtrUInt(Result) + GI_OFS_ACTIVE)^ := Ord(active);
end;

procedure Link(parent, a, b, c, d, e, f, g: Pointer);
var kids: array[0..6] of Pointer; i: LongInt;
begin
  kids[0] := a; kids[1] := b; kids[2] := c; kids[3] := d; kids[4] := e; kids[5] := f; kids[6] := g;
  PPointer(PtrUInt(parent) + GI_OFS_CHILD)^ := a;
  for i := 0 to 5 do
    if kids[i] <> nil then PPointer(PtrUInt(kids[i]) + GI_OFS_NEXT)^ := kids[i + 1];
end;

var
  T: TSzLayers; P: TSzPlan; w1: WideString;
  root, neb, stars, stars2, ship, circle, hud, hudNamed, grp, ra0, ra1, rb0, rb1: Pointer;
  L: TGiMask; W: TGiWiden; rc: TRect; i, nActive: LongInt;
begin
  { ---- layer table ---- }
  SzLayersDefault(T);
  w1 := 'SpaceImg0';
  Check(SzLayerOf(T, PWideChar(w1)) = 0, 'SpaceImg* is the nebula layer');
  w1 := 'StarField';
  Check(SzLayerOf(T, PWideChar(w1)) = 1, 'StarField (exact) is the star layer');
  w1 := 'StarField2';
  Check(SzLayerOf(T, PWideChar(w1)) = 2, 'StarField2 falls to the 100 % StarField* entry, not the exact one');
  w1 := 'PanelMain';
  Check(SzLayerOf(T, PWideChar(w1)) = -1, 'a HUD name is not in the table');
  Check(SzLayerOf(T, nil) = -1, 'nil name');
  Check(T.l[0].Percent = 15, 'default nebula 15 %');
  Check(T.l[1].Percent = 25, 'default stars 25 %');
  Check(not SzLayersAdd(T, '', False, 50), 'an empty name is refused');
  T.n := 0;
  for i := 1 to SZ_MAX_LAYERS do Check(SzLayersAdd(T, 'A' + IntToStr(i), False, 500), 'add #' + IntToStr(i));
  Check(not SzLayersAdd(T, 'X', False, 10), 'a full table refuses');
  Check(T.l[0].Percent = 100, 'percent is clamped to 100');

  { ---- zoom arithmetic ---- }
  Check(Near(SzLayerZoom(3.0, 100), 3.0), 'layer zoom 100 % = world zoom');
  Check(Near(SzLayerZoom(3.0, 0), 1.0), 'layer zoom 0 % = never');
  Check(Near(SzLayerZoom(3.0, 25), 1.5), 'layer zoom 25 % of 3x = 1.5');
  Check(Near(SzLayerZoom(0.5, 50), 0.75), 'layer zoom 50 % of 0.5x = 0.75');
  SzLayersDefault(T);
  SzBuildPlan(T, 2.0, P);
  Check(P.n = 3, 'plan: nebula + stars + world');
  Check((P.group[0] = 0) and Near(P.zoom[0], 1.15), 'plan[0] nebula at 1.15');
  Check((P.group[1] = 1) and Near(P.zoom[1], 1.25), 'plan[1] stars at 1.25');
  Check((P.group[2] = SZ_G_MAIN) and Near(P.zoom[2], 2.0), 'plan[2] world at 2.0');
  Check(SzVisible(1000, 2.0) = 500, 'visible = len / zoom');
  Check(SzVisible(1000, 0.01) = 6000, 'visible is clamped high');
  Check(SzVisible(10, 5.0) = 32, 'visible is clamped low');
  Check(SzMapAxis(500, 700, 2.0) = 600, 'screen -> zoomed point');
  Check(SzMapAxis(500, 500, 3.0) = 500, 'the centre maps to itself');
  Check(Near(SzNextZoom(1.0, 1.12, 120, 0.4, 3.0), 1.12), 'one notch in');
  Check(Near(SzNextZoom(1.0, 1.12, -120, 0.4, 3.0), 1 / 1.12), 'one notch out');
  Check(Near(SzNextZoom(0.95, 1.12, 120, 0.4, 3.0), 1.0), 'snaps at 100 % when crossing it');
  Check(Near(SzNextZoom(1.01, 1.12, -10, 0.4, 3.0), 1.0), 'a tiny deviation snaps to 100 %');
  Check(Near(SzNextZoom(2.9, 1.12, 240, 0.4, 3.0), 3.0), 'clamped to the maximum');
  Check(Near(SzNextZoom(0.45, 1.12, -240, 0.4, 3.0), 0.4), 'clamped to the minimum');

  { ---- the classification of a synthetic tree ---- }
  SzLayersDefault(gLayers);
  root := MkObj('', 0, False, True);
  neb := MkObj('SpaceImg0', 1, False, True);
  stars := MkObj('StarField', 2, False, True);
  stars2 := MkObj('StarField2', 3, False, True);
  ship := MkObj('', 4, True, True);               { runtime ship: world-anchored, unnamed }
  circle := MkObj('CircleAction1', 5, False, True);
  hud := MkObj('', 6, False, True);               { static unnamed child = HUD }
  hudNamed := MkObj('PanelMain', 7, False, True);
  Link(root, neb, stars, stars2, ship, circle, hud, nil);
  PPointer(PtrUInt(hud) + GI_OFS_NEXT)^ := hudNamed;

  Check(SzGroupOf(neb) = 0, 'nebula -> layer 0');
  Check(SzGroupOf(stars) = 1, 'stars -> layer 1');
  Check(SzGroupOf(stars2) = SZ_G_MAIN, 'StarField2 -> world');
  Check(SzGroupOf(ship) = SZ_G_MAIN, 'world-anchored child -> world');
  Check(SzGroupOf(circle) = SZ_G_MAIN, 'CircleAction -> world');
  Check(SzGroupOf(hud) = SZ_G_HUD, 'unnamed static child -> HUD');
  Check(SzGroupOf(hudNamed) = SZ_G_HUD, 'unknown name -> HUD');

  SzMaskToGroup(root, 0, L);
  Check(L.n = 6, 'pass nebula hides the other six children');
  Check(GiActive(neb) and not GiActive(stars) and not GiActive(ship) and not GiActive(hud), 'only the nebula stays active');
  GiUnmask(L);
  Check(GiActive(stars) and GiActive(ship) and GiActive(hud) and (L.n = 0), 'unmask restores every child');

  SzMaskToGroup(root, SZ_G_MAIN, L);
  nActive := 0;
  if GiActive(stars2) then Inc(nActive);
  if GiActive(ship) then Inc(nActive);
  if GiActive(circle) then Inc(nActive);
  Check((nActive = 3) and not GiActive(neb) and not GiActive(stars) and not GiActive(hud) and not GiActive(hudNamed),
        'world pass keeps world only');
  GiUnmask(L);

  SzMaskHud(root, True, L);
  Check(not GiActive(hud) and not GiActive(hudNamed) and GiActive(ship) and GiActive(neb), 'hideHud hides only the HUD');
  GiUnmask(L);
  SzMaskHud(root, False, L);
  Check(GiActive(hud) and GiActive(hudNamed) and not GiActive(ship) and not GiActive(neb) and not GiActive(stars),
        'not hideHud hides every world layer');
  GiUnmask(L);

  { an inactive child is neither masked nor re-activated }
  GiSetActive(ship, False);
  SzMaskToGroup(root, 0, L);
  GiUnmask(L);
  Check(not GiActive(ship), 'an inactive child stays inactive');
  GiSetActive(ship, True);

  { ---- widening ---- }
  rc := MkRect(-100, -50, 900, 650);
  GiHitBounds(neb)^ := MkRect(0, 0, 800, 600);
  GiHitBounds(ship)^ := MkRect(1, 2, 3, 4);
  GiHitBounds(hudNamed)^ := MkRect(5, 6, 7, 8);
  SzWidenWorld(root, rc, W);
  Check(W.n = 4, 'widen touches the four named screen-sized world layers only');
  Check((GiHitBounds(neb)^.Left = -100) and (GiHitBounds(neb)^.Right = 900), 'nebula bounds widened');
  Check((GiHitBounds(ship)^.Left = 1) and (GiHitBounds(hudNamed)^.Left = 5), 'world-anchored and HUD bounds untouched');
  GiUnwiden(W);
  Check((GiHitBounds(neb)^.Left = 0) and (GiHitBounds(neb)^.Right = 800), 'nebula bounds restored');

  { ---- RadioGroup: the checked item is the UserValue=1 image that is active (gi_tree.GiRadioChecked) ---- }
  grp := MkObj('', 8, False, True);
  ra0 := MkObj('Easy', 9, False, True);   PLongInt(PtrUInt(ra0) + GI_OFS_USERV)^ := 0;
  ra1 := MkObj('Easy', 10, False, False);  PLongInt(PtrUInt(ra1) + GI_OFS_USERV)^ := 1;
  rb0 := MkObj('Hard', 11, False, True);  PLongInt(PtrUInt(rb0) + GI_OFS_USERV)^ := 0;
  rb1 := MkObj('Hard', 12, False, False); PLongInt(PtrUInt(rb1) + GI_OFS_USERV)^ := 1;
  Link(grp, ra0, ra1, rb0, rb1, nil, nil, nil);
  Check(GiRadioChecked(grp) = nil, 'a fresh RadioGroup has no checked item');
  { what TRadioGroupGI.SelectItem('Hard') leaves: Easy unchecked image on, Hard checked image on }
  GiSetActive(rb0, False); GiSetActive(rb1, True);
  Check(GiRadioChecked(grp) = rb1, 'the active checked-state image is the selection');
  Check(WideString(GiName(GiRadioChecked(grp))) = 'Hard', 'the selection name is the item name');
  GiSetActive(rb1, False); GiSetActive(ra1, True);
  Check(GiRadioChecked(grp) = ra1, 'selection moves with the active image');
  Check(GiRadioChecked(nil) = nil, 'nil group');
  if fails = 0 then WriteLn('sz_test: ALL PASSED') else WriteLn('sz_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
