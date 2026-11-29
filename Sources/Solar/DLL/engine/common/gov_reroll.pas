unit gov_reroll;
(* ============================================================================
  gov_reroll -- the seam between the NextDay port (nextday\nd_planet) and the regime entity (entity\gov_regime).

  Two places of the engine give a planet a RANDOM vanilla regime (0..4) outside of the generation and the revolution:
    kind 0  TPlanet.NextDay: a dominator stands on a planet of the Keller research star -> 20 % per ship per day: Government := Random(0..4)
    kind 1  the liberation of a pirate planet (TStar_UpdateBattleState_And_PlanetOwners): Government := Random(0..4) before the owner changes
  gov_regime puts its pick here; where it has none (no Lang rolls, or it is not installed) the engine's own value stands.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  GOVREROLL_DOMINATOR = 0;
  GOVREROLL_LIBERATED = 1;

type
  { planet = the address of the TPlanet, vanilla = the engine's own random regime 0..4; returns the regime to store }
  TGovRerollFn = function(planet: PtrUInt; vanilla, kind: LongInt): LongInt;

var
  GovRerollFn: TGovRerollFn = nil;

function GovReroll(planet: PtrUInt; vanilla, kind: LongInt): LongInt;

implementation

function GovReroll(planet: PtrUInt; vanilla, kind: LongInt): LongInt;
begin
  if Assigned(GovRerollFn) then Result := GovRerollFn(planet, vanilla, kind) else Result := vanilla;
end;

end.
