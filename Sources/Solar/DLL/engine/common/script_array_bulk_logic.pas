unit script_array_bulk_logic;
{$mode delphi}{$H+}{$pointermath on}
interface
type TBlankNameOrder=array of Integer;
function BlankNameOrder(Count:Integer):TBlankNameOrder;

procedure FillBlankNameOrder(Dest: PInteger; Count: Integer);
implementation
procedure FillBlankNameOrder(Dest: PInteger; Count: Integer);
var I, Pos: Integer;
begin
  Pos := 0;
  I := 2;
  while I < Count do
  begin
    Dest[Pos] := I;
    Inc(Pos);
    Inc(I, 2);
  end;
  I := Count - 1;
  if not Odd(I) then Dec(I);
  while I > 0 do
  begin
    Dest[Pos] := I;
    Inc(Pos);
    Dec(I, 2);
  end;
  Dest[Pos] := 0;
end;

function BlankNameOrder(Count:Integer):TBlankNameOrder;
begin
  Result := nil;
  if Count <= 0 then Exit;
  SetLength(Result, Count);
  FillBlankNameOrder(@Result[0], Count);
end;
end.
