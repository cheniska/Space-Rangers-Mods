unit artefact_highlight_rules;
{$mode objfpc}{$H+}

interface

const
  MaxArtefactSlots = 128; { native slot index occupies seven bits }
  EquipmentPositions = 13; { hull, seven systems and five weapons }

type
  TEquipmentKind = (ekHull, ekFuelTanks, ekEngine, ekRadar, ekScaner,
    ekRepairRobot, ekCargoHook, ekDefGenerator, ekWeapon);
  TFactionMatch = (fmAny, fmEmpty, fmExact, fmNonEmpty);
  THighlightMode = (hmEquipped, hmApply);
  TDominatorSeries = 0..3;
  TDominatorSeriesSet = set of TDominatorSeries;
  TItemFacts = record
    Present, Broken, HasModule: Boolean;
    ItemType, Owner, Series, Level: Byte;
    Flags: Cardinal;
    Key, Faction: WideString;
  end;
  TItemFilter = record
    Key, Faction: WideString;
    FactionMatch: TFactionMatch;
    ItemType, Owner, MinLevel, MaxLevel, ModulePresent: LongInt;
    Series: TDominatorSeriesSet;
    RequiredFlags, ForbiddenFlags: Cardinal;
    AllowBroken, SameSeries: Boolean;
  end;
  TEquipmentClause = record
    Kind: TEquipmentKind;
    Filter: TItemFilter;
    Highlight: Boolean;
  end;
  TArtefactClause = record
    Filter: TItemFilter;
    FirstMatch: Boolean;
  end;
  THighlightRule = record
    Mode: THighlightMode;
    PlayerOnly: Boolean;
    Source: TItemFilter;
    Equipment: array of TEquipmentClause;
    Companions: array of TArtefactClause;
  end;
  THighlightRules = array of THighlightRule;
  TEquipmentSlot = record
    Available, Usable: Boolean;
    Kind: TEquipmentKind;
    Item: TItemFacts;
  end;
  TEquipmentSlots = array[0..EquipmentPositions - 1] of TEquipmentSlot;
  TArtefactSlots = array of TItemFacts;

function EmptyFilter: TItemFilter;
function FindEquipmentKind(const Name: WideString; out Kind: TEquipmentKind): Boolean;
function ParseSeriesFilter(const Text: WideString; out Series: TDominatorSeriesSet): Boolean;
function ParseArtefactBonuses(const Key, Types, Owners: WideString;
  EmptyFaction, PlayerOnly: Boolean; Mode: THighlightMode; out Rules: THighlightRules): Boolean;
function Matches(const Filter: TItemFilter; const Item: TItemFacts;
  SourceSeries: Byte): Boolean;
function EvaluateRule(const Rule: THighlightRule; const Source: TItemFacts;
  SourceSlot: LongInt; const Equipment: TEquipmentSlots; const Artefacts: TArtefactSlots;
  ReplaceSlot: LongInt; const Replacement: TItemFacts): Cardinal;
function LightsWithHeldEquipment(const Rule: THighlightRule; const Source: TItemFacts;
  SourceSlot: LongInt; const Equipment: TEquipmentSlots; const Artefacts: TArtefactSlots;
  HeldKind: TEquipmentKind; const Held: TItemFacts): Boolean;

implementation

uses SysUtils;

function FindEquipmentKind(const Name: WideString; out Kind: TEquipmentKind): Boolean;
const Names: array[TEquipmentKind] of WideString = ('Hull', 'FuelTanks', 'Engine',
  'Radar', 'Scaner', 'RepairRobot', 'CargoHook', 'DefGenerator', 'Weapon');
var Value: TEquipmentKind;
begin
  for Value := Low(Value) to High(Value) do
    if Name = Names[Value] then
    begin
      Kind := Value;
      Exit(True);
    end;
  Result := False;
end;

function NextListValue(const Text: WideString; var Index: SizeInt): WideString;
var Start: SizeInt;
begin
  Start := Index;
  while (Index <= Length(Text)) and (Text[Index] <> ',') do Inc(Index);
  Result := Trim(Copy(Text, Start, Index - Start));
  Inc(Index);
end;

function FindDominatorSeries(const Name: WideString; out Series: TDominatorSeries): Boolean;
const Names: array[0..2] of WideString = ('Blazer', 'Keller', 'Terron');
var Value: TDominatorSeries;
begin
  for Value := Low(Names) to High(Names) do
    if Name = Names[Value] then
    begin
      Series := Value;
      Exit(True);
    end;
  Result := False;
end;

function ParseSeriesFilter(const Text: WideString; out Series: TDominatorSeriesSet): Boolean;
var Index: SizeInt; Token: WideString; Value: TDominatorSeries; Number: LongInt;
begin
  Series := [];
  if Text = '' then Exit(True);
  Index := 1;
  repeat
    Token := NextListValue(Text, Index);
    if not FindDominatorSeries(Token, Value) then
    begin
      if not TryStrToInt(AnsiString(Token), Number) or
        (Number < Low(TDominatorSeries)) or (Number > High(TDominatorSeries)) then Exit(False);
      Value := Number;
    end;
    Include(Series, Value);
  until Index > Length(Text) + 1;
  Result := True;
end;

function ReadBonusOwner(const Text: WideString; EmptyFaction: Boolean; out Filter: TItemFilter): Boolean;
const DominatorOwner = 5;
var I, Start: SizeInt; Numeric: Boolean; Series: TDominatorSeries;
begin
  Filter := EmptyFilter;
  Result := False;
  if Text = '' then Exit;
  if FindDominatorSeries(Text, Series) then
  begin
    Filter.Owner := DominatorOwner;
    Filter.Series := [Series];
    if EmptyFaction then Filter.FactionMatch := fmEmpty;
    Exit(True);
  end;
  Start := 1;
  if (Text[1] = '+') or (Text[1] = '-') then Start := 2;
  Numeric := Start <= Length(Text);
  for I := Start to Length(Text) do
    if (Text[I] < '0') or (Text[I] > '9') then begin Numeric := False; Break; end;
  if Numeric then
  begin
    if (Start <> 1) or not TryStrToInt(AnsiString(Text), Filter.Owner) or
      (Filter.Owner < 0) or (Filter.Owner > 7) then Exit;
    if EmptyFaction then Filter.FactionMatch := fmEmpty;
  end;
  if not Numeric then
  begin
    if EmptyFaction then Exit;
    Filter.FactionMatch := fmExact;
    Filter.Faction := Text;
  end;
  Result := True;
end;

function ParseArtefactBonuses(const Key, Types, Owners: WideString;
  EmptyFaction, PlayerOnly: Boolean; Mode: THighlightMode; out Rules: THighlightRules): Boolean;
const MaxOwners = 16;
var Index, I, Count, RuleIndex, TypeCount: SizeInt;
    Kind: TEquipmentKind; Kinds: set of TEquipmentKind;
    Filters: array[0..MaxOwners - 1] of TItemFilter;
begin
  Rules := nil;
  Result := False;
  if (Key = '') or (Key[1] = '#') then Exit;
  Kinds := [];
  Index := 1;
  repeat
    if not FindEquipmentKind(NextListValue(Types, Index), Kind) then Exit;
    Include(Kinds, Kind);
  until Index > Length(Types) + 1;
  Count := 0;
  Index := 1;
  repeat
    if Count = MaxOwners then Exit;
    if not ReadBonusOwner(NextListValue(Owners, Index), EmptyFaction, Filters[Count]) then Exit;
    Inc(Count);
  until Index > Length(Owners) + 1;
  TypeCount := 0;
  for Kind := Low(Kind) to High(Kind) do
    if Kind in Kinds then Inc(TypeCount);
  SetLength(Rules, TypeCount * Count);
  RuleIndex := 0;
  for Kind := Low(Kind) to High(Kind) do
  begin
    if not (Kind in Kinds) then Continue;
    for I := 0 to Count - 1 do
    begin
      Rules[RuleIndex].Mode := Mode;
      Rules[RuleIndex].PlayerOnly := PlayerOnly;
      Rules[RuleIndex].Source := EmptyFilter;
      Rules[RuleIndex].Source.Key := Key;
      SetLength(Rules[RuleIndex].Equipment, 1);
      Rules[RuleIndex].Equipment[0].Kind := Kind;
      Rules[RuleIndex].Equipment[0].Filter := Filters[I];
      Rules[RuleIndex].Equipment[0].Highlight := True;
      Inc(RuleIndex);
    end;
  end;
  Result := True;
end;

function EmptyFilter: TItemFilter;
begin
  Result := Default(TItemFilter);
  Result.ItemType := -1;
  Result.Owner := -1;
  Result.MinLevel := -1;
  Result.MaxLevel := -1;
  Result.ModulePresent := -1;
end;

function IdentityMatches(const Filter: TItemFilter; const Item: TItemFacts): Boolean;
begin
  Result := Item.Present and ((Filter.Key = '') or (Filter.Key = Item.Key)) and
    ((Filter.ItemType < 0) or (Filter.ItemType = Item.ItemType));
end;

function Matches(const Filter: TItemFilter; const Item: TItemFacts;
  SourceSeries: Byte): Boolean;
begin
  Result := False;
  if not IdentityMatches(Filter, Item) or (Item.Broken and not Filter.AllowBroken) then Exit;
  if (Filter.Owner >= 0) and (Filter.Owner <> Item.Owner) then Exit;
  if (Filter.Series <> []) and
    ((Item.Series > High(TDominatorSeries)) or not (Item.Series in Filter.Series)) then Exit;
  if Filter.SameSeries and (Item.Series <> SourceSeries) then Exit;
  if (Filter.ModulePresent >= 0) and (Filter.ModulePresent <> Ord(Item.HasModule)) then Exit;
  case Filter.FactionMatch of
    fmEmpty: if Item.Faction <> '' then Exit;
    fmExact: if Item.Faction <> Filter.Faction then Exit;
    fmNonEmpty: if Item.Faction = '' then Exit;
  end;
  if (Filter.MinLevel >= 0) and (Item.Level < Filter.MinLevel) then Exit;
  if (Filter.MaxLevel >= 0) and (Item.Level > Filter.MaxLevel) then Exit;
  Result := (Item.Flags and Filter.RequiredFlags = Filter.RequiredFlags) and
    (Item.Flags and Filter.ForbiddenFlags = 0);
end;

function HasCompanion(const Clause: TArtefactClause; const Artefacts: TArtefactSlots;
  SourceSlot: LongInt; SourceSeries: Byte): Boolean;
var Slot: LongInt;
begin
  for Slot := 0 to High(Artefacts) do
  begin
    if (Slot = SourceSlot) or not IdentityMatches(Clause.Filter, Artefacts[Slot]) then Continue;
    if Matches(Clause.Filter, Artefacts[Slot], SourceSeries) then Exit(True);
    if Clause.FirstMatch then Break;
  end;
  Result := False;
end;

function EvaluateRule(const Rule: THighlightRule; const Source: TItemFacts;
  SourceSlot: LongInt; const Equipment: TEquipmentSlots; const Artefacts: TArtefactSlots;
  ReplaceSlot: LongInt; const Replacement: TItemFacts): Cardinal;
var Clause, Slot: LongInt; Matched, Targets: Cardinal;
begin
  Result := 0;
  if not Matches(Rule.Source, Source, Source.Series) then Exit;
  for Clause := 0 to High(Rule.Companions) do
    if not HasCompanion(Rule.Companions[Clause], Artefacts, SourceSlot, Source.Series) then Exit;

  Targets := 0;
  for Clause := 0 to High(Rule.Equipment) do
  begin
    Matched := 0;
    for Slot := Low(Equipment) to High(Equipment) do
    begin
      if not Equipment[Slot].Available or (Equipment[Slot].Kind <> Rule.Equipment[Clause].Kind) then Continue;
      if Slot = ReplaceSlot then
      begin
        if not Matches(Rule.Equipment[Clause].Filter, Replacement, Source.Series) then Continue;
      end
      else if not Matches(Rule.Equipment[Clause].Filter, Equipment[Slot].Item, Source.Series) then Continue;
      Matched := Matched or (Cardinal(1) shl Slot);
    end;
    if Matched = 0 then Exit;
    if Rule.Equipment[Clause].Highlight then Targets := Targets or Matched;
  end;
  Result := Targets;
end;

function LightsWithHeldEquipment(const Rule: THighlightRule; const Source: TItemFacts;
  SourceSlot: LongInt; const Equipment: TEquipmentSlots; const Artefacts: TArtefactSlots;
  HeldKind: TEquipmentKind; const Held: TItemFacts): Boolean;
var Slot: LongInt;
begin
  Result := False;
  if not Held.Present or (Rule.Mode <> hmEquipped) then Exit;
  for Slot := Low(Equipment) to High(Equipment) do
    if Equipment[Slot].Available and (Equipment[Slot].Kind = HeldKind) and
      ((EvaluateRule(Rule, Source, SourceSlot, Equipment, Artefacts, Slot, Held)
        and (Cardinal(1) shl Slot)) <> 0) then Exit(True);
end;

end.
