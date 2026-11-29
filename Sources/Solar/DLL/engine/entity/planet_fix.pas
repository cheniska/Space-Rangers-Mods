unit planet_fix;
{ ============================================================================
  planet_fix -- guard for the planet research screen. TfPlanetNO.ResearchMapMouseMove reads Player.CurrentPlanet
  .SurfaceLootEntries with no nil check; a mouse move that reaches the screen while the player has no current planet
  (the landing / takeoff transition) dies with "Read of address 0000013C" (AV @0x7E872E, reported on a plain flight to
  a planet, not reproducible). With the fix on the handler returns at once (nothing to hover over), otherwise the
  original runs unchanged. Bug fix: acts only when Lang DLLSettings.BugFix.PlanetMouseNull is on (see bugfix.pas).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function PlanetFix_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, bugfix;

const
  OFS_CURRENT_PLANET = $1C;      { TShip.CurrentPlanet }

var
  gOrigMouseMove: Pointer = nil;
  gOrigRelationsTail: Pointer = nil;
  gFreeRelations: Pointer = nil;
  gPlayerFn: PtrUInt = 0;

type
  TFnPlayer = function: Pointer; register;

function ShouldSkip: Boolean; register;
var pl: Pointer;
begin
  Result := False;
  if not BugFixOn(bfPlanetMouseNull) then Exit;
  pl := TFnPlayer(Pointer(gPlayerFn))();
  Result := (pl = nil) or (PPointer(PByte(pl) + OFS_CURRENT_PLANET)^ = nil);
end;

{ ResearchMapMouseMove(Self=EAX, Sender=EDX, KeyState=ECX, Point: TPoint on the stack, callee cleans 8) }
procedure HkMouseMove; assembler; nostackframe;
asm
  push eax
  push edx
  push ecx
  call ShouldSkip
  test al, al                        { pop does not touch the flags }
  pop  ecx
  pop  edx
  pop  eax
  jnz  @skip
  jmp  dword ptr [gOrigMouseMove]
@skip:
  ret  8
end;

{ The native destructor already deleted all entries. The list itself is
  still owned by the planet in EBX at this verified tail site. }
procedure HkReleaseRelations; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, [ebx + $10C]
  mov dword ptr [ebx + $10C], 0
  call dword ptr [gFreeRelations]
  popad
  popfd
  jmp dword ptr [gOrigRelationsTail]
end;

function PlanetFix_Install: Boolean;
begin
  Result := False;
  if (gOrigRelationsTail = nil) and GeSymsOk(['PlanetFix.RelationsAfterClear', 'F_TObjectFree']) then
  begin
    gFreeRelations := Pointer(GeSym('F_TObjectFree'));
    if SolHookSiteAuto(Api, 'PlanetFix.ReleaseRangerRelations', GE_OWNER,
       GeSym('PlanetFix.RelationsAfterClear'), '83 BB 44 01 00 00 00',
       @HkReleaseRelations, @gOrigRelationsTail) <> GH_OK then
      GeLog('planet_fix: could not install RangerRelations cleanup');
  end;
  if not GeSymsOk(['TfPlanetNO.ResearchMapMouseMove', 'F_Player']) then
  begin GeLog('planet_fix: symbols missing -> no planet mouse-move guard'); Exit; end;
  gPlayerFn := GeSym('F_Player');
  Result := SolHookEntryAuto(Api, 'PlanetFix.ResearchMapMouseMove', GE_OWNER, GeSym('TfPlanetNO.ResearchMapMouseMove'),
                             '', @HkMouseMove, @gOrigMouseMove) = GH_OK;
end;

end.
