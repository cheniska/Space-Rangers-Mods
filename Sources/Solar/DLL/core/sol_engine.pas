unit sol_engine;
{ ============================================================================
  Shared SolHook client (historical unit name): API handle, owner-aware logger,
  symbol lookup by NAME and event subscription. Used by engine and standalone
  plugins; no game addresses here. Default owner remains SolEngine.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses Windows, gh_types, gh_client;

const
  GE_OWNER = 'SolEngine';

  { SolHook events published by SolEngine (the contract for every Gal* plugin; payloads: arg1, arg2) }
  EV_NEWGAME_THREAD = 'Game.NewGameThread';   { the new-game thread has started (called ON that thread, before the engine reads the star count / map size) }
  EV_GALAXY_LOADED  = 'Galaxy.Loaded';        { successful TGalaxy.LoadFromBuffer; arg1 = galaxy, before config OnLoad }
  EV_MAP_FRAME      = 'Map.Frame';            { every galaxy-map frame, before the view is computed; arg1 = the map form }
  EV_MAP_VIEW       = 'Map.ViewReady';        { the map's world window (form+F0..FC) was just computed; arg1 = the map form }
  EV_DAY_BEGIN      = 'Galaxy.DayBegin';      { TGalaxy.NextDay is about to run; arg1 = the galaxy }
  EV_DAY_END        = 'Galaxy.DayEnd';        { TGalaxy.NextDay finished; arg1 = the galaxy }
  EV_STAR_DAY_END   = 'Star.DayEnd';          { TStar.NextDay finished for one star; arg1 = the star, arg2 = RecordFilm (0/1) }
  EV_CHAMELEON_NPC  = 'Chameleon.NpcCheck';   { arg1 = TSolChameleonQueryV1; publisher owns the machine hook }

const
  { arg1: borrowed native TVarArrayEC; emitted during registration. Readers
    defer namespace enumeration until initialization has completed. }
  EV_SCRIPT_REGISTRY_CHANGED = 'Script.RegistryChanged';
  EV_LANG_RELOADED = 'Config.LangReloaded'; { synchronous, after the original reload; no payload }
var
  Api: PSolHookApi = nil;
  { game root directory with a trailing backslash (where galaxy_custom.cfg and friends live) }
  GeGameRoot: WideString = '';

procedure GeSetGameRoot(root: PWideChar);
procedure GeAttach(a: PSolHookApi; const owner: AnsiString = GE_OWNER);

{ tiny int -> WideString (no SysUtils); non-positive values give '0' }
function GeIntToWS(v: LongInt): WideString;
procedure GeLog(const text: AnsiString);
{ the same line from a ready buffer: no heap, so it is safe in a thread the game created (saver, loader, generator) }
procedure GeLogRaw(text: PAnsiChar);
{ "<who> <tag> <a> <b>" -- the diagnostic line of a few entities }
procedure GeLogNum(const who, tag: AnsiString; a, b: LongInt);

{ game address by symbol name; 0 = unresolved (SolHook.log says why). Never use a raw address. }
function GeSym(const name: AnsiString): PtrUInt;

{ subscribe to a SolHook event as SolEngine; False = no events (old SolHook) or the table is full }
function GeOn(const event: AnsiString; proc: TSolEventProc): Boolean;

{ all of the named symbols resolve? (logs the first missing one) }
function GeSymsOk(const names: array of AnsiString): Boolean;

implementation

var ClientOwner: AnsiString = GE_OWNER;

procedure GeAttach(a: PSolHookApi; const owner: AnsiString);
begin
  Api := a;
  ClientOwner := owner;
end;

function GeIntToWS(v: LongInt): WideString;
var tmp: array[0..11] of WideChar; t: LongInt;
begin
  if v <= 0 then begin Result := '0'; Exit; end;
  t := 0;
  while v > 0 do begin tmp[t] := WideChar(Ord('0') + (v mod 10)); Inc(t); v := v div 10; end;
  Result := '';
  while t > 0 do begin Dec(t); Result := Result + tmp[t]; end;
end;

procedure GeSetGameRoot(root: PWideChar);
var n: Integer;
begin
  GeGameRoot := '';
  if root = nil then Exit;
  GeGameRoot := WideString(root);
  n := Length(GeGameRoot);
  if (n > 0) and (GeGameRoot[n] <> '\') then GeGameRoot := GeGameRoot + '\';
end;

procedure GeLog(const text: AnsiString);
begin
  if (Api <> nil) and Assigned(Api^.Log) then Api^.Log(PAnsiChar(ClientOwner), PAnsiChar(text));
end;

procedure GeLogRaw(text: PAnsiChar);
begin
  if (Api <> nil) and Assigned(Api^.Log) and (text <> nil) then Api^.Log(PAnsiChar(ClientOwner), text);
end;

procedure GeLogNum(const who, tag: AnsiString; a, b: LongInt);
var sa, sb: ShortString;
begin
  Str(a, sa); Str(b, sb);
  GeLog(who + ' ' + tag + ' ' + AnsiString(sa) + ' ' + AnsiString(sb));
end;

function GeSym(const name: AnsiString): PtrUInt;
{$IFDEF GE_TESTHOOKS}
var missing: array[0..127] of AnsiChar; n: DWORD;
{$ENDIF}
begin
  Result := 0;
  {$IFDEF GE_TESTHOOKS}
  n := GetEnvironmentVariableA('SOL_TEST_MISSING_SYMBOL', @missing[0], SizeOf(missing));
  if (n > 0) and (n < SizeOf(missing)) then
    if name = AnsiString(PAnsiChar(@missing[0])) then Exit;
  {$ENDIF}
  if (Api <> nil) and Assigned(Api^.Resolve) then Result := Api^.Resolve(PAnsiChar(name));
end;

function GeOn(const event: AnsiString; proc: TSolEventProc): Boolean;
begin
  Result := SolEventSubscribe(Api, event, ClientOwner, proc);
  if not Result then GeLog('cannot subscribe to ' + event);
end;

function GeSymsOk(const names: array of AnsiString): Boolean;
var i: Integer;
begin
  Result := True;
  for i := 0 to High(names) do
    if GeSym(names[i]) = 0 then
    begin
      GeLog('symbol not resolved: ' + names[i]);
      Result := False;
    end;
end;

end.
