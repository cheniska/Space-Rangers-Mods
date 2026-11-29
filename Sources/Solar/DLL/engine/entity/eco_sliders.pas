unit eco_sliders;
(* ============================================================================
  eco_sliders -- the planet-economy sliders in the "Galaxy" group of the new-game fine settings (TfGameSettings2), as in the vanilla game.

  The vanilla group has three sliders 0..10 (default 5): AgPlanets, MiPlanets, InPlanets -- the relative number of agricultural / mixed / industrial planets.
  With the block  Economy.Enable=1  (mod SolPlanets) the sliders mean the setting of unit economy:
    * the value is shown in percent of the Lang share of the economy: 0..200 %, a step of 20 %, 5 = 100 %  (FormatExtendedInteger is wrapped);
    * a slider is added after InPlanets for every NEW economy (slot 3..7 with a Tag) -- the key  Eco<k>Planets, the caption is the Lang text
      FormGameSet2.Extended.ParameterNames.PlanetsEco<k>  (the vanilla ones are  ...PlanetsAg / PlanetsMi / PlanetsIn);
    * Apply (ApplyClicked) reads the positions of all the sliders into the setting and keeps them in economy_custom.cfg; the roll of the economies of the
      generated planets uses it (unit economy, Economy.Roll);
    * "Reset" (ResetExtendedSettingsClicked) puts the added sliders to 5 too.
  The initial position of the vanilla three comes from newgame.txt (the engine), of the added ones from economy_custom.cfg.
  ArcadeProgress and DomDiff share the settings-form hooks but have separate Lang gates;
  Economy.Enable=0 disables only the planet-economy controls.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function EcoSliders_Install: Boolean;

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_lang, gi_tree, panel_tree, economy, economy_logic, keller_space, dom_series_difficulty, arcade_progress, old_campaigns_jump, old_campaigns_storage;

const
  { BUILD-SPECIFIC FACTS (build 2026-10-06; the same in the August build): TfGameSettings2 fields (@offset of the decompiled declaration), TCountBarGI.Position }
  GS_ACTIVE_GROUP = $134;     { ActiveExtendedGroup: Integer }
  GS_GROUP_PANELS = $138;     { ExtendedGroupPanels: array[0..3] of TPanelGI }
  GS_GROUP_NEXT_Y = $148;     { ExtendedGroupNextY: array[0..3] of Integer }
  GS_BUILD_GROUP  = $158;     { BuildExtendedGroup: Integer }
  CB_POSITION     = $128;     { TCountBarGI.Position: Integer }
  CB_VALUE_LABEL  = $90;      { TCountBarGI.UserIndex: TLabelGI }
  LABEL_HELP_TEXT = $7C;      { TLabelGI.HelpText: WideString }
  GALAXY_GROUP    = 1;        { the group "Galaxy" of the extended settings }
  AFTER_OPTION    = 'StartCenter';          { the option that follows the vanilla planet sliders: ours go before it }
  CAP_PREFIX      = 'FormGameSet2.Extended.ParameterNames.PlanetsEco';
  MAX_WALK        = 4000;

type
  TFnSenderCb  = procedure(Self, Sender: Pointer); register;
  TFnLabel     = function(Self: Pointer; Name, Caption: Pointer; Unused: Boolean): Pointer; register;
  TFnChoice    = procedure(Self: Pointer; Value: LongInt; Caption: Pointer; Selected, Disabled: Boolean); register;
  { Delphi passes the 8-byte TPoint by pointer in one stack word (retn 4). }
  TFnChoiceMouse = procedure(Self, Sender: Pointer; KeyState: Cardinal; Point: Pointer); register;
  TFnSetOption = procedure(Self: Pointer; Name: Pointer; Value: LongInt); register;
  TFnSetLabelText = procedure(Self, Text: Pointer); register;
  TFnSetFontName = procedure(Self, FontName: Pointer); register;
  TFnSetLabelSize = procedure(Self, Size: Pointer); register;
  TFnSelf = procedure(Self: Pointer); register;
  TFnSetDown = procedure(Self: Pointer; Down: Boolean); register;

var
  gOrigFormat, gOrigApply, gOrigReset, gOrigLabel, gOrigChoiceMouse: Pointer;
  gFormatPct, gSliderFn, gSetOption, gFormatInt, gFormatAuto: PtrUInt;
  gChoiceFn: PtrUInt;
  gLabelSetFont, gLabelSetSize, gLabelSetText: PtrUInt;
  gBusy: Boolean = False;
  gKellerChoice: LongInt = -1;
  gOldCampaignChoice: LongInt = -1;
  gOldStorageChoice: LongInt = -1;
  gOldSkillsChoice: LongInt = -1;
  gOrigRefreshExt: Pointer = nil;
  gDomChoice: array[0..2] of LongInt = (-1, -1, -1);

function SliderKey(k: LongInt): WideString;
begin
  case k of
    0: Result := 'AgPlanets';
    1: Result := 'MiPlanets';
    2: Result := 'InPlanets';
  else Result := 'Eco' + GeIntToWS(k) + 'Planets';
  end;
end;

{ the economy of the slider named nm (a vanilla three or Eco<k>Planets), -1 if it is not one of ours }
function SliderOf(nm: PWideChar): LongInt;
var k: LongInt;
begin
  Result := -1;
  if nm = nil then Exit;
  for k := 0 to EC_SLOTS - 1 do
    if WideString(nm) = SliderKey(k) then Exit(k);
end;

{ the engine's AddExtendedOptionSlider(Self, ValueLabel, Minimum, Maximum, Position, Step, Callback: TMethod): the register convention, five stack words
  pushed Maximum, Position, Step, Callback.Data, Callback.Code (the callee pops them) }
procedure CallSlider(fn, pSelf, pLabel, pMin, pMax, pPos, pStep, pCode, pData: PtrUInt); stdcall; assembler;
asm
  push pMax
  push pPos
  push pStep
  push pData
  push pCode
  mov  eax, pSelf
  mov  edx, pLabel
  mov  ecx, pMin
  call fn
end;

{ the widget of the slider named key in the Galaxy group, nil if there is none }
function FindSlider(Self: Pointer; k: LongInt): Pointer;
var panel, c: Pointer; i: LongInt; key: WideString;
begin
  Result := nil;
  panel := PPointer(PtrUInt(Self) + GS_GROUP_PANELS + 4 * GALAXY_GROUP)^;
  if not GiValid(panel) then Exit;
  key := SliderKey(k);
  c := GiFirstChild(panel);
  i := 0;
  while GiValid(c) and (i < MAX_WALK) do
  begin
    if (GiName(c) <> nil) and (WideString(GiName(c)) = key) then Exit(c);
    c := GiNextSibling(c);
    Inc(i);
  end;
end;

{ Read the slider directly from the same group/control tree used by the game.
  Calling GetExtendedOptionValue across the Delphi/FPC boundary raised
  "UnitGet Type=SolArcad" for ArcadeProgress and then for DomDiff. }
function ReadSlider(Self: Pointer; group: LongInt; const key: WideString; out value: LongInt): Boolean;
var panel, c: Pointer; i: LongInt; name: PWideChar;
begin
  Result := False;
  value := 0;
  if (group < 0) or (group > 3) then Exit;
  panel := PPointer(PtrUInt(Self) + GS_GROUP_PANELS + 4 * PtrUInt(group))^;
  if not GiValid(panel) then Exit;
  c := GiFirstChild(panel);
  i := 0;
  while GiValid(c) and (i < MAX_WALK) do
  begin
    name := GiName(c);
    if (name <> nil) and (WideString(name) = key) then
    begin
      value := PLongInt(PtrUInt(c) + CB_POSITION)^;
      Exit(True);
    end;
    c := GiNextSibling(c);
    Inc(i);
  end;
end;

{ ---- the percent text ---- }

procedure HkFormat(Self, Sender: Pointer); register;
var k, saved: LongInt;
begin
  k := -1;
  if GiValid(Sender) and (gFormatPct <> 0) then
  begin
    k := SliderOf(GiName(Sender));
    if (k >= 0) and not Economy_SliderOn(k) then k := -1;
  end;
  if k < 0 then begin TFnSenderCb(gOrigFormat)(Self, Sender); Exit; end;
  { the engine's percent format prints Position + '%': show the percent of the setting }
  saved := PLongInt(PtrUInt(Sender) + CB_POSITION)^;
  PLongInt(PtrUInt(Sender) + CB_POSITION)^ := EcSliderToPct(saved);
  try
    TFnSenderCb(gFormatPct)(Self, Sender);
  finally
    PLongInt(PtrUInt(Sender) + CB_POSITION)^ := saved;
  end;
end;

{ ---- the sliders of the new economies ---- }

function LangWS(const key: WideString): WideString;
var p: Pointer;
begin
  Result := '';
  p := LangGetStr(key);
  if (p <> nil) and (PWideChar(p)^ <> #0) then Result := WideString(PWideChar(p));
end;

procedure FormatDomSeries(Self, Sender: Pointer); register;
var labelControl, helpText: Pointer; key, caption, inheritText: WideString;
begin
  if (Sender = nil) or (PLongInt(PtrUInt(Sender) + CB_POSITION)^ <> 0) then
  begin
    TFnSenderCb(Pointer(gFormatAuto))(Self, Sender);
    Exit;
  end;
  labelControl := PPointer(PtrUInt(Sender) + CB_VALUE_LABEL)^;
  if labelControl = nil then Exit;
  key := WideString(GiName(Sender));
  if Pos('SolDomAggro', key) = 1 then
    inheritText := LangWS('FormGameSet2.Extended.ParameterNames.SolDomInheritFeminine')
  else if (Pos('SolDomStrength', key) = 1) or (Pos('SolDomSpawn', key) = 1) then
    inheritText := LangWS('FormGameSet2.Extended.ParameterNames.SolDomInheritMasculine')
  else
  begin
    TFnSenderCb(Pointer(gFormatAuto))(Self, Sender);
    Exit;
  end;
  helpText := PPointer(PtrUInt(labelControl) + LABEL_HELP_TEXT)^;
  caption := '';
  if helpText <> nil then caption := WideString(PWideChar(helpText));
  caption := caption + '<color=255,240,100> ' + inheritText + '</color>';
  TFnSetLabelText(Pointer(gLabelSetText))(labelControl, Pointer(caption));
end;

{ the caption of the slider of the economy k, everything from Lang: FormGameSet2.Extended.ParameterNames.PlanetsEco<k> (the place of the
  vanilla captions), else Economy.Type.<k>.Slider (the whole text), else Economy.SliderPrefix (+ <br>) + Economy.Name.<k> (or the Tag) }
function EconomyCaption(k: LongInt): WideString;
var ks, nm: WideString;
begin
  ks := GeIntToWS(k);
  Result := LangWS(CAP_PREFIX + ks);
  if Result <> '' then Exit;
  Result := LangWS('Economy.Type.' + ks + '.Slider');
  if Result <> '' then Exit;
  nm := LangWS('Economy.Name.' + ks);
  if nm = '' then nm := LangWS('Economy.Type.' + ks + '.Tag');
  Result := LangWS('Economy.SliderPrefix');
  if Result <> '' then Result := Result + '<br>';
  Result := Result + nm;
end;

procedure AddDomHeader(Self: Pointer; const key: WideString);
var cap, font: WideString; labelControl: Pointer; size: array[0..1] of LongInt;
begin
  cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
  if cap = '' then Exit;
  font := 'Font.2Big'; { the same font as fMods.AddModSectionTitle }
  labelControl := TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
  if labelControl = nil then Exit;
  TFnSetFontName(Pointer(gLabelSetFont))(labelControl, Pointer(font));
  size[0] := PLongInt(PtrUInt(labelControl) + $28)^;
  size[1] := 32;
  TFnSetLabelSize(Pointer(gLabelSetSize))(labelControl, @size[0]);
  Inc(PLongInt(PtrUInt(Self) + GS_GROUP_NEXT_Y)^, 38);
end;

procedure AddSliders(Self: Pointer);
var k: LongInt; cap, key: WideString; p: Pointer; lbl: Pointer;
begin
  if PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ <> GALAXY_GROUP then Exit;
  for k := EC_VANILLA to EC_SLOTS - 1 do
  begin
    if not Economy_SliderOn(k) then Continue;
    cap := EconomyCaption(k);
    while Pos(WideString('<br>'), cap) > 0 do      { an interface label does not render <br> }
      cap := Copy(cap, 1, Pos(WideString('<br>'), cap) - 1) + #13#10 + Copy(cap, Pos(WideString('<br>'), cap) + 4, Length(cap));
    key := SliderKey(k);
    lbl := TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
    CallSlider(gSliderFn, PtrUInt(Self), PtrUInt(lbl), 0, EC_SLIDER_MAX, Economy_SliderGet(k), 1, gFormatInt, PtrUInt(Self));
  end;
end;

procedure HkChoiceMouse(Self, Sender: Pointer; KeyState: Cardinal; Point: Pointer); register;
var choiceImage: Pointer; name: PWideChar; value, i: LongInt;
begin
  TFnChoiceMouse(gOrigChoiceMouse)(Self, Sender, KeyState, Point);
  if Sender = nil then Exit;
  choiceImage := Sender;
  name := GiName(choiceImage);
  if name = nil then
  begin
    choiceImage := Pointer(PtrUInt(GiUserValue(Sender)));
    if not GiValid(choiceImage) then Exit;
    name := GiName(choiceImage);
  end;
  if name = nil then Exit;
  value := GiUserValue(choiceImage);
  if KellerSpace_Available and (WideString(name) = 'SolKellerSpaceKill') and
      ((value = 0) or (value = 1)) then gKellerChoice := value;
  if OldCampaignsJump_Available and (WideString(name) = 'SolOldCampaignsJump') and
      ((value = 0) or (value = 1)) then gOldCampaignChoice := value;
  if OldStorage_Available and (WideString(name) = 'SolOldCampaignsStorage') and
      (value >= 0) and (value <= 2) then gOldStorageChoice := value;
  if OldSkills_Available and (WideString(name) = 'SolOldCampaignsSkills') and
      ((value = 5) or (value = 6)) then gOldSkillsChoice := value;
  if DomDiff_Available and (value >= 0) and (value <= 2) then
    for i := 0 to 2 do
      if WideString(name) = DomDiff_Key(3, i) then gDomChoice[i] := value;
end;

procedure HkRefreshExtended(Self: Pointer); register;
var button, root: Pointer;
begin
  TFnSelf(gOrigRefreshExt)(Self);
  if not (OldCampaignsJump_Available or OldStorage_Available or OldSkills_Available) then Exit;
  root := PPointer(PtrUInt(Self) + $1C)^;
  if root = nil then Exit;
  button := ObjFind(root, 'ButGroup4');
  if button <> nil then
    TFnSetDown(Pointer(GeSym('TGraphButtonGI.SetDown')))(button,
      PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ = 3);
end;

procedure HkOldCampaignsGroup(Self, Sender: Pointer); register;
begin
  PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := 3;
  TFnSelf(Pointer(GeSym('TfGameSettings2.RefreshExtendedGroup')))(Self);
end;

function HkLabel(Self, Name, Caption: Pointer; Unused: Boolean): Pointer; register;
var key, cap, yes_, no_, inherit_: WideString; enabled: Boolean; i, row, kind, selected, oldGroup: LongInt; lbl, button: Pointer;
begin
  if (not gBusy) and (Name <> nil) and (WideString(PWideChar(Name)) = 'KlingStrength') and
      (PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ = 0) and DomDiff_Available then
  begin
    gBusy := True;
    try
      AddDomHeader(Self, 'SolDomHeaderGeneral');
    except
      GeLog('DomDiff: unable to add general heading');
    end;
    gBusy := False;
  end;
  if (not gBusy) and (Name <> nil) and (WideString(PWideChar(Name)) = 'KlingStrength') and
      (PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ = 0) and
      (not DomDiff_Available) and KellerSpace_Available then
  begin
    gBusy := True;
    try
      key := 'SolKellerSpaceKill';
      cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
      yes_ := LangWS('FormGameSet2.Extended.ParameterNames.SolKellerSpaceKillYes');
      no_ := LangWS('FormGameSet2.Extended.ParameterNames.SolKellerSpaceKillNo');
      enabled := KellerSpace_Enabled;
      gKellerChoice := Ord(enabled);
      TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
      TFnChoice(Pointer(gChoiceFn))(Self, 0, PWideChar(no_), not enabled, False);
      TFnChoice(Pointer(gChoiceFn))(Self, 1, PWideChar(yes_), enabled, False);
    except
      GeLog('KellerSpace: unable to add the fine setting');
    end;
    gBusy := False;
  end;
  if (not gBusy) and (Name <> nil) and (WideString(PWideChar(Name)) = 'PirateAggro') and
      (PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ = 0) and DomDiff_Available then
  begin
    gBusy := True;
    try
      inherit_ := LangWS('FormGameSet2.Extended.ParameterNames.SolDomInherit');
      no_ := LangWS('FormGameSet2.Extended.ParameterNames.SolDomNo');
      yes_ := LangWS('FormGameSet2.Extended.ParameterNames.SolDomYes');
      for row := 0 to 2 do
      begin
        case row of
          0: i := 1; { Keller first }
          1: i := 0; { Blazer }
        else i := 2; { Terron }
        end;
        case i of
          0: key := 'SolDomHeaderBlazer';
          1: key := 'SolDomHeaderKeller';
        else key := 'SolDomHeaderTerron';
        end;
        AddDomHeader(Self, key);
        for kind := 0 to 3 do
        begin
          key := DomDiff_Key(kind, i);
          cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
          lbl := TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
          selected := DomDiff_Position(kind, i);
          if kind < 3 then
            CallSlider(gSliderFn, PtrUInt(Self), PtrUInt(lbl), 0, 73,
              selected, 1, PtrUInt(@FormatDomSeries), PtrUInt(Self))
          else
          begin
            gDomChoice[i] := selected;
            TFnChoice(Pointer(gChoiceFn))(Self, 0, PWideChar(inherit_), selected = 0, False);
            TFnChoice(Pointer(gChoiceFn))(Self, 1, PWideChar(no_), selected = 1, False);
            TFnChoice(Pointer(gChoiceFn))(Self, 2, PWideChar(yes_), selected = 2, False);
          end;
        end;
        if (i = 1) and KellerSpace_Available then
        begin
          key := 'SolKellerSpaceKill';
          cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
          yes_ := LangWS('FormGameSet2.Extended.ParameterNames.SolKellerSpaceKillYes');
          no_ := LangWS('FormGameSet2.Extended.ParameterNames.SolKellerSpaceKillNo');
          enabled := KellerSpace_Enabled;
          gKellerChoice := Ord(enabled);
          TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
          TFnChoice(Pointer(gChoiceFn))(Self, 0, PWideChar(no_), not enabled, False);
          TFnChoice(Pointer(gChoiceFn))(Self, 1, PWideChar(yes_), enabled, False);
          no_ := LangWS('FormGameSet2.Extended.ParameterNames.SolDomNo');
          yes_ := LangWS('FormGameSet2.Extended.ParameterNames.SolDomYes');
        end;
      end;
    except
      GeLog('DomDiff: unable to add series settings');
    end;
    gBusy := False;
  end;
  if (not gBusy) and (Name <> nil) and (WideString(PWideChar(Name)) = AFTER_OPTION) and Economy_SliderOn(0) then
  begin
    gBusy := True;
    try
      AddSliders(Self);
    except
      GeLog('eco_sliders: exception while adding the sliders -> the vanilla three only');
    end;
    gBusy := False;
  end;
  if (not gBusy) and (Name <> nil) and (WideString(PWideChar(Name)) = 'ABattleRoyale') and
      (PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ = 2) and ArcadeProgress_Available then
  begin
    gBusy := True;
    try
      key := 'SolArcadeProgress';
      cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
      lbl := TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
      CallSlider(gSliderFn, PtrUInt(Self), PtrUInt(lbl), 0, 200,
        ArcadeProgress_Selected, 1, gFormatPct, PtrUInt(Self));
    except
      GeLog('ArcadeProgress: unable to add fine-setting slider');
    end;
    gBusy := False;
  end;
  if (not gBusy) and (Name <> nil) and (WideString(PWideChar(Name)) = 'OldHyper') and
      (PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ = 2) and
      (OldCampaignsJump_Available or OldStorage_Available or OldSkills_Available) then
  begin
    gBusy := True;
    oldGroup := PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ := 3;
    try
      button := ObjFind(PPointer(PtrUInt(Self) + $1C)^, 'ButGroup4');
      if button <> nil then
      begin
        PPointer(PtrUInt(button) + $128)^ := @HkOldCampaignsGroup;
        PPointer(PtrUInt(button) + $12C)^ := Self;
        PPointer(PtrUInt(button) + $130)^ := @HkOldCampaignsGroup;
        PPointer(PtrUInt(button) + $134)^ := Self;
      end;
      if OldCampaignsJump_Available then
      begin
      key := 'SolOldCampaignsJump';
      cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
      no_ := LangWS('FormGameSet2.Extended.ParameterNames.SolOldCampaignsJumpNo');
      yes_ := LangWS('FormGameSet2.Extended.ParameterNames.SolOldCampaignsJumpYes');
      enabled := OldCampaignsJump_Selected;
      gOldCampaignChoice := Ord(enabled);
      TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
      TFnChoice(Pointer(gChoiceFn))(Self, 0, PWideChar(no_), not enabled, False);
      TFnChoice(Pointer(gChoiceFn))(Self, 1, PWideChar(yes_), enabled, False);
      end;
      if OldStorage_Available then
      begin
      key := 'SolOldCampaignsStorage';
      cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
      no_ := LangWS('FormGameSet2.Extended.ParameterNames.SolOldCampaignsStorageNone');
      inherit_ := LangWS('FormGameSet2.Extended.ParameterNames.SolOldCampaignsStorageSR1');
      yes_ := LangWS('FormGameSet2.Extended.ParameterNames.SolOldCampaignsStorageSR2');
      selected := OldStorage_SelectedMode;
      gOldStorageChoice := selected;
      TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
      TFnChoice(Pointer(gChoiceFn))(Self, 0, PWideChar(no_), selected = 0, False);
      TFnChoice(Pointer(gChoiceFn))(Self, 1, PWideChar(inherit_), selected = 1, False);
      TFnChoice(Pointer(gChoiceFn))(Self, 2, PWideChar(yes_), selected = 2, False);
      end;
      if OldSkills_Available then
      begin
        key := 'SolOldCampaignsSkills';
        cap := LangWS('FormGameSet2.Extended.ParameterNames.' + key);
        no_ := LangWS('FormGameSet2.Extended.ParameterNames.SolOldCampaignsSkills5');
        yes_ := LangWS('FormGameSet2.Extended.ParameterNames.SolOldCampaignsSkills6');
        selected := OldSkills_SelectedLimit;
        gOldSkillsChoice := selected;
        TFnLabel(gOrigLabel)(Self, PWideChar(key), PWideChar(cap), False);
        TFnChoice(Pointer(gChoiceFn))(Self, 5, PWideChar(no_), selected = 5, False);
        TFnChoice(Pointer(gChoiceFn))(Self, 6, PWideChar(yes_), selected = 6, False);
      end;
    except
      GeLog('OldCampaigns: unable to add the mod settings');
    end;
    PLongInt(PtrUInt(Self) + GS_BUILD_GROUP)^ := oldGroup;
    gBusy := False;
  end;
  Result := TFnLabel(gOrigLabel)(Self, Name, Caption, Unused);
end;

{ ---- Apply / Reset ---- }

procedure HkApply(Self, Sender: Pointer); register;
var pos: array[0..EC_SLOTS - 1] of LongInt; k, kind, value: LongInt; w: Pointer;
    domPos: TDomPositions;
begin
  if ArcadeProgress_Available then
  begin
    if ReadSlider(Self, 2, 'SolArcadeProgress', value) then
      try
        ArcadeProgress_Apply(value);
      except
        GeLog('ArcadeProgress: unable to persist fine setting');
      end
    else
      GeLog('ArcadeProgress: slider missing; previous value kept');
  end;
  if DomDiff_Available then
  try
    for kind := 0 to 2 do
      for k := 0 to 2 do
      begin
        if not ReadSlider(Self, 0, DomDiff_Key(kind, k), value) then
          raise Exception.Create('DomDiff slider missing');
        domPos[kind, k] := value;
      end;
    for k := 0 to 2 do
      if gDomChoice[k] >= 0 then domPos[3, k] := gDomChoice[k]
      else domPos[3, k] := DomDiff_Position(3, k);
    DomDiff_Apply(domPos);
  except
    GeLog('DomDiff: unable to read the series sliders');
  end;
  if KellerSpace_Available and (gKellerChoice >= 0) then
  try
    if not KellerSpace_SaveChoice(gKellerChoice) then
      GeLog('KellerSpace: unable to persist fine setting');
  except
    GeLog('KellerSpace: unable to persist fine setting');
  end;
  if OldCampaignsJump_Available and (gOldCampaignChoice >= 0) then
  try
    if not OldCampaignsJump_SaveChoice(gOldCampaignChoice) then
      GeLog('OldCampaignsJump: unable to persist fine setting');
  except
    GeLog('OldCampaignsJump: unable to persist fine setting');
  end;
  if OldStorage_Available and (gOldStorageChoice >= 0) then
  try
    if not OldStorage_SetChoice(gOldStorageChoice) then
      GeLog('OldCampaignsStorage: unable to apply fine setting');
  except
    GeLog('OldCampaignsStorage: unable to apply fine setting');
  end;
  if OldSkills_Available and (gOldSkillsChoice >= 0) then
  try
    if not OldSkills_SetChoice(gOldSkillsChoice) then
      GeLog('OldCampaignsSkills: unable to apply fine setting');
  except
    GeLog('OldCampaignsSkills: unable to apply fine setting');
  end;
  if Economy_SliderOn(0) then
  try
    for k := 0 to EC_SLOTS - 1 do
    begin
      pos[k] := -1;
      w := FindSlider(Self, k);
      if w <> nil then pos[k] := PLongInt(PtrUInt(w) + CB_POSITION)^;
    end;
    Economy_SliderCommit(pos);
  except
    GeLog('eco_sliders: exception while reading the sliders -> the setting is unchanged');
  end;
  TFnSenderCb(gOrigApply)(Self, Sender);
end;

procedure HkReset(Self, Sender: Pointer); register;
var k, kind, oldGroup: LongInt; key: WideString;
begin
  TFnSenderCb(gOrigReset)(Self, Sender);
  if ArcadeProgress_Available then
  try
    oldGroup := PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := 2;
    try
      TFnSetOption(gSetOption)(Self, PWideChar(WideString('SolArcadeProgress')), 100);
    finally
      PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := oldGroup;
    end;
  except
    GeLog('ArcadeProgress: unable to reset fine setting');
  end;
  if DomDiff_Available then
  try
    oldGroup := PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := 0;
    try
      for kind := 0 to 3 do
        for k := 0 to 2 do
        begin
          key := DomDiff_Key(kind, k);
          TFnSetOption(gSetOption)(Self, PWideChar(key), 0);
          if kind = 3 then gDomChoice[k] := 0;
        end;
    finally
      PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := oldGroup;
    end;
  except
    GeLog('DomDiff: unable to reset the series sliders');
  end;
  if KellerSpace_Available then
  try
    oldGroup := PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := 0;
    try
      key := 'SolKellerSpaceKill';
      TFnSetOption(gSetOption)(Self, PWideChar(key), 0);
    finally
      PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := oldGroup;
    end;
  except
    GeLog('KellerSpace: unable to reset fine setting');
  end;
  if OldCampaignsJump_Available then
  try
    oldGroup := PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := 3;
    try
      key := 'SolOldCampaignsJump';
      TFnSetOption(gSetOption)(Self, PWideChar(key), 0);
      gOldCampaignChoice := 0;
    finally
      PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := oldGroup;
    end;
  except
    GeLog('OldCampaignsJump: unable to reset fine setting');
  end;
  if OldStorage_Available then
  try
    oldGroup := PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := 3;
    try
      key := 'SolOldCampaignsStorage';
      TFnSetOption(gSetOption)(Self, PWideChar(key), 2);
      gOldStorageChoice := 2;
    finally
      PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := oldGroup;
    end;
  except
    GeLog('OldCampaignsStorage: unable to reset fine setting');
  end;
  if OldSkills_Available then
  try
    oldGroup := PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := 3;
    try
      key := 'SolOldCampaignsSkills';
      TFnSetOption(gSetOption)(Self, PWideChar(key), 6);
      gOldSkillsChoice := 6;
    finally
      PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := oldGroup;
    end;
  except
    GeLog('OldCampaignsSkills: unable to reset fine setting');
  end;
  if not Economy_SliderOn(0) then Exit;
  try
    oldGroup := PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := GALAXY_GROUP;
    for k := EC_VANILLA to EC_SLOTS - 1 do
      if FindSlider(Self, k) <> nil then
      begin
        key := SliderKey(k);
        TFnSetOption(gSetOption)(Self, PWideChar(key), EC_SLIDER_DEFAULT);
      end;
    PLongInt(PtrUInt(Self) + GS_ACTIVE_GROUP)^ := oldGroup;
  except
    GeLog('eco_sliders: exception while resetting the sliders');
  end;
end;

function EcoSliders_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['TfGameSettings2.AddExtendedOptionLabel', 'TfGameSettings2.AddExtendedOptionSlider', 'TfGameSettings2.FormatExtendedInteger',
                   'TfGameSettings2.FormatExtendedPercent', 'TfGameSettings2.ApplyClicked', 'TfGameSettings2.ResetExtendedSettingsClicked',
                   'TfGameSettings2.SetExtendedOptionValue','TfGameSettings2.AddExtendedOptionChoice',
                   'TfGameSettings2.ExtendedChoiceMouseDown',
                   'TLabelGI.SetFontName','TLabelGI.SetSize','TLabelGI.SetText',
                   'TfGameSettings2.RefreshExtendedGroup','TGraphButtonGI.SetDown']) then
  begin GeLog('eco_sliders: symbols missing -> the vanilla sliders'); Exit; end;
  gFormatPct := GeSym('TfGameSettings2.FormatExtendedPercent');
  gFormatInt := GeSym('TfGameSettings2.FormatExtendedInteger');
  gFormatAuto := GeSym('DomDiff.FormatExtendedAutoPercent');
  gSliderFn := GeSym('TfGameSettings2.AddExtendedOptionSlider');
  gSetOption := GeSym('TfGameSettings2.SetExtendedOptionValue');
  gChoiceFn := GeSym('TfGameSettings2.AddExtendedOptionChoice');
  gLabelSetFont := GeSym('TLabelGI.SetFontName');
  gLabelSetSize := GeSym('TLabelGI.SetSize');
  gLabelSetText := GeSym('TLabelGI.SetText');
  Result := SolHookEntryAuto(Api, 'EcoSliders.Format', GE_OWNER, gFormatInt, '', @HkFormat, @gOrigFormat) = GH_OK;
  Result := (SolHookEntryAuto(Api, 'EcoSliders.RefreshExtended', GE_OWNER,
    GeSym('TfGameSettings2.RefreshExtendedGroup'), '', @HkRefreshExtended,
    @gOrigRefreshExt) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'EcoSliders.ChoiceMouse', GE_OWNER,
    GeSym('TfGameSettings2.ExtendedChoiceMouseDown'), '', @HkChoiceMouse, @gOrigChoiceMouse) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'EcoSliders.Label', GE_OWNER, GeSym('TfGameSettings2.AddExtendedOptionLabel'), '', @HkLabel, @gOrigLabel) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'EcoSliders.Apply', GE_OWNER, GeSym('TfGameSettings2.ApplyClicked'), '', @HkApply, @gOrigApply) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'EcoSliders.Reset', GE_OWNER, GeSym('TfGameSettings2.ResetExtendedSettingsClicked'), '', @HkReset, @gOrigReset) = GH_OK) and Result;
end;

end.
