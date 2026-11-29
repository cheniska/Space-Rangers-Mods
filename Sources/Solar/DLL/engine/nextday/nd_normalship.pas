unit nd_normalship;
{ ============================================================================
  nd_normalship -- port of the engine function from the legacy NextDayEngine (source normalship_nextday.inc).
  TNormalShip.NextDay (shared base)
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship;

procedure TNormalShip_NextDay_Full(Ship: TShip);

implementation

{ ============================================================================
  TNormalShip.NextDay -- aNormalShip.pas:266-318, transcribed from the real
  GAMESOURCE Delphi source. Every field offset and helper ABI below was
  verified against live disasm of 0x73E328 (TNormalShip.NextDay -- was
  misnamed "MB_TNormalShip_PreDaySetup" in IDA, fixed this session). See
  kr_engine.pas's "TNormalShip.NextDay support" block for the trampolines,
  and [[fpc_reimpl_pilot_ship_subclass_nextday]] memory for the full
  address-discovery trail (VMT-slot layout math, 3 stale/swapped IDA names
  caught and fixed along the way).

  This is the shared base that TPirate/TRanger/TTransport/TWarrior's own
  NextDay all call in place of `inherited NextDay` (TNormalShip does NOT
  override NextDayLogic -- confirmed: none of those 4 subclasses' own
  NextDayLogic call `inherited NextDayLogic`, so there is no
  TNormalShip.NextDayLogic to port).

  Deliberate deviation (same as every other port in this project, see
  ship_nextday.inc's header): the outer try/except that logs the exception
  and re-raises "Error in procedure TNormalShip.NextDay <name> label = N" is
  not reproduced -- an FPC try/except cannot catch a Delphi exception.
  ============================================================================ }
procedure TNormalShip_NextDay_Full(Ship: TShip);
var
  MessageText: WideString;
begin
  Ship.NextDay;   { inherited NextDay -> TShip.NextDay (ship_nextday.inc) }

  if Ship.InHyperspace <> 0 then
    ResetCurrentSystemKills(Ship);

  if (Pointer(GetPlayer) = Pointer(Ship))
      and not ProcessPendingPlayerFollowTargeting(Pointer(GetPlayer)) then
    Exit;

  if (Ship.CurrentPlanet <> nil)
      and (PendingLiberationCeremonyPlanet(Ship) = Pointer(Ship.CurrentPlanet)) then
    NormalShipCollectLiberationRewards(Ship);

  RecomputeFearState(Ship);

  if (GetPlayer <> nil)
      and (Pointer(GetPlayer.CurrentStar) = Pointer(Ship.CurrentStar))
      and (Ship.Order <> soNoneK)
      and PlayerStarDayPrepared
      and (TurnsSinceLastShipMessage > 5)
      and (((LongInt(Ship.Seed) * Galaxy.CurrentTurn) mod 7) = 0)
      and Ship.InNormalSpace
      and GetPlayer.InNormalSpace
      and (PointDistance(Ship.PositionX, Ship.PositionY,
              GetPlayer.PositionX, GetPlayer.PositionY) < Ship.GetRadarRange)
      and not PlayerAutomaticControl
      and not ProcessPendingPlayerFollowTargeting(Pointer(GetPlayer))
      and (Ship.ScriptShip = nil)
      and (Ship.LiberationGroup = nil) then
  begin
    NormalShipSelectSituationalMessage(Ship, True, MessageText);
    if MessageText <> '' then
      ShowMessageToPlayer(Ship, MessageText);
  end;

  NormalShipUpdateRelationsForNearbyCombat(Ship);
end;

end.
