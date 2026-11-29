unit old_campaigns_storage;
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface
function OldStorage_Install: Boolean;
function OldStorage_Available: Boolean;
function OldStorage_SelectedMode: LongInt;
function OldStorage_SetChoice(Value: LongInt): Boolean;
function OldStorage_FineSettingsActive: Boolean;
function OldSkills_Available: Boolean;
function OldSkills_SelectedLimit: LongInt;
function OldSkills_SetChoice(Value: LongInt): Boolean;

implementation
uses Windows, gh_types, gh_client, sol_engine, sol_lang, script_fns, panel_tree, gi_tree;

const
  KEY_AVAILABLE = 'OldCampaigns.Storage.Available';
  KEY_DEFAULT = 'OldCampaigns.Storage.Mode';
  CUSTOM_RULES_ENABLED = $188; { TGalaxy.CustomRules.Enabled }
  HOLD_KIND_OFFSET = $34C; { TfShip2.SelectedHoldKind, 0=empty; Oct26 source+IDB }
  HOLD_ORIGIN_OFFSET = $360; { TfShip2.SelectedHoldOrigin, 0=ship }
  SLOT2_CALLBACK_OFFSET = $130; { TGraphButtonGI.UpCallback.Code }
  STORAGE_IMAGE_OFFSET = $410; { TfShip2.StorageImages[0] }
  FORM_ROOT_OFFSET = $1C; { TMessageLoopGI.RootUiObject }

type
  TSkillEffects = array[0..6, 0..5] of Word;
  TSkillExtra = array[0..6] of Word;
  TFnBool = function(Self: Pointer): Boolean; register;
  TFnPlayer = function: Pointer; register;
  TFnSkill = function(Self: Pointer; Skill: LongInt): Boolean; register;
  TFnShipSkillBuiltin = procedure(Args: Pointer; HighArg: LongInt; Code: Pointer); register;
  TFnTooltip = procedure(Self, Sender: Pointer); register;
  TFnGetText = procedure(Self, OutText: Pointer); register;
  TFnClick = procedure(Self, Sender: Pointer); register;
  { Delphi passes TPoint by pointer in one stack word. }
  TFnMouse = procedure(Self, Sender: Pointer; KeyState: Cardinal; Point: Pointer); register;
  TFnRefresh = procedure(Self: Pointer); register;
  TFnAction = procedure(Self: Pointer; Kind: LongInt; Good: Byte;
    Quantity, Cost: LongInt; Item: Pointer; Origin: LongInt); register;
  TFnSetText = procedure(LabelObj, Text: Pointer); register;

var
  gOrigCanUse, gOrigMouse, gOrigRetrieveAll, gOrigStoreAll: Pointer;
  gOrigRefresh, gOrigAction, gOrigSlot2, gOrigOpenSlot2, gOrigCloseSlot2, gSetText: Pointer;
  gInstalled: Boolean = False;
  gPartyMode: LongInt = 2;
  gInitialMode: LongInt = -1;
  gGalaxyCell: PtrUInt = 0;
  gHiddenRoot: Pointer = nil;
  gSkillsInstalled: Boolean = False;
  gSkillsLimit: LongInt = 6;
  gInitialSkills: LongInt = -1;
  gOrigTrainSkill, gOrigCanTrainSkill: Pointer;
  gOrigShipSkill: Pointer;
  gOrigTooltip, gGetText: Pointer;
  gPlayerFn: PtrUInt = 0;
  gEffectsPtr, gSalePtr, gLeadershipPtr: PtrUInt;
  gOriginalEffects: TSkillEffects;
  gOriginalSale, gOriginalLeadership: TSkillExtra;
  gTablesCaptured: Boolean = False;

const
  KR1_EFFECTS: array[0..5, 0..5] of Word = (
    (0, 0, 0, 40, 0, 0),
    (20, 20, 10, 50, 10, 1),
    (40, 40, 20, 60, 20, 2),
    (60, 60, 30, 70, 30, 3),
    (80, 80, 40, 80, 40, 4),
    (100, 100, 50, 90, 50, 5));

procedure ApplySkillBonusTables(Limit: LongInt);
var level: LongInt;
begin
  if (gEffectsPtr = 0) or (gSalePtr = 0) or (gLeadershipPtr = 0) then Exit;
  if not gTablesCaptured then
  begin
    Move(Pointer(gEffectsPtr)^, gOriginalEffects, SizeOf(gOriginalEffects));
    Move(Pointer(gSalePtr)^, gOriginalSale, SizeOf(gOriginalSale));
    Move(Pointer(gLeadershipPtr)^, gOriginalLeadership, SizeOf(gOriginalLeadership));
    gTablesCaptured := True;
  end;
  if Limit = 5 then
  begin
    for level := 0 to 5 do
      Move(KR1_EFFECTS[level], PByte(gEffectsPtr + PtrUInt(level * 12))^, 12);
    { Old saves can contain a sixth level. Keep the saved value, but cap its
      table-driven bonus at the KR1 fifth-level value. }
    Move(KR1_EFFECTS[5], PByte(gEffectsPtr + 72)^, 12);
    FillChar(Pointer(gSalePtr)^, SizeOf(TSkillExtra), 0);
    FillChar(Pointer(gLeadershipPtr)^, SizeOf(TSkillExtra), 0);
  end
  else
  begin
    Move(gOriginalEffects, Pointer(gEffectsPtr)^, SizeOf(gOriginalEffects));
    Move(gOriginalSale, Pointer(gSalePtr)^, SizeOf(gOriginalSale));
    Move(gOriginalLeadership, Pointer(gLeadershipPtr)^, SizeOf(gOriginalLeadership));
  end;
end;

function ClampMode(Value: LongInt): LongInt;
begin
  if (Value < 0) or (Value > 2) then Result := 2 else Result := Value;
end;

function OldStorage_Available: Boolean;
begin
  Result := gInstalled and (LangGetInt(KEY_AVAILABLE, 0) <> 0);
end;

function OldStorage_SelectedMode: LongInt;
begin
  if gInitialMode >= 0 then Result := gInitialMode
  else Result := ClampMode(LangGetInt(KEY_DEFAULT, 2));
end;

function FineSettingsActive: Boolean;
var galaxy: Pointer;
begin
  Result := False;
  if gGalaxyCell = 0 then Exit;
  galaxy := PPointer(gGalaxyCell)^;
  Result := (galaxy <> nil) and
    (PByte(PtrUInt(galaxy) + CUSTOM_RULES_ENABLED)^ <> 0);
end;

function OldStorage_FineSettingsActive: Boolean;
begin
  Result := FineSettingsActive;
end;

function OldSkills_Available: Boolean;
begin
  Result := gSkillsInstalled and (LangGetInt('OldCampaigns.Skills.Available', 0) <> 0);
end;

function OldSkills_SelectedLimit: LongInt;
begin
  if gInitialSkills >= 0 then Result := gInitialSkills
  else Result := LangGetInt('OldCampaigns.Skills.Limit', 6);
  if Result <> 5 then Result := 6;
end;

function OldSkills_SetChoice(Value: LongInt): Boolean;
begin
  Result := OldSkills_Available and ((Value = 5) or (Value = 6));
  if Result then gInitialSkills := Value;
end;

function SkillsCapped(Self: Pointer; Skill: LongInt): Boolean;
begin
  Result := False;
  if not OldSkills_Available or not FineSettingsActive or
    (gSkillsLimit <> 5) or (gPlayerFn = 0) or
    (Self <> TFnPlayer(Pointer(gPlayerFn))()) or
    (Skill < 0) or (Skill > 5) then Exit;
  Result := PByte(PtrUInt(Self) + $12E + PtrUInt(Skill))^ >= 5;
end;

function HkTrainSkill(Self: Pointer; Skill: LongInt): Boolean; register;
begin
  if SkillsCapped(Self, Skill) then Exit(False);
  Result := TFnSkill(gOrigTrainSkill)(Self, Skill);
end;

function HkCanTrainSkill(Self: Pointer; Skill: LongInt): Boolean; register;
begin
  if SkillsCapped(Self, Skill) then Exit(False);
  Result := TFnSkill(gOrigCanTrainSkill)(Self, Skill);
end;

procedure HkShipSkillBuiltin(Args: Pointer; HighArg: LongInt; Code: Pointer); register;
var player: Pointer; before: array[0..5] of Byte; i: LongInt;
begin
  if (HighArg < 3) or (gSkillsLimit <> 5) or not OldSkills_Available or
    not FineSettingsActive or (gPlayerFn = 0) then
  begin
    TFnShipSkillBuiltin(gOrigShipSkill)(Args, HighArg, Code);
    Exit;
  end;
  player := TFnPlayer(Pointer(gPlayerFn))();
  if player = nil then
  begin
    TFnShipSkillBuiltin(gOrigShipSkill)(Args, HighArg, Code);
    Exit;
  end;
  for i := 0 to 5 do
    before[i] := PByte(PtrUInt(player) + $12E + PtrUInt(i))^;
  TFnShipSkillBuiltin(gOrigShipSkill)(Args, HighArg, Code);
  for i := 0 to 5 do
    if (before[i] < 6) and
      (PByte(PtrUInt(player) + $12E + PtrUInt(i))^ > 5) then
      PByte(PtrUInt(player) + $12E + PtrUInt(i))^ := 5;
end;

procedure HkSkillTooltip(Self, Sender: Pointer); register;
var name: PWideChar; skill, cut, p: LongInt; root, labelObj: Pointer; caption: WideString;
begin
  TFnTooltip(gOrigTooltip)(Self, Sender);
  if (gSkillsLimit <> 5) or not OldSkills_Available or
    not FineSettingsActive or (Sender = nil) then Exit;
  name := GiName(Sender);
  if (name = nil) or (Length(WideString(name)) <> 6) or
    (Copy(WideString(name), 1, 5) <> 'Skill') or
    (name[5] < '0') or (name[5] > '5') then Exit;
  skill := Ord(name[5]) - Ord('0');
  if (gPlayerFn = 0) or (TFnPlayer(Pointer(gPlayerFn))() = nil) or
    (PByte(PtrUInt(TFnPlayer(Pointer(gPlayerFn))()) + $12E + PtrUInt(skill))^ < 5) then Exit;
  root := PPointer(PtrUInt(Self) + FORM_ROOT_OFFSET)^;
  if root = nil then Exit;
  labelObj := ObjFind(root, 'RankText');
  if labelObj = nil then Exit;
  caption := '';
  TFnGetText(gGetText)(labelObj, @caption);
  cut := 0;
  p := Pos(WideString(#13#10#13#10), caption);
  while p > 0 do
  begin
    cut := p;
    p := Pos(WideString(#13#10#13#10), Copy(caption, cut + 4, Length(caption)));
    if p > 0 then p := p + cut + 3;
  end;
  if cut > 0 then
  begin
    caption := Copy(caption, 1, cut - 1);
    TFnSetText(gSetText)(labelObj, Pointer(caption));
  end;
end;

function OldStorage_ActiveMode: LongInt;
begin
  if OldStorage_Available and FineSettingsActive then Result := gPartyMode
  else Result := 2;
end;

function OldStorage_SetChoice(Value: LongInt): Boolean;
begin
  Result := OldStorage_Available and (Value >= 0) and (Value <= 2);
  if Result then gInitialMode := Value;
end;

{ Current party mode. The script restores it after the save is loaded. }
function HandleMode(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  SvSet(argArray[0], OldStorage_ActiveMode);
  Result := LongInt(argArray[0]);
end;

function HandleInitialMode(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var mode: LongInt;
begin
  if FineSettingsActive then mode := OldStorage_SelectedMode else mode := 2;
  gInitialMode := -1;
  SvSet(argArray[0], mode);
  Result := LongInt(argArray[0]);
end;

function HandleSetMode(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  if OldStorage_Available and (argCount >= 1) then
    gPartyMode := ClampMode(SvGet(argArray[1]));
  SvSet(argArray[0], OldStorage_ActiveMode);
  Result := LongInt(argArray[0]);
end;

function HandleInitialSkills(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var limit: LongInt;
begin
  if FineSettingsActive then limit := OldSkills_SelectedLimit else limit := 6;
  gInitialSkills := -1;
  SvSet(argArray[0], limit);
  Result := LongInt(argArray[0]);
end;

function HandleSetSkills(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  gSkillsLimit := 6;
  if OldSkills_Available and (argCount >= 1) and (SvGet(argArray[1]) = 5) then
    gSkillsLimit := 5;
  ApplySkillBonusTables(gSkillsLimit);
  SvSet(argArray[0], gSkillsLimit);
  Result := LongInt(argArray[0]);
end;

function RegisterFns(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolOldCampaignsStorageMode', @HandleMode);
  RegisterScriptFn(registry, 'SolOldCampaignsStorageInitialMode', @HandleInitialMode);
  RegisterScriptFn(registry, 'SolOldCampaignsStorageSetMode', @HandleSetMode);
  RegisterScriptFn(registry, 'SolOldCampaignsSkillsInitialLimit', @HandleInitialSkills);
  RegisterScriptFn(registry, 'SolOldCampaignsSkillsSetLimit', @HandleSetSkills);
  Result := 5;
end;

function SlotDepositReady(Self: Pointer): Boolean;
begin
  Result := (OldStorage_ActiveMode = 1) and
    ((GetAsyncKeyState(VK_CONTROL) and $8000) <> 0) and
    (PLongInt(PtrUInt(Self) + HOLD_KIND_OFFSET)^ <> 0) and
    (PLongInt(PtrUInt(Self) + HOLD_ORIGIN_OFFSET)^ = 0) and
    TFnBool(gOrigCanUse)(Self);
end;

{ The unnamed heading directly above the HD storage grid in the base Main. }
function StorageHeading(Root: Pointer): Pointer;
var panel, child: Pointer; pos: PPoint; i: LongInt;
begin
  Result := nil;
  panel := ObjFind(Root, 'SC_Panel');
  if panel = nil then Exit;
  child := GiFirstChild(panel);
  i := 0;
  while (child <> nil) and (i < 128) do
  begin
    pos := GiLocalPos(child);
    if (pos <> nil) and (pos^.X = 10) and (pos^.Y = 289) and
      (GiWidth(child) = 250) and (GiHeight(child) = 40) then Exit(child);
    child := GiNextSibling(child);
    Inc(i);
  end;
end;

procedure HkRefresh(Self: Pointer); register;
var root, panel, heading: Pointer; mode: LongInt;
begin
  TFnRefresh(gOrigRefresh)(Self);
  root := PPointer(PtrUInt(Self) + FORM_ROOT_OFFSET)^;
  if root = nil then Exit;
  mode := OldStorage_ActiveMode;
  if (mode = 2) and (root <> gHiddenRoot) then Exit;
  panel := ObjFind(root, 'SC_Storage_Panel');
  heading := StorageHeading(root);
  if panel <> nil then ObjSetActive(panel, mode = 2);
  if heading <> nil then ObjSetActive(heading, mode = 2);
  if mode = 2 then begin gHiddenRoot := nil; Exit; end;
  gHiddenRoot := root;
end;

function Slot2Button(Self: Pointer): Pointer;
var root: Pointer;
begin
  Result := nil;
  root := PPointer(PtrUInt(Self) + FORM_ROOT_OFFSET)^;
  if root <> nil then Result := ObjFind(root, 'SC_Slot2_But');
end;

procedure ApplyStorageCaption(Self: Pointer);
var root, button, labelObj: Pointer; caption: WideString; p: Pointer;
begin
  if not SlotDepositReady(Self) then Exit;
  root := PPointer(PtrUInt(Self) + FORM_ROOT_OFFSET)^;
  if root = nil then Exit;
  button := Slot2Button(Self);
  if button = nil then Exit;
  if PPointer(PtrUInt(button) + SLOT2_CALLBACK_OFFSET)^ = nil then
    TFnRefresh(gOrigOpenSlot2)(Self);
  labelObj := ObjFind(root, 'SC_Slot2_Text');
  if labelObj = nil then Exit;
  caption := 'Storage';
  p := LangGetStr('FormShip.Storage');
  if (p <> nil) and (PWideChar(p)^ <> #0) then caption := WideString(PWideChar(p));
  TFnSetText(gSetText)(labelObj, Pointer(caption));
end;

procedure HkAction(Self: Pointer; Kind: LongInt; Good: Byte;
  Quantity, Cost: LongInt; Item: Pointer; Origin: LongInt); register;
begin
  TFnAction(gOrigAction)(Self, Kind, Good, Quantity, Cost, Item, Origin);
  ApplyStorageCaption(Self);
end;

procedure HkOpenSlot2(Self: Pointer); register;
var button: Pointer;
begin
  if SlotDepositReady(Self) then
  begin
    button := Slot2Button(Self);
    if (button <> nil) and
      (PPointer(PtrUInt(button) + SLOT2_CALLBACK_OFFSET)^ <> nil) then Exit;
  end;
  TFnRefresh(gOrigOpenSlot2)(Self);
end;

procedure HkCloseSlot2(Self: Pointer); register;
begin
  if SlotDepositReady(Self) then Exit;
  TFnRefresh(gOrigCloseSlot2)(Self);
end;

procedure HkSlot2(Self, Sender: Pointer); register;
var storageImage: Pointer; point: Windows.TPoint;
begin
  if not SlotDepositReady(Self) then
  begin
    TFnClick(gOrigSlot2)(Self, Sender);
    Exit;
  end;
  storageImage := PPointer(PtrUInt(Self) + STORAGE_IMAGE_OFFSET)^;
  if storageImage = nil then Exit;
  point.X := 0;
  point.Y := 0;
  TFnMouse(gOrigMouse)(Self, storageImage, 0, @point);
end;

procedure HkMouse(Self, Sender: Pointer; KeyState: Cardinal; Point: Pointer); register;
var mode: LongInt;
begin
  mode := OldStorage_ActiveMode;
  if mode = 0 then Exit;
  if mode = 1 then Exit;
  TFnMouse(gOrigMouse)(Self, Sender, KeyState, Point);
end;

procedure HkRetrieveAll(Self, Sender: Pointer); register;
begin
  if OldStorage_ActiveMode <> 2 then Exit;
  TFnClick(gOrigRetrieveAll)(Self, Sender);
end;

procedure HkStoreAll(Self, Sender: Pointer); register;
begin
  if OldStorage_ActiveMode <> 2 then Exit;
  TFnClick(gOrigStoreAll)(Self, Sender);
end;

function OldStorage_Install: Boolean;
begin
  if gInstalled then Exit(True);
  ScriptFns_AddRegistrar(@RegisterFns);
  if GeSymsOk(['TShip.TrainSkill', 'TShip.CanTrainSkill',
    'SF_ShipSkill', 'F_Player']) then
  begin
    gPlayerFn := GeSym('F_Player');
    gSkillsInstalled := SolHookEntryAuto(Api, 'OldCampaigns.Skills.Train', GE_OWNER,
      GeSym('TShip.TrainSkill'), '', @HkTrainSkill, @gOrigTrainSkill) = GH_OK;
    gSkillsInstalled := (SolHookEntryAuto(Api, 'OldCampaigns.Skills.CanTrain', GE_OWNER,
      GeSym('TShip.CanTrainSkill'), '', @HkCanTrainSkill, @gOrigCanTrainSkill) = GH_OK) and gSkillsInstalled;
    gSkillsInstalled := (SolHookEntryAuto(Api, 'OldCampaigns.Skills.ScriptSet', GE_OWNER,
      GeSym('SF_ShipSkill'), '', @HkShipSkillBuiltin, @gOrigShipSkill) = GH_OK) and gSkillsInstalled;
  end;
  if GeSymsOk(['OldCampaigns.PilotSkillEffects',
    'OldCampaigns.TradingSkillSalePercent',
    'OldCampaigns.LeadershipExperiencePercent']) then
  begin
    gEffectsPtr := GeSym('OldCampaigns.PilotSkillEffects');
    gSalePtr := GeSym('OldCampaigns.TradingSkillSalePercent');
    gLeadershipPtr := GeSym('OldCampaigns.LeadershipExperiencePercent');
  end;
  if GeSymsOk(['TfShip2.ShowShipPropertyInfo', 'TLabelGI.GetText',
    'TLabelGI.SetText']) then
  begin
    gGetText := Pointer(GeSym('TLabelGI.GetText'));
    SolHookEntryAuto(Api, 'OldCampaigns.Skills.Tooltip', GE_OWNER,
      GeSym('TfShip2.ShowShipPropertyInfo'), '', @HkSkillTooltip, @gOrigTooltip);
  end;
  Result := GeSymsOk(['TfShip2.CanUseLocalStorage','TfShip2.StorageItemMouseUp',
    'TfShip2.StorageToShipClicked','TfShip2.ShipToStorageClicked',
    'TfShip2.RefreshShipView','TfShip2.RefreshActionPanels',
    'TfShip2.SpecialSlot2Clicked','TfShip2.OpenSpecialSlot2',
    'TfShip2.CloseSpecialSlot2','TLabelGI.SetText',
    'TObjectGI.FindByNameRecursive','P_Galaxy']);
  if not Result then Exit;
  gGalaxyCell := GeSym('P_Galaxy');
  gOrigCanUse := Pointer(GeSym('TfShip2.CanUseLocalStorage'));
  gSetText := Pointer(GeSym('TLabelGI.SetText'));
  Result := SolHookEntryAuto(Api, 'OldCampaigns.Storage.Mouse', GE_OWNER,
    GeSym('TfShip2.StorageItemMouseUp'), '', @HkMouse, @gOrigMouse) = GH_OK;
  Result := (SolHookEntryAuto(Api, 'OldCampaigns.Storage.RetrieveAll', GE_OWNER,
    GeSym('TfShip2.StorageToShipClicked'), '', @HkRetrieveAll, @gOrigRetrieveAll) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'OldCampaigns.Storage.StoreAll', GE_OWNER,
    GeSym('TfShip2.ShipToStorageClicked'), '', @HkStoreAll, @gOrigStoreAll) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'OldCampaigns.Storage.Refresh', GE_OWNER,
    GeSym('TfShip2.RefreshShipView'), '', @HkRefresh, @gOrigRefresh) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'OldCampaigns.Storage.Action', GE_OWNER,
    GeSym('TfShip2.RefreshActionPanels'), '', @HkAction, @gOrigAction) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'OldCampaigns.Storage.OpenSlot2', GE_OWNER,
    GeSym('TfShip2.OpenSpecialSlot2'), '', @HkOpenSlot2, @gOrigOpenSlot2) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'OldCampaigns.Storage.CloseSlot2', GE_OWNER,
    GeSym('TfShip2.CloseSpecialSlot2'), '', @HkCloseSlot2, @gOrigCloseSlot2) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'OldCampaigns.Storage.Slot2', GE_OWNER,
    GeSym('TfShip2.SpecialSlot2Clicked'), '', @HkSlot2, @gOrigSlot2) = GH_OK) and Result;
  gInstalled := Result;
end;
end.
