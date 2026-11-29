unit gg_resolve;
{ Resolve a script "sector"/"star" value: an index if small, else the pointer itself (it must be a live member of
  Galaxy.Cons / Galaxy.Stars). Transcribed from the legacy GalaxyGrowth.pas. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function ResolveSector(gal: Pointer; ref: LongInt): Pointer;
function ResolveStar(gal: Pointer; ref: LongInt): Pointer;

implementation

uses gg_types;

function ResolveSector(gal: Pointer; ref: LongInt): Pointer;
var cons, con: Pointer; cnt, i: LongInt;
begin
  Result := nil;
  cons := GalCons(gal);
  if cons = nil then Exit;
  cnt := LCount(cons);
  if LongWord(ref) < LongWord(cnt) then begin Result := LGet(cons, ref); Exit; end;
  con := Pointer(PtrUInt(ref));
  for i := 0 to cnt - 1 do if LGet(cons, i) = con then begin Result := con; Exit; end;
end;

function ResolveStar(gal: Pointer; ref: LongInt): Pointer;
var stars, star: Pointer; cnt, i: LongInt;
begin
  Result := nil;
  stars := GalStars(gal);
  if stars = nil then Exit;
  star := Pointer(PtrUInt(ref));
  cnt := LCount(stars);
  for i := 0 to cnt - 1 do if LGet(stars, i) = star then begin Result := star; Exit; end;
end;

end.
