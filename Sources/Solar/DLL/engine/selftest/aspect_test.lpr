program aspect_test;
{ Host test of the pure galaxy-map aspect fit (aspect_logic). Exit code 0 = all passed. }
{$mode objfpc}{$H+}

uses SysUtils, aspect_logic;

var
  gFails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(gFails); WriteLn('FAIL: ', what); end;
end;

var nx, ny, ax, ay: LongInt; ok: Boolean;
begin
  { vanilla 145 x 100 onto the full-HD map field 1916 x 1015: area kept, aspect of the field }
  ok := AspectFit(145, 100, 1916, 1015, nx, ny);
  Check(ok and (nx = 166) and (ny = 88), 'vanilla -> 166 x 88 (got ' + IntToStr(nx) + ' x ' + IntToStr(ny) + ')');
  Check(Abs(nx / ny - 1916 / 1015) < 0.002 * (1916 / 1015), 'vanilla: the aspect is the field aspect');
  Check(Abs(nx * ny - 14500) < 0.02 * 14500, 'vanilla: the area is kept');
  ok := AspectFit(203, 140, 1916, 1015, nx, ny);
  Check(ok and (Abs(nx / ny - 1916 / 1015) < 0.005) and (Abs(nx * ny - 28420) < 0.03 * 28420), 'eltan size (got ' + IntToStr(nx) + ' x ' + IntToStr(ny) + ')');
  ok := AspectFit(294, 203, 1916, 1015, nx, ny);
  Check(ok and (Abs(nx / ny - 1916 / 1015) < 0.005) and (Abs(nx * ny - 59682) < 0.03 * 59682), 'big galaxy');
  { a second fit of the fitted size stays within the area tolerance and keeps the aspect (the unit always fits the numbers the engine has just set, never its own) }
  AspectFit(145, 100, 1916, 1015, nx, ny);
  ok := AspectFit(nx, ny, 1916, 1015, ax, ay);
  Check(ok and (Abs(ax / ay - 1916 / 1015) < 0.005) and (Abs(ax * ay - 14608) < 0.04 * 14608), 'second fit keeps the aspect');
  { the same aspect: the size stays (rounding aside) }
  Check(AspectFit(160, 100, 16, 10, nx, ny) and (nx = 160) and (ny = 100), 'same aspect -> same size');
  { square field }
  Check(AspectFit(145, 100, 1, 1, nx, ny) and (nx = 120) and (ny = 120), 'square field -> 120 x 120');
  { refused input leaves the size }
  Check((not AspectFit(145, 100, 0, 1015, nx, ny)) and (nx = 145) and (ny = 100), 'zero width refused');
  Check((not AspectFit(145, 100, 1916, -1, nx, ny)) and (nx = 145) and (ny = 100), 'negative height refused');
  Check((not AspectFit(0, 100, 16, 9, nx, ny)) and (nx = 0) and (ny = 100), 'zero size refused');
  Check((not AspectFit(145, 100, ASPECT_MAX + 1, 9, nx, ny)) and (nx = 145), 'too big refused');
  { extreme aspect never gives 0 }
  Check(AspectFit(2, 1, 100000, 1, nx, ny) and (nx >= 1) and (ny >= 1), 'extreme aspect is at least 1');
  if gFails = 0 then WriteLn('aspect_test: ALL PASSED') else WriteLn('aspect_test: ', gFails, ' FAILED');
  Halt(Ord(gFails <> 0));
end.
