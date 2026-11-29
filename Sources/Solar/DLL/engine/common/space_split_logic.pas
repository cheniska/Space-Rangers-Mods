unit space_split_logic;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

type
  TSplitPoint = record
    X, Y: Single;
  end;
  PSplitPoint = ^TSplitPoint;

function SplitFinite(Value: Double): Boolean;
function SplitNormalize(Value: Double): Double;
function SplitHeading(Value: Double): Double;
function SplitAngleByte(Value: Double): Byte;
function SplitProgress(Elapsed: QWord; Duration: Cardinal): Double;
function SplitPosition(const Origin, Offset: TSplitPoint; Heading, Progress: Double): TSplitPoint;
function SplitInterpolate(const StartPoint, EndPoint: TSplitPoint; Progress: Double): TSplitPoint;
function SplitInterpolateAngle(StartHeading, EndHeading, Progress: Double): Double;

implementation

uses Math;

function SplitFinite(Value: Double): Boolean;
begin
  Result := not IsNan(Value) and not IsInfinite(Value);
end;

function SplitNormalize(Value: Double): Double;
begin
  Result := Frac(Value / 360) * 360;
end;

function SplitHeading(Value: Double): Double;
begin
  Result := SplitNormalize(Value);
  if Result < 0 then Result := Result + 360;
end;

function SplitAngleByte(Value: Double): Byte;
begin
  Result := Round(Value * 256 / 360) and $FF;
end;

function SplitProgress(Elapsed: QWord; Duration: Cardinal): Double;
begin
  if Elapsed >= Duration then Exit(1);
  Result := Elapsed / Duration;
  Result := Result * Result * (3 - 2 * Result);
end;

function SplitPosition(const Origin, Offset: TSplitPoint; Heading, Progress: Double): TSplitPoint;
var Radians, Sine, Cosine: Double;
begin
  Radians := SplitNormalize(Heading) * (Pi / 180);
  SinCos(Radians, Sine, Cosine);
  Result.X := Origin.X + Progress * (Offset.X * Cosine - Offset.Y * Sine);
  Result.Y := Origin.Y + Progress * (Offset.X * Sine + Offset.Y * Cosine);
end;

function SplitInterpolate(const StartPoint, EndPoint: TSplitPoint; Progress: Double): TSplitPoint;
begin
  Result.X := StartPoint.X + (Double(EndPoint.X) - StartPoint.X) * Progress;
  Result.Y := StartPoint.Y + (Double(EndPoint.Y) - StartPoint.Y) * Progress;
end;

function SplitInterpolateAngle(StartHeading, EndHeading, Progress: Double): Double;
var Delta: Double;
begin
  Delta := SplitNormalize(EndHeading - StartHeading);
  if Delta > 180 then Delta := Delta - 360;
  if Delta < -180 then Delta := Delta + 360;
  Result := StartHeading + Delta * Progress;
end;

end.
