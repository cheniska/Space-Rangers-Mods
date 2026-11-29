unit equip_kinds;
(* ============================================================================
  equip_kinds -- the table of the equipment CLASSES the custom-equipment framework knows (cargo hook, engine, fuel tanks, radar, scanner,
  repair robot, defense generator): the Slot= name, the vanilla text keys, the vanilla object size (the stat fields of a class lie below it; the
  framework's hash field lies at that offset) and the stats a definition overrides (Lang key of the table, offset of the field, storage type).
  The table is GENERATED (tools\gen_equip_kinds.py -> equip_kinds_tab.inc), together with the glue of the hooks; this unit only declares the
  types and the lookup. Pure data: no game access.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses equip_logic;

type
  TStatType = (stInt32, stByte, stInt8, stSingle);       { how the field is stored in the object }

  TStatDesc = record
    Key: WideString;           { the Lang table of the stat in Items.<Block>: eight values, one per level }
    Ofs: LongInt;              { offset of the field in the object }
    Typ: TStatType;
    Invert: Boolean;           { the table holds the complement of the stored value (the defense generator: 0.3 stored as 0.7) }
  end;

  TKindDesc = record
    Slot: WideString;          { the Slot= value of a definition }
    Prefix: WideString;        { vanilla text keys of the class: Items.<Slot>. }
    BaseKey: WideString;       { the vanilla AverageSize key }
    Size: LongWord;            { vanilla object size = offset of the framework's hash field }
    StatCount: LongInt;
    Stats: array[0..EQ_STATS - 1] of TStatDesc;
    FuelOfs: LongInt;          { >= 0: the field that mirrors the first stat when an item is created (the fuel tanks: Fuel = Capacity), else -1 }
  end;

var
  KindTab: array[0..EQ_KINDS - 1] of TKindDesc;

{ index of the class with this Slot= name, or -1 }
function KindBySlot(const slot: WideString): LongInt;

implementation

{$I equip_kinds_tab.inc}

function KindBySlot(const slot: WideString): LongInt;
var k: LongInt;
begin
  Result := -1;
  for k := 0 to EQ_KINDS - 1 do
    if KindTab[k].Slot = slot then Exit(k);
end;

initialization
  InitKindTable;

end.
