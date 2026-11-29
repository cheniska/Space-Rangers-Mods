unit nd_player;
{ ============================================================================
  nd_player -- port of the engine function from the legacy NextDayEngine (source player_nextday.inc).
  TPlayer.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins;

{ ============================================================================
  TPlayer.NextDay  --  aPlayer.pas:1807-2301, transcribed from the engine
  source; every callee / global / field was cross-checked against the live IDB
  disasm of 0x5898EC (build 2026-08-25). Stage numbers = source checkpoints.

  Deliberate deviations
    * The source's try/except that re-raises "Error in procedure TPlayer.NextDay,
      label = N" is not reproduced (a Delphi exception cannot be caught by an
      FPC try/except); the plugin observes such exceptions with a pass-through
      SEH frame and logs them together with TraceStagePlayer.
    * The source's lower clamp `if DiseaseImmunity < 0` is dead code on a Byte
      field (the native code retains it as an always-taken `jnb`) -> omitted.
    * `inherited NextDay` (TRanger.NextDay @0x726648) is the engine original, or
      TRanger_NextDay_Full when gShipSubclassesActive (ini ShipSubclasses=1).

  Floating-point fidelity: the engine keeps every float intermediate on the x87
  stack in Extended and rounds only when a Double/Single is stored or pushed.
  The port keeps Extended locals for the same values, copies the exe's own
  Extended literals byte-for-byte (VerifyLayout compares them) and spills the
  one RNG result the engine spills (illness roll -> Double).
  ============================================================================ }
const
  rcPirateK = 1;            { TRangerCareer }
  t_ArtBioK = 39;           { TItemType (Ship.CountActiveArtefacts kind) }
  bonStimCapacityK = 37;    { TStatBonus }
  rstDominionK = 12;        { TShip.TypeId of a Dominator ship }
  t_EngineItemK = 44;       { TEquipment.ItemType of an engine }

  { Extended literals of aPlayer.pas' code, copied from the exe's data. }
  Ext0001Bytes: array[0..9] of Byte = ($3B,$DF,$4F,$8D,$97,$6E,$12,$83,$F5,$3F); { @0x58B250 0.001 }
  Ext095Bytes: array[0..9] of Byte = ($33,$33,$33,$33,$33,$33,$33,$F3,$FE,$3F);  { @0x58B2E8 0.95  }
  Ext001Bytes: array[0..9] of Byte = ($0A,$D7,$A3,$70,$3D,$0A,$D7,$A3,$F8,$3F);  { @0x58B30C 0.01  }
  Ext04Bytes: array[0..9] of Byte = ($CD,$CC,$CC,$CC,$CC,$CC,$CC,$CC,$FD,$3F);   { @0x58B3E4 0.4   }
type
  TPlayerNd = class helper for TPlayer
    procedure NextDay;
    procedure BeginStorageTurn;                         // @0x58D794 (empty in this build)
    procedure RechargeTransmitters;                     // @0x58B630 (old "TPlayer_UpdateTransmitters")
    procedure ApplyBioArtefactHealthEffects;            // @0x58B69C (old "TPlayer_UpdateIllnessTimers")
    procedure RefreshNewsAtLocation;                    // @0x591460 (old "ProcessEquipment")
    function CountActiveDiseases: LongInt;              // @0x77C288
    function HasDiseaseFromCurrentPlanet: Boolean;      // @0x77C424
    function HasDiseaseFromCurrentDockedShip: Boolean;  // @0x77C4E8
    function CountActiveStimulants: LongInt;            // @0x77C3B0
    function GetRangerRatingBand: LongInt;              // @0x77C100 (old "GetEffectiveOwner")
    function GetDominantCareer: LongInt;                // VMT+0x38
    function GetTotalStatBonus(BonusKind: LongInt): LongInt; // @0x75F60C (old "GetSkillParam")
  end;

function Ext0001: Extended; inline;
function Ext095: Extended; inline;
function Ext001: Extended; inline;
function Ext04: Extended; inline;
function nd_rand_float_rangeX(state: Pointer; minV, maxV: Double): Extended; cdecl;
function SeededRandomUnitFloatX(Seed: LongWord): Extended; inline;
procedure nd_format_text2(text, colorTag, token1, repl1, token2, repl2, resultAddr: Pointer); cdecl;
procedure EngineWStrAsg(Dest: Pointer; Src: Pointer);
procedure EngineWStrClr(Dest: Pointer);
function CaptainHealthDef(I: LongInt): Pointer; inline;
function DefByte(D: Pointer; Off: PtrUInt): Byte; inline;
function DefInt(D: Pointer; Off: PtrUInt): LongInt; inline;
function DefDouble(D: Pointer; Off: PtrUInt): Double; inline;
function DefName(D: Pointer): Pointer; inline;
function InByteSet(Value: Byte; SetByte: Byte): Boolean; inline;
function CH(P: TShip; I: LongInt): PCaptainHealthState; inline;
function DifficultyGoodsEventDurationFactor(Level: Byte): Single; inline;
function GalaxyScaledMoney(Fn: PtrUInt; ScaleIndex: LongInt): LongInt; inline;
function ShipIsAttackingShip(Attacker, Target: Pointer): Boolean; inline;
function PlayerInventory(P: TPlayer): TEngineList; inline;
function PlayerRank(P: TPlayer): Byte; inline;
function PlayerCareerStatus(P: TPlayer; Career: LongInt): Byte; inline;
function TEngineItemClassRef: Pointer; inline;
function GalaxyDominionShipCount: LongInt; inline;
function GalaxyDifficultyLevel7: Byte; inline;
procedure FormatTurnDateInto(var Res: WideString; Turn: LongInt);
procedure PlaySoundSell;
procedure PostPickedVariant(const Key: WideString; SeedOffset: LongInt);
procedure PlayerIllnessBubble(const KeyPrefix: AnsiString; N: LongInt; const KeySuffix: AnsiString; NameBstr: Pointer; WithName: Boolean);
procedure PlayerLuatanMoneyBubble(P: TPlayer; TargetValue: LongInt);
procedure PlayerIllNewsBubble(P: TPlayer; const Key: WideString);
procedure PlayerSetStatusEffectSource(P: TPlayer; I: LongInt);
procedure PlayerRollNewIllnesses(P: TPlayer);
procedure PlayerProgressIllnesses(P: TPlayer);
procedure PlayerEndStimulants(P: TPlayer);
procedure PlayerEndRadiationIllness(P: TPlayer);
procedure PlayerStimulantOverdose(P: TPlayer);
procedure PlayerLuatanEvent(P: TPlayer);
procedure PlayerSeciyankaEvent(P: TPlayer);
procedure PlayerPirateLicenseTick(P: TPlayer);
procedure TPlayer_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


function Ext0001: Extended; inline; begin Result := PExtended(@Ext0001Bytes)^; end;
function Ext095: Extended; inline;  begin Result := PExtended(@Ext095Bytes)^; end;
function Ext001: Extended; inline;  begin Result := PExtended(@Ext001Bytes)^; end;
function Ext04: Extended; inline;   begin Result := PExtended(@Ext04Bytes)^; end;

{ ---- engine helpers used only by TPlayer.NextDay ---------------------------- }

{ RemapClamped / NextRandomFloatRange with the result left in ST0 as Extended
  (no Double rounding), for expressions the engine never spills. }

function nd_rand_float_rangeX(state: Pointer; minV, maxV: Double): Extended; cdecl; assembler;
asm
  push  ebx
  push dword ptr [minV+4]
  push dword ptr [minV]
  push dword ptr [maxV+4]
  push dword ptr [maxV]
  mov  eax, state
  mov  ebx, F_nd_rand_float_range
  call ebx
  pop   ebx
end;

function SeededRandomUnitFloatX(Seed: LongWord): Extended; inline;
begin Result := Trndx(Pointer(F_SeededRandomUnitFloatX))(Pointer(Seed)); end;

{ FormatText2(Text,ColorTag,Token1,Repl1,Token2,Repl2): EAX=Text,EDX=ColorTag,
  ECX=Token1,[stack chronological: Repl1, Token2, Repl2, &Result] ret 16 }
procedure nd_format_text2(text, colorTag, token1, repl1, token2, repl2, resultAddr: Pointer); cdecl; assembler;
asm
  push  ebx
  push repl1
  push token2
  push repl2
  push resultAddr
  mov  eax, text
  mov  edx, colorTag
  mov  ecx, token1
  mov  ebx, F_MB_WStr_FormatReplace2
  call ebx
  pop   ebx
end;

{ Delphi RTL WideString assign / clear (StatusEffectSourceNames[] holds BSTRs
  owned by the engine; never let FPC's RTL touch them). }
procedure EngineWStrAsg(Dest: Pointer; Src: Pointer); begin Tced(Pointer(F_nd_WStrAsg))(Dest, LongInt(Src)); end;
procedure EngineWStrClr(Dest: Pointer);               begin Tcev(Pointer(F_EngineWStrClr))(Dest); end;

{ aConst.CaptainHealthDefinitions[I] (TIllnessInfo, stride 40): slot @0x8835F4
  holds the array base (single deref). Fields: Name@0 (BSTR) AllowedLocationOwners@8
  AllowedOwners@9 AllowedRatingBands@A AllowedRanks@B AllowedCareers@C
  DevelopmentRate@10 (Double) InfectionChance@18 (Double) Locations@20
  Disabled@21 Duration@24. }
function CaptainHealthDef(I: LongInt): Pointer; inline;
begin Result := Pointer(PtrUInt(PPointer(Pointer(G_CaptainHealthDef))^) + PtrUInt(I - 1) * 40); end;
function DefByte(D: Pointer; Off: PtrUInt): Byte; inline;
begin Result := PByte(PtrUInt(D) + Off)^; end;
function DefInt(D: Pointer; Off: PtrUInt): LongInt; inline;
begin Result := PLongInt(PtrUInt(D) + Off)^; end;
function DefDouble(D: Pointer; Off: PtrUInt): Double; inline;
begin Result := PDouble(PtrUInt(D) + Off)^; end;
function DefName(D: Pointer): Pointer; inline;
begin Result := PPointer(D)^; end;

{ Delphi `Value in [set of 0..7]` on a one-byte set: cmp al,7 / ja / bt. }
function InByteSet(Value: Byte; SetByte: Byte): Boolean; inline;
begin Result := (Value <= 7) and (((SetByte shr Value) and 1) <> 0); end;

{ Ship.CaptainHealth[1..24] @+0x138 (24-byte TCaptainHealthState); index 25 is
  RadiationHealth[1] (@+0x378). }
function CH(P: TShip; I: LongInt): PCaptainHealthState; inline;
begin Result := PCaptainHealthState(PtrUInt(P) + $120 + PtrUInt(I) * 24); end;

{ GalaxyDifficultyTuning[Level].GoodsEventDurationFactor (Single @+0 of the
  56-byte record; table base in slot @0x8837EC). }
function DifficultyGoodsEventDurationFactor(Level: Byte): Single; inline;
begin Result := PSingle(PtrUInt(PPointer(Pointer(G_DifficultyFactor34))^) + PtrUInt(Level) * 56)^; end;

function GalaxyScaledMoney(Fn: PtrUInt; ScaleIndex: LongInt): LongInt; inline;
begin Result := Tcedr(Pointer(Fn))(Pointer(Galaxy), ScaleIndex); end;

function ShipIsAttackingShip(Attacker, Target: Pointer): Boolean; inline;
begin Result := (Tcedr(Pointer(F_ShipIsAttackingShip))(Attacker, LongInt(Target)) and $FF) <> 0; end;

function PlayerInventory(P: TPlayer): TEngineList; inline;
begin Result := TEngineList(PPointer(PtrUInt(P) + $3B8)^); end;

function PlayerRank(P: TPlayer): Byte; inline;
begin Result := PByte(PtrUInt(P) + $500)^; end;

function PlayerCareerStatus(P: TPlayer; Career: LongInt): Byte; inline;
begin Result := PByte(PtrUInt(P) + $513 + PtrUInt(Career))^; end;

function TEngineItemClassRef: Pointer; inline;
begin Result := PPointer(Pointer(CR_TEngine))^; end;

{ Galaxy.ShipTypeCounts[rstDominion] (array @+0x84, verified vs the IDB type). }
function GalaxyDominionShipCount: LongInt; inline;
begin Result := PLongInt(PtrUInt(Galaxy) + $B4)^; end;

function GalaxyDifficultyLevel7: Byte; inline;
begin Result := PByte(PtrUInt(Galaxy) + $57)^; end;

{ ---- managed-string helpers (kept out of TPlayer.NextDay itself) ------------- }
procedure FormatTurnDateInto(var Res: WideString; Turn: LongInt);
begin
  Res := '';
  Tcedcv(Pointer(F_FormatTurnDateInto))(Pointer(Galaxy), Turn, LongInt(@Res));
end;

procedure PlaySoundSell;
var Name: WideString;
begin
  Name := 'Sound.Sell';
  Tced(Pointer(F_MB_TSoundManager_Play))(PPointer(PPointer(Pointer(G_data_8832A0))^)^, LongInt(Pointer(Name)));
end;

{ AddOrUpdatePlayerBubble(0, Turn, PickLocalizedTextVariant(Key, SeedOffset), '') }
procedure PostPickedVariant(const Key: WideString; SeedOffset: LongInt);
var Text: WideString;
begin
  Text := '';
  Tcedcv(Pointer(F_PostPickedVariant))(Pointer(Key), SeedOffset, LongInt(@Text));
  AddOrUpdatePlayerBubble(0, Galaxy.CurrentTurn, Text, '');
end;

{ Illness / stimulant bubble: LocalizedColorText(Prefix + N + Suffix) formatted
  with <Date> (and <Name> = NameBstr when given). }
procedure PlayerIllnessBubble(const KeyPrefix: AnsiString; N: LongInt; const KeySuffix: AnsiString;
  NameBstr: Pointer; WithName: Boolean);
var Key, Text, ColorTag, TokDate, TokName, DateStr, Msg: WideString; NS: AnsiString;
begin
  Str(N, NS);
  Key := WideString(KeyPrefix + NS + KeySuffix);
  Text := '';
  Tced(Pointer(F_MB_CT))(Pointer(Key), LongInt(@Text));       { LocalizedColorText }
  ColorTag := '<color=255,240,100>';
  TokDate := '<Date>';
  FormatTurnDateInto(DateStr, -1);
  Msg := '';
  if WithName then
  begin
    TokName := '<Name>';
    nd_format_text2(Pointer(Text), Pointer(ColorTag), Pointer(TokDate), Pointer(DateStr),
        Pointer(TokName), NameBstr, @Msg);
  end
  else
    nd_format_text1(Pointer(Text), Pointer(ColorTag), Pointer(TokDate), Pointer(DateStr), @Msg);
  AddOrUpdatePlayerBubble(0, Galaxy.CurrentTurn, Msg, '');
end;

{ IllLuatan (money) bubble: FormatText2(Pick(..), tag, '<Date>', date, '<Money>', IntToStr(Money)) }
procedure PlayerLuatanMoneyBubble(P: TPlayer; TargetValue: LongInt);
var Text, ColorTag, TokDate, TokMoney, DateStr, MoneyStr, Msg: WideString; NS: AnsiString;
begin
  FormatTurnDateInto(DateStr, -1);
  Str(TargetValue, NS);
  MoneyStr := WideString(NS);
  Text := '';
  Tcedcv(Pointer(F_PostPickedVariant))(Pointer(WideString('GalaxyNews.IllNews.IllLuatan')),
      LongInt(LongWord(P.Seed) * LongWord(Galaxy.CurrentTurn div 10)), LongInt(@Text));
  ColorTag := '<color=255,240,100>';
  TokDate := '<Date>';
  TokMoney := '<Money>';
  Msg := '';
  nd_format_text2(Pointer(Text), Pointer(ColorTag), Pointer(TokDate), Pointer(DateStr),
      Pointer(TokMoney), Pointer(MoneyStr), @Msg);
  AddOrUpdatePlayerBubble(0, Galaxy.CurrentTurn, Msg, '');
end;

{ IllLuatanNo / IllSeciyanka bubble: FormatText1(Pick(Key, Seed*(turn div 10)), tag, '<Date>', date) }
procedure PlayerIllNewsBubble(P: TPlayer; const Key: WideString);
var Text, ColorTag, TokDate, DateStr, Msg: WideString;
begin
  FormatTurnDateInto(DateStr, -1);
  Text := '';
  Tcedcv(Pointer(F_PostPickedVariant))(Pointer(Key),
      LongInt(LongWord(P.Seed) * LongWord(Galaxy.CurrentTurn div 10)), LongInt(@Text));
  ColorTag := '<color=255,240,100>';
  TokDate := '<Date>';
  Msg := '';
  nd_format_text1(Pointer(Text), Pointer(ColorTag), Pointer(TokDate), Pointer(DateStr), @Msg);
  AddOrUpdatePlayerBubble(0, Galaxy.CurrentTurn, Msg, '');
end;

{ StatusEffectSourceNames[I] := CurrentPlanet.GetFullName(' ') | DockedTo.GetName | CurrentStar.Name }
procedure PlayerSetStatusEffectSource(P: TPlayer; I: LongInt);
var Tmp, Sep: WideString;
begin
  if P.CurrentPlanet <> nil then
  begin
    Sep := ' ';
    Tmp := '';
    Tcedcv(Pointer(F_MB_TObject_GetDisplayName))(Pointer(P.CurrentPlanet), LongInt(Pointer(Sep)), LongInt(@Tmp));
    EngineWStrAsg(@P.StatusEffectSourceNames[I], Pointer(Tmp));
  end
  else if P.DockedTo <> nil then
  begin
    Tmp := '';
    Tced(PPointer(PtrUInt(PPointer(Pointer(P.DockedTo))^) + $24)^)(Pointer(P.DockedTo), LongInt(@Tmp));
    EngineWStrAsg(@P.StatusEffectSourceNames[I], Pointer(Tmp));
  end
  else
    EngineWStrAsg(@P.StatusEffectSourceNames[I], PPointer(PtrUInt(P.CurrentStar) + $10)^);
end;

{ ---- Stage 6: chance of contracting a new illness ---------------------------- }
procedure PlayerRollNewIllnesses(P: TPlayer);
const
  FirstDisease = 1;
  LastDisease = 12;
var
  I, J: LongInt;
  Def: Pointer;
  Cur: PCaptainHealthState;
  ResistanceFactor: Single;
  LocationId, LocalSeed: LongWord;
  RandD: Double;
  Lhs, Rhs: Extended;
begin
  I := RandRangeState(FirstDisease, LastDisease, @P.RandomState);
  for J := FirstDisease to LastDisease do
  begin
    Tcedcv(Pointer(F_MB_ShuffleIndex))(@I, FirstDisease, LastDisease);   { IncrementWrapped(I, First, Last) }
    Def := CaptainHealthDef(I);
    if (Galaxy.CurrentTurn < 300) or (DefByte(Def, $21) <> 0) then
      Continue;
    if (P.CurrentPlanet <> nil) and ((DefByte(Def, $20) and 1) = 0) then
      Continue;
    if (P.DockedTo <> nil) and ((DefByte(Def, $20) and 2) = 0) then
      Continue;
    if P.InNormalSpace
        and ((DefByte(Def, $20) and 4) = 0)
        and ((DefByte(Def, $20) and 8) = 0) then
      Continue;
    if P.InNormalSpace and ((DefByte(Def, $20) and 8) <> 0) then
      if (P.EnemyShip = nil)
          or (not ShipIsAttackingShip(P.EnemyShip, P))
          or (P.GetHullIntegrityPercent > 50)
          or ((I = 3) and (PByte(PtrUInt(P.EnemyShip) + $11)^ <> oiDominator)) then
        Continue;
    if (P.CurrentPlanet <> nil)
        and (not InByteSet(P.CurrentPlanet.OwnerId, DefByte(Def, 8))) then
      if (P.CurrentPlanet.OwnerId = oiUninhabited)
          or (not InByteSet(Byte(nd_race_to_owner(P.CurrentPlanet.RaceId)), DefByte(Def, 8))) then
        Continue;
    if (P.DockedTo <> nil)
        and (not InByteSet(Byte(nd_race_to_owner(P.DockedTo.PilotRace)), DefByte(Def, 8)))
        and (not InByteSet(P.DockedTo.OwnerId, DefByte(Def, 8))) then
      Continue;
    Cur := CH(P, I);
    if InByteSet(Byte(nd_race_to_owner(P.PilotRace)), DefByte(Def, 9))
        and InByteSet(Byte(P.GetRangerRatingBand), DefByte(Def, $A))
        and InByteSet(PlayerRank(P), DefByte(Def, $B))
        and InByteSet(Byte(P.GetDominantCareer), DefByte(Def, $C))
        and (Cur^.Progress <= 0.0)
        and (Cur^.ExpireTurn + 365 <= Galaxy.CurrentTurn) then
    begin
      if P.IsHealthEffectActive(4) then
        ResistanceFactor := 0.1
      else
        ResistanceFactor := 1.0;
      if P.IsHealthEffectActive(18) then
        ResistanceFactor := ResistanceFactor * 5.0;
      ResistanceFactor := (P.CountActiveArtefacts(t_ArtBioK) + 1) * ResistanceFactor;
      if P.CurrentPlanet <> nil then
        LocationId := P.CurrentPlanet.Id
      else if P.DockedTo <> nil then
        LocationId := LongWord(P.DockedTo.Id)
      else
        LocationId := LongWord(P.CurrentStar.Id);
      LocalSeed := Galaxy.GenerationSeed + LongWord(I) + LocationId
          + LongWord(Galaxy.CurrentTurn div 3);
      { the engine spills this RNG result to a Double temp before the multiply }
      RandD := nd_rand_float_range(@LocalSeed, 0.0, 1.0);
      Lhs := RemapClampedX(P.DiseaseImmunity, 0.0, 100.0, 50.0, 300.0) * RandD * ResistanceFactor;
      Rhs := DefDouble(Def, $18) * 2.0 * DifficultyGoodsEventDurationFactor(GalaxyDifficultyLevel7);
      if Lhs <= Rhs then
      begin
        Cur^.Progress := 0.1;
        if P.InNormalSpace and ((DefByte(Def, $20) and 8) <> 0) then
          Cur^.Progress := 99.9999;
        Cur^.AppliedTurn := Galaxy.CurrentTurn;
        Cur^.ExpireTurn := Galaxy.CurrentTurn
            + LongInt(Round(RemapClampedX(
                  SeededRandomUnitFloatX(Galaxy.GenerationSeed + LongWord(I) + LongWord(Galaxy.CurrentTurn)),
                  0.0, 1.0, 0.5, 3.0) * DefInt(Def, $24)));
        PlayerSetStatusEffectSource(P, I);
      end;
    end;
  end;
end;

{ ---- Stage 7: illness progression / end --------------------------------------- }
procedure PlayerProgressIllnesses(P: TPlayer);
var
  I: LongInt;
  Cur: PCaptainHealthState;
  Def: Pointer;
begin
  for I := 1 to 12 do
  begin
    Cur := CH(P, I);
    if Cur^.Progress <> 0.0 then
    begin
      Def := CaptainHealthDef(I);
      if Cur^.Progress < 100.0 then
      begin
        if I in [1..3] then
        begin
          if (P.CurrentPlanet <> nil) or (P.DockedTo <> nil) then
            Cur^.Progress := 100.0;
        end
        else
          Cur^.Progress :=
              SeededRandomUnitFloatX(Galaxy.GenerationSeed - LongWord(I) + LongWord(Galaxy.CurrentTurn))
                  * DefDouble(Def, $10)
                  * 2.0
              + Cur^.Progress
              + Ext001;
        if Cur^.Progress >= 100.0 then
        begin
          Cur^.Progress := 100.0;
          Inc(Cur^.ApplicationCount);
          Cur^.ExpireTurn := Galaxy.CurrentTurn
              + LongInt(Round(RemapClampedX(
                    SeededRandomUnitFloatX(Galaxy.GenerationSeed + LongWord(I) + LongWord(Galaxy.CurrentTurn)),
                    0.0, 1.0, 0.9, 2.0) * DefInt(Def, $24)));
          PlayerIllnessBubble('Illness.Illness.', I - 1, '.Start', DefName(Def), True);
          Tcev(Pointer(F_sub_594038))(P.AchievementStats);   { AchievementStats.CheckAllDiseasesAchievement }
          Inc(P.DiseaseContractionCount);
        end;
      end
      else if (Cur^.ExpireTurn <= Galaxy.CurrentTurn)
          and ((not (I in [1..3])) or (P.CurrentStar.RecordingTurnFilm = 0)) then
      begin
        Cur^.Progress := 0.0;
        EngineWStrClr(@P.StatusEffectSourceNames[I]);
        PlayerIllnessBubble('Illness.Illness.', I - 1, '.End', DefName(Def), True);
      end;
    end;
  end;
end;

{ ---- Stage 8: stimulant end; Stage 9: radiation illness end ------------------- }
procedure PlayerEndStimulants(P: TPlayer);
var I: LongInt; Cur: PCaptainHealthState;
begin
  for I := 13 to 24 do
  begin
    Cur := CH(P, I);
    if (Cur^.Progress = 100.0) and (Cur^.ExpireTurn <= Galaxy.CurrentTurn) then
    begin
      PlayerIllnessBubble('Illness.Stimulant.', I - 12 - 1, '.End', nil, False);
      Cur^.Progress := 0.0;
    end;
  end;
end;

procedure PlayerEndRadiationIllness(P: TPlayer);
var I: LongInt; Cur: PCaptainHealthState;
begin
  for I := 1 to 1 do
  begin
    Cur := CH(P, 24 + I);
    if (Cur^.Progress <> 0.0) and (Cur^.ExpireTurn <= Galaxy.CurrentTurn) then
    begin
      PlayerIllnessBubble('Illness.ExtraIllness.', I, '.End', nil, False);
      Cur^.Progress := 0.0;
    end;
  end;
end;

{ ---- Stage 10: stimulant overdose ------------------------------------------- }
procedure PlayerStimulantOverdose(P: TPlayer);
var
  I, StimulantExcess, Excess, Sq: LongInt;
  LocalSeed: LongWord;
  Cur: PCaptainHealthState;
  Def: Pointer;
  RandX: Extended;
begin
  StimulantExcess := TPlayer(GetPlayer).GetTotalStatBonus(bonStimCapacityK);
  StimulantExcess := P.CountActiveStimulants - StimulantExcess;
  { The native one-pass loop retains its dormant footer after Break. }
  if StimulantExcess >= 2 then
  begin
    I := 6;
    Cur := CH(P, I);
    if Cur^.Progress <= 0.0 then
    begin
      LocalSeed := Galaxy.GenerationSeed + LongWord(Galaxy.CurrentTurn);
      Excess := StimulantExcess - P.CountActiveArtefacts(t_ArtBioK);
      if Excess < 0 then Excess := 0;
      RandX := nd_rand_float_rangeX(@LocalSeed, 0.0, 1000.0);
      Sq := Excess * Excess;
      if Sq * Ext04 > RandX then
      begin
        Def := CaptainHealthDef(I);
        if InByteSet(Byte(nd_race_to_owner(P.PilotRace)), DefByte(Def, 9))
            and InByteSet(Byte(P.GetRangerRatingBand), DefByte(Def, $A))
            and InByteSet(PlayerRank(P), DefByte(Def, $B))
            and InByteSet(Byte(P.GetDominantCareer), DefByte(Def, $C)) then
        begin
          Cur^.Progress := 100.0;
          Cur^.ExpireTurn := Galaxy.CurrentTurn
              + LongInt(Round(RemapClampedX(
                    SeededRandomUnitFloatX(Galaxy.GenerationSeed + LongWord(I) + LongWord(Galaxy.CurrentTurn)),
                    0.0, 1.0, 0.5, 3.0) * DefInt(Def, $24)));
          Inc(Cur^.ApplicationCount);
          PlayerIllnessBubble('Illness.Illness.', I - 1, '.Start', DefName(Def), True);
          Inc(P.DiseaseContractionCount);
          Tcev(Pointer(F_sub_594038))(P.AchievementStats);   { AchievementStats.CheckAllDiseasesAchievement }
        end;
      end;
    end;
  end;
end;

{ ---- Stage 11: Luatan illness money event ------------------------------------ }
procedure PlayerLuatanEvent(P: TPlayer);
var TargetValue, HiV, LoV: LongInt;
begin
  if P.IsHealthEffectActive(5)
      and (Galaxy.CurrentTurn > CH(P, 5)^.AppliedTurn + 15)
      and (Galaxy.CurrentTurn mod 14 = 0) then
  begin
    if SeededRandomUnitFloatX(Galaxy.GenerationSeed + 1736605 + LongWord(Galaxy.CurrentTurn)) > Ext08 then
    begin
      HiV := GalaxyScaledMoney(F_GalaxyMoney_Average, 2);   { ComputeScaledAverageMoney }
      LoV := GalaxyScaledMoney(F_GalaxyMoney_Small, 2);   { ComputeScaledSmallMoney }
      TargetValue := RandRangeState(LoV, HiV, @P.RandomState);
      P.SetMoney(TargetValue + P.Money);
      PlaySoundSell;
      PlayerLuatanMoneyBubble(P, TargetValue);
    end
    else
      PlayerIllNewsBubble(P, 'GalaxyNews.IllNews.IllLuatanNo');
  end;
end;

{ ---- Stage 12: Seciyanka cargo jettison ------------------------------------- }
procedure PlayerSeciyankaEvent(P: TPlayer);
var TargetValue, HiV, LoV: LongInt;
begin
  if P.IsHealthEffectActive(11)
      and P.InNormalSpace
      and P.HasCargoGoods
      and (SeededRandomUnitFloatX(Galaxy.GenerationSeed + 135432 + LongWord(Galaxy.CurrentTurn)) > Ext08)
      and (Galaxy.CurrentTurn mod 21 = 0) then
  begin
    HiV := GalaxyScaledMoney(F_GalaxyMoney_Big, 2);   { ComputeScaledBigMoney }
    LoV := GalaxyScaledMoney(F_ComputeScaledMiniMoney, 2);   { ComputeScaledMiniMoney }
    TargetValue := RandRangeState(LoV, HiV, @P.RandomState);
    P.JettisonCargoGoodsTowardTargetValue(TargetValue);
    PlaySoundSell;
    PlayerIllNewsBubble(P, 'GalaxyNews.IllNews.IllSeciyanka');
  end;
end;

{ ---- Stage 2: pirate-license upkeep (bubbles kept out of NextDay's frame) ---- }
procedure PlayerPirateLicenseTick(P: TPlayer);
var I, J, Found: LongInt; Star: TStar;
begin
  if P.PirateLicenseTicks > 0 then
  begin
    Dec(P.PirateLicenseTicks);
    if P.PirateLicenseTicks = 0 then
      PostPickedVariant('GalaxyNews.PirateLicense.End', Galaxy.CurrentTurn div 10)
    else if GalaxyDominionShipCount <= 0 then
    begin
      Found := 0;
      for I := 0 to Galaxy.Stars.Count - 1 do
      begin
        Star := TStar(Galaxy.Stars[I]);
        for J := 0 to Star.Ships.Count - 1 do
          if TShip(Star.Ships[J]).TypeId = rstDominionK then
          begin
            Inc(Found);
            Break;
          end;
        if Found > 0 then
          Break;
      end;
      if Found = 0 then
      begin
        P.PirateLicenseTicks := 0;
        PostPickedVariant('GalaxyNews.PirateLicense.DeadAllCB', Galaxy.CurrentTurn div 10);
      end;
    end;
  end;
end;

procedure TPlayer_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin
  TPlayer(SelfPtr).NextDay;
end;
{ 0.8 (@0x58B3F0) has the same bytes as Ext08 (@0x7A4528); VerifyLayout checks both. }

{ ---- TPlayer method trampolines -------------------------------------------- }
procedure TPlayerNd.BeginStorageTurn;              begin Tcev(Pointer(F_TPlayer_BeginStorageTurn))(Self); end;
procedure TPlayerNd.RechargeTransmitters;          begin Tcev(Pointer(F_TPlayer_RechargeTransmitters))(Self); end;
procedure TPlayerNd.ApplyBioArtefactHealthEffects; begin Tcev(Pointer(F_TPlayer_ApplyBioArtefactHealthEffects))(Self); end;
procedure TPlayerNd.RefreshNewsAtLocation;         begin Tcev(Pointer(F_TPlayer_RefreshNewsAtLocation))(Self); end;
function TPlayerNd.CountActiveDiseases: LongInt;   begin Result := Tce(Pointer(F_TPlayer_CountActiveDiseases))(Self); end;
function TPlayerNd.HasDiseaseFromCurrentPlanet: Boolean;
begin Result := (Tce(Pointer(F_TPlayer_HasDiseaseFromCurrentPlanet))(Self) and $FF) <> 0; end;
function TPlayerNd.HasDiseaseFromCurrentDockedShip: Boolean;
begin Result := (Tce(Pointer(F_TPlayer_HasDiseaseFromCurrentDockedShip))(Self) and $FF) <> 0; end;
function TPlayerNd.CountActiveStimulants: LongInt; begin Result := Tce(Pointer(F_TPlayer_CountActiveStimulants))(Self); end;
function TPlayerNd.GetRangerRatingBand: LongInt;   begin Result := Tce(Pointer(F_TPlayer_GetRangerRatingBand))(Self) and $FF; end;
function TPlayerNd.GetDominantCareer: LongInt;     begin Result := VCall(Self, $38) and $FF; end;
function TPlayerNd.GetTotalStatBonus(BonusKind: LongInt): LongInt;
begin Result := Tcedr(Pointer(ADDR_TShip_GetTotalStatBonus))(Self, BonusKind); end;

procedure TPlayerNd.NextDay;
var
  I: LongInt;
  Item, Binding, Eng: Pointer;
  Ship: TShip;
begin
  TraceStagePlayer := 0;
  BeginStorageTurn;
  if (Galaxy.CurrentTurn <= LastProcessedTurn) and (not StasisModEnabled) then
    Exit;
  { inherited NextDay = TRanger.NextDay: the Pascal port when the ship-subclass
    ports are installed (ini ShipSubclasses=1), else the engine original. }
  if gShipSubclassesActive then
    TRanger_NextDay_Full(Self)
  else
    Tce(Pointer(ADDR_TRanger_NextDay))(Self);
  TraceStagePlayer := 1;
  if ScriptShipBindings <> nil then
  begin
    I := ScriptShipBindings.Count - 1;
    while I >= 0 do
    begin
      if ScriptShipBindings.Count <= I then
        I := ScriptShipBindings.Count - 1
      else
      begin
        Binding := ScriptShipBindings[I];
        if PPointer(PtrUInt(Binding) + 4)^ <> nil then
          Tced(Pointer(F_MB_TScriptObject_Process))(PPointer(PtrUInt(Binding) + 4)^, LongInt(Binding));  { Script.RunShipState(Binding) }
        Dec(I);
      end;
    end;
  end;
  TraceStagePlayer := 2;
  if (Galaxy.CurrentTurn
          mod (((Integer(Galaxy.GenerationSeed) + Galaxy.CurrentTurn) div 1000) mod 10 + 2)
      = 0)
      and (DiseaseImmunity > 0) then
    Dec(DiseaseImmunity);
  if DiseaseImmunity > 100 then
    DiseaseImmunity := 100;
  if not InNormalSpace then
    PLongInt(PtrUInt(AchievementStats) + $24)^ := 0;          { AchievementStats.StarFuelCollected }
  if MedicalPolicyTicks > 0 then
  begin
    Dec(MedicalPolicyTicks);
    PLongInt(PPointer(Pointer(G_MB_medPolice_withPlayer_flag))^)^ := MedicalPolicyTicks;   { LastMedicalPolicyTicks }
    if MedicalPolicyTicks = 0 then
      PostPickedVariant('GalaxyNews.MedPolicy.End', Galaxy.CurrentTurn div 10);
  end;
  if PendingPirateLicenseCash > 0 then
  begin
    GainExperience(LongInt(Round(
        LongInt(PendingPirateLicenseCash * LongInt(PlayerCareerStatus(Self, rcPirateK))) * Ext0001)), 3);
    Inc(PirateLicenseCash, PendingPirateLicenseCash);
    PendingPirateLicenseCash := 0;
    if PirateLicenseCash > 100000000 then
      PirateLicenseCash := 100000000;
  end;
  PlayerPirateLicenseTick(Self);
  if (PirateLicenseCash > 0) and (PirateLicenseTicks <= 0) then
  begin
    if PirateLicenseCash <= 1000 then
      PirateLicenseCash := 0
    else if PirateLicenseCash <= 20000 then
      Dec(PirateLicenseCash, 1000)
    else
      PirateLicenseCash := LongInt(Round(PirateLicenseCash * Ext095));
  end;
  if Money < 0 then
    SetMoney(0)
  else if Money > 100000000 then
    SetMoney(100000000);
  TraceStagePlayer := 3;
  if InNormalSpace then
    for I := 0 to CurrentStar.Ships.Count - 1 do
    begin
      Ship := TShip(CurrentStar.Ships[I]);
      if Ship.InNormalSpace then
        Ship.DaysSincePlayerSeen := 0;
    end;
  TraceStagePlayer := 4;
  for I := 0 to PlayerInventory(Self).Count - 1 do
  begin
    Item := PlayerInventory(Self)[I];
    if (PByte(PtrUInt(Item) + $C)^ = t_EngineItemK) and (PByte(PtrUInt(Item) + $49)^ = 0) then
    begin
      Eng := EngineAsClass(Item, TEngineItemClassRef);
      if LongInt(PByte(PtrUInt(Eng) + $69)^) + 10 > 100 then
        PByte(PtrUInt(Eng) + $69)^ := 100
      else
        Inc(PByte(PtrUInt(Eng) + $69)^, 10);
    end;
  end;
  TraceStagePlayer := 5;
  RechargeTransmitters;
  ApplyBioArtefactHealthEffects;
  RefreshNewsAtLocation;
  TraceStagePlayer := 6;
  if (CountActiveDiseases < 3)
      and (((CurrentPlanet <> nil) and (not HasDiseaseFromCurrentPlanet))
          or ((DockedTo <> nil) and (not HasDiseaseFromCurrentDockedShip))
          or InNormalSpace) then
    PlayerRollNewIllnesses(Self);
  TraceStagePlayer := 7;
  PlayerProgressIllnesses(Self);
  TraceStagePlayer := 8;
  PlayerEndStimulants(Self);
  TraceStagePlayer := 9;
  PlayerEndRadiationIllness(Self);
  TraceStagePlayer := 10;
  PlayerStimulantOverdose(Self);
  TraceStagePlayer := 11;
  PlayerLuatanEvent(Self);
  TraceStagePlayer := 12;
  PlayerSeciyankaEvent(Self);
  TraceStagePlayer := 13;
  RefreshDerivedStats(True);
end;

end.
