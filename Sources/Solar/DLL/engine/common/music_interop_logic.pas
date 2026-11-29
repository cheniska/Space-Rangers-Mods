unit music_interop_logic;
{ Generic policy only: no game addresses, mod names or DLL calls. }
{$mode objfpc}{$H+}

interface

type
  TMiOwner = string[63];
  { TMusicControl.PlayCategory has one place where a request may be held back, so there is one filter. }
  TMiFilterSlot = record
    Owner: TMiOwner;
    Filter: Pointer;
    Context: Pointer;
  end;

{ 0 success (idempotent; releasing a slot this owner does not hold changes nothing), 1 invalid owner,
  2 the filter belongs to another owner. filter=nil releases the owner's filter. }
function MiSetFilter(var slot: TMiFilterSlot; const owner: TMiOwner; filter, context: Pointer): LongInt;

implementation

function MiSetFilter(var slot: TMiFilterSlot; const owner: TMiOwner; filter, context: Pointer): LongInt;
begin
  if owner = '' then Exit(1);
  if filter = nil then
  begin
    if slot.Owner = owner then
    begin
      slot.Filter := nil;   { readers check Filter first: clear it before the rest }
      slot.Context := nil;
      slot.Owner := '';
    end;
    Exit(0);
  end;
  if (slot.Filter <> nil) and (slot.Owner <> owner) then Exit(2);
  slot.Owner := owner;
  slot.Context := context;  { readers see Context before the Filter that uses it }
  slot.Filter := filter;
  Result := 0;
end;

end.
