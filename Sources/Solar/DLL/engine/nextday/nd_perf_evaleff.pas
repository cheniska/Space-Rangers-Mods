unit nd_perf_evaleff;
{ ============================================================================
  nd_perf_evaleff -- TShip.EvaluateItem: drop the second CalculateItemEffectiveness (EvalEffOnce).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TShip.EvaluateItem double CalculateItemEffectiveness ----
  EvaluateItem (0x7645E0) computes CalculateItemEffectiveness(Item), passes it
  to the virtual AdjustItemEvaluation(Item, PriceMode, Effectiveness), and the
  base AdjustItemEvaluation (0x76461C) throws that parameter away and calls
  CalculateItemEffectiveness(Item) a second time (call at 0x7648FC). The ship
  state is unchanged in between, so the second call returns the same Single.
  The patched call target is a stub: when AdjustItemEvaluation was entered from
  EvaluateItem (return address 0x764610) it returns the Effectiveness argument
  ([ebp+8], already a Single) instead of recomputing; any other caller keeps the
  original call. Mode 2 still calls the original and compares the two bit-wise. }

procedure EffCheck(b, a: LongWord); register;
procedure EvalEffStub;
function InstallEvalEffOnce: Boolean;

implementation


procedure EffCheck(b, a: LongWord); register;
begin
  InterlockedIncrement(gEffVerified);
  if a <> b then
    if InterlockedIncrement(gEffMismatches) <= 50 then
    begin
      if gCSReady then EnterCriticalSection(gCS);
      LBReset;
      LBPutS('EVALEFF MISMATCH param=$'); LBPutHex(a);
      LBPutS(' recomputed=$'); LBPutHex(b);
      LogLineEnd;
      if gCSReady then LeaveCriticalSection(gCS);
    end;
end;

procedure EvalEffStub; assembler; nostackframe;
asm
  cmp   dword ptr [gEffMode], 0
  je    @orig
  push  eax
  mov   eax, dword ptr [EVEFF_RET]
  cmp   dword ptr [ebp+4], eax
  pop   eax
  jne   @orig
  cmp   dword ptr [gEffMode], 2
  je    @verify
  fld   dword ptr [ebp+8]
  ret
@verify:
  mov   ecx, EVEFF_CIE
  call  ecx
  sub   esp, 4
  fstp  dword ptr [esp]
  mov   eax, [esp]
  mov   edx, [ebp+8]
  call  EffCheck
  fld   dword ptr [esp]
  add   esp, 4
  ret
@orig:
  mov   ecx, EVEFF_CIE
  jmp   ecx
end;

function InstallEvalEffOnce: Boolean;
var oldProt: DWORD;
begin
  Result := False;
  { call site: E8 rel32 -> CalculateItemEffectiveness, then fstp [ebp+8] }
  if PByte(EVEFF_SITE)^ <> $E8 then Exit;
  if LongInt(PtrUInt(PLongInt(EVEFF_SITE + 1)^)) + LongInt(EVEFF_SITE + 5) <> LongInt(EVEFF_CIE) then Exit;
  if (PByte(EVEFF_SITE + 5)^ <> $D9) or (PByte(EVEFF_SITE + 6)^ <> $5D) or (PByte(EVEFF_SITE + 7)^ <> $08) then Exit;
  { EvaluateItem: call [ebx+50h] ends exactly at the expected return address }
  if (PByte(EVEFF_RET - 3)^ <> $FF) or (PByte(EVEFF_RET - 2)^ <> $53) or (PByte(EVEFF_RET - 1)^ <> $50) then Exit;
  Result := SolHookCallSite(Api, 'NextDay.EvalEffOnce', GE_OWNER, EVEFF_SITE, EVEFF_CIE, @EvalEffStub, nil) = GH_OK;
end;

end.
