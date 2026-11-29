unit sol_log;
(* ============================================================================
  sol_log -- the SolEngine log with CHANNELS and LEVELS (the rules: log_logic). Every entity takes its channel once:

      gLog := LogChannel('GovRulers', 'Factions');     { name, optional family }
      LogProblem(gLog, 'symbols missing -> vanilla');  { LV_ALWAYS, once per text }
      LogAt(gLog, LV_INFO, 'open: planet ...');        { written when DLLSettings.Log.GovRulers / .Factions / .All >= 1 }
      if LogOn(gLog, LV_TRACE) then LogAt(gLog, LV_TRACE, expensive text);

  The Lang keys are read once per channel, at its first message above LV_ALWAYS (Lang is loaded by then; install-time lines
  at LV_ALWAYS never touch Lang). The text goes to SolHook.log through GeLog (the owner SolEngine is added by SolHook).
  ============================================================================ *)

{$mode objfpc}{$H+}

interface

uses log_logic;

type
  PLogChannel = ^TLogChannel;
  TLogChannel = record
    Name, Parent: AnsiString;
    Level: LongInt;              { -1 = not resolved yet }
    Once: TOnceSet;
    FullNotified: Boolean;
  end;

{ the channel `name` (created on first use); `parent` = the family channel name or '' }
function LogChannel(const name: AnsiString; const parent: AnsiString = ''): PLogChannel;
{ would a message of this level be written }
function LogOn(c: PLogChannel; lv: LongInt): Boolean;
procedure LogAt(c: PLogChannel; lv: LongInt; const text: AnsiString);
{ a message written the first time only (by its text) }
procedure LogOnce(c: PLogChannel; lv: LongInt; const text: AnsiString);
{ a problem (LV_ALWAYS), once per text }
procedure LogProblem(c: PLogChannel; const text: AnsiString);

implementation

uses sol_engine, sol_lang;

var
  gChannels: array of PLogChannel;
  gLogRoot: Pointer = nil;     { Lang root the cached levels were read from }

function LogChannel(const name: AnsiString; const parent: AnsiString): PLogChannel;
var i: LongInt;
begin
  for i := 0 to High(gChannels) do
    if gChannels[i]^.Name = name then begin Result := gChannels[i]; Exit; end;
  New(Result);
  try
    Result^.Name := name;
    Result^.Parent := parent;
    Result^.Level := -1;
    Result^.Once.Count := 0;
    Result^.FullNotified := False;
    SetLength(gChannels, Length(gChannels) + 1);
    gChannels[High(gChannels)] := Result;
  except
    Dispose(Result);
    raise;
  end;
end;

function Resolve(c: PLogChannel): LongInt;
var par, i: LongInt; r: Pointer;
begin
  r := LangRoot;
  if r <> gLogRoot then                     { Lang reloaded: every channel re-reads its level }
  begin
    gLogRoot := r;
    for i := 0 to High(gChannels) do gChannels[i]^.Level := -1;
  end;
  if c^.Level < 0 then
  begin
    par := 0;
    if c^.Parent <> '' then par := LangGetInt(WideString(ChannelKey(c^.Parent)), 0);
    c^.Level := EffectiveLevel(LangGetInt(WideString(ChannelKey(c^.Name)), 0), par, LangGetInt(LOG_KEY_ALL, 0));
  end;
  Result := c^.Level;
end;

function LogOn(c: PLogChannel; lv: LongInt): Boolean;
begin
  if lv <= LV_ALWAYS then Result := True
  else Result := (c <> nil) and LevelWanted(Resolve(c), lv);
end;

procedure LogAt(c: PLogChannel; lv: LongInt; const text: AnsiString);
begin
  if (c <> nil) and LogOn(c, lv) then GeLog(LogLine(c^.Name, lv, text));
end;

procedure LogOnce(c: PLogChannel; lv: LongInt; const text: AnsiString);
var r: LongInt;
begin
  if (c = nil) or not LogOn(c, lv) then Exit;
  r := OnceAdd(c^.Once, text);
  if r = 0 then Exit;
  GeLog(LogLine(c^.Name, lv, text));
  if (r = 2) and not c^.FullNotified then
  begin
    c^.FullNotified := True;
    GeLog(LogLine(c^.Name, LV_ALWAYS, 'too many distinct once-messages, the further new ones are dropped'));
  end;
end;

procedure LogProblem(c: PLogChannel; const text: AnsiString);
begin
  LogOnce(c, LV_ALWAYS, text);
end;

procedure FreeChannels;
var i: LongInt;
begin
  for i := 0 to High(gChannels) do Dispose(gChannels[i]);
  gChannels := nil;
end;

finalization
  FreeChannels;
end.
