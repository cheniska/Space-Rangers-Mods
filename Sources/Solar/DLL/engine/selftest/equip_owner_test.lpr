program equip_owner_test;
{$mode objfpc}{$H+}
uses SysUtils, equip_owner, equip_logic, equip_slots;
type
  TMem = array[0..1023] of Byte;
  TPtrArray = array[0..3] of Pointer;
var ship1,ship2,gal,star,planet,l1,l2,stars,ships,planets,warriors:TMem;
    a1,a2,ast,ash,apl,aw:TPtrArray;
    item:array[0..127]of Byte;
    d:TEqDef;p:TEqPlacement;
    fails:LongInt=0;
procedure Put(var mem:TMem; ofs:LongInt; p:Pointer);
begin PPointer(@mem[ofs])^:=p; end;
procedure List(var mem:TMem; var arr:TPtrArray; p:Pointer);
begin arr[0]:=p; Put(mem,4,@arr[0]); PLongInt(@mem[8])^:=1; end;
procedure Check(ok:Boolean; const msg:string);
begin if not ok then begin Inc(fails);WriteLn('FAIL ',msg);end;end;
begin
  List(l1,a1,nil); List(l2,a2,@item);
  Put(ship1,$3B8,@l1); Put(ship2,$3B8,@l2);
  d.Kind:=EQ_KIND_ENGINE;d.SlotName:='Engine';item[$49]:=1;Put(ship2,$100,@item);
  Check(EquipPlacementOf(@item,@d,@ship2,nil,@ship1,p) and p.Installed and
    (p.Ship=@ship2) and (p.Slot.Name='Engine'),'placement joins definition, slot and owner');
  Put(ship2,$100,nil);
  Check(EquipPlacementOf(@item,@d,@ship2,nil,@ship1,p) and not p.Installed,'equipped flag alone does not create a slot');
  Check(EquipOwnerOf(@item,@ship2,nil,@ship1)=@ship2,'NPC event keeps its owner');
  Check(EquipOwnerOf(@item,@ship1,nil,@ship2)=@ship2,'incorrect preferred ship is rejected');
  Check(EquipOwnerOf(nil,@ship2,nil,@ship1)=nil,'nil item has no owner');
  List(stars,ast,@star); List(ships,ash,@ship2);
  Put(gal,$2C,@stars); Put(star,$2C,@ships);
  Check(EquipOwnerOf(@item,nil,@gal,@ship1)=@ship2,'find owner in star ship list');
  PLongInt(@ships[8])^:=0;
  List(planets,apl,@planet); List(warriors,aw,@ship2);
  Put(gal,$38,@planets); Put(planet,$114,@warriors);
  Check(EquipOwnerOf(@item,nil,@gal,@ship1)=@ship2,'find docked garrison owner');
  PLongInt(@l2[8])^:=0;
  Check(EquipOwnerOf(@item,nil,@gal,@ship1)=nil,'no stale owner after item transfer');
  if fails<>0 then Halt(1);
  WriteLn('equip_owner_test: ALL PASSED');
end.
