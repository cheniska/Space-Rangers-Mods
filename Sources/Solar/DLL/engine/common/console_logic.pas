unit console_logic;
{ ============================================================================
  console_logic -- the PURE rules of the generation console's journal (host-tested by selftest\console_test.lpr;
  intro_console applies them to the Introduction screen's labels).

  The journal is one TAPE of lines. The LAST line is the live one (the current event, refreshed in place; it has its own label
  and never scrolls). The lines before it are the HISTORY, shown through a WINDOW of `Win` labels:
    following   the window shows the newest history lines, bottom-aligned (a fresh console fills from the bottom up)
    scrolled    the window shows History[Scroll .. Scroll+Win-1]; new lines do not move the view
  The wheel moves the window one line per notch through the WHOLE tape (history first, the live line stays on its label), so
  there is no jump between the live view and the scrolled view.
  The tape is capped (TAPE_CAP): when it overflows the OLDEST lines are dropped and a scrolled view keeps pointing at the same text.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  TAPE_CAP  = 4096;
  TAPE_DROP = 512;       { lines dropped at once when the cap is reached }

type
  TTape = record
    Lines: array of WideString;
    Count: LongInt;      { lines in use; Lines[Count-1] is the live one }
    Win: LongInt;        { labels in the window (history only; the live line has its own) }
    Scroll: LongInt;     { top history line of the window while not following }
    Follow: Boolean;
  end;

procedure TapeInit(var t: TTape; win: LongInt);
procedure TapeClear(var t: TTape);
{ a new live line; the previous live line becomes the newest history line }
procedure TapePush(var t: TTape; const s: WideString);
{ refresh the live line in place (an empty tape: it becomes the first line) }
procedure TapeSetLast(var t: TTape; const s: WideString);
function TapeLive(const t: TTape): WideString;
{ history lines = everything but the live line }
function TapeHistory(const t: TTape): LongInt;
{ the text of window label i (0 = top .. Win-1 = bottom) }
function TapeWindow(const t: TTape; i: LongInt): WideString;
{ wheel: delta > 0 = up (older lines), < 0 = down; True when the view changed }
function TapeWheel(var t: TTape; delta: LongInt): Boolean;

implementation

procedure TapeInit(var t: TTape; win: LongInt);
begin
  if win < 0 then win := 0;
  SetLength(t.Lines, 0);
  t.Count := 0;
  t.Win := win;
  t.Scroll := 0;
  t.Follow := True;
end;

procedure TapeClear(var t: TTape);
begin
  TapeInit(t, t.Win);
end;

function TapeHistory(const t: TTape): LongInt;
begin
  Result := t.Count - 1;
  if Result < 0 then Result := 0;
end;

function MaxScroll(const t: TTape): LongInt;
begin
  Result := TapeHistory(t) - t.Win;
  if Result < 0 then Result := 0;
end;

procedure DropOldest(var t: TTape; n: LongInt);
var i: LongInt;
begin
  if n > t.Count then n := t.Count;
  for i := 0 to t.Count - n - 1 do t.Lines[i] := t.Lines[i + n];
  for i := t.Count - n to t.Count - 1 do t.Lines[i] := '';
  Dec(t.Count, n);
  Dec(t.Scroll, n);
  if t.Scroll < 0 then t.Scroll := 0;
  if t.Scroll > MaxScroll(t) then t.Scroll := MaxScroll(t);
end;

procedure TapePush(var t: TTape; const s: WideString);
begin
  if t.Count >= TAPE_CAP then DropOldest(t, TAPE_DROP);
  if Length(t.Lines) <= t.Count then SetLength(t.Lines, t.Count + 64);
  t.Lines[t.Count] := s;
  Inc(t.Count);
end;

procedure TapeSetLast(var t: TTape; const s: WideString);
begin
  if t.Count = 0 then TapePush(t, s) else t.Lines[t.Count - 1] := s;
end;

function TapeLive(const t: TTape): WideString;
begin
  if t.Count > 0 then Result := t.Lines[t.Count - 1] else Result := '';
end;

function TapeWindow(const t: TTape; i: LongInt): WideString;
var idx: LongInt;
begin
  Result := '';
  if (i < 0) or (i >= t.Win) then Exit;
  if t.Follow then idx := TapeHistory(t) - t.Win + i else idx := t.Scroll + i;
  if (idx >= 0) and (idx < TapeHistory(t)) then Result := t.Lines[idx];
end;

function TapeWheel(var t: TTape; delta: LongInt): Boolean;
var mx: LongInt;
begin
  Result := False;
  mx := MaxScroll(t);
  if (delta = 0) or (mx = 0) or (t.Win <= 0) then Exit;   { nothing older than the window / no window labels: nothing to scroll }
  if delta > 0 then
  begin
    if t.Follow then
    begin
      { the follow view shows History[mx..]; one notch up = History[mx-1..] }
      t.Follow := False; t.Scroll := mx - 1; Result := True;
    end
    else if t.Scroll > 0 then begin Dec(t.Scroll); Result := True; end;
  end
  else if not t.Follow then
  begin
    Inc(t.Scroll);
    if t.Scroll >= mx then begin t.Follow := True; t.Scroll := mx; end;
    Result := True;
  end;
end;

end.
