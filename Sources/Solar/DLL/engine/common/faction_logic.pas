unit faction_logic;
{ ============================================================================
  faction_logic -- the PURE rules shared by the faction entities (gov_rulers, planet_card, landing). No engine access, so
  selftest\faction_test.lpr runs it on the host.

    CustomFaction tag     a WideString the galaxy generator / script puts on a star or a planet. The WHOLE string is the faction:
                          "Shit", "SubFactionShit", "CanBeLandedShit", "CanBeLandedSubFactionShit" are four different factions
                          (every lookup below compares the whole tag, never a part of it). The tag is used as a control name
                          ("Gov<Tag>"), a Main key ("GovCity.<Tag>") and a Lang key ("Race.Name.<Tag>"), so it cannot contain
                          '.' (the key path separator) or ':' (the control path separator); and it cannot END with "_<digits>",
                          because "Gov<Tag>_<n>" is the pool variant n of the faction <Tag> (TagUsable).
    PoolIndex             "Gov<Base>" is the variant 0 of the pool of <Base>, "Gov<Base>_<n>" the variant n (any n >= 1). The
                          prefix is a parameter: planets use "Gov", stations "Panel" (PREFIX_PLANET / PREFIX_STATION).
    StationNames          the panel base names a docked station may show (ruler of the station screen, form 'RuinsTalk').
    CanBeLanded           the keyword inside the tag string that makes a faction a landable civilisation (substring scan, the
                          same idiom the engine's own 'SubFaction' / 'FixedStanding' markers use).
    PickIndex             the deterministic pick of one of N equal-chance variants for a planet.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  KEYWORD_CANBELANDED = 'CanBeLanded';
  PICK_HASH_MUL = 2654435761;
  OWNER_COUNT  = 8;      { g_OwnerInfo rows: Maloc Peleng People Fei Gaal Kling None PirateClan }
  OWNER_PIRATE = 7;
  RACE_COUNT   = 5;      { the races: owner index = race index for the first five }
  { the sources of a panel name (PanelNames) }
  SRC_TAGS   = 0;        { the CustomFaction tag of the planet / its star }
  SRC_PIRATE = 1;        { Pirate<Race> }
  SRC_RACE   = 2;        { <Race>: the vanilla ruler and its variants }
  { the sources of a STATION panel name (StationNames) }
  SRC_ST_KEY   = 3;      { the station's string type (TypeNameOverrideKey): <Owner><Key>, <Key> -- the vanilla lookup }
  SRC_ST_TAG   = 4;      { the CustomFaction tag of the station / its star }
  SRC_ST_TYPE  = 5;      { <Owner><TypeName>: PeopleWB ... -- the vanilla lookup }
  SRC_ST_OWNER = 6;      { <Owner> -- the vanilla lookup }
  PREFIX_PLANET  = 'Gov';      { control name = prefix + base: the ruler panels of the planet screen }
  PREFIX_STATION = 'Panel';    { the ruler panels of the station screen }

type
  TWideList = array of WideString;
  TPanelName = record Name: WideString; Source: LongInt; end;
  TPanelNames = array of TPanelName;

{ a tag content can be keyed by: not empty, no '.' / ':' (path separators), not ending with "_<digits>" (a pool variant name) }
function TagUsable(const tag: WideString): Boolean;
{ is the control name `name` a member of the pool of `base`: 0 = "Gov<base>", n >= 1 = "Gov<base>_<n>", -1 = not a member.
  The whole name is compared: "GovShit_1" is a member of "Shit", "GovSubFactionShit" and "GovShitX" are not }
function PoolIndex(const name, base: WideString; const prefix: WideString = PREFIX_PLANET): LongInt;
{ the panel base names (Gov<name>) a planet may show, most specific first, each with its source: the usable tags (own, then the
  star's: `tags`), then Pirate<Race> (a pirate planet that is not the main one; only when piratePanels), then <Race> (any owner
  but the main pirate planet). raceNames[i] = the InternalName of owner row i }
function PanelNames(const tags: TWideList; owner, race, mainPirate: LongInt; piratePanels: Boolean;
                    const raceNames: array of WideString): TPanelNames;
{ does the panel of this source keep the BG of its own config (False = the vanilla routine sets the BG, race / pirate) }
function SourceOwnBG(source: LongInt): Boolean;
{ the panel base names (Panel<name>) a docked station may show, in the order the vanilla TfRuinsTalk.OnOpen tries them, with the
  tag source added where a script / generator assigns a faction: the string type (Panel<Owner><Key>, Panel<Key>; the vanilla
  lookups), the usable tags (station's own, then its star's), Panel<Owner><TypeName>, Panel<Owner> (vanilla). typeKey = '' for a
  vanilla type. A typeKey that cannot key a control (TagUsable) gives an EMPTY list: the vanilla lookup stands as it is }
function StationNames(const tags: TWideList; const ownerName, typeName, typeKey: WideString): TPanelNames;
{ the pool of `base` among all the portrait panel names of a form: the index in `panelNames` of the picked panel (the pool is
  ordered by the variant number, equal chance by the planet hash), -1 = no panel of that name; poolSize = the members found }
function PoolPick(const panelNames: array of WideString; const base: WideString; planetId, planetSeed: LongInt;
                  out poolSize: LongInt; const prefix: WideString = PREFIX_PLANET): LongInt;
{ the music categories (Main Music.<category>) a planet with custom-faction tags may play, most specific first, for the category the
  vanilla screen asked for: 'Nation.<Owner>' gives 'Nation.<Tag>', 'Nation.<Race>Pirate' gives 'Nation.<Tag>Pirate' and
  'Nation.PiratePlanetMain' gives 'Nation.<Tag>PirateMain' (one per usable tag). Empty for any other category }
function MusicCategories(const tags: TWideList; const category: WideString): TWideList;
{ the music categories a docked STATION with custom-faction tags may play, most specific first: 'Station.<Tag><TypeName>' then
  'Station.<Tag>' for each usable tag (typeName = 'PB' 'MC' ...; '' = the second form only) }
function StationMusicCategories(const tags: TWideList; const typeName: WideString): TWideList;
{ the tag (WideString DATA pointer, nil = empty) carries the keyword CanBeLanded }
function TagCanBeLanded(tagWs: Pointer): Boolean;
{ a stable index 0..n-1 for a planet (id + generation seed); n <= 0 gives 0 }
function PickIndex(planetId, planetSeed, n: LongInt): LongInt;

implementation

function TagUsable(const tag: WideString): Boolean;
var i: LongInt;
begin
  Result := False;
  if (tag = '') or (Pos('.', tag) > 0) or (Pos(':', tag) > 0) then Exit;
  i := Length(tag);
  while (i > 0) and (tag[i] >= '0') and (tag[i] <= '9') do Dec(i);
  if (i < Length(tag)) and (i > 1) and (tag[i] = '_') then Exit;      { ends with _<digits> }
  Result := True;
end;

function PoolIndex(const name, base: WideString; const prefix: WideString): LongInt;
var head, rest: WideString; i: LongInt;
begin
  Result := -1;
  head := prefix + base;
  if Length(name) < Length(head) then Exit;
  if Copy(name, 1, Length(head)) <> head then Exit;
  if Length(name) = Length(head) then begin Result := 0; Exit; end;
  rest := Copy(name, Length(head) + 1, MaxInt);
  if (Length(rest) < 2) or (rest[1] <> '_') or (Length(rest) > 10) then Exit;
  Result := 0;
  for i := 2 to Length(rest) do
  begin
    if (rest[i] < '0') or (rest[i] > '9') then begin Result := -1; Exit; end;
    Result := Result * 10 + (Ord(rest[i]) - Ord('0'));
  end;
  if Result < 1 then Result := -1;                                      { "_0" is not a variant }
end;

function MusicCategories(const tags: TWideList; const category: WideString): TWideList;
const NATION = 'Nation.'; PIRATE = 'Pirate'; PIRATE_MAIN = 'Nation.PiratePlanetMain';
var suffix: WideString; i: LongInt;
begin
  SetLength(Result, 0);
  if (Length(category) <= Length(NATION)) or (Copy(category, 1, Length(NATION)) <> NATION) then Exit;
  if category = PIRATE_MAIN then
    suffix := 'PirateMain'
  else if (Length(category) > Length(NATION) + Length(PIRATE)) and
          (Copy(category, Length(category) - Length(PIRATE) + 1, Length(PIRATE)) = PIRATE) then
    suffix := PIRATE
  else
    suffix := '';
  for i := 0 to High(tags) do
    if TagUsable(tags[i]) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := NATION + tags[i] + suffix;
    end;
end;

function StationMusicCategories(const tags: TWideList; const typeName: WideString): TWideList;
  procedure Add(const s: WideString);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := s;
  end;
var i: LongInt;
begin
  SetLength(Result, 0);
  for i := 0 to High(tags) do
    if TagUsable(tags[i]) then
    begin
      if typeName <> '' then Add('Station.' + tags[i] + typeName);
      Add('Station.' + tags[i]);
    end;
end;

function TagCanBeLanded(tagWs: Pointer): Boolean;
var n, i, j, k: LongInt; s: PWideChar; w: WideString;
begin
  Result := False;
  if tagWs = nil then Exit;
  w := KEYWORD_CANBELANDED;
  k := Length(w);
  n := PLongInt(PtrUInt(tagWs) - 4)^ div 2;
  s := PWideChar(tagWs);
  if n < k then Exit;
  for i := 0 to n - k do
  begin
    j := 0;
    while (j < k) and (s[i + j] = w[j + 1]) do Inc(j);
    if j = k then begin Result := True; Exit; end;
  end;
end;

function PanelNames(const tags: TWideList; owner, race, mainPirate: LongInt; piratePanels: Boolean;
                    const raceNames: array of WideString): TPanelNames;
  procedure Add(const nm: WideString; src: LongInt);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Name := nm;
    Result[High(Result)].Source := src;
  end;
var i: LongInt; raceOk: Boolean;
begin
  SetLength(Result, 0);
  for i := 0 to High(tags) do
    if TagUsable(tags[i]) then Add(tags[i], SRC_TAGS);
  raceOk := (mainPirate = 0) and (race >= 0) and (race < RACE_COUNT) and (race <= High(raceNames)) and (raceNames[race] <> '');
  if raceOk and piratePanels and (owner = OWNER_PIRATE) then Add('Pirate' + raceNames[race], SRC_PIRATE);
  if raceOk then Add(raceNames[race], SRC_RACE);
end;

function SourceOwnBG(source: LongInt): Boolean;
begin
  Result := source <> SRC_RACE;
end;

function StationNames(const tags: TWideList; const ownerName, typeName, typeKey: WideString): TPanelNames;
  procedure Add(const nm: WideString; src: LongInt);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Name := nm;
    Result[High(Result)].Source := src;
  end;
var i: LongInt;
begin
  SetLength(Result, 0);
  if (typeKey <> '') and not TagUsable(typeKey) then Exit;
  if typeKey <> '' then
  begin
    if ownerName <> '' then Add(ownerName + typeKey, SRC_ST_KEY);
    Add(typeKey, SRC_ST_KEY);
  end;
  for i := 0 to High(tags) do
    if TagUsable(tags[i]) then Add(tags[i], SRC_ST_TAG);
  if ownerName <> '' then
  begin
    if typeName <> '' then Add(ownerName + typeName, SRC_ST_TYPE);
    Add(ownerName, SRC_ST_OWNER);
  end;
end;

function PoolPick(const panelNames: array of WideString; const base: WideString; planetId, planetSeed: LongInt;
                  out poolSize: LongInt; const prefix: WideString): LongInt;
var idx, num: array of LongInt; i, j, k: LongInt;
begin
  Result := -1;
  poolSize := 0;
  if not TagUsable(base) then Exit;
  SetLength(idx, Length(panelNames));
  SetLength(num, Length(panelNames));
  for i := 0 to High(panelNames) do
  begin
    k := PoolIndex(panelNames[i], base, prefix);
    if k < 0 then Continue;
    j := poolSize;
    while (j > 0) and (num[j - 1] > k) do begin idx[j] := idx[j - 1]; num[j] := num[j - 1]; Dec(j); end;   { stable by number }
    idx[j] := i; num[j] := k;
    Inc(poolSize);
  end;
  if poolSize > 0 then Result := idx[PickIndex(planetId, planetSeed, poolSize)];
end;

function PickIndex(planetId, planetSeed, n: LongInt): LongInt;
var h: Cardinal;
begin
  if n <= 1 then begin Result := 0; Exit; end;
  h := Cardinal(planetId) * Cardinal(PICK_HASH_MUL);
  h := h xor Cardinal(planetSeed);
  h := h xor (h shr 15);
  Result := LongInt(h mod Cardinal(n));
end;

end.
