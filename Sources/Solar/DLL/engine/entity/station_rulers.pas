unit station_rulers;
(* ============================================================================
  station_rulers -- the ruler (commander) of a docked STATION: the portrait panel of the station screen (form 'RuinsTalk',
  TfRuinsTalk) for CONTENT. The planet screen has gov_rulers; this is the same system for stations.

  Vanilla shows one panel per station. TfRuinsTalk.OnOpen takes it by name, in this order (the first that exists wins):
      Panel<Owner><Key>   Panel<Key>     -- <Key> = the station's string type (TypeNameOverrideKey), set by the script that
                                            builds the station (BuildCustomRuins(star, 'Key', standing)) or changes its type
                                            (ShipType(station, 'Key')); <Owner> = the owner's InternalName (Maloc ... PirateClan)
      Panel<Owner><Type>                 -- PeopleWB, FeiSB, GaalMC ...: the vanilla station panels
      Panel<Owner>
      PanelPeoplePB                      -- the last fallback
  It runs COMPLETELY; this unit only replaces the panel it hands to TfRuinsTalk.LayoutStationPortrait (the call in OnOpen that
  lays the panel out for the screen resolution and makes it the visible one), so the layout, the animation set-up and the hide
  on close stay the vanilla ones. Lang DLLSettings.StationRulers.Panels = 1 switches it on (absent / 0 = pass-through).

  1. PANELS.  A mod adds panels to the form in ITS OWN section of the main panel
         ML.RuinsTalk.Panel.<Mod>.Panel   x N     (<Mod> is only a config key against merge confusion; in the form the
                                                   panels are plain children of MainPanel, like the vanilla ones)
     A panel is a full vanilla-style station panel named Panel<Name>: GAI Panel_Anim0/1 + PanelHD_Anim0/1, Image Table / Table2
     (the station panels of CFG\Main.txt are the template). WHICH panel a station shows is decided by faction_logic.StationNames
     (pure, host-tested), the vanilla order with one source added:
       * key       the script type, as vanilla:   a script gives a station its own commander by its TYPE.
       * tag       the station's CustomFaction tag (what ShipCustomFaction sets), then its star's:  tag <Tag> shows
                   "Panel<Tag>" -- a script gives a station a commander by FACTION, no new type needed.
       * type / owner  the vanilla panels, so the vanilla commander of a station is also a member of a pool (below).
     RANDOMIZER.  Several panels of one name are an equal-chance pool: "Panel<Name>", "Panel<Name>_1", "Panel<Name>_2" ... (any
     number, gaps allowed; the name is compared whole). The pick is deterministic per station (id + seed): a station keeps its
     commander across sessions and saves. For the vanilla names too: "PanelPeoplePB_1" next to the vanilla "PanelPeoplePB" makes
     every pirate base of the Peoples show one of the two.
     No panel for the station = the vanilla one. A hull / custom bridge (Main CustomBridges, StationBridgeMode > 0) is left alone.
     A string type that cannot key a control ('.' / ':' in it, ends with "_<digits>") leaves the vanilla lookup untouched.
     Before the vanilla layout call every other portrait panel of the form is hidden (vanilla hides only its own).

  2. LOG.  Channel StationRulers of the family Factions (sol_log): Lang DLLSettings.Log.StationRulers / .Factions / .All = 1
     writes what was decided on every open, = 2 every lookup. Problems are always written.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function StationRulers_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, gg_types, faction_keys, faction_logic, faction_info, panel_tree;

type
  TFnPlayer = function: Pointer; register;
  TFnLayout = procedure(form, panel: Pointer); register;

var
  gLog: PLogChannel = nil;
  gPlayer, gBridgeMode: PtrUInt;
  gOrigLayout: Pointer = nil;

function IntS(v: LongInt): AnsiString;
begin
  Result := AnsiString(GeIntToWS(v));
end;

function Enabled(const key: AnsiString): Boolean;
begin
  Result := LangGetInt(WideString(key), 0) <> 0;
end;

{ the station the player is docked to (nil = none) }
function DockedStation: Pointer;
var pl: Pointer;
begin
  Result := nil;
  pl := TFnPlayer(Pointer(gPlayer))();
  if IsObj(pl) then
  begin
    Result := ShipCurRuinsP(pl)^;
    if not IsObj(Result) then Result := nil;
  end;
end;

{ the elements TfRuinsTalk.LayoutStationPortrait / OnOpen use WITHOUT a nil check: a panel lacking one would crash the open }
function PanelComplete(obj: Pointer): Boolean;
const NEED: array[0..4] of WideString = ('Panel_Anim0', 'Panel_Anim1', 'PanelHD_Anim0', 'PanelHD_Anim1', 'Table');
var i: LongInt;
begin
  Result := False;
  for i := 0 to High(NEED) do
    if ObjFind(obj, NEED[i]) = nil then
    begin
      LogProblem(gLog, 'panel ' + ObjLogName(obj) + ' has no ' + AnsiString(NEED[i]) + ' -> ignored (clone a vanilla station panel)');
      Exit;
    end;
  Result := True;
end;

{ the panel of the form's list for this station, nil = the vanilla one stands }
function ModPanel(const list: TPanelEntries; station: Pointer): Pointer;
var
  names: TWideList; cand: TPanelNames; i, k, n: LongInt; key: WideString;
begin
  Result := nil;
  names := EntryNames(list);
  key := StationTypeKey(station);
  cand := StationNames(StationTagCandidates(station), OwnerInternalName(ShipOwnerP(station)^),
                       ShipTypeName(ShipTypeP(station)^), key);
  if (key <> '') and (Length(cand) = 0) then
    LogProblem(gLog, 'the station type "' + AnsiString(key) + '" cannot key a panel -> vanilla lookup');
  for i := 0 to High(cand) do
  begin
    LogAt(gLog, LV_TRACE, 'source ' + IntS(cand[i].Source) + ' name "Panel' + AnsiString(cand[i].Name) + '"');
    k := PoolPick(names, cand[i].Name, ShipIdP(station)^, ShipSeedP(station)^, n, PREFIX_STATION);
    if k >= 0 then
    begin
      Result := list[k].Obj;
      LogAt(gLog, LV_TRACE, 'pool of ' + IntS(n) + ', picked ' + AnsiString(list[k].Name));
      Exit;
    end;
  end;
end;

{ TfRuinsTalk.OnOpen: `LayoutStationPortrait(Self, Control)`. eax = the form, edx = the panel the vanilla lookups found }
procedure HkPortrait(form, panel: Pointer); register;
var
  list, usable: TPanelEntries; station, chosen: Pointer; i: LongInt;
begin
  chosen := panel;
  if Enabled(KEY_STATION_PANELS) then
  begin
    try
      SetLength(list, 0);
      CollectPortraitPanels(PPointer(PtrUInt(form) + FORM_OFS_ROOT)^, 'Panel', 'Panel_Anim0', 'PanelHD_Anim0', nil, list);
      SetLength(usable, 0);
      for i := 0 to High(list) do
        if (list[i].Obj = panel) or PanelComplete(list[i].Obj) then
        begin
          SetLength(usable, Length(usable) + 1);
          usable[High(usable)] := list[i];
        end;
      LogAt(gLog, LV_TRACE, 'station panels in the form: ' + IntS(Length(list)) + ', usable: ' + IntS(Length(usable)));
      station := DockedStation;
      if PByte(gBridgeMode)^ <> 0 then
        LogAt(gLog, LV_TRACE, 'bridge mode ' + IntS(PByte(gBridgeMode)^) + ' -> vanilla panel')
      else if station <> nil then
      begin
        LogAt(gLog, LV_INFO, 'open: station id=' + IntS(ShipIdP(station)^) + ' owner=' + AnsiString(OwnerInternalName(ShipOwnerP(station)^)) +
              ' type=' + AnsiString(ShipTypeName(ShipTypeP(station)^)) + ' key=[' + AnsiString(StationTypeKey(station)) + ']');
        chosen := ModPanel(usable, station);
        if chosen = nil then chosen := panel;
        if chosen <> panel then
          LogAt(gLog, LV_INFO, 'portrait panel ' + ObjLogName(chosen) + ' instead of the vanilla ' + ObjLogName(panel));
      end;
      for i := 0 to High(list) do
        if list[i].Obj <> chosen then ObjSetActive(list[i].Obj, False);
    except
      chosen := panel;
      LogProblem(gLog, 'exception while choosing the station panel -> vanilla');
    end;
  end;
  TFnLayout(gOrigLayout)(form, chosen);
end;

function StationRulers_Install: Boolean;
begin
  Result := False;
  gLog := LogChannel('StationRulers', LOG_FAMILY);
  if not GeSymsOk(['TfRuinsTalk.LayoutStationPortrait', 'SITE_RUINS_PORTRAIT', 'F_Player', 'G_OwnerInfo', 'G_ShipTypeNames',
                   'G_StationBridgeMode', 'TObjectGI.FindByNameRecursive']) then
  begin LogProblem(gLog, 'symbols missing -> vanilla station screen'); Exit; end;
  gPlayer := GeSym('F_Player');
  gBridgeMode := GeSym('G_StationBridgeMode');
  Result := SolHookCallSite(Api, 'StationRulers.Portrait', GE_OWNER, GeSym('SITE_RUINS_PORTRAIT'),
                            GeSym('TfRuinsTalk.LayoutStationPortrait'), @HkPortrait, @gOrigLayout) = GH_OK;
end;

end.
