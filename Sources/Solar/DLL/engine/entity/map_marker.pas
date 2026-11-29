unit map_marker;
{ ============================================================================
  map_marker -- galaxy-map star -> screen pixel (mod SolMapMarker).

  Native script function:
    SolMapStarPixel(star, axis)   pixel position of the star's centre on the galaxy map the way the map is drawn
                                  RIGHT NOW (letterbox, arm slide, zoom/pan taken into account), relative to the
                                  form's GalaxyButtonsPanel: axis 0 = X, axis 1 = Y. -4000 when the star is not
                                  in the visible window (other arm, zoomed out of view), the map is not open or
                                  `star` is not a star of the live galaxy. `star` = a star handle or its index.

  The mod's script reads the pixel once and puts its marker image there (InterfacePos). The mark does NOT follow
  later zoom / pan / arm switches -- it is placed on request only.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function MapMarker_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, gg_syms, gg_types, gg_calls, script_fns, map_view;

const
  PANEL_NAME    = 'GalaxyButtonsPanel';
  FORM_ROOT_OFF = $1C;        { form -> ML root }
  FORM_MAP_OFF  = $D4;        { form -> the map panel }
  OFF_ABSPOS    = $70;        { TObjectGI.AbsolutePosition (TPoint) }
  NOT_VISIBLE   = -4000;

function IsGalaxyStar(star: Pointer): Boolean;
var gal, stars: Pointer; i: LongInt;
begin
  Result := False;
  gal := LiveGalaxy;
  if (gal = nil) or (star = nil) then Exit;
  stars := GalStars(gal);
  if stars = nil then Exit;
  for i := 0 to LCount(stars) - 1 do
    if LGet(stars, i) = star then begin Result := True; Exit; end;
end;

{ the star's pixel (centre) relative to GalaxyButtonsPanel, from the view the map was last rendered with:
  the world window the form keeps (+F0/F4 origin, +F8/FC span) over the map rect (+E0..EC) }
function StarPixel(star: Pointer; out px, py: LongInt): Boolean;
var form, root, panel, map: Pointer;
    E0, E4, E8, EC: LongInt;
    f0, f4, wW, wH, spanX, spanY, sx, sy, ox, oy: Double;
begin
  Result := False;
  px := NOT_VISIBLE; py := NOT_VISIBLE;
  form := gMapForm;
  if PtrUInt(form) < $10000 then Exit;
  root := PPointer(PtrUInt(form) + FORM_ROOT_OFF)^;
  map  := PPointer(PtrUInt(form) + FORM_MAP_OFF)^;
  if (PtrUInt(root) < $10000) or (PtrUInt(map) < $10000) then Exit;
  E0 := PLongInt(PtrUInt(form) + $E0)^; E4 := PLongInt(PtrUInt(form) + $E4)^;
  E8 := PLongInt(PtrUInt(form) + $E8)^; EC := PLongInt(PtrUInt(form) + $EC)^;
  spanX := E8 - E0 + 1; spanY := EC - E4 + 1;
  f0 := PSingle(PtrUInt(form) + $F0)^; f4 := PSingle(PtrUInt(form) + $F4)^;
  wW := PSingle(PtrUInt(form) + $F8)^;  wH := PSingle(PtrUInt(form) + $FC)^;
  if (spanX <= 0.0) or (spanY <= 0.0) or (wW <= 0.0) or (wH <= 0.0) then Exit;
  sx := E0 + (StarXP(star)^ - f0) / wW * spanX;
  sy := E4 + (StarYP(star)^ - f4) / wH * spanY;
  if (sx < E0) or (sx > E8 + 1) or (sy < E4) or (sy > EC + 1) then Exit;
  ox := 0.0; oy := 0.0;
  panel := FindNamedObj(root, PANEL_NAME);
  if PtrUInt(panel) > $10000 then
  begin
    ox := PLongInt(PtrUInt(panel) + OFF_ABSPOS)^;
    oy := PLongInt(PtrUInt(panel) + OFF_ABSPOS + 4)^;
  end;
  px := Round(PLongInt(PtrUInt(map) + OFF_ABSPOS)^ + sx - ox);
  py := Round(PLongInt(PtrUInt(map) + OFF_ABSPOS + 4)^ + sy - oy);
  Result := True;
end;

function Handler_StarPixel(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ref, axis, px, py, res: LongInt; star, stars: Pointer;
begin
  res := NOT_VISIBLE;
  if argCount >= 2 then
  begin
    ref := SvGetFlt(argArray[1]);
    axis := SvGet(argArray[2]);
    star := Pointer(PtrUInt(ref));
    stars := nil;
    if LiveGalaxy <> nil then stars := GalStars(LiveGalaxy);
    if (stars <> nil) and (LongWord(ref) < LongWord(LCount(stars))) then star := LGet(stars, ref);
    if IsGalaxyStar(star) and StarPixel(star, px, py) then
      if axis = 0 then res := px else res := py;
  end;
  SvSet(argArray[0], res);
  Result := LongInt(argArray[0]);
end;

function MarkerRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolMapStarPixel', @Handler_StarPixel);
  Result := 1;
end;

function MapMarker_Install: Boolean;
begin
  Result := False;
  if not GgSymsResolve(['F_FindObj', 'P_Galaxy', 'P_LangMapX', 'P_LangMapY']) then
  begin GeLog('map_marker: symbols missing -> no SolMapStarPixel'); Exit; end;
  ScriptFns_AddRegistrar(@MarkerRegistrar);
  Result := True;
end;

end.
