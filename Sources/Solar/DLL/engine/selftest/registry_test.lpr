program registry_test;
{ Host test of the pure faction table (faction_registry): the alliance half, the spawn half, and how they share one entry.
  Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, faction_registry;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

function Al(var r: TFactionRegistry; const w: WideString; g: LongInt): LongInt;
begin Result := FregSetAlliance(r, PWideChar(w), Length(w), g); end;

function Sp(var r: TFactionRegistry; const w: WideString; g, st: LongInt; scr: PtrUInt): LongInt;
begin Result := FregSetSpawn(r, PWideChar(w), Length(w), g, st, scr); end;

function AlFind(const r: TFactionRegistry; const w: WideString): LongInt;
begin Result := FregAllianceFind(r, PWideChar(w), Length(w)); end;

var
  r: TFactionRegistry;
  a, b, i: LongInt;
  tag, longTag: WideString;
begin
  FregClear(r);
  tag := 'SubFactionStrongCanBeLandedFixedStanding';
  Check((FregAllianceCount(r) = 0) and (FregSpawnCount(r) = 0), 'empty registry');
  Check((AlFind(r, tag) = -1) and (FregSpawnFindW(r, tag) = -1), 'empty registry finds nothing');

  { ---- alliance half ---- }
  a := Al(r, tag, 3);
  Check((a = 0) and (r.count = 1), 'first tag gets index 0');
  Check((AlFind(r, tag) = 0) and (r.e[0].alliance = 3), 'an alliance tag is found with its group');
  Check(FregSpawnFindW(r, tag) = -1, 'the spawn half is not set by the alliance half');
  Check(Al(r, tag, 7) = 0, 'registering the same tag updates it');
  Check((r.count = 1) and (r.e[0].alliance = 7), 'no duplicate, the group is replaced');
  Check(AlFind(r, 'SubFactionStrong') = -1, 'a prefix is not the tag');
  Check(AlFind(r, tag + 'X') = -1, 'a longer name is not the tag');
  Check(AlFind(r, '') = -1, 'empty name');
  Check(FregSetAlliance(r, nil, 3, 0) = -1, 'nil name is refused');
  Check(FregSetAlliance(r, PWideChar(tag), 0, 0) = -1, 'zero length is refused');
  longTag := '';
  for i := 1 to FREG_NAMELEN + 1 do longTag := longTag + 'x';
  Check(Al(r, longTag, 0) = -1, 'a name over the limit is refused');
  Check(r.count = 1, 'refused registrations leave the registry alone');

  { ---- spawn half shares the entry ---- }
  b := Sp(r, tag, 5, 9, $1234);
  Check((b = 0) and (r.count = 1), 'the spawn half goes into the SAME entry');
  Check((FregSpawnFindW(r, tag) = 0) and (r.e[0].group = 5) and (r.e[0].standing = 9) and (r.e[0].script = $1234), 'spawn fields stored');
  Check(r.e[0].alliance = 7, 'the alliance half is untouched by the spawn half');
  Sp(r, tag, 6, 2, $5678);
  Check((r.e[0].group = 6) and (r.e[0].standing = 2) and (r.e[0].script = $5678), 'an update replaces group / standing / script (a reloaded game has a new TScript)');
  Check(Sp(r, tag, -1, 9, 1) = -1, 'a negative group is refused');
  Check(r.e[0].group = 6, 'a refused update changes nothing');
  Check((FregStanding(0) = 0) and (FregStanding(9) = 9), 'standing 0 and 9 are valid');
  Check((FregStanding(10) = FREG_STANDING_NONE) and (FregStanding(-3) = FREG_STANDING_NONE), 'out-of-range standing = untouched');
  Sp(r, tag, 1, 77, 1);
  Check(r.e[0].standing = FREG_STANDING_NONE, 'an out-of-range standing is stored as untouched');

  { ---- the halves clear on their own ---- }
  Check((FregAllianceCount(r) = 1) and (FregSpawnCount(r) = 1), 'both halves counted');
  FregClearAlliance(r);
  Check((FregAllianceCount(r) = 0) and (AlFind(r, tag) = -1), 'clearing the alliance half');
  Check((FregSpawnFindW(r, tag) = 0) and (r.e[0].group = 1), 'the spawn half survives it');
  FregClearSpawn(r);
  Check((r.count = 0) and (FregSpawnFindW(r, tag) = -1), 'an entry with no half left is dropped');

  { ---- an alliance-only and a spawn-only tag; the order survives a clear ---- }
  Al(r, 'A', 1); Sp(r, 'B', 2, 9, 1); Al(r, 'C', 3); Sp(r, 'C', 4, 9, 1);
  FregClearAlliance(r);
  Check((r.count = 2) and (FregSpawnFindW(r, 'B') = 0) and (FregSpawnFindW(r, 'C') = 1), 'A (alliance only) dropped, B and C kept in order');
  Check(r.e[1].group = 4, 'C keeps its spawn fields after compaction');

  { ---- full registry: 16 tags shared by both halves ---- }
  FregClear(r);
  for i := 0 to FREG_MAX - 1 do
  begin
    longTag := WideString('T') + WideString(IntToStr(i));
    Check(Al(r, longTag, i) = i, 'tag ' + IntToStr(i) + ' registered');
  end;
  Check(Al(r, 'Overflow', 0) = -1, 'a full registry refuses a new alliance tag');
  Check(Sp(r, 'Overflow', 0, 9, 1) = -1, 'a full registry refuses a new spawn tag');
  Check(Sp(r, 'T7', 70, 9, 1) = 7, 'a full registry still takes the spawn half of an existing tag');
  Check(r.e[7].group = 70, 'the update took effect');
  Check(AlFind(r, 'T15') = 15, 'the last tag is found');
  FregClear(r);
  Check(AlFind(r, 'T7') = -1, 'clear empties the registry');

  if fails = 0 then WriteLn('registry_test: ALL PASSED') else WriteLn('registry_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
