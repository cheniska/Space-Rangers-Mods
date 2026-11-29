unit nd_hook;
{ nd_hook -- SolHook glue of the NextDay ports. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

var
  { receiver for hooks whose trampoline is not used (the stub re-does the displaced instructions itself) }
  gDummy: Pointer = nil;

{ entry detour of a function; SolHook relocates whatever instructions its prologue has in this build (`len` is kept for the
  callers, it no longer matters). The caller has already checked the function's `.body` fingerprint symbol; the original
  stays callable through `original` }
function NdDetourEntry(const name: AnsiString; site: PtrUInt; len: LongWord; newTarget: Pointer; original: PPointer): Boolean;

implementation

uses gh_types, gh_client, sol_engine;

function NdDetourEntry(const name: AnsiString; site: PtrUInt; len: LongWord; newTarget: Pointer; original: PPointer): Boolean;
begin
  Result := False;
  if site = 0 then Exit;
  Result := SolHookEntryAuto(Api, name, GE_OWNER, site, '', newTarget, original) = GH_OK;
end;

end.
