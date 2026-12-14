library SolEngine;
{ ============================================================================
  SolEngine -- the rewritten-game-functions layer of the Gal* system (DLL\core\DESIGN.md 3.3).
  Built from independent entity units; each registers its hooks through SolHook and has its own
  fail-closed install. A Xeno plugin like the others.

  Entities so far: ui_countbox (CountBox keypad), ui_bgscroll (wide-background pendulum), ui_spacezoom (wheel zoom of the space view).
  More (generator, nextday, factions ...) follow.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

uses
  nd_attack, galaxy_arms, nd_star, galaxy_geometry, nd_profile, gg_types, nd_planet,
  planetless, planetless_targets,
  Windows, xeno_api, gh_types, gh_client, sol_engine, sol_lang, build_check, script_fns, ui_templates, portrait_filter, script_optimizations, script_array_sort, script_array_bulk, script_link_cache, script_binding_lookup, script_scalar_logic, script_opt_test_report,
  ui_countbox, ui_numberbox, ui_dialog_keys, ui_keybindings, ui_bgscroll, ui_slide, ui_popup, ui_spacezoom, render_alpha, ui_shopcompare, space_split, arcade_progress, dom_series_difficulty, galaxy_custom, generator, ng_stage, simstart, intro_progress, gen_abort,
  intro_console, map_view, map_marker, map_labels, map_clusters, map_zoom, map_loupe, isolation, map_hide, edit_sectors, edit_stars, edit_planets, endgame, empty_galaxy, coalition_state, equip_fix, planet_fix, ship_cargo_fix, temp_list_cleanup, resource_lifetime, resource_cache_lifetime, shop_lifetime, shop_bugfix, shop_demand_log, planet_trade_log, dominator_spawn_scale, map_preview, fullhd_guard, save_crc, background_run, texture_lock_guard, addr_squeeze, portrait_pick, gov_rulers, station_rulers, stations_gov, planet_music, chameleon, factions, faction_spawn, faction_kill, news_filter, gov_regime, economy, market_flow_log, sol_economics, npc_transport_log, eco_sliders, race_params, galaxy_tech, galaxy_aspect, landing, planet_card, ab_weapons, ab_loadout, ab_tranc, ui_radiobutton, equip_variant, equip_ext, equip_act, equip_use, hyper_visual, nd_install, old_campaigns_jump, old_campaigns_storage, route_waypoints,
  ship_view_refresh, artefact_highlights;

function XenoPlugin_Query(info: PXenoPluginInfoV1): DWORD; stdcall;
begin
  if (info = nil) or (info^.size < INFO_BASE_SIZE) then Exit(0);
  { Query is a capability declaration, not a runtime discovery phase: never derive the result from
    GetModuleHandle here.  SolEngine owns only the generator bit (so a Xeno generator plugin is rejected by
    the loader instead of double-hooking it); NextDay is owned by XenoNextDay when that plugin is present,
    while Initialize keeps the Solar NextDay path when it is absent. }
  XenoFillInfo(info, 'SolEngine', '0.2', 'Gal* engine entities: generator, arms, custom galaxy, UI',
               XENO_PLUGIN_CAP_GALAXY_GENERATOR);
  Result := 1;
end;

var
  gApi: PSolHookApi = nil;
  gInitialized: Boolean = False;

{ one line per module in SolHook.log: did its Install report full success? (False = some hook not installed, the module is off by
  its Lang flag, or a precondition failed -- the module's own LogProblem line above says which) }
procedure ModLog(const name: AnsiString; ok: Boolean);
begin
  if gApi = nil then Exit;
  if ok then gApi^.Log('SolEngine', PAnsiChar('module ' + name + ': Install OK'))
  else gApi^.Log('SolEngine', PAnsiChar('module ' + name + ': Install returned FALSE (not (fully) installed or switched off)'));
end;

function XenoPlugin_Initialize(host: PXenoPluginHostV1): LongWord; stdcall;
var a: PSolHookApi;
begin
  if not XenoHostOk(host) then Exit(1);
  { test tool (files SolStraddleTest.* in the game root, off without them); needs no SolHook table, so it runs before it }
  AddrSqueeze_Start(host^.gameRoot);
  { SolHook may not have run its own Initialize yet (the loader orders plugins of one mod by file
    name): SolHookConnect runs its idempotent init first. }
  a := SolHookConnect(host);
  if a = nil then
  begin
    if Assigned(host^.log) then host^.log('SolEngine', 'SolHook not available: nothing installed (vanilla)');
    Exit(2);
  end;
  if gInitialized then Exit(0);
  gApi := a;
  GeAttach(a);
  GeSetGameRoot(host^.gameRoot);
  ModLog('StarFactionLayout', InitStarFactionLayout(Pointer(GeSym('VMT_TStar'))));

  { the script registry first: entities add their registrars, the hook fires later (Game_InitScripts) }
  ModLog('ScriptFns', ScriptFns_Install);
  GalaxyCustom_Install; ModLog('GalaxyCustom', True);
  ModLog('CoalitionState', CoalitionState_Install);
  ModLog('UiTemplate', UiTemplate_Install);
  ModLog('PortraitFilter', PortraitFilter_Install);

  ModLog('Generator', Generator_Install);
  ModLog('NgStage', NgStage_Install);
  ModLog('Simstart', Simstart_Install);
  ModLog('IntroProgress', IntroProgress_Install);
  ModLog('IntroConsole', IntroConsole_Install);
  ModLog('GenAbort', GenAbort_Install);
  { the galaxy map: the view hub first (the others plug into it) }
  ModLog('MapView', MapView_Install);
  ModLog('MapLabels', MapLabels_Install);
  MapClusters_Install; ModLog('MapClusters', True);
  ModLog('MapZoom', MapZoom_Install);
  ModLog('MapLoupe', MapLoupe_Install);
  ModLog('MapMarker', MapMarker_Install);
  ModLog('MapHide', MapHide_Install);
  ModLog('EditSectors', EditSectors_Install);
  EditStars_Install; ModLog('EditStars', True);
  EditPlanets_Install; ModLog('EditPlanets', True);
  ModLog('Endgame', Endgame_Install);
  ModLog('EmptyGalaxy', EmptyGalaxy_Install);
  ModLog('EquipFix', EquipFix_Install);
  ModLog('PlanetFix', PlanetFix_Install);
  ModLog('ShipCargoFix', ShipCargoFix_Install);
  ModLog('TempListCleanup', TempListCleanup_Install);
  ModLog('ResourceLifetime', ResourceLifetime_Install and ResourceCacheLifetime_Install);
  ModLog('ShopLifetime', ShopLifetime_Install);
  ModLog('ShopBugfix', ShopBugfix_Install);
  ModLog('Planetless', Planetless_Install);
  ModLog('PlanetlessTargets', PlanetlessTargets_Install);
  ModLog('DominatorSpawnScale', DominatorSpawnScale_Install);
  ModLog('MapPreview', MapPreview_Install);
  ModLog('FullHDGuard', FullHDGuard_Install);
  ModLog('SaveCrc', SaveCrc_Install);
  ModLog('BackgroundRun', BackgroundRun_Install);
  ModLog('TextureLockGuard', TextureLockGuard_Install);
  ModLog('PortraitPick', PortraitPick_Install);
  ModLog('AbWeapons', AbWeapons_Install);
  ModLog('AbLoadout', AbLoadout_Install);
  ModLog('AbTranc', AbTranc_Install);
  ModLog('UiRadioButton', UiRadioButton_Install);
  ModLog('EquipVariant', EquipVariant_Install);
  ModLog('EquipExt', EquipExt_Install);
  ModLog('EquipAct', EquipAct_Install);
  ModLog('EquipUse', EquipUse_Install);
  ModLog('HyperVisual', HyperVisual_Install);
  ModLog('GovRulers', GovRulers_Install);
  ModLog('StationRulers', StationRulers_Install);
  ModLog('StationsGov', StationsGov_Install);
  ModLog('PlanetMusic', PlanetMusic_Install);
  ModLog('Chameleon', Chameleon_Install);
  ModLog('Factions', Factions_Install);
  ModLog('FactionSpawn', FactionSpawn_Install);
  ModLog('FactionKill', FactionKill_Install);
  ModLog('NewsFilter', NewsFilter_Install);
  ModLog('GovRegime', GovRegime_Install);
  ModLog('Economy', Economy_Install);
  ModLog('MarketFlow', MarketFlowLog_Install);
  ModLog('SolEconomics', SolEconomics_Install);
  ModLog('ShopDemandLog', ShopDemandLog_Install);
  ModLog('PlanetTradeLog', PlanetTradeLog_Install);
  ModLog('SolNPC', NpcTransportLog_Install);
  ModLog('ArcadeProgress', ArcadeProgress_Install);
  ModLog('DomSeriesDifficulty', DomDiff_Install);
  ModLog('EcoSliders', EcoSliders_Install);
  ModLog('RaceParams', RaceParams_Install);
  ModLog('GalaxyTech', GalaxyTech_Install);
  ModLog('OldCampaignsJump', OldCampaignsJump_Install);
  ModLog('ShipViewRefresh', ShipViewRefresh_Install);
  ModLog('OldCampaignsStorage', OldStorage_Install);
  ModLog('ArtefactHighlights', ArtefactHighlights_Install);
  ModLog('RouteWaypoints', RouteWaypoints_Install);
  ModLog('GalaxyAspect', GalaxyAspect_Install);
  ModLog('Landing', Landing_Install);
  ModLog('PlanetCard', PlanetCard_Install);
  { XenoNextDay is an alternative owner for the same call-sites/VMT slots: when it is loaded, leave the
    whole NextDay path to it instead of installing a second set of patches. }
  if GetModuleHandleW('XenoNextDay.XenoPlugin.dll') = 0 then
    ModLog('NextDay', NextDay_Install)
  else if Assigned(host^.log) then
    host^.log('SolEngine', 'NextDay owner=XenoNextDay; SolEngine NextDay hooks skipped');
  ModLog('Isolation', Isolation_Install);
  ModLog('UiCountBox', UiCountBox_Install);
  ModLog('UiNumberBox', UiNumberBox_Install);
  ModLog('UiDialogKeys', UiDialogKeys_Install);
  ModLog('UiKeyBindings', UiKeyBindings_Install);
  ModLog('UiBgScroll', UiBgScroll_Install);
  ModLog('UiSlide', UiSlide_Install);
  ModLog('UiNotify', UiPopup_Install);
  ModLog('UiSpaceZoom', UiSpaceZoom_Install);
  if UiSpaceZoom_DrawFrameInstalled then ModLog('SpaceSplit', SpaceSplit_Install);
  ModLog('UiShopCompare', UiShopCompare_Install);

  ModLog('ScriptOptimizations', ScriptOptimizations_Install);
  ModLog('ScriptArraySort', ScriptArraySort_Install);
  ModLog('ScriptArrayBulk', ScriptArrayBulk_Install);
  ModLog('ScriptLinkCache', ScriptLinkCache_Install);
  ModLog('ScriptBindingLookup', ScriptBindingLookup_Install);
  ModLog('ScriptScalarLogic', ScriptScalarLogic_Install);
  ModLog('ScriptOptTestReport', ScriptOptTestReport_Install);
  a^.Report;
  { hook groups SolHook switched off at start (a function under a hook differs from the table of this build): error sound + message box }
  BuildCheck_Report(a);
  gInitialized := True;
  Result := 0;
end;

{$IFDEF GE_TESTHOOKS}
function SolEngine_Test_StarFactionOffset: LongInt; cdecl;
var star: array[0..$117] of Byte;
    tag, base: PtrUInt;
begin
  Result := -1;
  base := PtrUInt(@star);
  if PtrUInt(StarHostileTagP(@star)) <> base + $44 then Exit;
  tag := PtrUInt(StarTagP(@star));
  if (tag >= base) and (tag < base + SizeOf(star)) then Result := tag - base;
end;

function SolEngine_Test_FactionSplitTag: LongInt; cdecl;
begin Result := Factions_TestSplitTag; end;

function SolEngine_Test_ScriptOptimizations:LongInt;cdecl;
begin Result:=ScriptOptimizations_SelfTest;end;
function SolEngine_Test_ScriptArraySort:LongInt;cdecl;
begin Result:=ScriptArraySort_SelfTest;end;
function SolEngine_Test_ScriptArrayBulk:LongInt;cdecl;
begin Result:=ScriptArrayBulk_SelfTest;end;
function SolEngine_Test_ScriptLinkCache:LongInt;cdecl;
begin Result:=ScriptLinkCache_SelfTest;end;
function SolEngine_Test_ScriptBindingLookup:LongInt;cdecl;
begin Result:=ScriptBindingLookup_SelfTest;end;
function SolEngine_Test_ScriptScalarLogic:LongInt;cdecl;
begin Result:=ScriptScalarLogic_SelfTest;end;
function SolEngine_Test_ScriptOptReport:LongInt;cdecl;
begin Result:=ScriptOptTestReport_SelfTest;end;
function SolEngine_Test_TextureLockGuard: LongInt; cdecl;
begin Result := TextureLockGuard_SelfTest; end;
{ test builds only: the integration test calls the first-frame patch step directly }
function SolEngine_Test_SpaceZoomInstallRest: LongInt; cdecl;
begin
  Result := Ord(UiSpaceZoom_TestInstallRest);
end;

function SolEngine_Test_RenderStagesInstall: LongInt; cdecl;
begin
  Result := Ord(UiSpaceZoom_TestInstallStages);
end;

function SolEngine_Test_RenderSpriteInstall: LongInt; cdecl;
begin
  Result := Ord(UiSpaceZoom_TestInstallSprite);
end;

function SolEngine_Test_RenderInnerInstall: LongInt; cdecl;
begin
  Result := Ord(UiSpaceZoom_TestInstallInner);
end;

function SolEngine_Test_RenderAlphaInstall: LongInt; cdecl;
begin
  Result := Ord(RenderAlpha_TestInstall);
end;

function SolEngine_Test_OldCampaignsOriginalAbi: LongInt; cdecl;
begin
  Result := Ord(OldCampaignsJump_TestOriginalAbi);
end;

function SolEngine_Test_RoutesInternalMove: LongInt; cdecl;
begin
  Result := Ord(RouteWaypoints_TestInternalMove);
end;

function SolEngine_Test_MapZoomInstall: LongInt; cdecl;
begin
  Result := Ord(MapZoom_TestInstall);
end;

function SolEngine_Test_MapLoupeInstall: LongInt; cdecl;
begin
  Result := Ord(MapLoupe_TestInstall);
end;

function SolEngine_Test_GovRegime: LongInt; cdecl;
begin
  Result := GovRegime_SelfTest;
end;

function SolEngine_Test_Economy: LongInt; cdecl;
begin
  Result := Economy_SelfTest;
end;

function SolEngine_Test_RaceParams: LongInt; cdecl;
begin
  Result := RaceParams_SelfTest;
end;

function SolEngine_Test_GalaxyTech: LongInt; cdecl;
begin
  Result := GalaxyTech_SelfTest;
end;

function SolEngine_Test_SolEconomics: LongInt; cdecl;
begin
  Result := SolEconomics_SelfTest;
end;

function SolEngine_Test_EquipAct: LongInt; cdecl;
begin Result:=EquipAct_SelfTest; end;
function SolEngine_Test_EquipUse: LongInt; cdecl;
begin Result:=EquipUse_SelfTest; end;
function SolEngine_Test_ArtefactHighlights: LongInt; cdecl;
begin Result:=ArtefactHighlights_TestFrames; end;
function SolEngine_Test_MapPreview: LongInt; cdecl;
begin Result:=MapPreview_SelfTest; end;
function SolEngine_Test_DialogKeys: LongInt; cdecl;
begin Result:=UiDialogKeys_SelfTest; end;
function SolEngine_Test_KeyBindings: LongInt; cdecl;
begin Result:=UiKeyBindings_SelfTest; end;
function SolEngine_Test_ShipCargo: LongInt; cdecl;
begin Result:=ShipCargoFix_SelfTest; end;
function SolEngine_Test_UiTemplate: LongInt; cdecl;
begin Result:=UiTemplate_SelfTest; end;
function SolEngine_Test_ResourceLifetime: LongInt; cdecl;
begin Result:=ResourceLifetime_SelfTest; end;
function SolEngine_Test_TempLists: LongInt; cdecl;
begin Result:=TempListCleanup_SelfTest; end;
function SolEngine_Test_Portraits: LongInt; cdecl;
begin Result:=PortraitFilter_SelfTest; end;
function SolEngine_Test_ScriptRegistrarCount: LongInt; cdecl;
begin Result:=ScriptFns_RegistrarCount; end;
function SolEngine_Test_InstallStates: LongInt; cdecl;
begin
  Result := MapView_TestActive or (MapLabels_TestActive shl 1) or (Isolation_TestActive shl 2);
end;
function SolEngine_Test_EquipVariantOwners: LongInt; cdecl;
begin Result := EquipVariant_TestFactionList; end;
function SolEngine_Test_LangBorrowing: LongInt; cdecl;
begin Result := SolLang_TestBorrowedParam; end;
function SolEngine_Test_NextDayHotPaths: LongInt; cdecl;
begin Result := NextDay_TestHotPaths; end;
function SolEngine_Test_HostilePlanetDay: LongInt; cdecl;
begin Result := HostilePlanetDay_SelfTest; end;
function SolEngine_Test_WeaponRules: LongInt; cdecl;
begin Result := EquipVariant_TestWeaponRules; end;
function SolEngine_Test_MapDivisor: LongInt; cdecl;
begin Result := MapView_TestDivisorHook; end;

function SolEngine_Test_MapPlanetlessLabel: LongInt; cdecl;
begin Result := MapView_TestPlanetlessLabel; end;

function SolEngine_Test_PlanetlessProxy: LongInt; cdecl;
begin Result := ShopBugfix_TestPlanetlessProxy; end;

function SolEngine_Test_StationSpawnPath: LongInt; cdecl;
begin Result := EmptyGalaxy_TestStationSpawnPath; end;

function SolEngine_Test_PlanetlessFlight: LongInt; cdecl;
begin Result := Planetless_TestFlight; end;

function SolEngine_Test_PlanetlessInvestment: LongInt; cdecl;
begin Result := PlanetlessTargets_TestInvestment; end;

function SolEngine_Test_PlanetlessReady: LongInt; cdecl;
begin Result := Ord(EditStars_PlanetlessReady); end;

function SolEngine_Test_FactionSpawnState: LongInt; cdecl;
begin Result := FactionSpawn_TestInitialState; end;
function SolEngine_Test_ArmMerge: LongInt; cdecl;
begin Result := Arms_TestMerge; end;
function SolEngine_Test_FailureCleanup: LongInt; cdecl;
begin
  Result := GenAbort_TestTransition;
  if Result <> 0 then Exit(10 + Result);
  Result := Star_TestCombatCleanup;
  if Result <> 0 then Exit(20 + Result);
  Result := AbTranc_TestImageCleanup;
  if Result <> 0 then Exit(30 + Result);
  Result := Geometry_TestPolygonCleanup;
  if Result <> 0 then Exit(40 + Result);
  Result := EmptyGalaxy_TestSurfaceLootCleanup;
  if Result <> 0 then Exit(50 + Result);
end;
function SolEngine_Test_SamplerHandle: LongInt; cdecl;
begin Result := Sampler_TestClosedTarget; end;
function SolEngine_Test_SaveCrc: LongInt; cdecl;
begin Result := SaveCrc_TestOriginal; end;
{$ENDIF}

exports
  XenoPlugin_Query      name 'XenoPlugin_Query',
  XenoPlugin_Initialize name 'XenoPlugin_Initialize',
  SolEngine_SetMusicFilterV1 name 'SolEngine_SetMusicFilterV1',
  SolEngine_PlayMusicOriginalV1 name 'SolEngine_PlayMusicOriginalV1',
  SolPBUserOptionV1 name 'SolPBUserOptionV1'
{$IFDEF GE_TESTHOOKS}
  , SolEngine_Test_ScriptOptimizations name 'SolEngine_Test_ScriptOptimizations',
  SolEngine_Test_ScriptArraySort name 'SolEngine_Test_ScriptArraySort',
  SolEngine_Test_ScriptArrayBulk name 'SolEngine_Test_ScriptArrayBulk',
  SolEngine_Test_ScriptLinkCache name 'SolEngine_Test_ScriptLinkCache',
  SolEngine_Test_ScriptBindingLookup name 'SolEngine_Test_ScriptBindingLookup',
  SolEngine_Test_ScriptScalarLogic name 'SolEngine_Test_ScriptScalarLogic',
  SolEngine_Test_ScriptOptReport name 'SolEngine_Test_ScriptOptReport',
  SolEngine_Test_TextureLockGuard name 'SolEngine_Test_TextureLockGuard',
  SolEngine_Test_SpaceZoomInstallRest name 'SolEngine_Test_SpaceZoomInstallRest',
  SolEngine_Test_RenderStagesInstall name 'SolEngine_Test_RenderStagesInstall',
  SolEngine_Test_RenderSpriteInstall name 'SolEngine_Test_RenderSpriteInstall',
  SolEngine_Test_RenderInnerInstall name 'SolEngine_Test_RenderInnerInstall',
  SolEngine_Test_RenderAlphaInstall name 'SolEngine_Test_RenderAlphaInstall',
  SolEngine_Test_OldCampaignsOriginalAbi name 'SolEngine_Test_OldCampaignsOriginalAbi',
  SolEngine_Test_RoutesInternalMove name 'SolEngine_Test_RoutesInternalMove',
  SolEngine_Test_MapZoomInstall name 'SolEngine_Test_MapZoomInstall',
  SolEngine_Test_MapLoupeInstall name 'SolEngine_Test_MapLoupeInstall',
  SolEngine_Test_GovRegime name 'SolEngine_Test_GovRegime',
  SolEngine_Test_Economy name 'SolEngine_Test_Economy',
  SolEngine_Test_RaceParams name 'SolEngine_Test_RaceParams',
  SolEngine_Test_GalaxyTech name 'SolEngine_Test_GalaxyTech',
  SolEngine_Test_SolEconomics name 'SolEngine_Test_SolEconomics',
  SolEngine_Test_EquipAct name 'SolEngine_Test_EquipAct',
  SolEngine_Test_EquipUse name 'SolEngine_Test_EquipUse',
  SolEngine_Test_ArtefactHighlights name 'SolEngine_Test_ArtefactHighlights',
  SolEngine_Test_MapPreview name 'SolEngine_Test_MapPreview',
  SolEngine_Test_DialogKeys name 'SolEngine_Test_DialogKeys',
  SolEngine_Test_KeyBindings name 'SolEngine_Test_KeyBindings',
  SolEngine_Test_ShipCargo name 'SolEngine_Test_ShipCargo',
  SolEngine_Test_UiTemplate name 'SolEngine_Test_UiTemplate',
  SolEngine_Test_ResourceLifetime name 'SolEngine_Test_ResourceLifetime',
  SolEngine_Test_TempLists name 'SolEngine_Test_TempLists',
  SolEngine_Test_Portraits name 'SolEngine_Test_Portraits',
  SolEngine_Test_ScriptRegistrarCount name 'SolEngine_Test_ScriptRegistrarCount',
  SolEngine_Test_InstallStates name 'SolEngine_Test_InstallStates',
  SolEngine_Test_EquipVariantOwners name 'SolEngine_Test_EquipVariantOwners',
  SolEngine_Test_StarFactionOffset name 'SolEngine_Test_StarFactionOffset',
  SolEngine_Test_FactionSplitTag name 'SolEngine_Test_FactionSplitTag',
  SolEngine_Test_HostilePlanetDay name 'SolEngine_Test_HostilePlanetDay',
  SolEngine_Test_LangBorrowing name 'SolEngine_Test_LangBorrowing',
  SolEngine_Test_NextDayHotPaths name 'SolEngine_Test_NextDayHotPaths',
  SolEngine_Test_WeaponRules name 'SolEngine_Test_WeaponRules',
  SolEngine_Test_MapDivisor name 'SolEngine_Test_MapDivisor',
  SolEngine_Test_MapPlanetlessLabel name 'SolEngine_Test_MapPlanetlessLabel',
  SolEngine_Test_PlanetlessProxy name 'SolEngine_Test_PlanetlessProxy',
  SolEngine_Test_StationSpawnPath name 'SolEngine_Test_StationSpawnPath',
  SolEngine_Test_PlanetlessFlight name 'SolEngine_Test_PlanetlessFlight',
  SolEngine_Test_PlanetlessInvestment name 'SolEngine_Test_PlanetlessInvestment',
  SolEngine_Test_PlanetlessReady name 'SolEngine_Test_PlanetlessReady',
  SolEngine_Test_FactionSpawnState name 'SolEngine_Test_FactionSpawnState',
  SolEngine_Test_ArmMerge name 'SolEngine_Test_ArmMerge',
  SolEngine_Test_FailureCleanup name 'SolEngine_Test_FailureCleanup',
  SolEngine_Test_SamplerHandle name 'SolEngine_Test_SamplerHandle',
  SolEngine_Test_SaveCrc name 'SolEngine_Test_SaveCrc'
{$ENDIF}
  ;

begin
  { a bare LoadLibrary installs nothing }
end.
