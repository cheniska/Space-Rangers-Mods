unit lang_num;
(* ============================================================================
  lang_num -- strict reading of a number written in Lang (no game, no Lang calls).
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

{ "12", "12.5", "12,5" (blanks around are fine) -> the number; anything else (a sign, a letter after the number, nothing at all) -> False.
  Only non-negative numbers: a percent, a factor. }
function LnPositive(const s: WideString; out v: Double): Boolean;

{ a whole number with an optional sign, blanks around are fine; anything else (a point, a letter, nothing at all, more than nine digits) -> False }
function LnInt(const s: WideString; out v: LongInt): Boolean;

implementation

function LnPositive(const s: WideString; out v: Double): Boolean;
var i, n, j: LongInt; any, dot: Boolean; scale: Double; c: WideChar;
begin
  Result := False; v := 0; scale := 1; any := False; dot := False;
  i := 1; n := Length(s);
  while (i <= n) and (s[i] <= ' ') do Inc(i);
  while (n >= i) and (s[n] <= ' ') do Dec(n);
  if i > n then Exit;
  for j := i to n do
  begin
    c := s[j];
    if (c >= '0') and (c <= '9') then
    begin
      any := True;
      if dot then begin scale := scale / 10; v := v + (Ord(c) - Ord('0')) * scale; end
      else v := v * 10 + (Ord(c) - Ord('0'));
    end
    else if ((c = '.') or (c = ',')) and not dot then dot := True
    else Exit;
  end;
  Result := any;
end;

function LnInt(const s: WideString; out v: LongInt): Boolean;
var i, n, digits: LongInt; neg: Boolean;
begin
  Result := False; v := 0;
  i := 1; n := Length(s);
  while (i <= n) and (s[i] <= ' ') do Inc(i);
  while (n >= i) and (s[n] <= ' ') do Dec(n);
  neg := False;
  if (i <= n) and ((s[i] = '-') or (s[i] = '+')) then begin neg := s[i] = '-'; Inc(i); end;
  digits := 0;
  while i <= n do
  begin
    if (s[i] < '0') or (s[i] > '9') then begin v := 0; Exit; end;
    Inc(digits);
    if digits > 9 then begin v := 0; Exit; end;
    v := v * 10 + (Ord(s[i]) - Ord('0'));
    Inc(i);
  end;
  if digits = 0 then Exit;
  if neg then v := -v;
  Result := True;
end;

end.
