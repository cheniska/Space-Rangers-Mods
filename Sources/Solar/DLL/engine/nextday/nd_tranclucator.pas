unit nd_tranclucator;
{ ============================================================================
  nd_tranclucator -- port of the engine function from the legacy NextDayEngine (source tranclucator_nextday.inc).
  TTranclucator.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling;

procedure TTranclucator_NextDay_Full(Ship: TShip);
procedure TTranclucator_NextDayLogic_Full(Ship: TShip);
procedure TTranclucator_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);

implementation


procedure TTranclucator_NextDay_Full(Ship: TShip);
begin
  Ship.NextDay;                                       { inherited -> TShip.NextDay }
  if (Ship.ScriptShip <> nil) and Ship.HasScriptControl then
  begin
    ScriptNextDay(Ship);
    if Ship.ScriptShip <> nil then
      Exit;
  end;
  TTranclucator_NextDayLogic_Full(Ship);
  if (Ship.ScriptShip <> nil) and not Ship.HasScriptControl then
    ScriptNextDay(Ship);
end;

procedure TTranclucator_NextDayLogic_Full(Ship: TShip);
var OwnerShip: Pointer;
begin
  if (Ship.GetEngine = nil) or (Ship.GetFuelTanks = nil) then
    TranclucatorEquipEssentialInventory(Ship);
  OwnerShip := PPointer(PtrUInt(Ship) + $4D8)^;
  if (PByte(PtrUInt(Ship) + $4DE)^ <> 0) or (OwnerShip = nil) then   { AutoArrange }
  begin
    Ship.AutoEquipInventory;
    Ship.AutoEquipArtefacts;
  end;
  VCall(Ship, $60);                                   { RepairBrokenEquipmentAtLocation }
  if Ship.IsOnPlanet or Ship.IsDockedToShip then
  begin
    if PByte(PtrUInt(Ship) + $4DF)^ <> 0 then          { StoreOnLanding }
    begin
      if not TranclucatorConvertToStoredArtefact(Ship) then
        TranclucatorUnloadCargoForPlayerOwner(Ship);
    end
    else
    begin
      TranclucatorUnloadCargoForPlayerOwner(Ship);
      if Ship.CargoFreeSpace < 0 then
      begin
        Ship.DropCargoUntilNotOverloaded;
        if Ship.CargoFreeSpace < 0 then
          TranclucatorConvertToStoredArtefact(Ship)
        else
          Ship.OrderTakeoff;
      end;
    end;
  end
  else if Ship.InNormalSpace then
  begin
    VCall(Ship, $20);                                 { AssignWeaponTargetsInStar }
    if Ship.CargoFreeSpace < 0 then
      Ship.DropCargoUntilNotOverloaded
    else if not ((PByte(PtrUInt(Ship) + $4DD)^ <> 0)                     { SeekItems }
                 and (Ship.CargoFreeSpace > 0)
                 and TranclucatorTryCollectPreferredFloatingLoot(Ship, 50)) then
      if not ((PByte(PtrUInt(Ship) + $4DD)^ <> 0) and TranclucatorTryLandForStorage(Ship)) then
        if (PByte(PtrUInt(Ship) + $4DC)^ <> 0) and (OwnerShip <> nil) then   { FollowOwner }
          nd_order_follow_ship(Ship, OwnerShip, 0, 0)
        else if Ship.OrderAbsolute = 0 then
          TranclucatorUpdateFreeFlightOrder(Ship);
  end;
end;
procedure TTranclucator_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin TTranclucator_NextDay_Full(TShip(SelfPtr)); end;

end.
