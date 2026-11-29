unit nd_perf_pirname;
{ ============================================================================
  nd_perf_pirname -- TPirate.InitGenerated.SelectUniqueName duplicate scan (PirateNameFast).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TPirate.InitGenerated.SelectUniqueName duplicate scan (aPirate.pas:160) ----
  The nested proc 0x50CC78 walks Galaxy.Stars[].Ships[] for EVERY name attempt
  and compares `(Ship as TPirate).Name = Name` for each pirate. Only that scan
  (0x50CE09..0x50CEB8: Duplicate := ...) is replaced; random draws, attempt order,
  MB_ShuffleIndex and the "-N-" suffix stay the original code. The patch is a
  5-byte JMP over `mov eax, Galaxy` (A1 3C 36 88 00) into PirNameStub, which
  stores the result into [ebp-1Dh] (Duplicate) and resumes at 0x50CEB8; when the
  mode is 0 it executes the displaced instruction and resumes at 0x50CE0E.
  Self = [[ebp+8]-4] (static link). Name equality = @WStrCmp semantics:
  same pointer, or equal byte length (at ptr-4; nil = 0) and equal bytes. }

function PirNameLen(p: Pointer): LongInt; inline;
function PirMemEq(a, b: Pointer; n: LongInt): Boolean;
function PirNameDupFast(Self: Pointer): Boolean;
function PirWsEq(const a, b: WideString): Boolean;
function PirNameDupRef(Self: Pointer): Boolean;
function PirNameDupEntry(Self: Pointer): Boolean; register;
procedure PirNameStub;
function InstallPirateNameFast: Boolean;

implementation


function PirNameLen(p: Pointer): LongInt; inline;
begin
  if p = nil then Result := 0 else Result := PLongInt(PtrUInt(p) - 4)^;
end;

function PirMemEq(a, b: Pointer; n: LongInt): Boolean;
var k: LongInt;
begin
  k := 0;
  while k + 4 <= n do
  begin
    if PLongInt(PtrUInt(a) + PtrUInt(k))^ <> PLongInt(PtrUInt(b) + PtrUInt(k))^ then Exit(False);
    Inc(k, 4);
  end;
  while k < n do
  begin
    if PByte(PtrUInt(a) + PtrUInt(k))^ <> PByte(PtrUInt(b) + PtrUInt(k))^ then Exit(False);
    Inc(k);
  end;
  Result := True;
end;

function PirNameDupFast(Self: Pointer): Boolean;
var
  gal, stars, star, ships, sh: Pointer;
  sa, ha: PPointer;
  nm, p: Pointer;
  ln, ns, nh, i, j: LongInt;
begin
  Result := False;
  nm := PPointer(PtrUInt(Self) + 8)^;
  ln := PirNameLen(nm);
  gal := PPointer(PPointer(PtrUInt(G_GalaxyRef))^)^;
  stars := PPointer(PtrUInt(gal) + $2C)^;
  ns := PLongInt(PtrUInt(stars) + 8)^;
  sa := PPointer(PPointer(PtrUInt(stars) + 4)^);
  for i := 0 to ns - 1 do
  begin
    star := PPointer(PtrUInt(sa) + PtrUInt(i) * 4)^;
    ships := PPointer(PtrUInt(star) + $2C)^;
    nh := PLongInt(PtrUInt(ships) + 8)^;
    ha := PPointer(PPointer(PtrUInt(ships) + 4)^);
    for j := 0 to nh - 1 do
    begin
      sh := PPointer(PtrUInt(ha) + PtrUInt(j) * 4)^;
      if (sh <> Self) and (PByte(PtrUInt(sh) + $10)^ = 3) then
      begin
        p := PPointer(PtrUInt(sh) + 8)^;
        if (p = nm) then Exit(True);
        if (PirNameLen(p) = ln) and ((ln = 0) or PirMemEq(p, nm, ln)) then Exit(True);
      end;
    end;
  end;
end;

{ independent reference (Pascal WideString compare) -- verify mode only }
function PirWsEq(const a, b: WideString): Boolean;
begin
  Result := a = b;
end;

function PirNameDupRef(Self: Pointer): Boolean;
var
  gal, stars, star, ships, sh: Pointer;
  i, j: LongInt;
begin
  Result := False;
  gal := PPointer(PPointer(PtrUInt(G_GalaxyRef))^)^;
  stars := PPointer(PtrUInt(gal) + $2C)^;
  for i := 0 to PLongInt(PtrUInt(stars) + 8)^ - 1 do
  begin
    star := PPointer(PtrUInt(PPointer(PtrUInt(stars) + 4)^) + PtrUInt(i) * 4)^;
    ships := PPointer(PtrUInt(star) + $2C)^;
    for j := 0 to PLongInt(PtrUInt(ships) + 8)^ - 1 do
    begin
      sh := PPointer(PtrUInt(PPointer(PtrUInt(ships) + 4)^) + PtrUInt(j) * 4)^;
      if (Self <> sh) and (PByte(PtrUInt(sh) + $10)^ = 3)
         and PirWsEq(WideString(PPointer(PtrUInt(sh) + 8)^), WideString(PPointer(PtrUInt(Self) + 8)^)) then
        Exit(True);
    end;
  end;
end;

{ called from the stub: EAX = Self; returns Duplicate in AL }
function PirNameDupEntry(Self: Pointer): Boolean; register;
var f, r: Boolean;
begin
  if gPirNameMode = 2 then
  begin
    f := PirNameDupFast(Self);
    r := PirNameDupRef(Self);
    InterlockedIncrement(gPirNameVerified);
    if f <> r then
    begin
      if InterlockedIncrement(gPirNameMismatches) <= 50 then
      begin
        if gCSReady then EnterCriticalSection(gCS);
        LBReset;
        LBPutS('PIRNAME MISMATCH self=$'); LBPutHex(PtrUInt(Self));
        LBPutS(' fast='); LBPutI(Ord(f)); LBPutS(' ref='); LBPutI(Ord(r));
        LogLineEnd;
        if gCSReady then LeaveCriticalSection(gCS);
      end;
    end;
    Result := r;
  end
  else
    Result := PirNameDupFast(Self);
end;

{ BUILD-SPECIFIC FACT (2026-10-06, O+): the `Duplicate` flag of the nested name routine is the frame byte [ebp-15h]
  (was [ebp-1Dh]); Self comes from the parent frame ([ebp+8] -> [eax-4]) as before. }
procedure PirNameStub; assembler; nostackframe;
asm
  cmp   dword ptr [gPirNameMode], 0
  je    @orig
  mov   eax, [ebp+8]
  mov   eax, [eax-4]
  call  PirNameDupEntry
  mov   byte ptr [ebp-$15], al
  mov   eax, PIRNAME_CONT_DONE
  jmp   eax
@orig:
  mov   eax, G_GalaxyRef
  mov   eax, dword ptr [eax]
  mov   ecx, PIRNAME_CONT_ORIG
  jmp   ecx
end;

function InstallPirateNameFast: Boolean;
const
  SigPattern = 'A1 ?? ?? ?? ??';       { mov eax,ds:[Galaxy cell] (the displaced instruction; its address differs per build) }
      TAIL: array[0..1] of Byte = ($8B, $00);
var i: Integer;
begin
  Result := False;
  for i := 0 to 1 do if PByte(PIRNAME_CONT_ORIG + i)^ <> TAIL[i] then Exit;
  Result := SolHookSiteAuto(Api, 'NextDay.PirateNameFast', GE_OWNER, PIRNAME_SITE, SigPattern, @PirNameStub, nil) = GH_OK;
end;

end.
