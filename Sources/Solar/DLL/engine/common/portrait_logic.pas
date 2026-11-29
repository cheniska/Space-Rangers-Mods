unit portrait_logic;
{ ============================================================================
  portrait_logic -- the PURE rules of the pilot-portrait pick with GAPS in the index list (no game, host-testable).

  Vanilla keeps the portraits a player may pick in Main  Data.StyleFace<Race>  ("00=RWPTLD", "01=..."), and both pick screens
  (new game, change face at the ruins) take as the last portrait "the first missing index minus one": a list 00..14, 26..28
  offers only 0..14. The screens step with  idx - 1 / idx + 1  and clamp  idx < 0 -> last, idx > last -> 0.
  Here a portrait EXISTS when the list has its key; the pick walks the existing ones only:
    * the last portrait is the largest existing index (not the first gap);
    * a step lands on the next existing index in the direction of the step, wrapping around the ends.
  ============================================================================ }

{$mode objfpc}{$H+}

interface

const
  FACE_SCAN = 200;                       { indices 0..FACE_SCAN-1 are looked up }

type
  TFaceHave = array[0..FACE_SCAN - 1] of Boolean;

{ smallest / largest existing index, -1 = the list is empty }
function FaceMin(const h: TFaceHave): LongInt;
function FaceMax(const h: TFaceHave): LongInt;

{ The index to show. idx = what the screen asks for after a click (or the saved / default one), prev = what was shown before.
  The direction is the click: idx < prev = backwards, anything else (also idx = 0, a race click) = forwards. An index past either
  end wraps like the vanilla clamp does, but onto an EXISTING one. -1 = nothing to show (empty list). }
function FaceNormalize(const h: TFaceHave; idx, prev: LongInt): LongInt;

{ the key the vanilla screens test for index i: two digits below 10 ("00".."09"), plain digits above ("10", "100") }
function FaceKey(i: LongInt): string;

implementation

function FaceMin(const h: TFaceHave): LongInt;
var i: LongInt;
begin
  for i := 0 to FACE_SCAN - 1 do if h[i] then begin Result := i; Exit; end;
  Result := -1;
end;

function FaceMax(const h: TFaceHave): LongInt;
var i: LongInt;
begin
  for i := FACE_SCAN - 1 downto 0 do if h[i] then begin Result := i; Exit; end;
  Result := -1;
end;

function FaceNormalize(const h: TFaceHave; idx, prev: LongInt): LongInt;
var lo, hi, dir, n: LongInt;
begin
  lo := FaceMin(h);
  hi := FaceMax(h);
  Result := -1;
  if lo < 0 then Exit;
  if (idx < prev) and (idx <> 0) then dir := -1 else dir := 1;
  if idx < 0 then begin idx := hi; dir := -1; end              { vanilla: before the first = the last }
  else if idx > hi then begin idx := lo; dir := 1; end         { past the last = the first }
  else if idx < lo then begin
    if dir < 0 then idx := hi else idx := lo;                  { before the first existing one }
  end;
  n := 0;
  while not h[idx] do
  begin
    Inc(n);
    if n > FACE_SCAN then begin Result := lo; Exit; end;       { cannot happen: a hole is always followed by an existing index }
    idx := idx + dir;
    if idx > hi then idx := lo
    else if idx < lo then idx := hi;
  end;
  Result := idx;
end;

function FaceKey(i: LongInt): string;
begin
  Str(i, Result);
  if i < 10 then Result := '0' + Result;
end;

end.
