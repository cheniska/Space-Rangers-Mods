unit nd_galaxy;
{ ============================================================================
  nd_galaxy -- port of the engine function from the legacy NextDayEngine (source galaxy_nextday.inc).
  TGalaxy.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest;

{ ============================================================================
  TGalaxy.NextDay  --  aGalaxy.pas:2903-3072, transcribed from the engine
  source; every callee / global / field below was cross-checked against the
  live IDB decompile+disasm of 0x7A3D3C (build 2026-08-25). Stage numbers in
  comments are the source's diagnostic checkpoints.

  Deliberate deviation (same as the other ports): the source's outer
  try/except that re-raises "Error in procedure TGalaxy.NextDay label = N"
  and the inner try/except around Script.Free are not reproduced -- a Delphi
  exception cannot be caught by an FPC try/except (different RTL), and
  swallowing it at SEH level would corrupt Delphi's RaiseList. The plugin instead OBSERVES
  such exceptions with a pass-through SEH frame and logs them with TraceStageGalaxy.
  ============================================================================ }
const
  t_ArtefactAnalyzer = 20;
type
  TGalaxyNd = class helper for TGalaxy
    procedure NextDay;
  end;

function WingmenPendingLeadershipPenaltyList: TEngineList; inline;
procedure GalaxyEngineStarNextDay(Star: Pointer; RecordFilm: Boolean);
procedure GalaxyTechLevelBubble(G: TGalaxy; PreviousTechLevel: LongInt);
procedure GalaxyReleaseScriptEtherBubbles(Script: Pointer);
procedure GalaxyFixScriptTemplateIndices(I: LongInt);
procedure TGalaxy_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


function WingmenPendingLeadershipPenaltyList: TEngineList; inline;
begin Result := TEngineList(PPointer(Pointer(G_WingmenPendingLeadershipPenaltyList))^); end;

procedure GalaxyEngineStarNextDay(Star: Pointer; RecordFilm: Boolean);
begin
  { StarDigest: the engine's global Delphi RandSeed (@RandInt, 0x879008) is the only
    non-deterministic input of a star turn (two runs of the original diverge on
    it), so in digest mode it is re-seeded per (star, turn): both runs then see
    identical global draws inside every star. }
  if gStarDigest and not RecordFilm then
    PLongWord($879008)^ := (TStar(Star).GenerationSeed xor (LongWord(Galaxy.CurrentTurn) * $9E3779B1))
                           + LongWord(TStar(Star).Id) * $85EBCA6B;
  if Assigned(StarNextDayHook) then StarNextDayHook(Star, RecordFilm)
  else Tced(Pointer(ADDR_TStar_NextDay))(Star, Ord(RecordFilm));
  if gStarDigest and not RecordFilm then StarDigestAfter(TStar(Star));
end;

{ Stage 20 bubble (ArtAnalyzer tech-level change). }
procedure GalaxyTechLevelBubble(G: TGalaxy; PreviousTechLevel: LongInt);
var Text: WideString;
begin
  Text := '';
  if G.TechLevel > PreviousTechLevel then
    Text := LocalizedText('Artefacts.ArtAnalyzer.TechLevelUp');
  if G.TechLevel < PreviousTechLevel then
    Text := LocalizedText('Artefacts.ArtAnalyzer.TechLevelDown');
  if Text <> '' then
    AddOrUpdatePlayerBubble(0, G.CurrentTurn, Text, '');
end;

{ Stage 5: a finished script releases the player bubbles registered under its
  EtherIds (kind 3 -> 5, WasRead := False). }
procedure GalaxyReleaseScriptEtherBubbles(Script: Pointer);
var J, N: LongInt; Key: WideString; Bubble: Pointer;
begin
  N := EtherIdsGetCount(PPointer(PtrUInt(Script) + $5C)^);
  for J := 0 to N - 1 do
  begin
    EtherIdsGetTextAt(PPointer(PtrUInt(Script) + $5C)^, J, Key);
    Bubble := FindPlayerBubbleByKey(Key, False);
    if (Bubble <> nil) and (PByte(PtrUInt(Bubble) + $10)^ = 3) then
    begin
      PByte(PtrUInt(Bubble) + $10)^ := 5;   { Kind }
      PByte(PtrUInt(Bubble) + $40)^ := 0;   { WasRead }
    end;
  end;
end;

{ Stage 7: keep ScriptTemplates[*].ActiveScriptIndex consistent after removing
  Scripts[I]. }
procedure GalaxyFixScriptTemplateIndices(I: LongInt);
var J, N: LongInt; Templ: Pointer;
begin
  N := ScriptTemplates.Count;
  for J := 0 to N - 1 do
  begin
    Templ := ScriptTemplates[J];
    if PLongInt(PtrUInt(Templ) + $18)^ = I then
      PLongInt(PtrUInt(ScriptTemplates[J]) + $18)^ := -1
    else if PLongInt(PtrUInt(ScriptTemplates[J]) + $18)^ > I then
      Dec(PLongInt(PtrUInt(ScriptTemplates[J]) + $18)^);
  end;
end;

procedure TGalaxy_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin
  TGalaxy(SelfPtr).NextDay;
end;

procedure TGalaxyNd.NextDay;
var
  I: LongInt;
  Ratio: Single;
  Star: TStar;
  CurStar: TStar;
  Ship: TShip;
  Script: Pointer;
  PreviousTechLevel: LongInt;
begin
  TraceStageGalaxy := 0;
  if Assigned(TransitDiagHook) then TransitDiagHook(0, nil);
  if GetPlayer <> nil then
  begin
    Ratio := GetCoalitionToPirateSystemRatioX / DifficultyFactor34(DifficultyLevels[0]);
    { Native applies bitwise NOT before comparison, rather than inequality. }
    if ((not PirateWinType) = 3)
        and (((Ratio > 1.25) and (RandRangeState(1, 1000, @RandomState) <= 3))
            or ((Ratio > 1.5) and (RandRangeState(1, 1000, @RandomState) <= 10))
            or ((Ratio > 2) and (RandRangeState(1, 1000, @RandomState) <= 30))) then
      Dec(WarDeltaWin[2]);
    if ((Galaxy.CoalitionDefeatedTurn = 0)
            and (Extended(Ratio) < Ext08)
            and (RandRangeState(1, 1000, @RandomState) <= 3))
        or ((Extended(Ratio) < Ext066) and (RandRangeState(1, 1000, @RandomState) <= 10))
        or ((Ratio < 0.5) and (RandRangeState(1, 1000, @RandomState) <= 30)) then
    begin
      Inc(WarDeltaWin[2]);
      Dec(WarDeltaWin[0]);
    end;
    TraceStageGalaxy := 1;
    if EngineRandom(50) = 0 then
      CheckPlatformModules;
    TraceStageGalaxy := 13;
    if ((((CurrentTurn + Integer(GenerationSeed)) mod GetTurnsBetweenLiberationGroups) = 0)
            and (CurrentTurn >= 300))
        or (WarDeltaWin[0] < -5)
        or ((CountFactionStars(sfCoalition) < 5) and (LiberationGroups.Count = 0))
        or (CountFactionStars(sfCoalition) = 1) then
    begin
      TraceStageGalaxy := 14;
      if LiberationGroups.Count < 2 then
        TryCreateLiberationGroup;
    end;
    TraceStageGalaxy := 15;
    for I := LiberationGroups.Count - 1 downto 0 do
      GroupNextDay(LiberationGroups[I]);
    TraceStageGalaxy := 16;
    if PPointer(Pointer(G_WingmenPendingLeadershipPenaltyList))^ = nil then
      PPointer(Pointer(G_WingmenPendingLeadershipPenaltyList))^ :=
        Pointer(Tcedr(Pointer(F_TObject_Create))(PPointer(Pointer(D_data_413F74))^, 1))
    else
      WingmenPendingLeadershipPenaltyList.Clear;
    for I := 0 to Stars.Count - 1 do
    begin
      Star := TStar(Stars[I]);
      if (GetPlayer = nil) or (Pointer(GetPlayer.CurrentStar) <> Pointer(Star)) then
      begin
        GalaxyEngineStarNextDay(Star, False);
        if Assigned(TransitDiagHook) then TransitDiagHook(1, Star);
      end;
    end;
    if (GetPlayer = nil) or (GetPlayer.GetHull.HullPoints <= 0) then
      Exit;
    TraceStageGalaxy := 2;
    I := 0;
    while I < Scripts.Count do
    begin
      TraceStageGalaxy := 3;
      Script := Scripts[I];
      ScriptRunTurnCode(Script);
      if Assigned(TransitDiagHook) then TransitDiagHook(2, Script);
      TraceStageGalaxy := 4;
      if TEngineList(PPointer(PtrUInt(Script) + $20)^).Count < 1 then
      begin
        TraceStageGalaxy := 5;
        GalaxyReleaseScriptEtherBubbles(Script);
        TraceStageGalaxy := 6;
        Scripts.Delete(I);
        ObjectFree(Script);
        TraceStageGalaxy := 7;
        GalaxyFixScriptTemplateIndices(I);
      end
      else
        Inc(I);
    end;
    Inc(CurrentTurn);
    TraceStageGalaxy := 8;
    ProcessStationSpawning;
    TraceStageGalaxy := 9;
    UpdateConstellationMilitaryStats;
    TraceStageGalaxy := 10;
    PByte(Pointer(G_data_88B0F4))^ := 0;          { PlayerDialogueRequestCount }
    Inc(PLongInt(Pointer(G_data_87CCE0))^);       { ReservedMessageCounter }
    Inc(PLongInt(Pointer(G_data_87CCE4))^);       { TurnsSinceLastShipMessage }
    if CurrentTurn mod 365 = 0 then
      ComputeGlobalGoodsPriceBands;
    TraceStageGalaxy := 11;
    if GetPlayer <> nil then
      PlayerRebuildEquipmentCache(GetPlayer);
    TraceStageGalaxy := 12;
    if (CurrentTurn + Integer(GenerationSeed)) mod 7 = 0 then
      ComputeRangerSpawnQuotas;
    TraceStageGalaxy := 17;
    if GetPlayer <> nil then
      if GetPlayer.CurrentStar <> nil then
      begin
        CurStar := GetPlayer.CurrentStar;
        for I := CurStar.Ships.Count - 1 downto 0 do
        begin
          Ship := TShip(GetPlayer.CurrentStar.Ships[I]);
          if (Ship.PartnerShip <> nil)
              and (Ship.PartnershipDaysRemaining > 0)
              and (WingmenPendingLeadershipPenaltyList.IndexOf(Ship) < 0) then
            WingmenPendingLeadershipPenaltyList.Add(Ship);
        end;
      end;
    TraceStageGalaxy := 18;
    ApplyWingmanLeadershipPenalty;
    TraceStageGalaxy := 19;
    PruneExpiredGalaxyEvents;
    TraceStageGalaxy := 20;
    PreviousTechLevel := TechLevel;
    RefreshTechLevel;
    if GetPlayer <> nil then
      if GetPlayer.CountActiveArtefacts(t_ArtefactAnalyzer) > 0 then
        GalaxyTechLevelBubble(Self, PreviousTechLevel);
    TraceStageGalaxy := 21;
    TryDispatchMilitaryBaseToEnemyStar;
    TraceStageGalaxy := 22;
    RefreshRangerWealthStats;
    TraceStageGalaxy := 23;
    RefreshRangerStrengthStats;
    TraceStageGalaxy := 24;
    RefreshRangerRatingPlaces;
    TraceStageGalaxy := 25;
    PrunePlanetNews;
    TraceStageGalaxy := 26;
    CheckMemoryUsage;
    if Assigned(TransitDiagHook) then TransitDiagHook(3, nil);
  end;
end;

end.
