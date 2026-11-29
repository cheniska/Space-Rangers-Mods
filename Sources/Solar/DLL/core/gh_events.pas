unit gh_events;
{ ============================================================================
  gh_events -- the named-event bus of the SolHook API (v2, DESIGN.md section 6).
  A publisher raises an event by name (or by the id it resolved once); every subscriber runs synchronously on the raising
  thread, in subscription order. Tables are static (no allocation); subscribing is serialised, raising takes no lock (a
  subscriber is stored before the count that publishes it, so a concurrent raise sees whole entries only).
  A handler must not let an exception escape: the bus does not catch anything.
  Registers: the raiser's business -- a publisher inside a naked asm hook saves them (pushad/pushfd) before raising.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses Windows, gh_types;

type
  TEvLogProc = procedure(const who, text: AnsiString);

var
  EvLog: TEvLogProc = nil;

procedure EvInit;
function ApiEventId(name: PAnsiChar): LongInt; cdecl;
function ApiSubscribe(name: PAnsiChar; proc: TSolEventProc; owner: PAnsiChar): LongInt; cdecl;
function ApiUnsubscribe(name: PAnsiChar; proc: TSolEventProc): LongInt; cdecl;
procedure ApiRaiseEvent(id: LongInt; arg1, arg2: PtrUInt); cdecl;
function ApiHasSubscribers(id: LongInt): LongInt; cdecl;

implementation

type
  TEvent = record
    name: string[47];
    count: LongInt;
    procs: array[0..GH_MAX_SUBSCRIBERS - 1] of TSolEventProc;
    owners: array[0..GH_MAX_SUBSCRIBERS - 1] of string[31];
  end;

var
  gCS: CRITICAL_SECTION;
  gReady: Boolean = False;
  gEv: array[0..GH_MAX_EVENTS - 1] of TEvent;
  gN: LongInt = 0;

procedure Say(const text: AnsiString);
begin
  if Assigned(EvLog) then EvLog('events', text);
end;

procedure EvInit;
begin
  if gReady then Exit;
  InitializeCriticalSection(gCS);
  gReady := True;
end;

function ToShort(p: PAnsiChar): ShortString;
var n: Integer;
begin
  Result := '';
  if p = nil then Exit;
  n := 0;
  while (p[n] <> #0) and (n < 47) do begin Result := Result + p[n]; Inc(n); end;
end;

{ must hold gCS }
function FindOrAdd(const nm: ShortString; add: Boolean): LongInt;
var i: LongInt;
begin
  for i := 0 to gN - 1 do
    if gEv[i].name = nm then Exit(i);
  Result := -1;
  if (not add) or (nm = '') or (gN >= GH_MAX_EVENTS) then Exit;
  gEv[gN].name := nm;
  gEv[gN].count := 0;
  Result := gN;
  Inc(gN);
end;

function ApiEventId(name: PAnsiChar): LongInt; cdecl;
begin
  EvInit;
  EnterCriticalSection(gCS);
  try
    Result := FindOrAdd(ToShort(name), True);
  finally
    LeaveCriticalSection(gCS);
  end;
  if Result < 0 then Say('event table is full, cannot create "' + ToShort(name) + '"');
end;

function ApiSubscribe(name: PAnsiChar; proc: TSolEventProc; owner: PAnsiChar): LongInt; cdecl;
var id, i: LongInt;
begin
  Result := 0;
  if not Assigned(proc) then Exit;
  EvInit;
  EnterCriticalSection(gCS);
  try
    id := FindOrAdd(ToShort(name), True);
    if id < 0 then Exit;
    for i := 0 to gEv[id].count - 1 do
      if gEv[id].procs[i] = proc then begin Result := 1; Exit; end;     { already subscribed }
    if gEv[id].count >= GH_MAX_SUBSCRIBERS then
    begin Say('event "' + gEv[id].name + '": subscriber table is full'); Exit; end;
    gEv[id].procs[gEv[id].count] := proc;
    gEv[id].owners[gEv[id].count] := ToShort(owner);
    Inc(gEv[id].count);                                                 { published last }
    Result := 1;
  finally
    LeaveCriticalSection(gCS);
  end;
  Say('"' + ToShort(name) + '" <- ' + ToShort(owner));
end;

function ApiUnsubscribe(name: PAnsiChar; proc: TSolEventProc): LongInt; cdecl;
var id, i, j: LongInt;
begin
  Result := 0;
  EvInit;
  EnterCriticalSection(gCS);
  try
    id := FindOrAdd(ToShort(name), False);
    if id < 0 then Exit;
    for i := 0 to gEv[id].count - 1 do
      if gEv[id].procs[i] = proc then
      begin
        { a raise in flight may still be walking the list: shift entries down, then shrink the count }
        for j := i to gEv[id].count - 2 do
        begin
          gEv[id].procs[j] := gEv[id].procs[j + 1];
          gEv[id].owners[j] := gEv[id].owners[j + 1];
        end;
        Dec(gEv[id].count);
        Result := 1;
        Exit;
      end;
  finally
    LeaveCriticalSection(gCS);
  end;
end;

procedure ApiRaiseEvent(id: LongInt; arg1, arg2: PtrUInt); cdecl;
var i, n: LongInt; p: TSolEventProc;
begin
  if (id < 0) or (id >= gN) then Exit;
  n := gEv[id].count;
  for i := 0 to n - 1 do
  begin
    if i >= gEv[id].count then Break;      { an unsubscribe during the raise }
    p := gEv[id].procs[i];
    if Assigned(p) then p(arg1, arg2);
  end;
end;

function ApiHasSubscribers(id: LongInt): LongInt; cdecl;
begin
  Result := 0;
  if (id >= 0) and (id < gN) and (gEv[id].count > 0) then Result := 1;
end;

end.
