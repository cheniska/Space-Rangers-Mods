unit equip_owner;
{ Resolve live placement without storing a borrowed ship pointer in an item.
  Item.OwnerId is its manufacturer, never its owning ship. }
{$mode objfpc}{$H+}
interface
uses equip_logic,equip_slots;
function EquipOwnerOf(item, preferred, galaxy, player: Pointer): Pointer;
function EquipPlacementOf(item: Pointer; d: PEqDef; preferred,galaxy,player:Pointer; out placement:TEqPlacement):Boolean;
implementation
const
  LIST_ITEMS=$04; LIST_COUNT=$08;
  SHIP_INVENTORY=$3B8;
  GAL_STARS=$2C; GAL_PLANETS=$38; GAL_RANGERS=$3C;
  STAR_SHIPS=$2C; PLANET_WARRIORS=$114;
function Field(p: Pointer; ofs: PtrUInt): Pointer; inline;
begin
  Result := nil;
  if p <> nil then Result := PPointer(PtrUInt(p)+ofs)^;
end;
function Count(list: Pointer): LongInt; inline;
begin
  Result := 0;
  if list <> nil then Result := PLongInt(PtrUInt(list)+LIST_COUNT)^;
end;
function At(list: Pointer; i: LongInt): Pointer; inline;
begin Result := PPointer(PtrUInt(Field(list,LIST_ITEMS))+PtrUInt(i)*SizeOf(Pointer))^; end;
function Contains(ship, item: Pointer): Boolean;
var list: Pointer; i: LongInt;
begin
  Result := False; list := Field(ship,SHIP_INVENTORY);
  for i := 0 to Count(list)-1 do if At(list,i)=item then Exit(True);
end;
function InShips(list, item: Pointer): Pointer;
var i: LongInt; ship: Pointer;
begin
  Result := nil;
  for i := 0 to Count(list)-1 do
  begin ship := At(list,i); if Contains(ship,item) then Exit(ship); end;
end;
function EquipOwnerOf(item, preferred, galaxy, player: Pointer): Pointer;
var list, owner: Pointer; i: LongInt;
begin
  Result := nil;
  if item=nil then Exit;
  if Contains(preferred,item) then Exit(preferred);
  if (player<>preferred) and Contains(player,item) then Exit(player);
  if galaxy=nil then Exit;
  Result := InShips(Field(galaxy,GAL_RANGERS),item); if Result<>nil then Exit;
  list := Field(galaxy,GAL_STARS);
  for i := 0 to Count(list)-1 do
  begin
    owner := InShips(Field(At(list,i),STAR_SHIPS),item);
    if owner<>nil then Exit(owner);
  end;
  list := Field(galaxy,GAL_PLANETS);
  for i := 0 to Count(list)-1 do
  begin
    owner := InShips(Field(At(list,i),PLANET_WARRIORS),item);
    if owner<>nil then Exit(owner);
  end;
end;

function EquipPlacementOf(item:Pointer;d:PEqDef;preferred,galaxy,player:Pointer;out placement:TEqPlacement):Boolean;
const ITEM_EQUIPPED=$49;
begin
  placement.Item:=item;placement.Ship:=nil;placement.Installed:=False;
  EqVanillaSlot('',placement.Slot);
  Result:=(item<>nil) and (d<>nil);
  if not Result then Exit;
  Result:=EqVanillaSlot(d^.SlotName,placement.Slot) and EqSlotAccepts(placement.Slot,d^.Kind);
  if not Result then Exit;
  if (preferred<>nil) and (PByte(PtrUInt(item)+ITEM_EQUIPPED)^<>0) and
    (Field(preferred,placement.Slot.CacheOffset)=item) then placement.Ship:=preferred
  else placement.Ship:=EquipOwnerOf(item,preferred,galaxy,player);
  placement.Installed:=(placement.Ship<>nil) and (PByte(PtrUInt(item)+ITEM_EQUIPPED)^<>0)
    and (Field(placement.Ship,placement.Slot.CacheOffset)=item);
end;
end.
