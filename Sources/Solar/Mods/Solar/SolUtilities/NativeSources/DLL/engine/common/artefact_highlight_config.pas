unit artefact_highlight_config;
{$mode objfpc}{$H+}

interface

uses Classes, artefact_highlight_rules;

type
  THighlightGroup = class
    Rules: array of THighlightRule;
  end;

function LoadArtefactHighlights(Groups: TStringList; out NeedsWeaponFlags: Boolean): Boolean;
function StockArtefactKey(ItemType: Byte): WideString;

implementation

uses SysUtils, sol_lang, sol_engine;

const
  ConfigPath = 'DLLSettings.ArtefactHighlights';
  EnablePath = 'DLLSettings.ArtefactHighlightsEnabled';
  MaxRules = 512;
  MaxClauses = 16;

function StockArtefactKey(ItemType: Byte): WideString;
begin
  Result := '#' + GeIntToWS(ItemType);
end;

function TextAt(Block: Pointer; const Name: WideString): WideString;
begin
  Result := PWideChar(BlkGetStr(Block, Name));
end;

function RuleAvailable(Block: Pointer): Boolean;
var RequiredBlock: WideString;
begin
  RequiredBlock := TextAt(Block, 'RequireLangBlock');
  Result := (RequiredBlock = '') or (LangBlock(RequiredBlock) <> nil);
end;

function ReadInt(Block: Pointer; const Name: WideString; Lo, Hi, Fallback: LongInt;
  out Value: LongInt): Boolean;
var Raw: WideString;
begin
  Raw := TextAt(Block, Name);
  if Raw = '' then begin Value := Fallback; Exit(True); end;
  Result := TryStrToInt(AnsiString(Raw), Value) and (Value >= Lo) and (Value <= Hi);
end;

function ReadFlag(Block: Pointer; const Name: WideString; out Value: Boolean): Boolean;
var Number: LongInt;
begin
  Result := ReadInt(Block, Name, 0, 1, 0, Number);
  Value := Result and (Number = 1);
end;

function ReadMask(Block: Pointer; const Name: WideString; out Value: Cardinal): Boolean;
var Raw: WideString; Number: QWord;
begin
  Raw := TextAt(Block, Name);
  Value := 0;
  if Raw = '' then Exit(True);
  Result := TryStrToQWord(AnsiString(Raw), Number) and (Number <= High(Cardinal));
  if Result then Value := Cardinal(Number);
end;

function ReadFilter(Block: Pointer; out Filter: TItemFilter): Boolean;
var EmptyFaction, NonEmptyFaction: Boolean;
begin
  Filter := EmptyFilter;
  Filter.Key := TextAt(Block, 'Item');
  Filter.Faction := TextAt(Block, 'Faction');
  Result := False;
  if not ReadFlag(Block, 'EmptyFaction', EmptyFaction) or
    not ReadFlag(Block, 'NonEmptyFaction', NonEmptyFaction) then Exit;
  if (EmptyFaction and NonEmptyFaction) or
    ((EmptyFaction or NonEmptyFaction) and (Filter.Faction <> '')) then Exit;
  if Filter.Faction <> '' then Filter.FactionMatch := fmExact
  else if EmptyFaction then Filter.FactionMatch := fmEmpty
  else if NonEmptyFaction then Filter.FactionMatch := fmNonEmpty;
  if not ReadInt(Block, 'ItemType', 0, 255, -1, Filter.ItemType) or
     not ReadInt(Block, 'Owner', 0, 255, -1, Filter.Owner) or
     not ParseSeriesFilter(TextAt(Block, 'Series'), Filter.Series) or
     not ReadInt(Block, 'MinLevel', 0, 255, -1, Filter.MinLevel) or
     not ReadInt(Block, 'MaxLevel', 0, 255, -1, Filter.MaxLevel) or
     not ReadInt(Block, 'ModulePresent', 0, 1, -1, Filter.ModulePresent) or
     not ReadFlag(Block, 'AllowBroken', Filter.AllowBroken) or
     not ReadFlag(Block, 'SameSeries', Filter.SameSeries) or
     not ReadMask(Block, 'RequireFlags', Filter.RequiredFlags) or
     not ReadMask(Block, 'ForbidFlags', Filter.ForbiddenFlags) then Exit;
  Result := ((Filter.MaxLevel < 0) or (Filter.MinLevel <= Filter.MaxLevel)) and
    (Filter.RequiredFlags and Filter.ForbiddenFlags = 0);
end;

function ReadRule(Block: Pointer; const DefinitionKey: WideString; DefinitionType: LongInt;
  out Rule: THighlightRule; out Key: WideString; out NeedsWeaponFlags: Boolean): Boolean;
var Equip, Arts, Entry: Pointer; Count, I: LongInt; Mode: WideString;
    HasHighlight: Boolean;
begin
  Result := False;
  NeedsWeaponFlags := False;
  Rule := Default(THighlightRule);
  Mode := TextAt(Block, 'Mode');
  if (Mode = '') or (Mode = 'Equipped') then Rule.Mode := hmEquipped
  else if Mode = 'Apply' then Rule.Mode := hmApply
  else Exit;
  if not ReadFlag(Block, 'PlayerOnly', Rule.PlayerOnly) then Exit;
  if not ReadFilter(Block, Rule.Source) then Exit;
  if DefinitionKey <> '' then
  begin
    if (Rule.Source.Key <> '') or (Rule.Source.ItemType <> -1) then Exit;
    if DefinitionType < 0 then Rule.Source.Key := DefinitionKey
    else Rule.Source.ItemType := DefinitionType;
  end;
  if (Rule.Source.RequiredFlags <> 0) or (Rule.Source.ForbiddenFlags <> 0) or
     (Rule.Source.MinLevel >= 0) or (Rule.Source.MaxLevel >= 0) or Rule.Source.SameSeries then Exit;
  if Rule.Source.Key <> '' then
  begin
    if (Rule.Source.Key[1] = '#') or ((Rule.Source.ItemType <> -1) and
      (Rule.Source.ItemType <> 8) and (Rule.Source.ItemType <> 9)) then Exit;
    Key := Rule.Source.Key;
  end
  else
  begin
    if (Rule.Source.ItemType < 10) or (Rule.Source.ItemType > 41) then Exit;
    Key := StockArtefactKey(Rule.Source.ItemType);
  end;

  Equip := nil;
  Arts := nil;
  for I := 0 to BlkCount(Block) - 1 do
  begin
    Mode := BlkChildName(Block, I);
    if (Mode = 'Equipment') and (Equip = nil) then Equip := BlkChild(Block, I)
    else if (Mode = 'Companions') and (Arts = nil) then Arts := BlkChild(Block, I)
    else Exit;
  end;
  Count := BlkCount(Equip);
  if (Count < 1) or (Count > MaxClauses) then Exit;
  SetLength(Rule.Equipment, Count);
  HasHighlight := False;
  for I := 0 to Count - 1 do
  begin
    Entry := BlkChild(Equip, I);
    with Rule.Equipment[I] do
    begin
      if not FindEquipmentKind(TextAt(Entry, 'Slot'), Kind) or not ReadFilter(Entry, Filter) or
        not ReadFlag(Entry, 'Highlight', Highlight) then Exit;
      if (Filter.RequiredFlags <> 0) or (Filter.ForbiddenFlags <> 0) then
      begin
        if Kind <> ekWeapon then Exit;
        NeedsWeaponFlags := True;
      end;
      HasHighlight := HasHighlight or Highlight;
    end;
  end;
  if not HasHighlight then Exit;

  if Arts <> nil then
  begin
    Count := BlkCount(Arts);
    if Count > MaxClauses then Exit;
    SetLength(Rule.Companions, Count);
    for I := 0 to Count - 1 do
    begin
      Entry := BlkChild(Arts, I);
      with Rule.Companions[I] do
      begin
        if not ReadFilter(Entry, Filter) or not ReadFlag(Entry, 'FirstMatch', FirstMatch) then Exit;
        if ((Filter.Key = '') and (Filter.ItemType < 10)) or (Filter.ItemType > 41) or
          (Filter.RequiredFlags <> 0) or (Filter.ForbiddenFlags <> 0) or
          (Filter.MinLevel >= 0) or (Filter.MaxLevel >= 0) then Exit;
      end;
    end;
  end;
  Result := True;
end;

procedure AddRule(Groups: TStringList; const Key: WideString; const Rule: THighlightRule);
var Index: LongInt; EncodedKey: UTF8String; Group: THighlightGroup;
begin
  EncodedKey := UTF8Encode(Key);
  Index := Groups.IndexOf(EncodedKey);
  if Index < 0 then
  begin
    Group := THighlightGroup.Create;
    Groups.AddObject(EncodedKey, Group);
  end
  else Group := THighlightGroup(Groups.Objects[Index]);
  Index := Length(Group.Rules);
  SetLength(Group.Rules, Index + 1);
  Group.Rules[Index] := Rule;
end;

function LoadStructured(Groups: TStringList; var Count: LongInt;
  var NeedsWeaponFlags: Boolean): Boolean;
var Providers, Provider, Entry: Pointer; I, J: LongInt; Flags: Boolean;
    Key: WideString; Rule: THighlightRule;
begin
  Providers := LangBlock(ConfigPath + '.Rules');
  for I := 0 to BlkCount(Providers) - 1 do
  begin
    Provider := BlkChild(Providers, I);
    for J := 0 to BlkCount(Provider) - 1 do
    begin
      Entry := BlkChild(Provider, J);
      if not RuleAvailable(Entry) then Continue;
      Inc(Count);
      if Count > MaxRules then Exit(False);
      if not ReadRule(Entry, '', -1, Rule, Key, Flags) then
      begin
        GeLog('[ArtefactHighlights] invalid rule ' + AnsiString(BlkChildName(Providers, I)) +
          '.' + AnsiString(BlkChildName(Provider, J)));
        Continue;
      end;
      AddRule(Groups, Key, Rule);
      NeedsWeaponFlags := NeedsWeaponFlags or Flags;
    end;
  end;
  Result := True;
end;

function LoadBonusFields(Block: Pointer; const Key, Location: WideString; StockType: LongInt;
  Groups: TStringList; var Count: LongInt; var NeedsWeaponFlags: Boolean): Boolean;
var Types, Owners, ModeText, GroupKey: WideString; Mode: THighlightMode; Parsed: THighlightRules;
    EmptyFaction, PlayerOnly, Flags: Boolean; I: LongInt; Rule: THighlightRule;
begin
  Result := True;
  if not RuleAvailable(Block) then Exit;
  if (Location <> '') and (BlkCount(Block) > 0) then
  begin
    Inc(Count);
    if Count > MaxRules then Exit(False);
    if ReadRule(Block, Key, StockType, Rule, GroupKey, Flags) then
    begin
      AddRule(Groups, GroupKey, Rule);
      NeedsWeaponFlags := NeedsWeaponFlags or Flags;
    end
    else GeLog('[ArtefactHighlights] invalid rule ' + AnsiString(Key + Location));
    Exit;
  end;
  Types := TextAt(Block, 'BonusType');
  Owners := TextAt(Block, 'BonusOwner');
  if (Types = '') and (Owners = '') and (Location = '') then Exit;
  ModeText := TextAt(Block, 'BonusMode');
  Mode := hmEquipped;
  if ModeText = 'Apply' then Mode := hmApply;
  if ((ModeText <> '') and (ModeText <> 'Equipped') and (ModeText <> 'Apply')) or
    not ReadFlag(Block, 'BonusEmptyFaction', EmptyFaction) or
    not ReadFlag(Block, 'BonusPlayerOnly', PlayerOnly) or
    not ParseArtefactBonuses(Key, Types, Owners, EmptyFaction, PlayerOnly, Mode, Parsed) then
  begin
    GeLog('[ArtefactHighlights] invalid BonusType/BonusOwner for ' + AnsiString(Key + Location));
    Exit;
  end;
  Inc(Count, Length(Parsed));
  if Count > MaxRules then Exit(False);
  GroupKey := Key;
  if StockType >= 0 then GroupKey := StockArtefactKey(StockType);
  for I := 0 to High(Parsed) do
  begin
    if StockType >= 0 then
    begin
      Parsed[I].Source.Key := '';
      Parsed[I].Source.ItemType := StockType;
    end;
    AddRule(Groups, GroupKey, Parsed[I]);
  end;
end;

function LoadArtefactFields(Artefacts: Pointer; Stock: Boolean; Groups: TStringList;
  var Count: LongInt; var NeedsWeaponFlags: Boolean): Boolean;
var Artefact, Bonuses: Pointer; I, J, K, StockType: LongInt; Key: WideString;
begin
  for I := 0 to BlkCount(Artefacts) - 1 do
  begin
    Artefact := BlkChild(Artefacts, I);
    StockType := -1;
    if Stock and (not ReadInt(Artefact, 'BonusItemType', 10, 41, -1, StockType) or
      (StockType < 0)) then Continue;
    Key := BlkChildName(Artefacts, I);
    if not LoadBonusFields(Artefact, Key, '', StockType, Groups, Count, NeedsWeaponFlags) then Exit(False);
    for J := 0 to BlkCount(Artefact) - 1 do
    begin
      if BlkChildName(Artefact, J) <> 'Bonuses' then Continue;
      Bonuses := BlkChild(Artefact, J);
      for K := 0 to BlkCount(Bonuses) - 1 do
        if not LoadBonusFields(BlkChild(Bonuses, K), Key,
          '.Bonuses.' + BlkChildName(Bonuses, K), StockType, Groups, Count, NeedsWeaponFlags) then Exit(False);
    end;
  end;
  Result := True;
end;

function LoadArtefactHighlights(Groups: TStringList; out NeedsWeaponFlags: Boolean): Boolean;
var Enable, Count: LongInt; Structured, Valid: Boolean;
begin
  Result := False;
  NeedsWeaponFlags := False;
  Groups.Clear;
  Enable := LangGetInt(EnablePath, -1);
  Structured := LangGetInt(ConfigPath + '.Version', 0) = 1;
  if (Enable <> 1) and not ((Enable = -1) and Structured and
    (LangGetInt(ConfigPath + '.Enable', 0) = 1)) then Exit;
  Count := 0;
  Valid := not Structured or LoadStructured(Groups, Count, NeedsWeaponFlags);
  if not Valid or not LoadArtefactFields(LangBlock('Artefacts'), True, Groups, Count, NeedsWeaponFlags)
    or not LoadArtefactFields(LangBlock('Artefacts.CustomArtefacts'), False, Groups, Count, NeedsWeaponFlags) then
  begin
    Groups.Clear;
    NeedsWeaponFlags := False;
    GeLog('[ArtefactHighlights] too many configured rules');
    Exit;
  end;
  Result := Groups.Count > 0;
end;

end.
