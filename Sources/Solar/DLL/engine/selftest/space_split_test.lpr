program space_split_test;

{$mode objfpc}{$H+}

uses Math, space_split_logic;

procedure Check(Passed: Boolean; const MessageText: string);
begin
  if Passed then Exit;
  WriteLn('FAIL: ', MessageText);
  Halt(1);
end;

procedure CheckPoint(const Point: TSplitPoint; X, Y: Double; const MessageText: string);
begin
  Check((Abs(Point.X - X) < 0.0001) and (Abs(Point.Y - Y) < 0.0001), MessageText);
end;

var Origin, Offset: TSplitPoint;
begin
  Origin.X := 100;
  Origin.Y := -200;
  Offset.X := 30;
  Offset.Y := -60;
  CheckPoint(SplitPosition(Origin, Offset, 0, 0), 100, -200, 'first frame at parent');
  CheckPoint(SplitPosition(Origin, Offset, 0, 1), 130, -260, 'parent local axes');
  CheckPoint(SplitPosition(Origin, Offset, 90, 0.5), 130, -185, 'interpolated local axes');
  CheckPoint(SplitPosition(Origin, Offset, 450, 1), 160, -170, 'wrapped parent heading');
  Check(SplitAngleByte(-90) = 192, 'negative heading uses one byte');
  Check(SplitAngleByte(360) = 0, 'full turn uses zero');
  Check(Abs(SplitHeading(350 + SplitNormalize(35)) - 25) < 0.0001, 'relative heading');
  Check(Abs(SplitHeading(10 + SplitNormalize(-40)) - 330) < 0.0001, 'negative relative heading');
  CheckPoint(SplitInterpolate(Origin, Offset, 0.5), 65, -130, 'interpolate existing positions');
  Check(Abs(SplitInterpolateAngle(350, 10, 0.5) - 360) < 0.0001, 'short rotation across north');
  Check(SplitProgress(0, 600) = 0, 'start of animation');
  Check(SplitProgress(300, 600) = 0.5, 'midpoint of animation');
  Check(SplitProgress(0, 0) = 1, 'instantaneous transition');
  Check(SplitProgress(602, 600) = 1, 'late frame lands at the exact endpoint');
  Check(SplitProgress(QWord(High(Cardinal)) + 1, 600) = 1, 'elapsed time above 32 bits');
  Check(not SplitFinite(NaN) and not SplitFinite(Infinity), 'invalid angles are rejected');
  WriteLn('OK: SpaceSplit geometry and timing');
end.
