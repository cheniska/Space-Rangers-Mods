unit nd_perf_planetpos;
{ ============================================================================
  nd_perf_planetpos -- TPlanet.GetPosition cache (PlanetPosCache).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TPlanet.GetPosition (0x78F218) cache ----
  The function is a pure wrapper: PolarToCartesian(@Planet.Orbit (16 bytes: two
  Doubles at +$20), out Single x,y). The 16 input bytes fully determine the
  result, so a direct-mapped cache (slot by planet pointer, validated by the
  16 raw input bytes) returns bit-identical output while skipping fsincos.
  Seqlock slots (odd seq = being written; writers claim via CAS) keep it safe
  if a non-sim thread calls it too. The patch overwrites the 6-byte prologue
  (push ebp / mov ebp,esp / add esp,-8); the stub's original path replays it. }
const
  POS_SLOTS = 4096;
type
  TPosSlot = record
    Seq: LongWord;
    K: array[0..3] of LongWord;
    X, Y: LongWord;
  end;
var
  gPosOrig: Pointer = nil;     { SolHook trampoline: the vanilla TPlanet.GetPosition }
  gPosTab: array[0..POS_SLOTS - 1] of TPosSlot;

procedure nd_polar(rec, outp: Pointer); cdecl;
function PlanetPosEntry(Planet, OutP: Pointer): Pointer; register;
procedure PlanetPosStub;
function InstallPlanetPosCache: Boolean;

implementation


procedure nd_polar(rec, outp: Pointer); cdecl; assembler;
asm
  push  ebx
  mov   eax, rec
  mov   edx, outp
  mov   ebx, POS_POLAR
  call  ebx
  pop   ebx
end;

function PlanetPosEntry(Planet, OutP: Pointer): Pointer; register;
var
  s: ^TPosSlot;
  rec: PLongWord;
  o: PLongWord;
  s1, k0, k1, k2, k3, x, y: LongWord;
  ref: array[0..1] of LongWord;
begin
  Result := OutP;
  rec := PLongWord(PtrUInt(Planet) + $20);
  o := PLongWord(OutP);
  k0 := rec[0]; k1 := rec[1]; k2 := rec[2]; k3 := rec[3];
  s := @gPosTab[(PtrUInt(Planet) shr 4) and (POS_SLOTS - 1)];
  s1 := s^.Seq;
  if ((s1 and 1) = 0) and (s^.K[0] = k0) and (s^.K[1] = k1) and (s^.K[2] = k2) and (s^.K[3] = k3) then
  begin
    x := s^.X; y := s^.Y;
    if s^.Seq = s1 then
    begin
      if gPosMode = 2 then
      begin
        InterlockedIncrement(gPosHits);
        nd_polar(rec, @ref[0]);
        InterlockedIncrement(gPosVerified);
        if (ref[0] <> x) or (ref[1] <> y) then
        begin
          if InterlockedIncrement(gPosMismatches) <= 50 then
          begin
            if gCSReady then EnterCriticalSection(gCS);
            LBReset;
            LBPutS('PLANETPOS MISMATCH planet=$'); LBPutHex(PtrUInt(Planet));
            LogLineEnd;
            if gCSReady then LeaveCriticalSection(gCS);
          end;
          o[0] := ref[0]; o[1] := ref[1];
          Exit;
        end;
      end;
      o[0] := x; o[1] := y;
      Exit;
    end;
  end;
  InterlockedIncrement(gPosMisses);
  nd_polar(rec, OutP);
  if (s1 and 1) = 0 then
    if InterlockedCompareExchange(LongInt(s^.Seq), LongInt(s1 + 1), LongInt(s1)) = LongInt(s1) then
    begin
      s^.K[0] := k0; s^.K[1] := k1; s^.K[2] := k2; s^.K[3] := k3;
      s^.X := o[0]; s^.Y := o[1];
      InterlockedExchange(LongInt(s^.Seq), LongInt(s1 + 2));
    end;
end;

{ entry hook of TPlanet.GetPosition; the vanilla body (whatever prologue this build has) is reached through the SolHook trampoline }
procedure PlanetPosStub; assembler; nostackframe;
asm
  cmp   dword ptr [gPosMode], 0
  je    @orig
  jmp   PlanetPosEntry
@orig:
  jmp   dword ptr [gPosOrig]
end;

function InstallPlanetPosCache: Boolean;
var i: Integer; found: Boolean;
begin
  Result := False;
  { the wrapper must still tail into PolarToCartesian: an E8 to it within the first bytes of the function }
  found := False;
  for i := 0 to 40 do
    if (PByte(POS_SITE + PtrUInt(i))^ = $E8)
       and (LongInt(PtrUInt(PLongInt(POS_SITE + PtrUInt(i) + 1)^)) + LongInt(POS_SITE + PtrUInt(i) + 5) = LongInt(POS_POLAR)) then
    begin found := True; Break; end;
  if not found then Exit;
  Result := SolHookEntryAuto(Api, 'NextDay.PlanetPosCache', GE_OWNER, POS_SITE, '', @PlanetPosStub, @gPosOrig) = GH_OK;
end;

end.
