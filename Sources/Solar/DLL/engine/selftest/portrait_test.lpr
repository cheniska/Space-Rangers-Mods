program portrait_test;
{ Host test of the pure pilot-portrait pick rules (portrait_logic): a list with gaps is walked through its existing indices only.
  Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, portrait_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

procedure SetList(var h: TFaceHave; const ids: array of LongInt);
var i: LongInt;
begin
  FillChar(h, SizeOf(h), 0);
  for i := 0 to High(ids) do h[ids[i]] := True;
end;

var h: TFaceHave;
begin
  { contiguous list 0..4 = the vanilla behaviour }
  SetList(h, [0, 1, 2, 3, 4]);
  Check(FaceMin(h) = 0, 'min of 0..4');
  Check(FaceMax(h) = 4, 'max of 0..4');
  Check(FaceNormalize(h, 3, 2) = 3, 'forward in a full list');
  Check(FaceNormalize(h, 5, 4) = 0, 'past the last -> 0 (vanilla clamp)');
  Check(FaceNormalize(h, -1, 0) = 4, 'before the first -> the last (vanilla clamp)');
  Check(FaceNormalize(h, 1, 2) = 1, 'backward in a full list');

  { gaps: 0..2, 5, 9..10 -- vanilla offered only 0..2 }
  SetList(h, [0, 1, 2, 5, 9, 10]);
  Check(FaceMax(h) = 10, 'max with gaps is the largest index, not the first gap');
  Check(FaceNormalize(h, 3, 2) = 5, 'Next over the gap 3..4 lands on 5');
  Check(FaceNormalize(h, 6, 5) = 9, 'Next over the gap 6..8 lands on 9');
  Check(FaceNormalize(h, 11, 10) = 0, 'Next after the last wraps to the first');
  Check(FaceNormalize(h, 4, 5) = 2, 'Prev over the gap 3..4 lands on 2');
  Check(FaceNormalize(h, 8, 9) = 5, 'Prev over the gap 6..8 lands on 5');
  Check(FaceNormalize(h, -1, 0) = 10, 'Prev before the first wraps to the last');
  Check(FaceNormalize(h, 5, 5) = 5, 'an existing index stays');

  { the list does not start at 0 (a mod list on its own): 15..17 }
  SetList(h, [15, 16, 17]);
  Check(FaceNormalize(h, 0, 0) = 15, 'a race click (idx 0, missing) goes forward to the first existing');
  Check(FaceNormalize(h, 14, 15) = 17, 'Prev before the first existing wraps to the last');
  Check(FaceNormalize(h, 18, 17) = 15, 'Next after the last wraps to the first existing');
  Check(FaceNormalize(h, -1, 15) = 17, 'idx -1 -> the last');

  { a saved index inside a gap, no known direction }
  SetList(h, [0, 1, 2, 7, 8]);
  Check(FaceNormalize(h, 5, 5) = 7, 'a saved index in a gap goes forward');

  { empty and single lists }
  SetList(h, []);
  Check(FaceMin(h) = -1, 'empty min');
  Check(FaceMax(h) = -1, 'empty max');
  Check(FaceNormalize(h, 0, 0) = -1, 'empty list shows nothing');
  SetList(h, [7]);
  Check(FaceNormalize(h, 8, 7) = 7, 'single: Next stays');
  Check(FaceNormalize(h, 6, 7) = 7, 'single: Prev stays');

  { the keys the vanilla screens test }
  Check(FaceKey(0) = '00', 'key 0');
  Check(FaceKey(9) = '09', 'key 9');
  Check(FaceKey(10) = '10', 'key 10');
  Check(FaceKey(83) = '83', 'key 83');
  Check(FaceKey(105) = '105', 'key 105');

  if fails = 0 then WriteLn('portrait_test: ALL PASSED') else WriteLn('portrait_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
