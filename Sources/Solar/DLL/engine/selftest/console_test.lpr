program console_test;
{ Host test of the pure console-journal rules (console_logic). Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, console_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

function Win(const t: TTape): string;
var i: LongInt;
begin
  Result := '';
  for i := 0 to t.Win - 1 do Result := Result + '[' + string(TapeWindow(t, i)) + ']';
end;

procedure PushN(var t: TTape; a, b: LongInt);
var i: LongInt;
begin
  for i := a to b do TapePush(t, WideString(IntToStr(i)));
end;

var t: TTape; i, n: LongInt; before: string;
begin
  { empty tape }
  TapeInit(t, 4);
  Check(TapeLive(t) = '', 'empty: no live line');
  Check(Win(t) = '[][][][]', 'empty: blank window');
  Check(not TapeWheel(t, 1), 'empty: the wheel does nothing');
  TapeSetLast(t, 'x');
  Check((t.Count = 1) and (TapeLive(t) = 'x'), 'SetLast on an empty tape creates the first line');

  { the first events fill from the bottom }
  TapeInit(t, 4);
  TapePush(t, 'a');
  Check((TapeLive(t) = 'a') and (Win(t) = '[][][][]'), 'one line: live only, window blank');
  TapePush(t, 'b');
  Check(Win(t) = '[][][][a]', 'two lines: the history grows from the bottom');
  TapePush(t, 'c'); TapePush(t, 'd');
  Check(Win(t) = '[][a][b][c]', 'four lines');
  TapeSetLast(t, 'D');
  Check((TapeLive(t) = 'D') and (Win(t) = '[][a][b][c]'), 'SetLast refreshes the live line only');
  Check(not TapeWheel(t, 1), 'history shorter than the window: nothing to scroll');
  TapePush(t, 'e'); TapePush(t, 'f'); TapePush(t, 'g');
  Check(TapeLive(t) = 'g', 'live is the newest');
  Check(Win(t) = '[c][D][e][f]', 'following: the newest four history lines');

  { the wheel: one line per notch, no jump }
  Check(TapeWheel(t, 1), 'up: view changed');
  Check(Win(t) = '[b][c][D][e]', 'up 1: one line older (continuous with the follow view)');
  Check(TapeWheel(t, 1), 'up again');
  Check(Win(t) = '[a][b][c][D]', 'up 2: the oldest lines');
  Check(not TapeWheel(t, 1), 'at the oldest line: nothing');
  Check(Win(t) = '[a][b][c][D]', 'still the oldest');
  Check(TapeWheel(t, -1) and (Win(t) = '[b][c][D][e]'), 'down 1');
  Check(TapeWheel(t, -1) and (Win(t) = '[c][D][e][f]') and t.Follow, 'down 2: back to following, same view as before scrolling');
  Check(not TapeWheel(t, -1), 'down while following: nothing');
  Check(not TapeWheel(t, 0), 'delta 0: nothing');

  { a scrolled view stays put when lines arrive }
  TapeWheel(t, 1);
  before := Win(t);
  TapePush(t, 'h'); TapePush(t, 'i');
  Check(Win(t) = before, 'new lines do not move a scrolled view');
  Check(not t.Follow, 'still scrolled');
  while not t.Follow do TapeWheel(t, -1);
  Check(Win(t) = '[e][f][g][h]', 'back to following: the newest history');
  Check(TapeLive(t) = 'i', 'live after the new lines');

  { cap: the oldest lines go, a scrolled view keeps its text }
  TapeInit(t, 4);
  PushN(t, 1, TAPE_CAP);
  Check(t.Count = TAPE_CAP, 'filled to the cap');
  while TapeWheel(t, 1) do ;
  Check(Win(t) = '[1][2][3][4]', 'scrolled to the very top');
  for i := 1 to 700 do TapeWheel(t, -1);
  before := Win(t);
  TapePush(t, 'over');
  Check(t.Count = TAPE_CAP - TAPE_DROP + 1, 'overflow drops TAPE_DROP lines');
  Check(Win(t) = before,
        'a scrolled view keeps pointing at the same text after the drop');
  Check(TapeLive(t) = 'over', 'the new line is live');
  { scrolled view that falls off the top is clamped }
  TapeInit(t, 4);
  PushN(t, 1, TAPE_CAP);
  while TapeWheel(t, 1) do ;
  TapePush(t, 'over');
  Check(Win(t) = '[' + IntToStr(TAPE_DROP + 1) + '][' + IntToStr(TAPE_DROP + 2) + '][' + IntToStr(TAPE_DROP + 3) + '][' + IntToStr(TAPE_DROP + 4) + ']',
        'a view older than the cap is clamped to the oldest kept line');

  { clear keeps the window size }
  TapeClear(t);
  Check((t.Count = 0) and (t.Win = 4) and t.Follow, 'clear: empty, same window, following');
  Check(Win(t) = '[][][][]', 'clear: blank');

  { window of zero (a single-label console) }
  TapeInit(t, 0);
  PushN(t, 1, 5);
  Check((TapeLive(t) = '5') and (Win(t) = ''), 'no window labels: only the live line');
  Check(not TapeWheel(t, 1), 'no window: no scrolling');

  n := 0;
  if fails = 0 then WriteLn('console_test: ALL PASSED') else WriteLn('console_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
