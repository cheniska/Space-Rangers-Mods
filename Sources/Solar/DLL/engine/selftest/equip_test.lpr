program equip_test;
{ Host test of the pure custom-equipment rules (equip_logic). Exit code 0 = all passed. }
{$mode objfpc}{$H+}
{$codepage utf8}
uses SysUtils, equip_logic, equip_slots;

var
  fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

var
  buf: array[0..63] of Byte;
  m, h, om: LongWord;
  n, i, hits: LongInt;
  v: array[0..7] of Double;
  reg: TEqRegistry;
  d: TEqDef;
  u: Double;
  slot: TEqSlotDef;
begin
  Check(EqVanillaSlot('Engine',slot) and EqSlotAccepts(slot,EQ_KIND_ENGINE), 'engine placement accepts engine kind');
  Check(not EqSlotAccepts(slot,EQ_KIND_HOOK), 'engine placement rejects cargo hook kind');
  Check(not EqVanillaSlot('Engine2',slot), 'extra slots require an implemented storage adapter');
  Check(not EqSlotAccepts(slot,EQ_KIND_ENGINE), 'unknown slot cannot accept an item');
  FillChar(buf, SizeOf(buf), 0);

  { ---- hash ---- }
  Check(EqNameHash('TowUnit') = EqNameHash('TowUnit'), 'the hash is stable');
  Check(EqNameHash('TowUnit') <> EqNameHash('TowUnit2'), 'different names give different hashes');
  Check(EqNameHash('TowUnit') <> EqNameHash('towunit'), 'the hash is case-sensitive (Lang block names are)');
  Check(EqNameHash('') <> 0, 'a hash is never 0 (0 means vanilla)');
  Check(EqNameHash('TowUnit') = EqNameHash(WideString('Tow') + WideString('Unit')), 'the hash depends on the characters only');

  { ---- storage block ---- }
  m := EQX_MAGIC;
  h := EqNameHash('TowUnit');
  Move(m, buf[10], 4); Move(h, buf[14], 4);
  n := EqxPeek(@buf[0], 40, 10, m);
  Check((n = EQX_BLOCK_BYTES) and (m = h), 'a block at pos 10 is found, the hash read');
  n := EqxPeek(@buf[0], 40, 20, m);
  Check((n = 0) and (m = 0), 'no magic: nothing consumed');
  FillChar(buf, SizeOf(buf), $FF);
  n := EqxPeek(@buf[0], 40, 0, m);
  Check((n = 0) and (m = 0), 'garbage without the magic: nothing consumed');
  FillChar(buf, SizeOf(buf), 0);
  m := EQX_MAGIC; h := 77;
  Move(m, buf[32], 4); Move(h, buf[36], 4);
  Check(EqxPeek(@buf[0], 40, 32, m) = EQX_BLOCK_BYTES, 'a block ending exactly at the end of the data is found');
  Check(EqxPeek(@buf[0], 39, 32, m) = 0, 'a block cut by the end of the data is not read');
  Check(EqxPeek(@buf[0], 40, 33, m) = 0, 'a start past (size - 8) reads nothing');
  Check(EqxPeek(@buf[0], 40, -1, m) = 0, 'a negative position reads nothing');
  Check(EqxPeek(nil, 40, 0, m) = 0, 'nil data reads nothing');
  Check(EqxPeek(@buf[0], 4, 0, m) = 0, 'data shorter than a block reads nothing');
  h := 0; m := EQX_MAGIC;
  Move(m, buf[0], 4); Move(h, buf[4], 4);
  Check((EqxPeek(@buf[0], 40, 0, m) = EQX_BLOCK_BYTES) and (m = 0), 'the magic with hash 0: block consumed, hash 0 (vanilla)');
  Check(EQX_MAGIC = $31455153, 'the magic is fixed');

  { ---- number lists (the Lang tables) ---- }
  FillChar(v, SizeOf(v), 0);
  Check(EqParseNumbers('60,80,110,150,200,260,350,800', 8, v) and (v[0] = 60) and (v[7] = 800), 'eight integers');
  Check(EqParseNumbers('1,1.5,2,2.5,3,3.5,4,4.5', 8, v) and (Abs(v[1] - 1.5) < 0.0001), 'decimals with a point');
  Check(EqParseNumbers(' 1 , 2 ,3', 3, v) and (v[2] = 3), 'blanks around the numbers');
  Check(not EqParseNumbers('1,2,3', 8, v), 'too few numbers');
  Check(not EqParseNumbers('1,2,3,4', 3, v), 'too many numbers');
  Check(not EqParseNumbers('1,2,x', 3, v), 'a letter in a number');
  Check(not EqParseNumbers('', 3, v), 'empty text');
  Check(not EqParseNumbers('1,,3', 3, v), 'an empty item');
  Check(not EqParseNumbers('1,2,3', 9, v), 'more numbers asked than the array holds');

  { ---- roll and pick ---- }
  u := EqRoll(12345);
  Check((u >= 0) and (u < 1), 'the roll is in [0,1)');
  Check(EqRoll(12345) = EqRoll(12345), 'the roll of one item id never changes');
  Check(EqRoll(1) <> EqRoll(2), 'different item ids roll differently');

  FillChar(reg, SizeOf(reg), 0);
  reg.Count := 2;
  FillChar(d, SizeOf(d), 0);
  d.Kind := EQ_KIND_HOOK; d.OwnerMask := EQ_OWNERS_ANY;
  d.Name := 'A'; d.Hash := EqNameHash('A'); d.MinGTL := 1; d.MaxGTL := 8;
  d.Chance[EQ_CTX_SHOP] := 12; d.Chance[EQ_CTX_NPC] := 0; d.Chance[EQ_CTX_OTHER] := 0;
  reg.Defs[0] := d;
  d.Name := 'B'; d.Hash := EqNameHash('B'); d.MinGTL := 5; d.MaxGTL := 5;
  d.Chance[EQ_CTX_SHOP] := 20; d.Chance[EQ_CTX_NPC] := 50;
  reg.Defs[1] := d;

  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_SHOP, 1, LongWord(i)) = 0 then Inc(hits);
  Check((hits > 2000) and (hits < 2800), 'a 12% chance gives about 12% of 20000 (' + IntToStr(hits) + ')');
  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_SHOP, 1, LongWord(i)) = 1 then Inc(hits);
  Check(hits = 0, 'a definition whose GTL range does not hold the galaxy GTL is never picked');
  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_SHOP, 5, LongWord(i)) = 1 then Inc(hits);
  Check((hits > 3400) and (hits < 4600), 'at GTL 5 the second definition appears about 20% of the time (' + IntToStr(hits) + ')');
  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_OTHER, 5, LongWord(i)) >= 0 then Inc(hits);
  Check(hits = 0, 'a context with chance 0 never picks');
  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_NPC, 5, LongWord(i)) = 1 then Inc(hits);
  Check((hits > 9000) and (hits < 11000), 'per-context chance: 50% for NPC');
  { class and manufacturer filters }
  reg.Defs[1].Kind := EQ_KIND_ENGINE;
  reg.Defs[1].OwnerMask := LongWord(1) shl 0;          { Maloc only }
  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_SHOP, 5, LongWord(i)) = 1 then Inc(hits);
  Check(hits = 0, 'a definition of another class is never picked for a hook');
  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_ENGINE, 0, EQ_CTX_SHOP, 5, LongWord(i)) = 1 then Inc(hits);
  Check((hits > 3400) and (hits < 4600), 'an engine definition made by its owner appears (' + IntToStr(hits) + ')');
  hits := 0;
  for i := 1 to 20000 do if EqPick(reg, EQ_KIND_ENGINE, 1, EQ_CTX_SHOP, 5, LongWord(i)) >= 0 then Inc(hits);
  Check(hits = 0, 'a definition limited to Maloc is never picked for a Peleng item');
  Check(EqPick(reg, EQ_KIND_ENGINE, 8, EQ_CTX_SHOP, 5, 1) = -1, 'an owner out of range picks nothing');
  reg.Defs[1].Kind := EQ_KIND_HOOK; reg.Defs[1].OwnerMask := EQ_OWNERS_ANY;
  { owners list }
  Check(EqParseOwners('Maloc', om) and (om = 1), 'Maloc -> bit 0');
  Check(EqParseOwners('Maloc, Peleng', om) and (om = 3), 'two owners, blanks around');
  Check(EqParseOwners('Any', om) and (om = EQ_OWNERS_ANY), 'Any -> all owners');
  Check(EqParseOwners('', om) and (om = EQ_OWNERS_ANY), 'empty -> all owners');
  Check(EqParseOwners('People,Fei,Gaal,Kling,None,PirateClan', om) and (om = $FC), 'the other names');
  Check(not EqParseOwners('Maloc,Nobody', om), 'an unknown owner is refused');
  Check(EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_COUNT, 5, 1) = -1, 'an unknown context picks nothing');
  Check(EqPick(reg, EQ_KIND_HOOK, 0, -1, 5, 1) = -1, 'a negative context picks nothing');
  reg.Count := 0;
  Check(EqPick(reg, EQ_KIND_HOOK, 0, EQ_CTX_SHOP, 5, 1) = -1, 'an empty registry picks nothing');

  { ---- sorting: the pick order does not depend on the order the definitions were read ---- }
  FillChar(reg, SizeOf(reg), 0);
  reg.Count := 3;
  reg.Defs[0].Name := 'zz'; reg.Defs[0].Hash := 300;
  reg.Defs[1].Name := 'aa'; reg.Defs[1].Hash := 100;
  reg.Defs[2].Name := 'mm'; reg.Defs[2].Hash := 200;
  EqSortByHash(reg);
  Check((reg.Defs[0].Hash = 100) and (reg.Defs[1].Hash = 200) and (reg.Defs[2].Hash = 300) and (reg.Defs[0].Name = 'aa'), 'definitions are ordered by hash');

  { ---- names, price, weight, level ---- }
  Check(EqBuildName('<Type> буксир', 'Лучевой') = 'Лучевой буксир', 'the <Type> token is replaced');
  Check(EqBuildName('Буксир', 'Лучевой') = 'Буксир', 'a name without the token is unchanged');
  Check(EqBuildName('<Type> <Type>', 'X') = 'X X', 'every token is replaced');
  Check(EqScaleCost(1000, 140) = 1400, 'cost x1.4');
  Check(EqScaleCost(1234, 100) = 1230, 'cost rounded to tens');
  Check(EqScaleCost(3, 100) = 10, 'cost at least 10');
  Check(EqScaleCost(2000000000, 300) = $7FFFFFFF, 'cost clamped to the integer range');
  Check(EqScaleWeight(40, 60, 40) = 60, 'weight x1.5 by AverageSize');
  Check(EqScaleWeight(1, 1, 40) = 1, 'weight at least 1');
  Check(EqScaleWeight(40, 0, 40) = 40, 'no AverageSize: weight unchanged');
  Check((EqLevel(0) = 1) and (EqLevel(9) = 8) and (EqLevel(5) = 5), 'levels clamp to 1..8');

  if fails = 0 then begin WriteLn('equip_test: ALL PASSED'); Halt(0); end
  else begin WriteLn('equip_test: ', fails, ' FAILED'); Halt(1); end;
end.
