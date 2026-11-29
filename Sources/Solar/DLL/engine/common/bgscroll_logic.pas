unit bgscroll_logic;
{ ============================================================================
  bgscroll_logic -- the PURE rules of the background pendulum (host-tested by selftest\bgscroll_test.lpr; ui_bgscroll applies them
  to the game's controls).

  A background control wider than the screen (the image keeps its own size) shows only a screen-wide window of it. The pendulum
  moves the control left/right between  base                  (offset 0: the left edge of the image on the left edge of the view)
                                  and   base - MaxOffset      (offset Max: the right edge of the image on the right edge of the view),
  MaxOffset = control width - screen width (0 = the image is not wider than the screen: nothing to scroll).

  Time is the caller's: BsStepsDue turns elapsed milliseconds into whole steps (a stalled frame never makes a jump: at most
  BS_MAX_STEPS_PER_FRAME steps are paid out, the rest of the debt is dropped).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  BS_MIN_INTERVAL_MS = 10;
  BS_MAX_INTERVAL_MS = 1000;
  BS_DEF_INTERVAL_MS = 40;
  BS_MIN_STEP        = 1;
  BS_MAX_STEP        = 16;
  BS_DEF_STEP        = 1;
  BS_MAX_STEPS_PER_FRAME = 8;

type
  TBgPendulum = record
    Offset: LongInt;    { 0..Max: how far the control is moved to the left of its base }
    Dir: LongInt;       { +1 = moving left (offset grows), -1 = moving right }
    Max: LongInt;       { 0 = nothing to scroll }
  end;

{ MaxOffset of a control `ctrlW` wide on a `screenW` wide view; 0 when it fits or a size is not positive }
function BsMaxOffset(ctrlW, screenW: LongInt): LongInt;

{ configuration values clamped to their ranges }
function BsClampInterval(ms: LongInt): LongInt;
function BsClampStep(px: LongInt): LongInt;

{ a new pendulum with the given Max; `rnd` picks the start offset (0..Max) and the direction }
procedure BsStart(var p: TBgPendulum; maxOffset: LongInt; rnd: LongWord);

{ the window changed (another resolution, another image): keep the position, clamp it into the new range }
procedure BsSetMax(var p: TBgPendulum; maxOffset: LongInt);

{ advance by `steps` steps of `stepPx` pixels; the ends reflect }
procedure BsAdvance(var p: TBgPendulum; steps, stepPx: LongInt);

{ whole steps due at tick `now` when the last accounted tick is `last` (LongWord wrap-around safe); `last` moves
  forward by the steps paid (or to `now` when the debt is dropped) }
function BsStepsDue(var last: LongWord; now: LongWord; intervalMs: LongInt): LongInt;

implementation

function BsMaxOffset(ctrlW, screenW: LongInt): LongInt;
begin
  Result := 0;
  if (ctrlW <= 0) or (screenW <= 0) then Exit;
  if ctrlW > screenW then Result := ctrlW - screenW;
end;

function BsClampInterval(ms: LongInt): LongInt;
begin
  Result := ms;
  if Result < BS_MIN_INTERVAL_MS then Result := BS_MIN_INTERVAL_MS;
  if Result > BS_MAX_INTERVAL_MS then Result := BS_MAX_INTERVAL_MS;
end;

function BsClampStep(px: LongInt): LongInt;
begin
  Result := px;
  if Result < BS_MIN_STEP then Result := BS_MIN_STEP;
  if Result > BS_MAX_STEP then Result := BS_MAX_STEP;
end;

procedure BsStart(var p: TBgPendulum; maxOffset: LongInt; rnd: LongWord);
begin
  if maxOffset < 0 then maxOffset := 0;
  p.Max := maxOffset;
  p.Offset := LongInt((rnd shr 1) mod LongWord(maxOffset + 1));
  if (rnd and 1) = 0 then p.Dir := 1 else p.Dir := -1;
end;

procedure BsSetMax(var p: TBgPendulum; maxOffset: LongInt);
begin
  if maxOffset < 0 then maxOffset := 0;
  p.Max := maxOffset;
  if p.Offset > p.Max then p.Offset := p.Max;
  if p.Offset < 0 then p.Offset := 0;
  if p.Dir = 0 then p.Dir := 1;
end;

procedure BsAdvance(var p: TBgPendulum; steps, stepPx: LongInt);
var i: LongInt;
begin
  if p.Max <= 0 then begin p.Offset := 0; Exit; end;
  if p.Dir = 0 then p.Dir := 1;
  for i := 1 to steps do
  begin
    Inc(p.Offset, p.Dir * stepPx);
    if p.Offset >= p.Max then begin p.Offset := p.Max; p.Dir := -1; end
    else if p.Offset <= 0 then begin p.Offset := 0; p.Dir := 1; end;
  end;
end;

function BsStepsDue(var last: LongWord; now: LongWord; intervalMs: LongInt): LongInt;
var el: LongWord;
begin
  Result := 0;
  if intervalMs < 1 then intervalMs := 1;
  el := now - last;                              { wraps correctly }
  if el > $7FFFFFFF then begin last := now; Exit; end;   { the clock went backwards: re-sync }
  Result := LongInt(el div LongWord(intervalMs));
  if Result = 0 then Exit;
  if Result > BS_MAX_STEPS_PER_FRAME then
  begin
    Result := BS_MAX_STEPS_PER_FRAME;
    last := now;                                 { drop the rest of the debt }
  end
  else
    last := last + LongWord(Result) * LongWord(intervalMs);
end;

end.
