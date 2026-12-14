program artefact_highlight_test;
{$mode objfpc}{$H+}
{$R+}{$Q+}

uses artefact_highlight_rules;

procedure Check(Condition: Boolean; const MessageText: String);
begin
  if Condition then Exit;
  WriteLn(StdErr, MessageText);
  Halt(1);
end;

function Item(AOwner, ASeries: Byte; const AFaction: WideString): TItemFacts;
begin
  Result := Default(TItemFacts);
  Result.Present := True;
  Result.Owner := AOwner;
  Result.Series := ASeries;
  Result.Faction := AFaction;
end;

var Rule: THighlightRule; BonusRules: THighlightRules; Source, Held, Missing: TItemFacts;
    Slots: TEquipmentSlots; Arts: TArtefactSlots; Filter: TItemFilter;
begin
  Slots := Default(TEquipmentSlots);
  Arts := nil;
  Check(ParseArtefactBonuses('Giperionids_Art', 'Engine', '6', False, False, hmEquipped, BonusRules),
    'simple engine bonus');
  Check((Length(BonusRules) = 1) and (BonusRules[0].Source.Key = 'Giperionids_Art') and
    (BonusRules[0].Equipment[0].Kind = ekEngine) and (BonusRules[0].Equipment[0].Filter.Owner = 6) and
    BonusRules[0].Equipment[0].Highlight, 'simple bonus fields become an ordinary rule');
  Check(ParseArtefactBonuses('Fa_Aeron_Art', 'Radar', '6', True, True, hmEquipped, BonusRules) and
    BonusRules[0].PlayerOnly and (BonusRules[0].Equipment[0].Filter.FactionMatch = fmEmpty), 'untagged radar on player ship');
  Check(ParseArtefactBonuses('Example', 'Engine, Radar', '0, 7, Verter', False, False, hmApply, BonusRules) and
    (Length(BonusRules) = 6) and (BonusRules[5].Mode = hmApply) and
    (BonusRules[3].Equipment[0].Filter.Owner = 0) and (BonusRules[4].Equipment[0].Filter.Owner = 7) and
    (BonusRules[5].Equipment[0].Kind = ekRadar) and (BonusRules[5].Equipment[0].Filter.Faction = 'Verter'),
    'multiple equipment types, owner codes and exact faction tags');
  Check(ParseArtefactBonuses('Example', 'Radar', 'Verter Fleet', False, False, hmEquipped, BonusRules) and
    (BonusRules[0].Equipment[0].Filter.Faction = 'Verter Fleet'), 'faction tag is preserved as written');
  Check(not ParseArtefactBonuses('Example', 'Radar', 'Verter', True, False, hmEquipped, BonusRules),
    'exact faction conflicts with empty tag');
  Check(not ParseArtefactBonuses('Example', 'Radar', '6,', False, False, hmEquipped, BonusRules),
    'empty owner in a list');
  Check(not ParseArtefactBonuses('Example', 'Radar', '8', False, False, hmEquipped, BonusRules) and
    not ParseArtefactBonuses('Example', 'Radar', '-1', False, False, hmEquipped, BonusRules),
    'out of range numeric owners are invalid rather than faction names');
  Check(ParseArtefactBonuses('Example', 'Radar', 'Blazer,Keller,Terron,6,Verter', False,
    False, hmEquipped, BonusRules) and (Length(BonusRules) = 5), 'named series in mixed owner list');
  Check(Matches(BonusRules[0].Equipment[0].Filter, Item(5, 0, ''), 0) and
    Matches(BonusRules[1].Equipment[0].Filter, Item(5, 1, ''), 0) and
    Matches(BonusRules[2].Equipment[0].Filter, Item(5, 2, ''), 0) and
    not Matches(BonusRules[0].Equipment[0].Filter, Item(5, 1, ''), 0) and
    not Matches(BonusRules[0].Equipment[0].Filter, Item(6, 0, 'Blazer'), 0) and
    Matches(BonusRules[3].Equipment[0].Filter, Item(6, 1, ''), 0) and
    Matches(BonusRules[4].Equipment[0].Filter, Item(6, 2, 'Verter'), 0),
    'named owners require both the dominator owner and the correct series');
  Filter := EmptyFilter;
  Check(ParseSeriesFilter('Blazer, Terron', Filter.Series) and (Filter.Series = [0, 2]) and
    Matches(Filter, Item(5, 2, ''), 0) and not Matches(Filter, Item(5, 1, ''), 0) and
    not Matches(Filter, Item(5, 255, ''), 0), 'structured named series list');
  Filter.SameSeries := True;
  Check(not Matches(Filter, Item(5, 2, ''), 0) and Matches(Filter, Item(5, 2, ''), 2),
    'explicit series list and SameSeries are both required');
  Check(ParseSeriesFilter('1', Filter.Series) and (Filter.Series = [1]) and
    ParseSeriesFilter('', Filter.Series) and (Filter.Series = []) and
    not ParseSeriesFilter('Keller,', Filter.Series) and not ParseSeriesFilter('4', Filter.Series) and
    not ParseSeriesFilter('Unknown', Filter.Series), 'legacy numeric series and invalid lists');
  Filter := EmptyFilter;
  Filter.Owner := 5;
  Filter.FactionMatch := fmExact;
  Filter.Faction := 'Verter';
  Check(ParseSeriesFilter('3', Filter.Series) and Matches(Filter, Item(5, 3, 'Verter'), 3) and
    not Matches(Filter, Item(5, 3, ''), 3) and not Matches(Filter, Item(5, 0, 'Verter'), 3) and
    not Matches(Filter, Item(6, 3, 'Verter'), 3), 'custom series number and faction are independent');

  Source := Item(5, 2, '');
  Source.Key := 'ArtDominator-4';
  Missing := Default(TItemFacts);
  Rule.Source := EmptyFilter;
  Rule.Source.Key := Source.Key;
  SetLength(Rule.Equipment, 1);
  Rule.Equipment[0].Kind := ekRadar;
  Rule.Equipment[0].Highlight := True;
  Rule.Equipment[0].Filter := EmptyFilter;
  Rule.Equipment[0].Filter.FactionMatch := fmExact;
  Rule.Equipment[0].Filter.Faction := 'Verter';
  Slots[3].Kind := ekRadar;
  Slots[3].Available := True;
  Slots[3].Item := Item(5, 2, 'Verter');
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 8, 'exact tagged radar');
  Slots[3].Item := Item(6, 2, 'Verter');
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 8, 'faction independent of owner');
  Slots[3].Item.Faction := 'VerterElite';
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'faction prefix');
  Slots[3].Item.Faction := 'verter';
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'faction case');
  Slots[3].Item.Faction := '';
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'missing faction');
  Rule.Equipment[0].Filter.Owner := 6;
  Rule.Equipment[0].Filter.FactionMatch := fmEmpty;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 8, 'untagged black hole radar');
  Slots[3].Item.Faction := 'Verter';
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'tag excluded');
  Rule.Equipment[0].Filter.FactionMatch := fmNonEmpty;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 8, 'tagged gap accepted');
  Slots[3].Item.Faction := '';
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'ordinary native case skipped');
  Rule.Equipment[0].Filter.FactionMatch := fmAny;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 8, 'tag ignored');
  Rule.Source.ModulePresent := 1;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'inactive source module');
  Source.HasModule := True;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 8, 'active source module');
  Rule.Equipment[0].Filter.Owner := 5;
  Rule.Equipment[0].Filter.SameSeries := True;
  Slots[3].Item := Item(5, 2, '');
  Held := Slots[3].Item;

  SetLength(Rule.Equipment, 2);
  Rule.Equipment[1].Kind := ekScaner;
  Rule.Equipment[1].Filter := EmptyFilter;
  Rule.Equipment[1].Filter.SameSeries := True;
  Slots[4].Kind := ekScaner;
  Slots[4].Available := True;
  Slots[4].Item := Item(5, 1, '');
  Check(not LightsWithHeldEquipment(Rule, Source, -1, Slots, Arts, ekRadar, Held), 'incomplete equipment set');
  Slots[4].Item.Series := 2;
  SetLength(Rule.Companions, 1);
  Rule.Companions[0].Filter := EmptyFilter;
  Rule.Companions[0].Filter.Key := 'ArtDominator-19';
  Rule.Companions[0].Filter.SameSeries := True;
  Rule.Companions[0].FirstMatch := True;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'companion absent');
  SetLength(Arts, 2);
  Arts[0] := Item(5, 2, '');
  Arts[0].Key := 'ArtDominator-19';
  Arts[1] := Arts[0];
  Arts[0].Broken := True;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'first broken companion');
  Rule.Companions[0].FirstMatch := False;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 8, 'only highlighted slot returned');
  Slots[3].Item := Missing;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'empty installed slot');
  Check(LightsWithHeldEquipment(Rule, Source, -1, Slots, Arts, ekRadar, Held), 'replacement into free slot');
  Check(not LightsWithHeldEquipment(Rule, Source, -1, Slots, Arts, ekScaner, Held), 'required but not highlighted slot');
  Slots[3].Available := False;
  Check(not LightsWithHeldEquipment(Rule, Source, -1, Slots, Arts, ekRadar, Held), 'disabled slot');
  Slots[3].Available := True;
  Rule.Mode := hmApply;
  Check(not LightsWithHeldEquipment(Rule, Source, -1, Slots, Arts, ekRadar, Held), 'one-shot rule has no equipped preview');

  Rule.Mode := hmEquipped;
  SetLength(Rule.Companions, 0);
  SetLength(Rule.Equipment, 1);
  Rule.Equipment[0].Kind := ekWeapon;
  Rule.Equipment[0].Filter := EmptyFilter;
  Rule.Equipment[0].Filter.RequiredFlags := 2;
  Rule.Equipment[0].Filter.ForbiddenFlags := 2048;
  Slots[8].Kind := ekWeapon;
  Slots[8].Available := True;
  Slots[8].Item := Item(6, 0, '');
  Slots[8].Item.Flags := 2050;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 0, 'forbidden weapon flag');
  Slots[8].Item.Flags := 2;
  Check(EvaluateRule(Rule, Source, -1, Slots, Arts, -1, Missing) = 256, 'splinter weapon');
  WriteLn('artefact_highlight_test OK');
end.
