unit equip_logic;
{ ============================================================================
  equip_logic -- pure rules of the custom equipment (no game access, host-tested by selftest\equip_test).

  Identity. A custom equipment item carries the 32-bit HASH of its definition's name (the name of its block in Lang
  `CustomEquipment.<Name>`); 0 = a vanilla item. There is no numeric id to collide between mods: two mods that name a block alike get
  one block in the merged Lang anyway, and the registry refuses a second block with an equal hash.

  Save. The hash rides after the item's own fields as an 8-byte block [EQX_MAGIC][hash] ONLY for items with a hash: a save without
  custom items is byte-identical to a vanilla save, and a vanilla save loads unchanged. The loader PEEKS for the magic after the
  item's own fields and consumes the block when it is there. (A save that holds custom items cannot be read by a game without the
  mod: by design -- agreed 2026-10-29.)

  Registry. TEqDef is one definition read from Lang (equip_cfg); the tables mirror the vanilla Items.CargoHook block (mMass, mRadius,
  mSpeedFar, mSpeedClose, AverageSize). EqPick chooses the definition a freshly generated item becomes: the roll comes from the item's
  own id (a hash), so the game's random streams are not touched and the same item gets the same answer after a reload.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  EQX_MAGIC = $31455153;            { 'SQE1' in memory (little-endian) }
  EQX_BLOCK_BYTES = 8;              { magic + hash }

  EQ_LEVELS = 8;                    { item levels 1..8 }
  EQ_MAX_DEFS = 32;
  { the class of the item = the slot (the table of the classes is generated: tools\gen_equip_kinds.py) }
  EQ_KIND_HOOK = 0;                 { the cargo hook (TCargoHook) }
  EQ_KIND_ENGINE = 1;               { the engine (TEngine) }
  EQ_KIND_FUELTANKS = 2;            { the fuel tanks (TFuelTanks) }
  EQ_KIND_RADAR = 3;                { the radar (TRadar) }
  EQ_KIND_SCANER = 4;               { the scanner (TScaner) }
  EQ_KIND_REPAIRROBOT = 5;          { the repair robot / droid (TRepairRobot) }
  EQ_KIND_DEFGENERATOR = 6;         { the defense generator (TDefGenerator) }
  EQ_KINDS = 7;
  EQ_STATS = 4;                     { the most stats a class overrides (the cargo hook: power, range, two pull speeds) }
  EQ_OWNERS_ANY = $FF;              { owner mask: bit i = TOwnerId i (0 Maloc, 1 Peleng, 2 People, 3 Fei, 4 Gaal, 5 Dominator, 6 none, 7 pirates) }
  EQ_CTX_SHOP = 0;                  { the shop of the player (TPlanet.GenerateEquipmentOffer for the player) }
  EQ_CTX_NPC = 1;                   { a catalog / a new ship of an NPC }
  EQ_CTX_OTHER = 2;                 { every other creation: loot, scripts, ... }
  EQ_CTX_COUNT = 3;

type
  TEqDef = record
    Name: WideString;               { block name in CustomEquipment }
    Hash: LongWord;
    Block: WideString;              { data block Items.<Block> }
    CostPercent: LongInt;           { % of the vanilla price of a hook of the same weight and level }
    MinGTL, MaxGTL: LongInt;        { galactic technology level range in which the item is offered }
    Chance: array[0..EQ_CTX_COUNT - 1] of Double;   { % of generated hooks that become this item, per context }
    NoPickup: Boolean;              { the unit does not take items into the hold (cargo hook) }
    Kind: LongInt;                  { EQ_KIND_*: item storage/ABI, independent of its slot }
    SlotName: WideString;           { placement constraint; legacy Slot also supplies Kind }
    OwnerMask: LongWord;            { manufacturers that make it (races / pirates / dominators) }
    Special: WideString;            { MicroModuls block whose bonuses the unit is born with (hidden carrier; '' = none) }
    SpecialIndex: LongInt;          { index of that template in the game's table, -1 = none (read at load) }
    ConfigBlock: Pointer;           { the CustomEquipment.<Name> block (the ActCode source), valid while this Lang is loaded }
    HasAct: Boolean;                { the block has an OnActCode child }
    AverageSize: LongInt;
    Stat: array[0..EQ_STATS - 1, 1..EQ_LEVELS] of Double;   { the stat tables of the class, in the order of its table (the value that goes into the field) }
  end;
  PEqDef = ^TEqDef;

  TEqRegistry = record
    Count: LongInt;
    BaseSize: array[0..EQ_KINDS - 1] of LongInt;   { vanilla Items.CargoHook / Items.Engine AverageSize }
    Defs: array[0..EQ_MAX_DEFS - 1] of TEqDef;   { sorted by Hash ascending: the pick order does not depend on mod load order }
  end;
  PEqRegistry = ^TEqRegistry;

{ stable 32-bit hash of a definition name (CRC-32 of its UTF-16LE bytes; never 0) }
function EqNameHash(const name: WideString): LongWord;

{ Look for the storage block at data[pos]. Returns the number of bytes to consume (0 = no block: nothing changes; EQX_BLOCK_BYTES =
  block present). hash is the stored value (0 for a block holding 0). data = nil / pos out of range / fewer than EQX_BLOCK_BYTES left -> 0. }
function EqxPeek(data: PByte; size, pos: LongInt; out hash: LongWord): LongInt;

{ "a,b,c" of exactly `count` non-negative numbers -> vals[0..count-1]; False for any other shape }
function EqParseNumbers(const s: WideString; count: LongInt; var vals: array of Double): Boolean;

{ the roll of an item: [0,1) from its id }
function EqRoll(itemId: LongWord): Double;

{ index in reg.Defs of the definition a new item of class `kind`, made by `owner`, in context `ctx`, at galactic level `gtl` becomes, or -1 }
function EqPick(const reg: TEqRegistry; kind, owner, ctx, gtl: LongInt; itemId: LongWord): LongInt;

{ "Maloc,Peleng" (or Any / empty) -> mask; False for an unknown token }
function EqParseOwners(const s: WideString; out mask: LongWord): Boolean;

{ order the definitions by hash (insertion sort; the registry is tiny) }
procedure EqSortByHash(var reg: TEqRegistry);

{ item name: the Name template with <Type> replaced }
function EqBuildName(const tpl, typeName: WideString): WideString;

{ price of the unit: the vanilla price scaled by `percent`, rounded to tens, at least 10 }
function EqScaleCost(cost, percent: LongInt): LongInt;

{ weight of the unit: the vanilla weight scaled by the ratio of the two AverageSize values, at least 1 }
function EqScaleWeight(weight, avgUnit, avgBase: LongInt): LongInt;

{ table index of an item level (1..EQ_LEVELS) }
function EqLevel(level: LongInt): LongInt;

implementation

uses SysUtils, lang_num;

function EqNameHash(const name: WideString): LongWord;
var i, k, b: LongInt; c: LongWord; w: Word;
begin
  c := $FFFFFFFF;
  for i := 1 to Length(name) do
  begin
    w := Word(name[i]);
    for k := 0 to 1 do
    begin
      c := c xor ((w shr (8 * k)) and $FF);
      for b := 0 to 7 do
        if (c and 1) <> 0 then c := (c shr 1) xor $EDB88320 else c := c shr 1;
    end;
  end;
  Result := not c;
  if Result = 0 then Result := 1;
end;

function EqxPeek(data: PByte; size, pos: LongInt; out hash: LongWord): LongInt;
var m: LongWord;
begin
  hash := 0;
  Result := 0;
  if (data = nil) or (pos < 0) or (size < EQX_BLOCK_BYTES) or (pos > size - EQX_BLOCK_BYTES) then Exit;
  Move((data + pos)^, m, 4);
  if m <> LongWord(EQX_MAGIC) then Exit;
  Move((data + pos + 4)^, hash, 4);
  Result := EQX_BLOCK_BYTES;
end;

function EqParseNumbers(const s: WideString; count: LongInt; var vals: array of Double): Boolean;
var i, k, st: LongInt; tok: WideString; v: Double;
begin
  Result := False;
  if (count < 1) or (count - 1 > High(vals)) then Exit;
  k := 0;
  st := 1;
  for i := 1 to Length(s) + 1 do
    if (i > Length(s)) or (s[i] = ',') then
    begin
      tok := Copy(s, st, i - st);
      st := i + 1;
      if k >= count then Exit;                       { more numbers than expected }
      if not LnPositive(tok, v) then Exit;
      vals[k] := v;
      Inc(k);
    end;
  Result := k = count;
end;

function EqRoll(itemId: LongWord): Double;
var x: LongWord;
begin
  x := itemId * LongWord(2654435761);
  x := x xor (x shr 15);
  x := x * LongWord(2246822519);
  x := x xor (x shr 13);
  x := x * LongWord(3266489917);
  x := x xor (x shr 16);
  Result := x / 4294967296.0;
end;

function EqPick(const reg: TEqRegistry; kind, owner, ctx, gtl: LongInt; itemId: LongWord): LongInt;
var i: LongInt; u, acc, ch: Double;
begin
  Result := -1;
  if (ctx < 0) or (ctx >= EQ_CTX_COUNT) or (owner < 0) or (owner > 7) then Exit;
  u := EqRoll(itemId);
  acc := 0;
  for i := 0 to reg.Count - 1 do
  begin
    if reg.Defs[i].Kind <> kind then Continue;
    if (reg.Defs[i].OwnerMask and (LongWord(1) shl owner)) = 0 then Continue;
    ch := reg.Defs[i].Chance[ctx];
    if (ch <= 0) or (gtl < reg.Defs[i].MinGTL) or (gtl > reg.Defs[i].MaxGTL) then Continue;
    acc := acc + ch / 100.0;
    if u < acc then Exit(i);
  end;
end;

function EqParseOwners(const s: WideString; out mask: LongWord): Boolean;
var i, st, id: LongInt; tok: WideString; named: Boolean;
  function Id_(const n: WideString): LongInt;
  begin
    Result := -1;
    if n = 'Maloc' then Result := 0
    else if n = 'Peleng' then Result := 1
    else if (n = 'People') or (n = 'Human') then Result := 2
    else if (n = 'Fei') or (n = 'Feyan') then Result := 3
    else if n = 'Gaal' then Result := 4
    else if (n = 'Kling') or (n = 'Dominator') then Result := 5
    else if n = 'None' then Result := 6
    else if (n = 'PirateClan') or (n = 'Pirate') then Result := 7;
  end;
begin
  Result := True;
  mask := EQ_OWNERS_ANY;
  named := False;
  st := 1;
  tok := '';
  for i := 1 to Length(s) + 1 do
    if (i > Length(s)) or (s[i] = ',') then
    begin
      tok := Trim(Copy(s, st, i - st));
      st := i + 1;
      if tok = '' then Continue;
      if tok = 'Any' then begin mask := EQ_OWNERS_ANY; Exit; end;
      id := Id_(tok);
      if id < 0 then begin Result := False; mask := EQ_OWNERS_ANY; Exit; end;
      if not named then mask := 0;                 { the first named owner narrows "any" down }
      named := True;
      mask := mask or (LongWord(1) shl id);
    end;
end;

procedure EqSortByHash(var reg: TEqRegistry);
var i, j: LongInt; t: TEqDef;
begin
  for i := 1 to reg.Count - 1 do
  begin
    t := reg.Defs[i];
    j := i - 1;
    while (j >= 0) and (reg.Defs[j].Hash > t.Hash) do
    begin
      reg.Defs[j + 1] := reg.Defs[j];
      Dec(j);
    end;
    reg.Defs[j + 1] := t;
  end;
end;

function EqBuildName(const tpl, typeName: WideString): WideString;
const TOK = '<Type>';
var p: LongInt;
begin
  Result := tpl;
  p := Pos(TOK, Result);
  while p > 0 do
  begin
    Result := Copy(Result, 1, p - 1) + typeName + Copy(Result, p + Length(TOK), Length(Result));
    p := Pos(TOK, Result);
  end;
end;

function EqScaleCost(cost, percent: LongInt): LongInt;
var v: Int64;
begin
  v := (Int64(cost) * percent + 50) div 100;          { nearest whole }
  v := ((v + 5) div 10) * 10;                         { nearest ten }
  if v < 10 then v := 10;
  if v > $7FFFFFFF then v := $7FFFFFFF;
  Result := LongInt(v);
end;

function EqScaleWeight(weight, avgUnit, avgBase: LongInt): LongInt;
begin
  if (avgBase <= 0) or (avgUnit <= 0) then Exit(weight);
  Result := LongInt((Int64(weight) * avgUnit + avgBase div 2) div avgBase);
  if Result < 1 then Result := 1;
end;

function EqLevel(level: LongInt): LongInt;
begin
  Result := level;
  if Result < 1 then Result := 1;
  if Result > EQ_LEVELS then Result := EQ_LEVELS;
end;

end.
