unit nd_perf_followrad;
{ ============================================================================
  nd_perf_followrad -- TShip.CalculateFollowRadius stage-11 call memo (FollowRadiusFast).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TShip.CalculateFollowRadius (0x7608A0), stage-11 call memo (FollowRadiusFast) ----
  TStar.NextDay stage 11 (aGalaxy.pas ~11740) calls Ship.CalculateFollowRadius for every
  follower on EVERY path step (MovementStepCount times), although nothing the result
  depends on (order, target, weapons, ranges) changes inside that loop. Only calls
  whose return address is the stage-11 call (0x7C8278) are touched; the loop counter
  (PathStep = [ebp-$20] of TStar.NextDay) says whether this is the first step: step 0
  always calls the original and stores, later steps reuse the stored value (same
  ship, same game turn). All other callers run the original unchanged.
  Signature: the table's `.body` fingerprint of the original function. }
{ BUILD-SPECIFIC FACT (2026-10-06, O+): the stage-11 path-step loop counter (`for pathStep`) is the frame slot [ebp-24h] of
  TStar.NextDay (was [ebp-20h] in the O- build); the install pins `inc [ebp-24h]` (FF 45 DC) + `dec [ebp-158h]` behind FRD_RET11. }
const
  FRD_STEP_OFS = $24;

type
  TFrdFn = function(Ship: Pointer): LongInt; register;

function FrdChk(s, v: LongWord): LongWord;
function FrdEntry(Ship: Pointer): LongInt; register;
function InstallFollowRadiusFast: Boolean;

implementation


function FrdChk(s, v: LongWord): LongWord;
begin
  Result := (s * $9E3779B1) xor v xor $5BD1E995;
end;

function FrdEntry(Ship: Pointer): LongInt; register;
var cf: PtrUInt; step, idx, o: LongInt; s, v, c, turn: LongWord;
begin
  if (gFrdMode = 0) or (PtrUInt(get_caller_addr(get_frame)) <> FRD_RET11) then
    Exit(TFrdFn(gFrdTramp)(Ship));
  cf := PtrUInt(get_caller_frame(get_frame));
  step := PLongInt(cf - FRD_STEP_OFS)^;
  turn := LongWord(PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^) and $FFF;
  idx := LongInt((PtrUInt(Ship) shr 4) and 1023);
  if step > 0 then
  begin
    s := gFrdTab[idx].S; v := gFrdTab[idx].V; c := gFrdTab[idx].C;
    if (s = LongWord(PtrUInt(Ship))) and (c = FrdChk(s, v)) and ((v shr 20) = turn) then
    begin
      o := LongInt(v and $FFFFF);
      if gFrdMode = 1 then begin InterlockedIncrement(gFrdHits); Exit(o); end;
      Result := TFrdFn(gFrdTramp)(Ship);
      InterlockedIncrement(gFrdVerified);
      if Result <> o then
        if InterlockedIncrement(gFrdMismatches) <= 50 then
        begin
          if gCSReady then EnterCriticalSection(gCS);
          LBReset;
          LBPutS('FOLLOWRAD MISMATCH step='); LBPutI(step);
          LBPutS(' memo='); LBPutI(o); LBPutS(' orig='); LBPutI(Result);
          LogLineEnd;
          if gCSReady then LeaveCriticalSection(gCS);
        end;
      Exit;
    end;
  end;
  Result := TFrdFn(gFrdTramp)(Ship);
  if (Result >= 0) and (Result < $100000) then
  begin
    s := LongWord(PtrUInt(Ship)); v := (turn shl 20) or LongWord(Result);
    gFrdTab[idx].S := 0; gFrdTab[idx].V := v; gFrdTab[idx].C := FrdChk(s, v); gFrdTab[idx].S := s;
  end
  else gFrdTab[idx].S := 0;
end;

function FrdStepSlotPinned(ret11: PtrUInt): Boolean;
const PAT: array[0..10] of Byte = ($FF, $45, $DC, $FF, $8D, $A8, $FE, $FF, $FF, $0F, $85);
var i, j: LongInt; p: PByte; ok: Boolean;
begin
  Result := False;
  for i := 0 to $400 do
  begin
    p := PByte(ret11 + PtrUInt(i));
    ok := True;
    for j := 0 to High(PAT) do if p[j] <> PAT[j] then begin ok := False; Break; end;
    if ok then begin Result := True; Exit; end;
  end;
end;

function InstallFollowRadiusFast: Boolean;
begin
  Result := False;
  if BODY_FollowRad = 0 then Exit;
  if (FRD_RET11 = 0) or not FrdStepSlotPinned(FRD_RET11) then Exit;
  Result := NdDetourEntry('NextDay.FollowRadiusFast', FRD_SITE, 6, @FrdEntry, @gFrdTramp);
end;

end.
