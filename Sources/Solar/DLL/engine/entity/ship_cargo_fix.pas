unit ship_cargo_fix;
{ TShip.DropCargoUntilNotOverloaded assumes that a ship outside normal space
  can sell its cargo. In hyperspace there is no market, so the sale raises
  Error in TShip.ShopGoods (TStar.NextDay stage 2976).
  Defer unloading until the ship leaves hyperspace. No saved fields change.
  Enabled by DLLSettings.BugFix.HyperspaceCargo (or BugFix.All).
  Source: aShip.pas, DropCargoUntilNotOverloaded / InNormalSpace.
  ABI: ordinary Delphi register method, EAX=Self, no arguments. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface
function ShipCargoFix_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function ShipCargoFix_SelfTest: LongInt;
{$ENDIF}

implementation
uses gh_types, gh_client, sol_engine, bugfix, nd_core;

type TUnload = procedure(Self: Pointer); register;
var gOriginal: Pointer = nil;

procedure Dispatch(Self: Pointer; enabled: Boolean; original: Pointer);
begin
  if enabled and (TShip(Self).InHyperspace <> 0) then Exit;
  TUnload(original)(Self);
end;

procedure HkUnload(Self: Pointer); register;
begin
  Dispatch(Self, BugFixOn(bfHyperspaceCargo), gOriginal);
end;

function ShipCargoFix_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['F_TShip_DropCargoUntilNotOverloaded']) then
  begin GeLog('ship_cargo_fix: unload symbol missing -> vanilla'); Exit; end;
  Result := SolHookEntryAuto(Api, 'ShipCargoFix.Unload', GE_OWNER,
    GeSym('F_TShip_DropCargoUntilNotOverloaded'), '', @HkUnload, @gOriginal) = GH_OK;
end;

{$IFDEF GE_TESTHOOKS}
var testCalls: LongInt; testSelf: Pointer;
procedure TestOriginal(Self: Pointer); register;
begin
  Inc(testCalls);
  testSelf := Self;
end;

function ShipCargoFix_SelfTest: LongInt;
var ship: TShip;
begin
  Result := 0;
  ship := TShip(TShip.NewInstance);
  try
    testCalls := 0;
    testSelf := nil;
    ship.InHyperspace := 1;
    Dispatch(ship, True, @TestOriginal);
    if (testCalls <> 0) or (ship.InHyperspace <> 1) then Exit(1);
    Dispatch(ship, False, @TestOriginal);
    if (testCalls <> 1) or (testSelf <> Pointer(ship)) then Exit(2);
    ship.InHyperspace := 0;
    Dispatch(ship, True, @TestOriginal);
    if (testCalls <> 2) or (testSelf <> Pointer(ship)) then Exit(3);
    Dispatch(ship, False, @TestOriginal);
    if testCalls <> 3 then Exit(4);
  finally
    ship.FreeInstance;
  end;
end;
{$ENDIF}
end.
