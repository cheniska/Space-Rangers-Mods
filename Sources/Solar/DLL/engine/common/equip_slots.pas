unit equip_slots;
{ Slot definitions are independent of item definitions and live placements.
  This adapter describes only the seven existing vanilla equipment slots.
  Extra slots need their own storage, UI and engine consumers; never extend
  the game's fixed EquipmentCache or weapon array in place. }
{$mode objfpc}{$H+}
interface
uses equip_logic;
type
  TEqSlotDef = record
    Name: WideString;
    Kind: LongInt;
    Ordinal: LongInt;
    CacheOffset: PtrUInt; { vanilla adapter only; never an extra-slot storage address }
  end;
  TEqPlacement = record
    Ship, Item: Pointer;
    Slot: TEqSlotDef;
    Installed: Boolean;
  end;
function EqVanillaSlot(const name: WideString; out slot: TEqSlotDef): Boolean;
function EqSlotAccepts(const slot: TEqSlotDef; kind: LongInt): Boolean;
implementation
const
  Names: array[0..EQ_KINDS-1] of WideString =
    ('CargoHook','Engine','FuelTanks','Radar','Scaner','RepairRobot','DefGenerator');
  CacheOffsets: array[0..EQ_KINDS-1] of PtrUInt =
    ($110,$100,$FC,$104,$108,$10C,$114); { aShip.TShipEquipmentCache }
function EqVanillaSlot(const name: WideString; out slot: TEqSlotDef): Boolean;
var k: LongInt;
begin
  slot.Name := ''; slot.Kind := -1; slot.Ordinal := 0; slot.CacheOffset:=0;
  for k := 0 to EQ_KINDS-1 do
    if name = Names[k] then
    begin slot.Name := name; slot.Kind := k; slot.Ordinal := 1; slot.CacheOffset:=CacheOffsets[k]; Exit(True); end;
  Result := False;
end;
function EqSlotAccepts(const slot: TEqSlotDef; kind: LongInt): Boolean;
begin
  Result := (slot.Name <> '') and (slot.Ordinal > 0) and
    (kind >= 0) and (kind < EQ_KINDS) and (slot.Kind = kind);
end;
end.
