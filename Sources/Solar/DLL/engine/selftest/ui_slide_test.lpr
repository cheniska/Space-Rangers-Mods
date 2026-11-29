program ui_slide_test;
{$mode objfpc}{$H+}

uses ui_slide_logic;

procedure Check(ok: Boolean; const what: String);
begin
  if not ok then Halt(1);
end;

var d: LongWord;
begin
  d := SlideDuration(0, 200, 400);
  Check(d = 500, 'duration');
  Check(SlideCoordinate(100, 300, 0, d) = 100, 'start');
  Check(SlideCoordinate(100, 300, 250, d) = 200, 'midpoint');
  Check(SlideCoordinate(100, 300, 500, d) = 300, 'end');
  Check(SlideCoordinate(300, 100, 250, d) = 200, 'reverse');
  Check(SlideCoordinate(300, 100, 999, d) = 100, 'late');
  Check(SlideDuration(0, 0, 400) = 0, 'zero');
  WriteLn('ui_slide_test OK');
end.
