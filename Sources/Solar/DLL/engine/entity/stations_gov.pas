unit stations_gov;
{ SolStationsGov: choose a station's pilot race before vanilla derives OwnerId,
  relations, name and equipment from it. The mod supplies both race IDs in Lang.
  Missing/disabled/invalid settings leave the vanilla selection untouched.
  Only newly created stations are affected; save loading keeps the saved race. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function StationsGov_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, gg_types;

const
  { TShipType, aGalaxyStruct.pas. Custom stations are mapped to the ranger
    center by TRuins.Init and are deliberately outside this mod's scope. }
  STATION_BK = 10;
  STATION_MC = 11;
  STATION_CB = 12;
  FIRST_COALITION_RACE = 0;
  LAST_COALITION_RACE = 4;

type
  { aConst.SeededRandomIntRange: EAX=minimum, EDX=maximum, ECX=seed. }
  TSeededRange = function(MinV, MaxV: LongInt; Seed: LongWord): LongInt; register;

var
  gSeededRange: Pointer = nil;
  gOrigSelect: Pointer = nil;

function ValidRace(value: LongInt): Boolean; inline;
begin
  Result := (value >= FIRST_COALITION_RACE) and (value <= LAST_COALITION_RACE);
end;

procedure ApplyStationRace(station: Pointer); register;
var
  stationKey, prefix: WideString;
  originalRace, addedRace, roll: LongInt;
begin
  if (station = nil) or (LangGetInt('DLLSettings.StationsGov.Enable', 0) = 0) then Exit;
  case ShipTypeP(station)^ of
    STATION_BK: stationKey := 'BK';
    STATION_MC: stationKey := 'MC';
    STATION_CB: stationKey := 'CB';
  else
    Exit;
  end;
  prefix := 'DLLSettings.StationsGov.' + stationKey + '.';
  originalRace := LangGetInt(prefix + 'OriginalRace', -1);
  addedRace := LangGetInt(prefix + 'AddedRace', -1);
  if not ValidRace(originalRace) or not ValidRace(addedRace) or (originalRace = addedRace) then Exit;
  { The ship Seed is assigned in TShip.Create before TRuins.Init. A seeded
    0..1 draw gives equal odds without advancing the station's RandomState,
    which vanilla subsequently uses for its name and equipment. }
  roll := TSeededRange(gSeededRange)(0, 1, LongWord(ShipSeedP(station)^));
  if roll = 0 then ShipPilotRaceP(station)^ := Byte(originalRace)
  else ShipPilotRaceP(station)^ := Byte(addedRace);
end;

{ BUILD-SPECIFIC FACT (2026-10-26, TDS 6ADF851C): at this site in
  TRuins.CreateAndEquip, [ebp-4] is Self. The three paths choosing PilotRace
  join here. The displaced instructions read Self.PilotRace into EAX for the
  following RaceToOwner call. Preserve the caller's registers and flags. }
procedure StationRaceSelectHook; assembler; nostackframe;
asm
  pushfd
  pushad
  mov  eax, [ebp-4]
  call ApplyStationRace
  popad
  popfd
  jmp  dword ptr [gOrigSelect]
end;

function StationsGov_Install: Boolean;
const
  { mov eax,[ebp-4]; movzx eax,byte ptr [eax+408h]. The verified frame slot
    and PilotRace offset are part of this site's build-specific pattern. }
  SelectPattern = '8B 45 FC 0F B6 80 08 04 00 00';
begin
  Result := False;
  if not GeSymsOk(['SITE_STATIONS_GOV_SELECT', 'F_Rnd']) then
  begin GeLog('StationsGov: symbols missing -> vanilla station races'); Exit; end;
  gSeededRange := Pointer(GeSym('F_Rnd'));
  Result := SolHookSiteAuto(Api, 'StationsGov.Select', GE_OWNER,
    GeSym('SITE_STATIONS_GOV_SELECT'), SelectPattern,
    @StationRaceSelectHook, @gOrigSelect) = GH_OK;
  if not Result then GeLog('StationsGov: selection site refused -> vanilla station races');
end;

end.
