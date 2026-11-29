unit shopcompare_logic;
{$mode objfpc}{$H+}
interface
type
  TCompareTone = (ctBad, ctEven, ctGood);
  TCompareQuality = record
    LnSum, WeightSum: Double;
  end;
{ Use the displayed percentage: -5..0 inclusive is yellow, independently of
  whether a higher value is desirable (cost and equipment size are inverted). }
function ComparePercent(a, b: LongInt): LongInt;
function CompareTone(a, b: LongInt; hiBetter: Boolean): TCompareTone;
function CompareSizeHigherBetter(isHull: Boolean): Boolean;
function CompareWeight(percent: LongInt): Double;
procedure CompareQualityClear(var quality: TCompareQuality);
procedure CompareQualityAdd(var quality: TCompareQuality; a, b: LongInt;
  hiBetter: Boolean; weight: Double);
function CompareQualityResult(const quality: TCompareQuality): Double;
function CompareValue(quality, costRatio, costWeight: Double): Double;
implementation
function ComparePercent(a, b: LongInt): LongInt;
begin
  if b = 0 then Exit(0);
  Result := Round((Double(a) - Double(b)) * 100.0 / Abs(Double(b)));
end;
function CompareTone(a, b: LongInt; hiBetter: Boolean): TCompareTone;
var pct: LongInt;
begin
  if a = b then Exit(ctEven);
  if b <> 0 then
  begin
    pct := ComparePercent(a, b);
    if (pct >= -5) and (pct <= 0) then Exit(ctEven);
  end;
  if (a > b) = hiBetter then Result := ctGood else Result := ctBad;
end;
function CompareSizeHigherBetter(isHull: Boolean): Boolean;
begin
  Result := isHull;
end;
function CompareWeight(percent: LongInt): Double;
begin
  if percent < 0 then percent := 0;
  if percent > 1000 then percent := 1000;
  Result := percent * 0.01;
end;
procedure CompareQualityClear(var quality: TCompareQuality);
begin
  quality.LnSum := 0; quality.WeightSum := 0;
end;
procedure CompareQualityAdd(var quality: TCompareQuality; a, b: LongInt;
  hiBetter: Boolean; weight: Double);
const LN_CAP = 1.3862943611198906; { ln(4), including zero/crossing-zero cases }
var value, x, y: Double;
begin
  if (weight <= 0) or ((a = 0) and (b = 0)) then Exit;
  if a = b then value := 0
  else if ((a > 0) and (b > 0)) or ((a < 0) and (b < 0)) then
  begin
    x := a; y := b;
    value := Ln(x / y);
    if a < 0 then value := -value;
    if not hiBetter then value := -value;
  end
  else if (a > b) = hiBetter then value := LN_CAP
  else value := -LN_CAP;
  if value > LN_CAP then value := LN_CAP;
  if value < -LN_CAP then value := -LN_CAP;
  quality.LnSum := quality.LnSum + value * weight;
  quality.WeightSum := quality.WeightSum + weight;
end;
function CompareQualityResult(const quality: TCompareQuality): Double;
begin
  if quality.WeightSum > 0 then Result := Exp(quality.LnSum / quality.WeightSum)
  else Result := 1;
end;
function CompareValue(quality, costRatio, costWeight: Double): Double;
begin
  if costRatio > 0 then Result := quality * Exp(-Ln(costRatio) * costWeight)
  else Result := quality;
end;
end.
