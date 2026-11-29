unit nd_perf_skill;
{ ============================================================================
  nd_perf_skill -- TShip.GetEffectiveSkillLevel fast path (SkillLevelFast).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TShip.GetEffectiveSkillLevel (0x77BAA0) fast path ----
  Original: Level := BaseSkills[Skill]; unless IgnoreStatusEffects, 21 calls to
  IsInfectionActive(i) (i = 1,3,5..17,19..24; each reads the Double
  CaptainHealth[i].Progress at Self+$120+24*i and tests it for "= 100" -- a NaN
  counts as active because the original uses fcomp/sahf/setz) adjust Level;
  a TKling (TypeId = 0 at +$10) also asks IsProgramActive(prgShock); finally
  Level += GetTotalStatBonus(Skill + $16), result clamped to 0..6.
  Fast path: when no checked effect is active and the ship is not a TKling the
  adjustments are all no-ops, so only the base level and the stat bonus remain;
  in every other case the original runs (through a trampoline). Mode 2 runs both
  and compares. Signature: the table's `.body` fingerprint of the original function. }
const
  SKL_MASK = LongWord($01FBFFEA);        { effect indices the original tests }
type
  TSklFn = function(Ship: Pointer; Skill, Ign: Byte): Byte; register;
  TStatFn = function(Ship: Pointer; Kind: Byte): LongInt; register;

function SklFast(Ship: Pointer; Skill, Ign: Byte; out Ok: Boolean): LongInt;
function SklEntry(Ship: Pointer; Skill, Ign: Byte): Byte; register;
function SklSignatureOk: Boolean;
function InstallSkillLevelFast: Boolean;

implementation


function SklFast(Ship: Pointer; Skill, Ign: Byte; out Ok: Boolean): LongInt;
var i: LongInt; d: Double; lvl: LongInt;
begin
  Ok := False;
  Result := 0;
  lvl := PByte(PtrUInt(Ship) + $12E + Skill)^;
  if Ign = 0 then
  begin
    for i := 1 to 24 do
      if ((SKL_MASK shr i) and 1) <> 0 then
      begin
        d := PDouble(PtrUInt(Ship) + $120 + PtrUInt(i) * 24)^;
        if not ((d < 100.0) or (d > 100.0)) then Exit;
      end;
    if PByte(PtrUInt(Ship) + $10)^ = 0 then Exit;
  end;
  lvl := lvl + TStatFn(Pointer(ADDR_TShip_GetTotalStatBonus))(Ship, Byte(Skill + $16));
  if lvl > 6 then lvl := 6;
  if lvl < 0 then lvl := 0;
  Result := lvl;
  Ok := True;
end;

function SklEntry(Ship: Pointer; Skill, Ign: Byte): Byte; register;
var f: LongInt; ok: Boolean; o: Byte;
begin
  if gSklMode = 1 then
  begin
    f := SklFast(Ship, Skill, Ign, ok);
    if ok then Exit(Byte(f));
    Exit(TSklFn(gSklTramp)(Ship, Skill, Ign));
  end;
  o := TSklFn(gSklTramp)(Ship, Skill, Ign);
  if gSklMode = 2 then
  begin
    f := SklFast(Ship, Skill, Ign, ok);
    if ok then
    begin
      InterlockedIncrement(gSklVerified);
      if Byte(f) <> o then
        if InterlockedIncrement(gSklMismatches) <= 50 then
        begin
          if gCSReady then EnterCriticalSection(gCS);
          LBReset;
          LBPutS('SKILL MISMATCH skill='); LBPutI(Skill);
          LBPutS(' fast='); LBPutI(f); LBPutS(' orig='); LBPutI(o);
          LogLineEnd;
          if gCSReady then LeaveCriticalSection(gCS);
        end;
    end;
  end;
  Result := o;
end;

function SklSignatureOk: Boolean;
begin
  Result := BODY_Skill <> 0;
end;

function InstallSkillLevelFast: Boolean;
var tramp: PByte; oldProt: DWORD;
begin
  Result := False;
  if not SklSignatureOk then Exit;
  Result := NdDetourEntry('NextDay.SkillLevelFast', SKL_SITE, 6, @SklEntry, @gSklTramp);
end;

end.
