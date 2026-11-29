unit dialog_keys_logic;
{ Pure input and visual ordering rules for native and scripted dialog answers. }
{$mode objfpc}{$H+}{$R-}{$Q-}
interface
uses gi_tree;
type
  TDialogNumber = record Value: LongInt; HasDigits, Invalid: Boolean; end;
  TDialogRows = array of Pointer;
function DialogDigit(key: LongWord): LongInt;
procedure DialogNumberClear(var n: TDialogNumber);
procedure DialogNumberPush(var n: TDialogNumber; digit: LongInt);
function DialogNumberResult(const n: TDialogNumber; count: LongInt): LongInt;
procedure DialogSortRows(var rows: TDialogRows);
implementation
function DialogDigit(key: LongWord): LongInt;
begin
  Result := -1;
  if (key >= $30) and (key <= $39) then Result := key - $30
  else if (key >= $60) and (key <= $69) then Result := key - $60;
end;
procedure DialogNumberClear(var n: TDialogNumber);
begin n.Value := 0; n.HasDigits := False; n.Invalid := False; end;
procedure DialogNumberPush(var n: TDialogNumber; digit: LongInt);
begin
  if n.Invalid then Exit;
  if (digit < 0) or (digit > 9) then begin n.Invalid := True; Exit; end;
  n.HasDigits := True;
  if n.Value > (High(LongInt) - digit) div 10 then n.Invalid := True
  else n.Value := n.Value * 10 + digit;
end;
function DialogNumberResult(const n: TDialogNumber; count: LongInt): LongInt;
begin
  Result := 0;
  if n.HasDigits and not n.Invalid and (n.Value >= 1) and (n.Value <= count) then Result := n.Value;
end;
procedure DialogSortRows(var rows: TDialogRows);
var i,j: LongInt; row: Pointer;
begin
  { Stable order by on-screen Y, independent of scripts' answer ids or callback values. }
  for i := 1 to High(rows) do
  begin
    row := rows[i]; j := i;
    while j > 0 do
    begin
      if GiLocalPos(rows[j-1])^.Y <= GiLocalPos(row)^.Y then Break;
      rows[j] := rows[j-1]; Dec(j);
    end;
    rows[j] := row;
  end;
end;
end.
