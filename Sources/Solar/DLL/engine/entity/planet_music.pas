unit planet_music;
(* ============================================================================
  planet_music -- the MUSIC of a planet with a custom-faction tag: the same Main config the vanilla races use.

  Vanilla picks the music of every planet screen (planet, government, shops, hangar, info, ship, journal, ...) the same way:
      MusicManager.PlayCategory('Nation.' + OwnerInfo[owner].InternalName)             -- a civilized planet
      MusicManager.PlayCategory('Nation.' + OwnerInfo[race].InternalName + 'Pirate')   -- a pirate planet
      MusicManager.PlayCategory('Nation.PiratePlanetMain')                             -- the main pirate planet
  and PlayCategory takes a track at random from the Main block  Music.<category>  (params "<weight>=<file>"). A custom faction has
  no owner of its own (its planets belong to a vanilla owner), so it always played the music of that owner.

  This unit hooks TMusicControl.PlayCategory (the one function all those screens call) and, for a planet the player is on whose
  tag (the planet's own CustomFaction, then its star's -- faction_info.TagCandidates) has a block in Main, asks for that block:
      Music ^{ Nation ^{ <Tag> ^{ 1=Music\...\a.dat  2=... }  <Tag>Pirate ^{ ... }  <Tag>PirateMain ^{ ... } } }
  The first tag whose block exists wins; no block = the vanilla category, untouched. The rest of PlayCategory (the choice of a
  track different from the playing one, the fallback to 'All', the playback) is the vanilla one: only the category changes.
  Docked to a ship (no planet), and every other category (space, arcade, robot, scripts), are passed through.

  STATIONS.  TfRuinsTalk.SelectMusic plays Music.<TypeNameOverrideKey> when that block exists, else Music.<type name> (PB, MC, ...).
  A station whose tags (its script faction, then its star's -- faction_info.StationTagCandidates) have a block in Main plays it
  instead of the TYPE's block (the key's own block stays: it is the more specific one):
      Music ^{ Station ^{ <Tag><Type> ^{ ... }  <Tag> ^{ ... } } }       (<Tag><Type> first, e.g. SubFactionXPB)
  Lang DLLSettings.StationMusic.Enable = 1. A station whose key and type both have no block would play nothing in vanilla
  (SelectMusic only logs): the call-site hook on its CountBlocks(Music, type name) makes the vanilla code call PlayCategory.

  Lang DLLSettings.PlanetMusic.Enable = 1 switches the planets on (absent / 0 = pass-through).
  LOG.  Channel PlanetMusic of the family Factions (sol_log): Lang DLLSettings.Log.PlanetMusic / .Factions / .All = 1 writes
  every substitution, = 2 every lookup. Problems are always written.

  PLAY FILTER (public interop V1).  A mod that schedules the music (holds a track, crossfades) needs the category this hook
  resolved, at the moment the game asks for it. Instead of a second detour inside PlayCategory it registers one filter:
  HkPlay passes it the final category; 1 = play now, 0 = the client keeps the request and later plays it itself through
  SolEngine_PlayMusicOriginalV1 (the vanilla PlayCategory, no substitution, no filter). C declarations: solar_music_interop.h.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

type
  { cdecl; must not raise. musicControl = TMusicControl, category = the category about to be played (after the
    substitution). 1 = play it now, 0 = held by the client. }
  TSolMusicFilterV1 = function(musicControl: Pointer; category: PWideChar; context: Pointer): LongInt; cdecl;

function PlanetMusic_Install: Boolean;
{ 0 success (idempotent; filter=nil releases this owner's filter), 1 invalid owner (nil/empty/>63 bytes),
  2 another owner holds the filter, 3 the PlayCategory hook is not installed (the client hooks the game itself) }
function SolEngine_SetMusicFilterV1(owner: PAnsiChar; filter: TSolMusicFilterV1; context: Pointer): LongInt; cdecl;
{ the vanilla PlayCategory(musicControl, category): 0 played, 1 nil argument, 3 the hook is not installed }
function SolEngine_PlayMusicOriginalV1(musicControl: Pointer; category: PWideChar): LongInt; cdecl;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, gg_types, faction_keys, faction_logic, faction_info,
     music_interop_logic;

type
  TFnPlayer = function: Pointer; register;
  TFnPlay   = procedure(Self: Pointer; const category: WideString); register;
  TFnCount  = function(blk, name: Pointer): LongInt; register;

const
  { TMusicControl.PlayCategory prologue: push ebp; mov ebp,esp; xor ecx,ecx; push ecx }
  PlayBytes: array[0..5] of Byte = ($55, $8B, $EC, $33, $C9, $51);

var
  gLog: PLogChannel = nil;
  gPlayer: PtrUInt;
  gOrigPlay: Pointer = nil;
  gOrigCount: Pointer = nil;
  gFilter: TMiFilterSlot;
  gFilterLock: TRTLCriticalSection;

function Enabled(const key: AnsiString): Boolean;
begin
  Result := LangGetInt(WideString(key), 0) <> 0;
end;

{ the first of the categories that has a block in Main ('' = none) }
function FirstWithBlock(const cats: TWideList): WideString;
var i: LongInt;
begin
  Result := '';
  for i := 0 to High(cats) do
  begin
    LogAt(gLog, LV_TRACE, 'look for Main ' + AnsiString(MAIN_MUSIC + cats[i]));
    if MainDataHasBlock(MAIN_MUSIC + cats[i]) then
    begin
      Result := cats[i];
      Exit;
    end;
  end;
end;

{ the docked station's music (TfRuinsTalk.SelectMusic): vanilla asks for Music.<TypeNameOverrideKey> when that block exists, else
  Music.<type name> (PB, MC ...). The key's own block is the more specific one and stays; the type's block is replaced by the
  tag's (Station.<Tag><Type>, Station.<Tag>) when the mod has one }
function StationCategory(station: Pointer; const category: WideString): WideString;
var key, typeName: WideString;
begin
  Result := '';
  if not Enabled(KEY_STATION_MUSIC) then Exit;
  key := StationTypeKey(station);
  typeName := ShipTypeName(ShipTypeP(station)^);
  if (category = '') or (category <> typeName) or (category = key) then Exit;   { the key's block, or not the station's music }
  Result := FirstWithBlock(StationMusicCategories(StationTagCandidates(station), typeName));
end;

{ the station the player is docked to (TShip.DockedTo = CurRuins), nil = none }
function DockedStation: Pointer;
var pl: Pointer;
begin
  Result := nil;
  pl := TFnPlayer(Pointer(gPlayer))();
  if IsObj(pl) then
  begin
    Result := ShipCurRuinsP(pl)^;
    if not IsObj(Result) then Result := nil;
  end;
end;

{ TfRuinsTalk.SelectMusic: `CountBlocks(Music, type name) > 0` decides whether it plays Music.<type name>. A station whose key and
  type have no block would get silence (vanilla only logs): when its tag has a music block the count reads 1, so the vanilla code
  calls PlayCategory(type name) and HkPlay swaps in the tag's category }
function HkCountType(blk, name: Pointer): LongInt; register;
var st: Pointer;
begin
  Result := TFnCount(gOrigCount)(blk, name);
  if Result > 0 then Exit;
  try
    if not Enabled(KEY_STATION_MUSIC) then Exit;
    st := DockedStation;
    if (st <> nil) and (name <> nil) and (StationCategory(st, WideString(PWideChar(name))) <> '') then
    begin
      Result := 1;
      LogAt(gLog, LV_INFO, 'the station type has no Music block, the tag has one -> music not skipped');
    end;
  except
    LogProblem(gLog, 'exception in the station music check -> vanilla');
  end;
end;

{ the category to play instead of `category` ('' = the vanilla one stands) }
function TagCategory(const category: WideString): WideString;
var
  pl, planet, station: Pointer;
begin
  Result := '';
  pl := TFnPlayer(Pointer(gPlayer))();
  if not IsObj(pl) then Exit;
  if Copy(category, 1, 7) = 'Nation.' then
  begin
    if not Enabled(KEY_PLANET_MUSIC) then Exit;
    planet := ShipCurPlanetP(pl)^;
    if not IsObj(planet) then Exit;                      { docked to a ship, or nowhere: the vanilla category }
    Result := FirstWithBlock(MusicCategories(TagCandidates(planet), category));
  end
  else if not IsObj(ShipCurPlanetP(pl)^) then
  begin
    station := ShipCurRuinsP(pl)^;
    if IsObj(station) then Result := StationCategory(station, category);
  end;
end;

{ the registered filter decides first; it may hold the request back }
procedure PlayThrough(Self: Pointer; const category: WideString);
var filter: TSolMusicFilterV1; context: Pointer;
begin
  EnterCriticalSection(gFilterLock);
  try
    filter := TSolMusicFilterV1(gFilter.Filter);
    context := gFilter.Context;
  finally
    LeaveCriticalSection(gFilterLock);
  end;
  if (LangGetInt('DLLSettings.MusicInterop.Enable', 0) <> 0) and
     Assigned(filter) and (filter(Self, PWideChar(category), context) = 0) then Exit;
  TFnPlay(gOrigPlay)(Self, category);
end;

function SolEngine_SetMusicFilterV1(owner: PAnsiChar; filter: TSolMusicFilterV1; context: Pointer): LongInt; cdecl;
var id: TMiOwner; n: LongInt;
begin
  if owner = nil then Exit(1);
  n := 0;
  while (n < 64) and (owner[n] <> #0) do Inc(n);
  if (n = 0) or (n > 63) then Exit(1);
  if gOrigPlay = nil then Exit(3);
  SetLength(id, n);
  Move(owner^, id[1], n);
  EnterCriticalSection(gFilterLock);
  try
    Result := MiSetFilter(gFilter, id, Pointer(filter), context);
  finally
    LeaveCriticalSection(gFilterLock);
  end;
  if Result = 0 then
    if Assigned(filter) then LogAt(gLog, LV_INFO, 'play filter set by ' + AnsiString(id))
    else LogAt(gLog, LV_INFO, 'play filter released by ' + AnsiString(id));
end;

function SolEngine_PlayMusicOriginalV1(musicControl: Pointer; category: PWideChar): LongInt; cdecl;
var c: WideString;
begin
  if gOrigPlay = nil then Exit(3);
  if (musicControl = nil) or (category = nil) then Exit(1);
  c := category;
  TFnPlay(gOrigPlay)(musicControl, c);
  Result := 0;
end;

{ TMusicControl.PlayCategory(Self, category) }
procedure HkPlay(Self: Pointer; const category: WideString); register;
var chosen: WideString;
begin
  chosen := '';
  if category <> '' then
  begin
    try
      chosen := TagCategory(category);
      if chosen <> '' then
        LogAt(gLog, LV_INFO, 'music ' + AnsiString(chosen) + ' instead of the vanilla ' + AnsiString(category));
    except
      chosen := '';
      LogProblem(gLog, 'exception while choosing the music -> vanilla');
    end;
  end;
  if chosen = '' then PlayThrough(Self, category)
  else PlayThrough(Self, chosen);
end;

function BytesMatch(addr: PtrUInt; const expect: array of Byte): Boolean;
var i: LongInt;
begin
  Result := False;
  for i := 0 to High(expect) do
    if PByte(addr + PtrUInt(i))^ <> expect[i] then Exit;
  Result := True;
end;

function PlanetMusic_Install: Boolean;
var a: PtrUInt;
begin
  Result := False;
  gLog := LogChannel('PlanetMusic', LOG_FAMILY);
  if not GeSymsOk(['TMusicControl.PlayCategory', 'F_Player', 'Par.Check', 'Par.Get', 'Par.ToInt', 'F_GetEl',
                   'Cfg.MainDataCell', 'TBlockParEC.CountBlocks', 'SITE_RUINS_MUSIC_TYPE']) then
  begin LogProblem(gLog, 'symbols missing -> vanilla planet music'); Exit; end;
  gPlayer := GeSym('F_Player');
  a := GeSym('TMusicControl.PlayCategory');
  { a foreign hook there is detected by SolHook itself (E9 / FF 25 at an entry); the prologue is relocated whatever it is }
  Result := SolHookEntryAuto(Api, 'PlanetMusic.PlayCategory', GE_OWNER, a, '', @HkPlay, @gOrigPlay) = GH_OK;
  Result := (SolHookCallSite(Api, 'PlanetMusic.StationType', GE_OWNER, GeSym('SITE_RUINS_MUSIC_TYPE'),
                             GeSym('TBlockParEC.CountBlocks'), @HkCountType, @gOrigCount) = GH_OK) and Result;
end;

initialization
  InitCriticalSection(gFilterLock);
finalization
  DoneCriticalSection(gFilterLock);
end.
