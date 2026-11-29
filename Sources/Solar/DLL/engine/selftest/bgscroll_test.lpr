program bgscroll_test;
{ Host test of the pure background-pendulum rules (bgscroll_logic). Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, bgscroll_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

var p: TBgPendulum; last: LongWord; i, n, sawMin, sawMax: LongInt;
begin
  { the range }
  Check(BsMaxOffset(2400, 1920) = 480, 'wider image: width - screen');
  Check(BsMaxOffset(1920, 1920) = 0, 'equal width: nothing to scroll');
  Check(BsMaxOffset(1024, 1920) = 0, 'narrower image: nothing to scroll');
  Check(BsMaxOffset(0, 1920) = 0, 'zero control width');
  Check(BsMaxOffset(2400, 0) = 0, 'zero screen width (not initialised yet)');
  Check(BsMaxOffset(-5, -9) = 0, 'negative sizes');

  { configuration clamps }
  Check(BsClampInterval(0) = BS_MIN_INTERVAL_MS, 'interval floor');
  Check(BsClampInterval(40) = 40, 'interval kept');
  Check(BsClampInterval(99999) = BS_MAX_INTERVAL_MS, 'interval ceiling');
  Check(BsClampStep(-3) = BS_MIN_STEP, 'step floor');
  Check(BsClampStep(99) = BS_MAX_STEP, 'step ceiling');

  { start: always inside 0..Max, both directions reachable }
  sawMin := 0; sawMax := 0;
  for i := 0 to 999 do
  begin
    BsStart(p, 480, LongWord(i) * 2654435761);
    Check((p.Offset >= 0) and (p.Offset <= 480), 'start offset inside the range');
    Check((p.Dir = 1) or (p.Dir = -1), 'start direction is +-1');
    if p.Dir = 1 then Inc(sawMin) else Inc(sawMax);
  end;
  Check((sawMin > 100) and (sawMax > 100), 'both directions are used');
  BsStart(p, 0, 12345);
  Check((p.Offset = 0) and (p.Max = 0), 'Max 0: offset 0');
  BsStart(p, -7, 1);
  Check(p.Max = 0, 'negative Max = 0');

  { pendulum: reflects at both ends, never leaves the range }
  p.Max := 5; p.Offset := 0; p.Dir := 1;
  BsAdvance(p, 5, 1);
  Check((p.Offset = 5) and (p.Dir = -1), 'reaches Max and turns');
  BsAdvance(p, 5, 1);
  Check((p.Offset = 0) and (p.Dir = 1), 'reaches 0 and turns');
  BsAdvance(p, 3, 4);                 { 4, 5 (clamped, turn), 1 }
  Check((p.Offset = 1) and (p.Dir = -1), 'a big step clamps at the end, then comes back');
  p.Max := 480; p.Offset := 100; p.Dir := 1;
  for i := 1 to 10000 do
  begin
    BsAdvance(p, 1, 7);
    if (p.Offset < 0) or (p.Offset > 480) then begin Check(False, 'offset left the range'); Break; end;
  end;
  p.Max := 0; p.Offset := 3;
  BsAdvance(p, 4, 1);
  Check(p.Offset = 0, 'Max 0: advance pins the offset to 0');

  { the window changed }
  p.Max := 480; p.Offset := 400; p.Dir := 1;
  BsSetMax(p, 100);
  Check((p.Max = 100) and (p.Offset = 100), 'a smaller range clamps the offset');
  BsSetMax(p, 0);
  Check(p.Offset = 0, 'range gone: offset 0');
  BsSetMax(p, 300);
  Check((p.Max = 300) and (p.Offset = 0), 'a bigger range keeps the offset');

  { time }
  last := 1000;
  Check(BsStepsDue(last, 1039, 40) = 0, 'not yet due');
  Check(last = 1000, 'nothing paid: last stays');
  Check(BsStepsDue(last, 1040, 40) = 1, 'one step due');
  Check(last = 1040, 'last moves by the paid steps');
  Check(BsStepsDue(last, 1170, 40) = 3, 'three steps due');
  Check(last = 1160, 'the remainder (10 ms) stays as credit');
  Check(BsStepsDue(last, 99999, 40) = BS_MAX_STEPS_PER_FRAME, 'a stalled frame pays at most the cap');
  Check(last = 99999, 'the rest of the debt is dropped');
  last := $FFFFFFF0;
  n := BsStepsDue(last, 80 - 16 + 16, 40);   { now = 80: wrapped, 96 ms elapsed }
  Check(n = 2, 'wrap-around: 96 ms = 2 steps');
  Check(last = 64, 'wrap-around: last advanced by 2 steps (mod 2^32)');
  last := 5000;
  Check(BsStepsDue(last, 4000, 40) = 0, 'the clock went backwards: no steps');
  Check(last = 4000, 'the clock went backwards: re-synced');
  last := 0;
  Check(BsStepsDue(last, 100, 0) = BS_MAX_STEPS_PER_FRAME, 'interval 0 is treated as 1 ms');

  if fails = 0 then WriteLn('bgscroll_test: ALL PASSED') else WriteLn('bgscroll_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
