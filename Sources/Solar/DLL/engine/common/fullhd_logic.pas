unit fullhd_logic;
{$mode objfpc}
interface
function FullHDAllowed(W, H, MinW, MinH: LongInt): Boolean;
implementation
function FullHDAllowed(W, H, MinW, MinH: LongInt): Boolean;
begin
  Result := ((MinW <= 0) or (MinH <= 0)) or ((W >= MinW) and (H >= MinH));
end;
end.
