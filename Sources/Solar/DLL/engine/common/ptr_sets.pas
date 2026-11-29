unit ptr_sets;
{ Tiny session-scoped pointer sets (isolated / hidden sectors and stars). Transcribed from the legacy
  GalaxyGrowth.pas. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

procedure SetAdd(var arr: array of Pointer; var n: LongInt; p: Pointer);
procedure SetDel(var arr: array of Pointer; var n: LongInt; p: Pointer);
function SetHas(const arr: array of Pointer; n: LongInt; p: Pointer): LongBool;

implementation

procedure SetAdd(var arr: array of Pointer; var n: LongInt; p: Pointer);
var i: LongInt;
begin
  if p = nil then Exit;
  for i := 0 to n - 1 do if arr[i] = p then Exit;
  if n < Length(arr) then begin arr[n] := p; Inc(n); end;
end;

procedure SetDel(var arr: array of Pointer; var n: LongInt; p: Pointer);
var i: LongInt;
begin
  for i := 0 to n - 1 do
    if arr[i] = p then begin Dec(n); arr[i] := arr[n]; Exit; end;
end;

function SetHas(const arr: array of Pointer; n: LongInt; p: Pointer): LongBool;
var i: LongInt;
begin
  Result := False;
  for i := 0 to n - 1 do if arr[i] = p then begin Result := True; Exit; end;
end;

end.
