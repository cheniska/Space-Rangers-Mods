program faction_test;
{ Host test of the pure faction rules (faction_logic): tag usability, the CanBeLanded keyword, the deterministic variant pick.
  Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, faction_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

var s: WideString; i, v, n: LongInt; hits: array[0..4] of LongInt;
    tags: TWideList; names: TPanelNames; owners: array[0..7] of WideString; forms, sorted: array of WideString; k, sz: LongInt; cats: TWideList;
begin
  Check(TagUsable('SubFactionIntelCanBeLandedFixedStanding'), 'plain tag is usable');
  Check(not TagUsable(''), 'empty tag is not usable');
  Check(not TagUsable('a.b'), 'a tag with a dot is not usable');

  s := 'SubFactionAgillCanBeLandedFixedStanding';
  Check(TagCanBeLanded(Pointer(s)), 'keyword inside the tag');
  s := 'CanBeLanded';
  Check(TagCanBeLanded(Pointer(s)), 'keyword is the whole tag');
  s := 'CanBeLande';
  Check(not TagCanBeLanded(Pointer(s)), 'a tag shorter than the keyword');
  s := 'SubFactionIntelFixedStanding';
  Check(not TagCanBeLanded(Pointer(s)), 'no keyword');
  Check(not TagCanBeLanded(nil), 'nil tag');

  Check(not TagUsable('a:b'), 'a tag with a colon is not usable');
  Check(not TagUsable('Shit_1'), 'a tag ending with _<digits> is a pool variant name');
  Check(TagUsable('Shit_x'), '_ followed by a letter is fine');
  Check(TagUsable('Shit1'), 'digits without an underscore are fine');

  { four different factions, four different pools }
  Check(PoolIndex('GovShit', 'Shit') = 0, 'GovShit is the variant 0 of Shit');
  Check(PoolIndex('GovShit_3', 'Shit') = 3, 'GovShit_3 is the variant 3 of Shit');
  Check(PoolIndex('GovShit_12', 'Shit') = 12, 'two-digit variant');
  Check(PoolIndex('GovSubFactionShit', 'Shit') = -1, 'SubFactionShit is not Shit');
  Check(PoolIndex('GovCanBeLandedShit', 'Shit') = -1, 'CanBeLandedShit is not Shit');
  Check(PoolIndex('GovCanBeLandedSubFactionShit', 'SubFactionShit') = -1, 'CanBeLandedSubFactionShit is not SubFactionShit');
  Check(PoolIndex('GovShit', 'SubFactionShit') = -1, 'Shit is not SubFactionShit');
  Check(PoolIndex('GovShitX', 'Shit') = -1, 'ShitX is not Shit');
  Check(PoolIndex('GovShit_', 'Shit') = -1, 'an empty number is not a variant');
  Check(PoolIndex('GovShit_0', 'Shit') = -1, '_0 is not a variant');
  Check(PoolIndex('GovShit_1a', 'Shit') = -1, 'a number with a letter is not a variant');
  Check(PoolIndex('GovShit_1', 'Shit_1') = 0, 'GovShit_1 is the name of both: the tag Shit_1 is rejected by TagUsable');
  Check(PoolIndex('Gov', 'Shit') = -1, 'too short');

  Check(PickIndex(5, 7, 0) = 0, 'pick of an empty pool is 0');
  Check(PickIndex(5, 7, 1) = 0, 'pick of one variant is 0');
  Check(PickIndex(123, 456, 5) = PickIndex(123, 456, 5), 'the pick is deterministic');
  n := 5;
  for i := 0 to 4 do hits[i] := 0;
  for i := 1 to 5000 do
  begin
    v := PickIndex(i, 99, n);
    Check((v >= 0) and (v < n), 'the pick is inside the pool');
    if (v >= 0) and (v < n) then Inc(hits[v]);
  end;
  for i := 0 to 4 do Check(hits[i] > 700, 'every variant is picked about equally often');

  { PanelNames: the order and the sources }
  owners[0] := 'Maloc'; owners[1] := 'Peleng'; owners[2] := 'People'; owners[3] := 'Fei'; owners[4] := 'Gaal';
  owners[5] := 'Kling'; owners[6] := 'None'; owners[7] := 'PirateClan';
  SetLength(tags, 0);
  names := PanelNames(tags, 0, 3, 0, False, owners);
  Check((Length(names) = 1) and (names[0].Name = 'Fei') and (names[0].Source = SRC_RACE), 'no tags: the race pool only');
  SetLength(tags, 2); tags[0] := 'Shit'; tags[1] := 'SubFactionShit';
  names := PanelNames(tags, 0, 3, 0, False, owners);
  Check((Length(names) = 3) and (names[0].Name = 'Shit') and (names[1].Name = 'SubFactionShit') and (names[2].Name = 'Fei'),
        'tags first (the whole names), then the race');
  Check((names[0].Source = SRC_TAGS) and (names[2].Source = SRC_RACE), 'sources of the names');
  names := PanelNames(tags, OWNER_PIRATE, 3, 0, False, owners);
  Check(Length(names) = 3, 'pirate planet without PiratePanels: no pirate name');
  names := PanelNames(tags, OWNER_PIRATE, 3, 0, True, owners);
  Check((Length(names) = 4) and (names[2].Name = 'PirateFei') and (names[2].Source = SRC_PIRATE) and (names[3].Name = 'Fei'),
        'pirate planet with PiratePanels: Pirate<Race> before the race');
  names := PanelNames(tags, 0, 3, 1, True, owners);
  Check((Length(names) = 2) and (names[1].Name = 'SubFactionShit'), 'the main pirate planet: no race, no pirate name');
  names := PanelNames(tags, 0, 5, 0, True, owners);
  Check(Length(names) = 2, 'a race beyond RACE_COUNT: tags only');
  names := PanelNames(tags, 5, 3, 0, True, owners);
  Check(Length(names) = 3, 'a non-pirate owner: no pirate name');
  tags[0] := 'bad.tag'; tags[1] := 'x_2';
  names := PanelNames(tags, 0, 3, 0, False, owners);
  Check((Length(names) = 1) and (names[0].Name = 'Fei'), 'unusable tags are dropped');
  Check(SourceOwnBG(SRC_TAGS) and SourceOwnBG(SRC_PIRATE) and not SourceOwnBG(SRC_RACE), 'the vanilla race panel keeps the vanilla BG');

  { PoolPick over the panel names of a form }
  SetLength(forms, 7);
  forms[0] := 'GovFei'; forms[1] := 'GovGaal'; forms[2] := 'GovFei_3'; forms[3] := 'GovFei_1'; forms[4] := 'GovShit';
  forms[5] := 'GovSubFactionShit'; forms[6] := 'GovFei_10';
  k := PoolPick(forms, 'Fei', 1, 1, sz);
  Check((sz = 4) and (k >= 0), 'the Fei pool has the base + 3 variants');
  Check((forms[k] = 'GovFei') or (forms[k] = 'GovFei_1') or (forms[k] = 'GovFei_3') or (forms[k] = 'GovFei_10'), 'the pick is a member');
  k := PoolPick(forms, 'Shit', 5, 5, sz);
  Check((sz = 1) and (forms[k] = 'GovShit'), 'Shit is its own pool of one, SubFactionShit is not in it');
  k := PoolPick(forms, 'SubFactionShit', 5, 5, sz);
  Check((sz = 1) and (forms[k] = 'GovSubFactionShit'), 'SubFactionShit is its own pool');
  k := PoolPick(forms, 'Kling', 5, 5, sz);
  Check((k = -1) and (sz = 0), 'no panel: -1');
  k := PoolPick(forms, 'a.b', 5, 5, sz);
  Check(k = -1, 'an unusable base finds nothing');
  { the pick does not depend on the order of the panels in the form }
  SetLength(forms, 4); forms[0] := 'GovFei_3'; forms[1] := 'GovFei'; forms[2] := 'GovFei_10'; forms[3] := 'GovFei_1';
  hits[0] := 0;
  SetLength(sorted, 4); sorted[0] := 'GovFei'; sorted[1] := 'GovFei_1'; sorted[2] := 'GovFei_3'; sorted[3] := 'GovFei_10';
  for i := 1 to 200 do
  begin
    k := PoolPick(forms, 'Fei', i, 7, sz);
    v := PoolIndex(forms[k], 'Fei');
    { the same planet on the reordered form picks the same variant number }
    n := PoolPick(sorted, 'Fei', i, 7, sz);
    if (n < 0) or (PoolIndex(sorted[n], 'Fei') <> v) then Inc(hits[0]);
  end;
  Check(hits[0] = 0, 'the pick is stable for any panel order');
  { a large pool: no limit }
  SetLength(forms, 1000);
  for i := 0 to 999 do forms[i] := 'GovFei_' + WideString(IntToStr(i + 1));
  k := PoolPick(forms, 'Fei', 3, 3, sz);
  Check((sz = 1000) and (k >= 0), 'a pool of 1000 variants works');

  { the STATION panels: the vanilla order with the tag source added }
  SetLength(tags, 0);
  names := StationNames(tags, 'People', 'PB', '');
  Check((Length(names) = 2) and (names[0].Name = 'PeoplePB') and (names[0].Source = SRC_ST_TYPE) and
        (names[1].Name = 'People') and (names[1].Source = SRC_ST_OWNER), 'vanilla station: Panel<Owner><Type>, Panel<Owner>');
  names := StationNames(tags, 'Fei', 'SB', 'Ruin');
  Check((Length(names) = 4) and (names[0].Name = 'FeiRuin') and (names[1].Name = 'Ruin') and (names[0].Source = SRC_ST_KEY) and
        (names[2].Name = 'FeiSB') and (names[3].Name = 'Fei'), 'a string type goes first: Panel<Owner><Key>, Panel<Key>');
  SetLength(tags, 2); tags[0] := 'SubFactionX'; tags[1] := 'bad.tag';
  names := StationNames(tags, 'Gaal', 'MC', 'K');
  Check((Length(names) = 5) and (names[2].Name = 'SubFactionX') and (names[2].Source = SRC_ST_TAG) and (names[3].Name = 'GaalMC'),
        'the tag comes after the type key and before the vanilla names; an unusable tag is dropped');
  names := StationNames(tags, 'Gaal', 'MC', 'K_2');
  Check(Length(names) = 0, 'a type key ending with _<digits>: the vanilla lookup stands (empty list)');
  names := StationNames(tags, 'Gaal', 'MC', 'a:b');
  Check(Length(names) = 0, 'a type key with a colon: empty list');
  names := StationNames(tags, '', '', '');
  Check((Length(names) = 1) and (names[0].Name = 'SubFactionX'), 'no owner: the tag only');
  { the pool with the station prefix }
  SetLength(forms, 5); forms[0] := 'PanelPeoplePB'; forms[1] := 'PanelPeoplePB_1'; forms[2] := 'PanelPeople'; forms[3] := 'PanelPeoplePB_2';
  forms[4] := 'GovPeoplePB_1';
  k := PoolPick(forms, 'PeoplePB', 7, 9, sz, PREFIX_STATION);
  Check((sz = 3) and (k >= 0) and (PoolIndex(forms[k], 'PeoplePB', PREFIX_STATION) >= 0), 'station pool: variants of the same name, the Gov one is not a member');
  k := PoolPick(forms, 'People', 7, 9, sz, PREFIX_STATION);
  Check((sz = 1) and (forms[k] = 'PanelPeople'), 'PanelPeople is not in the pool of PeoplePB and vice versa');
  k := PoolPick(forms, 'PeoplePB', 7, 9, sz);
  Check((sz = 1) and (forms[k] = 'GovPeoplePB_1'), 'the planet prefix finds only Gov panels');
  Check(PoolIndex('PanelFei_3', 'Fei', PREFIX_STATION) = 3, 'station variant number');
  Check(PoolIndex('GovFei_3', 'Fei', PREFIX_STATION) = -1, 'a Gov panel is no station variant');

  { the MUSIC categories of a planet with custom-faction tags }
  SetLength(tags, 3); tags[0] := 'SubFactionX'; tags[1] := 'bad.tag'; tags[2] := 'Star_7';
  cats := MusicCategories(tags, 'Nation.Maloc');
  Check((Length(cats) = 1) and (cats[0] = 'Nation.SubFactionX'), 'civilized planet: Nation.<Tag>; unusable tags dropped');
  cats := MusicCategories(tags, 'Nation.PelengPirate');
  Check((Length(cats) = 1) and (cats[0] = 'Nation.SubFactionXPirate'), 'pirate planet: Nation.<Tag>Pirate');
  cats := MusicCategories(tags, 'Nation.PiratePlanetMain');
  Check((Length(cats) = 1) and (cats[0] = 'Nation.SubFactionXPirateMain'), 'main pirate planet: Nation.<Tag>PirateMain');
  SetLength(tags, 2); tags[0] := 'A'; tags[1] := 'B';
  cats := MusicCategories(tags, 'Nation.Fei');
  Check((Length(cats) = 2) and (cats[0] = 'Nation.A') and (cats[1] = 'Nation.B'), 'own tag first, then the star''s');
  Check(Length(MusicCategories(tags, 'Robot')) = 0, 'a non-Nation category is not touched');
  Check(Length(MusicCategories(tags, 'Nation.')) = 0, 'a bare prefix is not a category');
  Check(MusicCategories(tags, 'Nation.Pirate')[0] = 'Nation.A', 'the owner named Pirate is a plain nation, not a suffix');
  SetLength(tags, 0);
  Check(Length(MusicCategories(tags, 'Nation.Fei')) = 0, 'no tags: no candidates');
  SetLength(tags, 2); tags[0] := 'A'; tags[1] := 'bad:tag';
  cats := StationMusicCategories(tags, 'PB');
  Check((Length(cats) = 2) and (cats[0] = 'Station.APB') and (cats[1] = 'Station.A'), 'station: Station.<Tag><Type>, then Station.<Tag>; unusable dropped');
  cats := StationMusicCategories(tags, '');
  Check((Length(cats) = 1) and (cats[0] = 'Station.A'), 'station without a type name');
  SetLength(tags, 0);
  Check(Length(StationMusicCategories(tags, 'PB')) = 0, 'station without tags');

  if fails = 0 then WriteLn('faction_test: ALL PASSED') else WriteLn('faction_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
