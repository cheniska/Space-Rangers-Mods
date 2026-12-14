unit artefact_highlights;
{$mode objfpc}{$H+}
{$B-}

interface

function ArtefactHighlights_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function ArtefactHighlights_TestFrames: LongInt;
{$ENDIF}

implementation

uses SysUtils, Classes, sol_engine, sol_lang, ship_view_refresh, gi_tree,
  panel_tree, artefact_highlight_rules, artefact_highlight_config;

const
  FormRootOffset = $1C;      { TMessageLoopGI.RootUiObject }
  SelectedKindOffset = $34C; { TfShip2.SelectedHoldKind }
  SelectedItemOffset = $35C; { TfShip2.SelectedHoldItem }
  RepairHighlightOffset = $490; { TfShip2.HighlightRepairableEquipment }
  HoldEquipment = 2;
  HoldArtefact = 3;

  ItemTypeOffset = $0C;
  ItemOwnerOffset = $1C;
  EquipmentKeyOffset = $38;
  EquipmentFactionOffset = $3C;
  EquipmentBrokenOffset = $48;
  EquipmentModuleOffset = $50;
  EquipmentSeriesOffset = $5C;
  EquipmentLevelOffset = $60;
  HullLevelOffset = $64;

  FirstArtefact = 8;
  LastArtefact = 41;
  HullType = 42;
  LastWeapon = 68;
  ArtefactSlotKind = 8;

  SlotKind: array[TEquipmentKind, 0..1] of Byte =
    ((42, 0), (43, 0), (44, 1), (45, 2), (46, 3), (47, 4), (48, 5), (49, 6), (50, 7));
  SlotName: array[TEquipmentKind] of WideString =
    ('Hull', 'FuelTanks', 'Engine', 'Radar', 'Scaner', 'RepairRobot', 'CargoHook', 'DefGenerator', 'Weapon');

type
  TGetHull = function(Ship: Pointer): Pointer; register;
  TGetPlayer = function: Pointer; register;
  TCountSlots = function(Ship: Pointer; Kind: Byte): LongInt; register;
  TFindEquipped = function(Ship: Pointer; ItemType: Byte; Slot: LongInt): Pointer; register;
  TIsUsable = function(Ship, Item: Pointer): Boolean; register;
  TGetWeaponFlags = function(Item: Pointer): Cardinal; register;
  TFindControl = function(Form, Name: Pointer): Pointer; register;

  TFrameChange = record
    GreenName, BaseName: WideString;
    Green, Base: Pointer; { identity only; resolve again before touching a control }
  end;

var
  PlayerHoldShip: PPointer;
  ShipHull: TGetHull;
  Player: TGetPlayer;
  CountSlots: TCountSlots;
  FindEquipped: TFindEquipped;
  IsUsable: TIsUsable;
  WeaponFlags: TGetWeaponFlags;
  FindControl: TFindControl;
  Groups: TStringList;
  CachedLang: Pointer;
  Reloaded, ActiveRules, NeedsWeaponFlags, Installed: Boolean;
  SavedForm, SavedRoot: Pointer;
  Changes: array[0..MaxArtefactSlots + EquipmentPositions - 1] of TFrameChange;
  ChangeCount: LongInt;

function FormRoot(Form: Pointer): Pointer;
begin
  Result := PPointer(PtrUInt(Form) + FormRootOffset)^;
end;

function Control(Form: Pointer; const Name: WideString): Pointer;
begin
  Result := FindControl(Form, Pointer(Name));
end;

function IsActive(Obj: Pointer): Boolean;
begin
  Result := (Obj <> nil) and GiActive(Obj);
end;

function EquipmentKind(ItemType: Byte; out Kind: TEquipmentKind): Boolean;
begin
  Result := (ItemType >= HullType) and (ItemType <= LastWeapon);
  if not Result then Exit;
  if ItemType >= SlotKind[ekWeapon, 0] then Kind := ekWeapon
  else Kind := TEquipmentKind(ItemType - HullType);
end;

function ReadItem(Item: Pointer; IsArtefact: Boolean): TItemFacts;
var Kind: TEquipmentKind;
begin
  Result := Default(TItemFacts);
  if Item = nil then Exit;
  Result.ItemType := PByte(PtrUInt(Item) + ItemTypeOffset)^;
  if IsArtefact then
  begin
    if (Result.ItemType < FirstArtefact) or (Result.ItemType > LastArtefact) then Exit;
  end
  else if not EquipmentKind(Result.ItemType, Kind) then Exit;

  Result.Present := True;
  Result.Owner := PByte(PtrUInt(Item) + ItemOwnerOffset)^;
  Result.Series := PByte(PtrUInt(Item) + EquipmentSeriesOffset)^;
  Result.Broken := PByte(PtrUInt(Item) + EquipmentBrokenOffset)^ <> 0;
  Result.HasModule := PLongInt(PtrUInt(Item) + EquipmentModuleOffset)^ <> 0;
  Result.Key := PWideChar(PPointer(PtrUInt(Item) + EquipmentKeyOffset)^);
  Result.Faction := PWideChar(PPointer(PtrUInt(Item) + EquipmentFactionOffset)^);
  if IsArtefact then Exit;
  if Kind = ekHull then Result.Level := PByte(PtrUInt(Item) + HullLevelOffset)^
  else Result.Level := PByte(PtrUInt(Item) + EquipmentLevelOffset)^;
  if (Kind = ekWeapon) and NeedsWeaponFlags then Result.Flags := WeaponFlags(Item);
end;

function GroupFor(const Artefact: TItemFacts): THighlightGroup;
var Index: LongInt; Key: WideString;
begin
  Result := nil;
  if not Artefact.Present then Exit;
  if Artefact.ItemType <= 9 then Key := Artefact.Key
  else Key := StockArtefactKey(Artefact.ItemType);
  if Key = '' then Exit;
  Index := Groups.IndexOf(UTF8Encode(Key));
  if Index >= 0 then Result := THighlightGroup(Groups.Objects[Index]);
end;

procedure ReadEquipment(Ship: Pointer; out Equipment: TEquipmentSlots);
var Kind: TEquipmentKind; Index, Slot, Limit, Count: LongInt; Item: Pointer;
begin
  Index := 0;
  for Kind := Low(Kind) to High(Kind) do
  begin
    Limit := 1;
    if Kind = ekWeapon then Limit := 5;
    if Kind = ekHull then Count := 1
    else Count := CountSlots(Ship, SlotKind[Kind, 1]);
    for Slot := 0 to Limit - 1 do
    begin
      Item := nil;
      if Slot < Count then
      begin
        if Kind = ekHull then Item := ShipHull(Ship)
        else Item := FindEquipped(Ship, SlotKind[Kind, 0], Slot);
      end;
      Equipment[Index].Available := Slot < Count;
      Equipment[Index].Kind := Kind;
      Equipment[Index].Item := ReadItem(Item, False);
      Equipment[Index].Usable := Equipment[Index].Item.Present and
        ((Kind = ekHull) or IsUsable(Ship, Item));
      Inc(Index);
    end;
  end;
end;

procedure ClearChanges(Form: Pointer);
var I: LongInt; Green, Base: Pointer;
begin
  if ChangeCount = 0 then Exit;
  if (Form = SavedForm) and (FormRoot(Form) = SavedRoot) then
    for I := ChangeCount - 1 downto 0 do
    begin
      Green := Control(Form, Changes[I].GreenName);
      if (Green = Changes[I].Green) and IsActive(Green) then ObjSetActive(Green, False);
      if Changes[I].Base <> nil then
      begin
        Base := Control(Form, Changes[I].BaseName);
        if (Base = Changes[I].Base) and not IsActive(Base) then ObjSetActive(Base, True);
      end;
    end;
  for I := 0 to ChangeCount - 1 do Changes[I] := Default(TFrameChange);
  ChangeCount := 0;
end;

procedure SetGreen(Form: Pointer; const GreenName, BaseName: WideString);
var Green, Base: Pointer;
begin
  if ChangeCount = Length(Changes) then Exit;
  Green := Control(Form, GreenName);
  if (Green = nil) or IsActive(Green) then Exit;
  Base := nil;
  if BaseName <> '' then
  begin
    Base := Control(Form, BaseName);
    if not IsActive(Base) then Exit;
  end;
  Changes[ChangeCount].GreenName := GreenName;
  Changes[ChangeCount].BaseName := BaseName;
  Changes[ChangeCount].Green := Green;
  Changes[ChangeCount].Base := Base;
  Inc(ChangeCount);
  if Base <> nil then ObjSetActive(Base, False);
  ObjSetActive(Green, True);
end;

procedure ApplyEquipmentFrames(Form: Pointer; const Equipment: TEquipmentSlots;
  PassiveTargets, ApplyTargets: Cardinal);
var Index, WeaponIndex: LongInt; Prefix: WideString; Bit: Cardinal; Repair: Boolean;
begin
  WeaponIndex := 0;
  Repair := PByte(PtrUInt(Form) + RepairHighlightOffset)^ <> 0;
  for Index := Low(Equipment) to High(Equipment) do
  begin
    Bit := Cardinal(1) shl Index;
    if ((PassiveTargets or ApplyTargets) and Bit <> 0) and Equipment[Index].Usable then
    begin
      if Equipment[Index].Kind = ekHull then
      begin
        if IsActive(Control(Form, 'HullA')) then
        begin
          if not Repair and (ApplyTargets and Bit <> 0) then SetGreen(Form, 'HullEx', 'HullA');
        end
        else if PassiveTargets and Bit <> 0 then SetGreen(Form, 'HullEx', '');
      end
      else
      begin
        Prefix := 'S_' + SlotName[Equipment[Index].Kind] + '_';
        if Equipment[Index].Kind = ekWeapon then Prefix := Prefix + GeIntToWS(WeaponIndex)
        else Prefix := Prefix + '0';
        if IsActive(Control(Form, Prefix + 'a')) then
        begin
          if not Repair and (ApplyTargets and Bit <> 0) then SetGreen(Form, Prefix + 'Ex', Prefix + 'a');
        end
        else if PassiveTargets and Bit <> 0 then SetGreen(Form, Prefix + 'Ex', Prefix + 'n');
      end;
    end;
    if Equipment[Index].Kind = ekWeapon then Inc(WeaponIndex);
  end;
end;

procedure UpdateFrames(Form: Pointer);
var Ship, HeldPointer: Pointer; HeldType: LongInt; HeldKind: TEquipmentKind;
    Held, NoItem: TItemFacts; Arts: TArtefactSlots; Equipment: TEquipmentSlots;
    HeldGroup, Group: THighlightGroup; ArtGroups: array[0..MaxArtefactSlots - 1] of THighlightGroup;
    I, J, Count: LongInt; AnyMatch, CanPreview, IsPlayerShip: Boolean; Prefix: WideString;
    Root: Pointer; PassiveTargets, ApplyTargets, Targets: Cardinal;
begin
  Root := FormRoot(Form);
  Ship := PlayerHoldShip^;
  if (Root = nil) or (Ship = nil) then Exit;
  SavedForm := Form;
  SavedRoot := Root;

  HeldPointer := PPointer(PtrUInt(Form) + SelectedItemOffset)^;
  HeldType := PLongInt(PtrUInt(Form) + SelectedKindOffset)^;
  Held := Default(TItemFacts);
  if HeldType = HoldArtefact then Held := ReadItem(HeldPointer, True)
  else if HeldType = HoldEquipment then Held := ReadItem(HeldPointer, False);
  HeldGroup := nil;
  if HeldType = HoldArtefact then HeldGroup := GroupFor(Held);
  CanPreview := (HeldType = HoldEquipment) and Held.Present and EquipmentKind(Held.ItemType, HeldKind);

  Count := CountSlots(Ship, ArtefactSlotKind);
  if (Count < 0) or (Count > MaxArtefactSlots) then Exit;
  SetLength(Arts, Count);
  AnyMatch := HeldGroup <> nil;
  for I := 0 to Count - 1 do
  begin
    Arts[I] := ReadItem(FindEquipped(Ship, FirstArtefact, I), True);
    ArtGroups[I] := GroupFor(Arts[I]);
    AnyMatch := AnyMatch or (ArtGroups[I] <> nil);
  end;
  if not AnyMatch then Exit;

  ReadEquipment(Ship, Equipment);
  IsPlayerShip := Assigned(Player) and (Ship = Player());
  NoItem := Default(TItemFacts);
  if HeldGroup <> nil then
  begin
    PassiveTargets := 0;
    ApplyTargets := 0;
    for J := 0 to High(HeldGroup.Rules) do
    begin
      if HeldGroup.Rules[J].PlayerOnly and not IsPlayerShip then Continue;
      Targets := EvaluateRule(HeldGroup.Rules[J], Held, -1, Equipment, Arts, -1, NoItem);
      if HeldGroup.Rules[J].Mode = hmApply then ApplyTargets := ApplyTargets or Targets
      else PassiveTargets := PassiveTargets or Targets;
    end;
    ApplyEquipmentFrames(Form, Equipment, PassiveTargets, ApplyTargets);
  end;

  for I := 0 to Count - 1 do
  begin
    Group := ArtGroups[I];
    if (Group = nil) or Arts[I].Broken then Continue;
    for J := 0 to High(Group.Rules) do
    begin
      if Group.Rules[J].Mode <> hmEquipped then Continue;
      if Group.Rules[J].PlayerOnly and not IsPlayerShip then Continue;
      if (EvaluateRule(Group.Rules[J], Arts[I], I, Equipment, Arts, -1, NoItem) = 0) and
        (not CanPreview or not LightsWithHeldEquipment(Group.Rules[J], Arts[I], I, Equipment, Arts, HeldKind, Held)) then Continue;
      Prefix := 'Art' + GeIntToWS(I);
      if not IsActive(Control(Form, Prefix + 'a')) then SetGreen(Form, Prefix + 'Ex', Prefix + 'n');
      Break;
    end;
  end;
end;

procedure InvalidateConfig(Arg1, Arg2: PtrUInt); cdecl;
begin
  Reloaded := True;
end;

procedure BeforeRefresh(Form, Depth: PtrUInt); cdecl;
begin
  if Installed and (Depth = 1) and (Form <> 0) then ClearChanges(Pointer(Form));
end;

procedure AfterRefresh(Form, Depth: PtrUInt); cdecl;
var Root: Pointer;
begin
  if not Installed or (Depth <> 1) or (Form = 0) then Exit;
  Root := LangRoot;
  if Reloaded or (Root <> CachedLang) then
  begin
    Reloaded := False;
    CachedLang := Root;
    ActiveRules := LoadArtefactHighlights(Groups, NeedsWeaponFlags);
    if NeedsWeaponFlags and not Assigned(WeaponFlags) then
    begin
      ActiveRules := False;
      GeLog('[ArtefactHighlights] weapon flags unavailable on this build');
    end;
  end;
  if ActiveRules then UpdateFrames(Pointer(Form));
end;

function ArtefactHighlights_Install: Boolean;
begin
  Result := False;
  if not ShipViewRefresh_Available or not GeSymsOk(['G_PlayerHoldShip', 'F_TShip_GetHull', 'F_TShip_GetSlotCount',
    'TShip.FindEquippedItemInSlot', 'F_TShip_IsEquipmentUsable',
    'TMessageLoopGI.FindControlByPath', 'TBlockParEC.FindBlockByPath',
    'TBlockParEC.GetBlockCount', 'TBlockParEC.GetBlockByIndex', 'TBlockParEC.GetBlockNameByIndex']) then Exit;
  PlayerHoldShip := PPointer(GeSym('G_PlayerHoldShip'));
  ShipHull := TGetHull(Pointer(GeSym('F_TShip_GetHull')));
  Player := TGetPlayer(Pointer(GeSym('F_Player')));
  CountSlots := TCountSlots(Pointer(GeSym('F_TShip_GetSlotCount')));
  FindEquipped := TFindEquipped(Pointer(GeSym('TShip.FindEquippedItemInSlot')));
  IsUsable := TIsUsable(Pointer(GeSym('F_TShip_IsEquipmentUsable')));
  FindControl := TFindControl(Pointer(GeSym('TMessageLoopGI.FindControlByPath')));
  WeaponFlags := TGetWeaponFlags(Pointer(GeSym('TWeapon.GetDamageFlags')));
  if not GeOn(EV_SHIP_VIEW_BEFORE_REFRESH, @BeforeRefresh) or
     not GeOn(EV_SHIP_VIEW_REFRESHED, @AfterRefresh) or
     not GeOn(EV_LANG_RELOADED, @InvalidateConfig) then Exit;
  Groups := TStringList.Create;
  Groups.OwnsObjects := True;
  Groups.CaseSensitive := True;
  Groups.Sorted := True;
  Reloaded := True;
  Installed := True;
  Result := True;
end;

{$IFDEF GE_TESTHOOKS}
var
  TestNormal, TestGreen, TestBlue: array[0..GI_OFS_ACTIVE] of Byte;

function TestFindControl(Form, Name: Pointer): Pointer; register;
begin
  case WideString(PWideChar(Name)) of
    'S_Engine_0n': Result := @TestNormal;
    'S_Engine_0Ex', 'HullEx': Result := @TestGreen;
    'HullA': Result := @TestBlue;
    else Result := nil;
  end;
end;

procedure TestSetActive(Obj: Pointer; Active: Byte); register;
begin
  PByte(PtrUInt(Obj) + GI_OFS_ACTIVE)^ := Active;
end;

function ArtefactHighlights_TestFrames: LongInt;
var Form: array[0..RepairHighlightOffset] of Byte;
    Vmt: array[0..$28 div SizeOf(Pointer)] of Pointer;
    OldFind: TFindControl; OldForm, OldRoot: Pointer; Slots: TEquipmentSlots;
begin
  if ChangeCount <> 0 then Exit(1);
  FillChar(Form, SizeOf(Form), 0);
  FillChar(Vmt, SizeOf(Vmt), 0);
  Vmt[High(Vmt)] := @TestSetActive;
  PPointer(@TestNormal)^ := @Vmt;
  PPointer(@TestGreen)^ := @Vmt;
  PPointer(@TestBlue)^ := @Vmt;
  OldFind := FindControl;
  OldForm := SavedForm;
  OldRoot := SavedRoot;
  FindControl := @TestFindControl;
  SavedForm := @Form;
  SavedRoot := @Form;
  PPointer(@Form[FormRootOffset])^ := SavedRoot;
  try
    TestNormal[GI_OFS_ACTIVE] := 1;
    TestGreen[GI_OFS_ACTIVE] := 0;
    SetGreen(@Form, 'S_Engine_0Ex', 'S_Engine_0n');
    if GiActive(@TestNormal) or not GiActive(@TestGreen) then Exit(2);
    ClearChanges(@Form);
    if not GiActive(@TestNormal) or GiActive(@TestGreen) then Exit(3);

    TestGreen[GI_OFS_ACTIVE] := 1;
    SetGreen(@Form, 'S_Engine_0Ex', 'S_Engine_0n');
    ClearChanges(@Form);
    if not GiActive(@TestGreen) then Exit(4);
    TestGreen[GI_OFS_ACTIVE] := 0;

    Slots := Default(TEquipmentSlots);
    Slots[0].Usable := True;
    TestBlue[GI_OFS_ACTIVE] := 1;
    ApplyEquipmentFrames(@Form, Slots, 1, 0);
    if not GiActive(@TestBlue) or GiActive(@TestGreen) then Exit(5);
    Form[RepairHighlightOffset] := 1;
    ApplyEquipmentFrames(@Form, Slots, 0, 1);
    if not GiActive(@TestBlue) or GiActive(@TestGreen) then Exit(6);
    Form[RepairHighlightOffset] := 0;
    ApplyEquipmentFrames(@Form, Slots, 0, 1);
    if GiActive(@TestBlue) or not GiActive(@TestGreen) then Exit(7);
    ClearChanges(@Form);
    if not GiActive(@TestBlue) or GiActive(@TestGreen) then Exit(8);

    SetGreen(@Form, 'HullEx', 'HullA');
    PPointer(@Form[FormRootOffset])^ := @TestBlue;
    ClearChanges(@Form);
    if GiActive(@TestBlue) or not GiActive(@TestGreen) then Exit(9);
    Result := 0;
  finally
    ClearChanges(@Form);
    FindControl := OldFind;
    SavedForm := OldForm;
    SavedRoot := OldRoot;
  end;
end;
{$ENDIF}

finalization
  Groups.Free;
end.
