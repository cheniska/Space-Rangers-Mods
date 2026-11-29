unit nd_perf_recruit;
{ ============================================================================
  nd_perf_recruit -- TRanger.TryRecruitWingman, cheap conditions first (RecruitWingmanFast).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TRanger.TryRecruitWingman (0x72CFC8), cheap conditions first (RecruitWingmanFast) ----
  The original tests  GetEffectiveSkillLevel(psLeadership) > CountWingmen  FIRST;
  CountWingmen walks every ship of every star. The condition is a pure AND of
  (skill > count) and PartnerShip = nil and Wealth div 20 <= Money and
  Wealth >= 1.1 * AverageRangerCapital and Strength >= 1.1 * AverageRangerStrength and
  not HasScriptControl; none has side effects, so when one of the cheap field tests
  already fails the whole call is a no-op and the original is not entered. The tests
  replicate the original x87 code (extended 1.1 constant at 0x72D358, `ja` = skip only
  when strictly greater, NaN does not skip). Otherwise the original runs unchanged.
  Mode 2 runs the original anyway on every predicted skip and checks PartnerShip
  (+$3FC) and the ship RandomState (+$E4) did not change.
  Signature: the table's `.body` fingerprint of the original function. }
type
  TTrwFn = procedure(Self: Pointer); register;

function TrwSkip(Self: Pointer): Boolean;
procedure TrwEntry(Self: Pointer); register;
function InstallRecruitWingmanFast: Boolean;

implementation


function TrwSkip(Self: Pointer): Boolean;
var gal: Pointer; w, m: LongInt; c: Extended;
begin
  Result := True;
  if PPointer(PtrUInt(Self) + $3FC)^ <> nil then Exit;
  w := PLongInt(PtrUInt(Self) + $B0)^;
  m := PLongInt(PtrUInt(Self) + $F0)^;
  if (w div 20) > m then Exit;
  gal := PPointer(Pointer(G_Galaxy))^;
  c := PExtended(Pointer(TRW_C11))^;
  if c * Extended(PLongInt(PtrUInt(gal) + $60)^) > Extended(w) then Exit;
  if c * Extended(PSingle(PtrUInt(gal) + $68)^) > Extended(PSingle(PtrUInt(Self) + $B8)^) then Exit;
  Result := False;
end;

procedure TrwEntry(Self: Pointer); register;
var p0, r0: LongWord;
begin
  if gTrwMode = 0 then begin TTrwFn(gTrwTramp)(Self); Exit; end;
  InterlockedIncrement(gTrwCalls);
  if TrwSkip(Self) then
  begin
    InterlockedIncrement(gTrwSkipped);
    if gTrwMode = 1 then Exit;
    p0 := PLongWord(PtrUInt(Self) + $3FC)^;
    r0 := PLongWord(PtrUInt(Self) + $E4)^;
    TTrwFn(gTrwTramp)(Self);
    if (PLongWord(PtrUInt(Self) + $3FC)^ <> p0) or (PLongWord(PtrUInt(Self) + $E4)^ <> r0) then
      if InterlockedIncrement(gTrwMismatches) <= 50 then
      begin
        if gCSReady then EnterCriticalSection(gCS);
        LBReset;
        LBPutS('RECRUIT MISMATCH predicted skip but state changed');
        LogLineEnd;
        if gCSReady then LeaveCriticalSection(gCS);
      end;
    Exit;
  end;
  TTrwFn(gTrwTramp)(Self);
end;

function InstallRecruitWingmanFast: Boolean;
begin
  Result := False;
  if BODY_Recruit = 0 then Exit;
  Result := NdDetourEntry('NextDay.RecruitWingmanFast', TRW_SITE, 6, @TrwEntry, @gTrwTramp);
end;

end.
