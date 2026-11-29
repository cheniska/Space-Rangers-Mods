unit log_logic;
{ ============================================================================
  log_logic -- the PURE rules of the SolEngine log (host-tested by selftest\log_test.lpr); sol_log applies them.

  A message belongs to a CHANNEL (one per entity, e.g. GovRulers) and has a LEVEL:
      LV_ALWAYS 0   problems and install status: always written (a missing symbol, a foreign hook, a rejected input)
      LV_INFO   1   what the entity decided (one line per user action)
      LV_TRACE  2   every step of a decision (lookups, found / not found)
  The level a mod switches on, Lang:
      DLLSettings.Log.<Channel> = 0 | 1 | 2     (default 0)
      DLLSettings.Log.All       = 0 | 1 | 2     (every channel)
  A channel may have a PARENT (a family, e.g. Factions for GovRulers / Landing / PlanetCard); the effective level is the
  highest of its own key, the parent's key and All.
  A message "once" is written the first time its text is seen (a problem that would repeat on every frame).
  ============================================================================ }

{$mode objfpc}{$H+}

interface

const
  LV_ALWAYS = 0;
  LV_INFO   = 1;
  LV_TRACE  = 2;
  LOG_KEY_PREFIX = 'DLLSettings.Log.';
  LOG_KEY_ALL    = 'DLLSettings.Log.All';
  ONCE_MAX = 256;

type
  TOnceSet = record
    Items: array of AnsiString;
    Count: LongInt;
  end;

{ the effective level of a channel from its three Lang values (absent = 0); clamped to 0..LV_TRACE }
function EffectiveLevel(own, parent, all: LongInt): LongInt;
{ is a message of level `lv` written at the effective level `effective` }
function LevelWanted(effective, lv: LongInt): Boolean;
{ the Lang key of a channel }
function ChannelKey(const channel: AnsiString): AnsiString;
{ the line written to the log (the SolHook log adds the owner) }
function LogLine(const channel: AnsiString; lv: LongInt; const text: AnsiString): AnsiString;
{ register a once-text: 0 = already seen (or the table is full), 1 = new, 2 = new and the table is now FULL }
function OnceAdd(var s: TOnceSet; const text: AnsiString): LongInt;

implementation

function EffectiveLevel(own, parent, all: LongInt): LongInt;
begin
  Result := 0;
  if own > Result then Result := own;
  if parent > Result then Result := parent;
  if all > Result then Result := all;
  if Result > LV_TRACE then Result := LV_TRACE;
end;

function LevelWanted(effective, lv: LongInt): Boolean;
begin
  Result := lv <= effective;
end;

function ChannelKey(const channel: AnsiString): AnsiString;
begin
  Result := LOG_KEY_PREFIX + channel;
end;

function LogLine(const channel: AnsiString; lv: LongInt; const text: AnsiString): AnsiString;
begin
  if lv >= LV_TRACE then Result := channel + ':   ' + text      { a trace line is indented under its decision }
  else Result := channel + ': ' + text;
end;

function OnceAdd(var s: TOnceSet; const text: AnsiString): LongInt;
var i: LongInt;
begin
  Result := 0;
  for i := 0 to s.Count - 1 do
    if s.Items[i] = text then Exit;
  if s.Count >= ONCE_MAX then Exit;
  if Length(s.Items) <= s.Count then SetLength(s.Items, s.Count + 16);
  s.Items[s.Count] := text;
  Inc(s.Count);
  if s.Count >= ONCE_MAX then Result := 2 else Result := 1;
end;

end.
