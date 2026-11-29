unit nd_perf_stats;
{ ============================================================================
  nd_perf_stats -- install of the three TShip fast paths (GetTotalStatBonus / CalculateAttackStrength /
  SelectBestUnequippedWeapon): fail-closed on the byte signature of the reimplemented functions, an entry detour,
  the original stays callable through the SolHook trampoline.
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;


function InstallStatBonusFast: Boolean;
function InstallAttackStrengthFast: Boolean;
function InstallSelectBestFast: Boolean;

implementation

{ TShip.GetTotalStatBonus fast path (kr_engine stat_bonus_fast.inc): an entry
  JMP over the 6-byte prologue 55 8B EC 83 C4 E4 of 0x75F60C. Fail-closed on
  the byte signature of all five reimplemented engine functions; the original
  stays callable through a trampoline (prologue copy + JMP 0x75F612), which
  the fast path uses whenever another module has detoured one of its callees. }
function InstallStatBonusFast: Boolean;
var tramp: PByte; site: PtrUInt; oldProt: DWORD;
begin
  Result := False;
  if not StatBonusFastSignatureOk then Exit;
  Result := NdDetourEntry('NextDay.StatBonusFast', ADDR_TShip_GetTotalStatBonus, 6, @TShip_GetTotalStatBonus_Fast, @gStatBonusTrampoline);
end;

{ TShip.CalculateAttackStrength fast path: entry JMP over the 6-byte prologue
  55 8B EC 83 C4 B4 of 0x75046C (+ trampoline = prologue copy + JMP 0x750472). }
function InstallAttackStrengthFast: Boolean;
var tramp: PByte; site: PtrUInt; oldProt: DWORD;
begin
  Result := False;
  if not AttackStrengthSignatureOk then Exit;
  Result := NdDetourEntry('NextDay.AttackStrengthFast', ADDR_TShip_CalculateAttackStrength, 6, @TShip_CalculateAttackStrength_Fast, @gAttackTrampoline);
end;

{ TShip.SelectBestUnequippedWeapon fast path: entry JMP over the 6-byte prologue
  55 8B EC 83 C4 E0 of 0x760D4C (+ trampoline = prologue copy + JMP 0x760D52). }
function InstallSelectBestFast: Boolean;
var tramp: PByte; site: PtrUInt; oldProt: DWORD;
begin
  Result := False;
  if not SelectBestSignatureOk then Exit;
  Result := NdDetourEntry('NextDay.SelectBestFast', ADDR_TShip_SelectBestUnequippedWeapon, 6, @TShip_SelectBestUnequippedWeapon_Fast, @gSelectTrampoline);
end;

end.
