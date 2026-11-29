unit gen_progress;
{ Live progress of the galaxy generator (written by the generator thread, shown on the Introduction
  screen by the UI side; plain integers, a torn read only shows a stale number for one frame).
  Phase: 0 idle, 1 sector layout, 2 star placement, 3 validation, 4 map enlarged (retry),
  5 merging an arm into the galaxy, 6 every attempt failed -> new seed.
  The record layout is shared with SolLegacy (SolEngine_GetGenProgress): append only. }

{$mode objfpc}{$H+}

interface

type
  PGenProgress = ^TGenProgress;
  TGenProgress = record
    Phase: LongInt;
    Arm: LongInt;        { 1-based arm being generated }
    Arms: LongInt;
    Pass: LongInt;       { fallback pass (map enlargements + 1) }
    Try_: LongInt;       { attempt inside the current phase }
    Idx: LongInt;        { star index being placed }
    Tot: LongInt;        { stars in this arm }
    MapX: LongInt;
    MapY: LongInt;
    SeedRound: LongInt;  { phase 6: how many times every attempt failed and the seed was changed }
    SecIdx: LongInt;     { phase 1: sectors placed so far (0..SecTot) }
    SecTot: LongInt;     { phase 1: sectors to place in this arm }
  end;

var
  GP: TGenProgress;

implementation

end.
