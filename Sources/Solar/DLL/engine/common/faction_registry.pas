unit faction_registry;
{ ============================================================================
  faction_registry -- the ONE table of the custom factions the mod script registers (PURE, host-testable).
  A faction is its CustomFaction tag (the whole WideString). One entry per tag carries both halves a script may set, each
  optional and cleared on its own:
    ALLIANCE  (CustomFactionAdd / Clear)   tag -> alliance group: the same group = allies (entity factions)
    SPAWN     (CustomFactionSpawn / Clear) tag -> (script TGroup index, standing, owning TScript): a ship born on a planet of the
                                           tag is bound into the group (entity faction_spawn)
  The two halves share the name lookup, the limits and the slot; a tag with only one half set is valid. An entry with no half
  left is dropped. Process-runtime state, like every registry of the mod scripts.
  ============================================================================ }

{$mode objfpc}{$H+}

interface

const
  FREG_MAX      = 16;
  FREG_NAMELEN  = 64;
  FREG_STANDING_NONE = -1;   { leave the ship's own standing }

type
  TFactionEntry = record
    ch: array[0..FREG_NAMELEN - 1] of WideChar;
    n: LongInt;
    hasAlliance: Boolean;
    alliance: LongInt;       { alliance group: the same number = allies }
    hasSpawn: Boolean;
    group: LongInt;          { script TGroup index the ship is bound into (what ShipJoin receives) }
    standing: LongInt;       { 0..9 written to the ship's CurStanding, FREG_STANDING_NONE = untouched }
    script: PtrUInt;         { the TScript that registered the spawn half (the running script at registration) }
  end;
  TFactionRegistry = record
    count: LongInt;
    e: array[0..FREG_MAX - 1] of TFactionEntry;
  end;

var
  { the registry of the running game (the entities share it) }
  GFactions: TFactionRegistry;

procedure FregClear(var r: TFactionRegistry);
{ any entry of the tag, -1 = none }
function FregFind(const r: TFactionRegistry; chars: PWideChar; n: LongInt): LongInt;

{ alliance half: returns the entry index or -1 (empty / too long name, table full) }
function FregSetAlliance(var r: TFactionRegistry; chars: PWideChar; n, alliance: LongInt): LongInt;
procedure FregClearAlliance(var r: TFactionRegistry);
{ the entry of the tag when it has an alliance, -1 otherwise }
function FregAllianceFind(const r: TFactionRegistry; chars: PWideChar; n: LongInt): LongInt;
function FregAllianceCount(const r: TFactionRegistry): LongInt;

{ spawn half: returns the entry index or -1 (empty / too long name, bad group, table full) }
function FregSetSpawn(var r: TFactionRegistry; chars: PWideChar; n, group, standing: LongInt; script: PtrUInt): LongInt;
procedure FregClearSpawn(var r: TFactionRegistry);
function FregSpawnFind(const r: TFactionRegistry; chars: PWideChar; n: LongInt): LongInt;
function FregSpawnFindW(const r: TFactionRegistry; const w: WideString): LongInt;
function FregSpawnCount(const r: TFactionRegistry): LongInt;
{ a script-given standing -> what is stored: 0..9 as is, anything else = FREG_STANDING_NONE }
function FregStanding(v: LongInt): LongInt;

implementation

function NameEq(const c: TFactionEntry; chars: PWideChar; n: LongInt): Boolean;
var j: LongInt;
begin
  Result := False;
  if c.n <> n then Exit;
  for j := 0 to n - 1 do if c.ch[j] <> chars[j] then Exit;
  Result := True;
end;

procedure FregClear(var r: TFactionRegistry);
begin
  r.count := 0;
end;

function FregStanding(v: LongInt): LongInt;
begin
  if (v >= 0) and (v <= 9) then Result := v else Result := FREG_STANDING_NONE;
end;

function FregFind(const r: TFactionRegistry; chars: PWideChar; n: LongInt): LongInt;
var k: LongInt;
begin
  Result := -1;
  if (chars = nil) or (n <= 0) or (n > FREG_NAMELEN) then Exit;
  for k := 0 to r.count - 1 do
    if NameEq(r.e[k], chars, n) then begin Result := k; Exit; end;
end;

{ the entry of the tag, created (both halves off) when new; -1 when it cannot be }
function Slot(var r: TFactionRegistry; chars: PWideChar; n: LongInt): LongInt;
var j: LongInt;
begin
  Result := FregFind(r, chars, n);
  if Result >= 0 then Exit;
  if (chars = nil) or (n <= 0) or (n > FREG_NAMELEN) or (r.count >= FREG_MAX) then Exit;
  Result := r.count;
  for j := 0 to n - 1 do r.e[Result].ch[j] := chars[j];
  r.e[Result].n := n;
  r.e[Result].hasAlliance := False;
  r.e[Result].alliance := 0;
  r.e[Result].hasSpawn := False;
  r.e[Result].group := 0;
  r.e[Result].standing := FREG_STANDING_NONE;
  r.e[Result].script := 0;
  Inc(r.count);
end;

{ drop the entries that have no half left (the order of the others is kept) }
procedure Compact(var r: TFactionRegistry);
var i, k: LongInt;
begin
  k := 0;
  for i := 0 to r.count - 1 do
    if r.e[i].hasAlliance or r.e[i].hasSpawn then
    begin
      if k <> i then r.e[k] := r.e[i];
      Inc(k);
    end;
  r.count := k;
end;

function FregSetAlliance(var r: TFactionRegistry; chars: PWideChar; n, alliance: LongInt): LongInt;
begin
  Result := Slot(r, chars, n);
  if Result < 0 then Exit;
  r.e[Result].hasAlliance := True;
  r.e[Result].alliance := alliance;
end;

procedure FregClearAlliance(var r: TFactionRegistry);
var i: LongInt;
begin
  for i := 0 to r.count - 1 do r.e[i].hasAlliance := False;
  Compact(r);
end;

function FregAllianceFind(const r: TFactionRegistry; chars: PWideChar; n: LongInt): LongInt;
begin
  Result := FregFind(r, chars, n);
  if (Result >= 0) and (not r.e[Result].hasAlliance) then Result := -1;
end;

function FregAllianceCount(const r: TFactionRegistry): LongInt;
var i: LongInt;
begin
  Result := 0;
  for i := 0 to r.count - 1 do if r.e[i].hasAlliance then Inc(Result);
end;

function FregSetSpawn(var r: TFactionRegistry; chars: PWideChar; n, group, standing: LongInt; script: PtrUInt): LongInt;
begin
  Result := -1;
  if group < 0 then Exit;
  Result := Slot(r, chars, n);
  if Result < 0 then Exit;
  r.e[Result].hasSpawn := True;
  r.e[Result].group := group;
  r.e[Result].standing := FregStanding(standing);
  r.e[Result].script := script;
end;

procedure FregClearSpawn(var r: TFactionRegistry);
var i: LongInt;
begin
  for i := 0 to r.count - 1 do r.e[i].hasSpawn := False;
  Compact(r);
end;

function FregSpawnFind(const r: TFactionRegistry; chars: PWideChar; n: LongInt): LongInt;
begin
  Result := FregFind(r, chars, n);
  if (Result >= 0) and (not r.e[Result].hasSpawn) then Result := -1;
end;

function FregSpawnFindW(const r: TFactionRegistry; const w: WideString): LongInt;
begin
  if w = '' then Result := -1
  else Result := FregSpawnFind(r, PWideChar(w), Length(w));
end;

function FregSpawnCount(const r: TFactionRegistry): LongInt;
var i: LongInt;
begin
  Result := 0;
  for i := 0 to r.count - 1 do if r.e[i].hasSpawn then Inc(Result);
end;

end.
