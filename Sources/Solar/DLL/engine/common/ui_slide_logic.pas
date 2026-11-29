unit ui_slide_logic;
{ Pure, clock based interpolation for SolUiSlide. }
{$mode objfpc}{$H+}
{$R-}{$Q-}

interface

function SlideDuration(dx, dy, speed: LongInt): LongWord;
function SlideCoordinate(origin, target: LongInt; elapsed, duration: LongWord): LongInt;

implementation

uses Math;

function SlideDuration(dx, dy, speed: LongInt): LongWord;
var distance: Double;
begin
  if speed <= 0 then Exit(0);
  distance := Sqrt(Int64(dx) * dx + Int64(dy) * dy);
  Result := Round(distance * 1000.0 / speed);
  if (distance > 0) and (Result = 0) then Result := 1;
end;

function SlideCoordinate(origin, target: LongInt; elapsed, duration: LongWord): LongInt;
var t: Double;
begin
  if (duration = 0) or (elapsed >= duration) then Exit(target);
  t := elapsed / duration;
  t := t * t * (3 - 2 * t); { smooth start and finish }
  Result := origin + Round((Int64(target) - origin) * t);
end;

end.
