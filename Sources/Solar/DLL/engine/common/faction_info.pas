unit faction_info;
{ ============================================================================
  faction_info -- the ONE place the faction entities (gov_rulers, planet_card, landing) read the live planet / star / owner
  data from, and the one rule "which CustomFaction tag does a planet have":

      the planet's OWN tag first, then its star's tag   (TagCandidates)

  Every consumer walks the same list: the ruler panel (Gov<Tag>), the city background (Main GovCity.<Tag>), the faction name
  (Lang Race.Name.<Tag>) and the landing permission (the keyword CanBeLanded in either tag).
  A docked STATION (TRuins, a TShip) has the same: its faction tag is the script faction name (ScriptShip.StateText, what
  ShipCustomFaction sets), then its star's tag (StationTagCandidates); its string type is TypeNameOverrideKey.
  Struct offsets come from gg_types (TGgPlanet / TGgStar / TGgShip); the pure rules live in faction_logic.

  Log: the family channel 'Factions' (sol_log; Lang DLLSettings.Log.Factions covers GovRulers, Landing and PlanetCard).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses sol_log, faction_logic;

const
  MIN_POINTER  = $10000; { below this a "pointer" is a small integer / nil }
  LOG_FAMILY   = 'Factions';   { the parent log channel of the faction entities }

type
  TTagList = TWideList;

{ a live object pointer (not nil, not a small integer) }
function IsObj(p: Pointer): Boolean;
{ the WideString text a tag field points to; '' for nil }
function TagText(tagWs: Pointer): WideString;
{ the planet's own tag / the tag of its star ('' when none) }
function PlanetTagText(planet: Pointer): WideString;
function StarTagText(planet: Pointer): WideString;
{ the tags a planet's content may be keyed by, in order: own, then the star's; only the usable ones (faction_logic.TagUsable) }
function TagCandidates(planet: Pointer): TTagList;
{ the station's tags, in order: its script faction name (not the bare SubFactionFixedStanding marker), then its star's tag; only
  the usable ones }
function StationTagCandidates(station: Pointer): TTagList;
{ the station's string type (TypeNameOverrideKey; '' = a vanilla type) }
function StationTypeKey(station: Pointer): WideString;
{ the name of a station type for panel names ('RC' 'PB' 'WB' ...; '' when unavailable) }
function ShipTypeName(typeId: LongInt): WideString;
{ the planet may be landed on by its faction: the keyword CanBeLanded in the planet's or its star's tag }
function PlanetFactionLandable(planet: Pointer): Boolean;
{ InternalName of the g_OwnerInfo row i ('' when unavailable); for the races 0..4 it is the race name }
function OwnerInternalName(i: LongInt): WideString;

{ the family log channel (an entity makes its own with LogChannel(name, LOG_FAMILY)) }
function FactionsLog: PLogChannel;

implementation

uses gh_types, sol_engine, sol_lang, gg_types;

const
  OWNERINFO_STRIDE = $20;     { g_OwnerInfo record size; +0 = the InternalName WideString }

  SHIPTYPE_COUNT    = 32;     { the table of the type names is indexed by the byte type id; ids above are not looked up }
  MARKER_FIXED      = 'SubFactionFixedStanding';   { the engine's HasNamedScriptFaction: this bare marker names no faction }

var
  gOwnerInfo: PtrUInt = 0;
  gShipTypeNames: PtrUInt = 0;

function IsObj(p: Pointer): Boolean;
begin
  Result := PtrUInt(p) >= MIN_POINTER;
end;

function TagText(tagWs: Pointer): WideString;
begin
  if tagWs = nil then Result := '' else Result := WideString(PWideChar(tagWs));
end;

function PlanetTagText(planet: Pointer): WideString;
begin
  Result := '';
  if IsObj(planet) then Result := TagText(PlanetTagP(planet)^);
end;

function StarTagText(planet: Pointer): WideString;
var star: Pointer;
begin
  Result := '';
  if not IsObj(planet) then Exit;
  star := PlanetStarP(planet)^;
  if IsObj(star) then Result := TagText(StarTagP(star)^);
end;

procedure Reject(const tag: WideString);
begin
  if tag = '' then Exit;
  LogProblem(FactionsLog, 'the tag "' + AnsiString(tag) + '" cannot key content (a "." or ":" in it, or it ends with "_<digits>") -> vanilla');
end;

{ the usable ones of two tags (a first, then b when different); the unusable non-empty ones are logged once }
function UsableTags(const a, b: WideString): TTagList;
begin
  SetLength(Result, 0);
  if not TagUsable(a) then Reject(a);
  if not TagUsable(b) then Reject(b);
  if TagUsable(a) then begin SetLength(Result, 1); Result[0] := a; end;
  if TagUsable(b) and (b <> a) then begin SetLength(Result, Length(Result) + 1); Result[High(Result)] := b; end;
end;

function TagCandidates(planet: Pointer): TTagList;
begin
  Result := UsableTags(PlanetTagText(planet), StarTagText(planet));
end;

function StationTagCandidates(station: Pointer): TTagList;
var scr, star: Pointer; a, b: WideString;
begin
  a := '';
  b := '';
  if IsObj(station) then
  begin
    scr := ShipScriptObjP(station)^;
    if IsObj(scr) then a := TagText(ScriptTagP(scr)^);
    if a = MARKER_FIXED then a := '';
    star := ShipCurStarP(station)^;
    if IsObj(star) then b := TagText(StarTagP(star)^);
  end;
  Result := UsableTags(a, b);
end;

function StationTypeKey(station: Pointer): WideString;
begin
  Result := '';
  if IsObj(station) then Result := TagText(ShipTypeKeyP(station)^);
end;

function ShipTypeName(typeId: LongInt): WideString;
var base: Pointer;
begin
  Result := '';
  if (typeId < 0) or (typeId >= SHIPTYPE_COUNT) then Exit;
  if gShipTypeNames = 0 then gShipTypeNames := GeSym('G_ShipTypeNames');
  if gShipTypeNames = 0 then Exit;
  base := PPointer(gShipTypeNames)^;
  if not IsObj(base) then Exit;
  Result := TagText(PPointer(PtrUInt(base) + LongWord(typeId) * 4)^);
end;

function PlanetFactionLandable(planet: Pointer): Boolean;
var star: Pointer;
begin
  Result := False;
  if not IsObj(planet) then Exit;
  if TagCanBeLanded(PlanetTagP(planet)^) then begin Result := True; Exit; end;
  star := PlanetStarP(planet)^;
  if IsObj(star) then Result := TagCanBeLanded(StarTagP(star)^);
end;

function OwnerInternalName(i: LongInt): WideString;
var base, p: Pointer;
begin
  Result := '';
  if (i < 0) or (i >= OWNER_COUNT) then Exit;
  if gOwnerInfo = 0 then gOwnerInfo := GeSym('G_OwnerInfo');
  if gOwnerInfo = 0 then Exit;
  base := PPointer(gOwnerInfo)^;
  if not IsObj(base) then Exit;
  p := PPointer(PtrUInt(base) + LongWord(i) * OWNERINFO_STRIDE)^;
  if p <> nil then Result := WideString(PWideChar(p));
end;

function FactionsLog: PLogChannel;
begin
  Result := LogChannel(LOG_FAMILY);
end;

end.
