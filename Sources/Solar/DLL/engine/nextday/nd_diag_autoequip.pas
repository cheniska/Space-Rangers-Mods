unit nd_diag_autoequip;
{ ============================================================================
  nd_diag_autoequip -- TShip.AutoEquipInventory diagnostics (AutoEquipDiag). Off by default.
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TShip.AutoEquipInventory (0x76616C) DIAGNOSTIC (AutoEquipDiag=1) ----
  Observation only: the original runs unchanged through a trampoline. Before and
  after, a hash of what the function can change (inventory item pointers, their
  Equipped/Broken flags, the equipment slot cache + Weapons[1..5] + WeaponCount,
  Self+$FC..$12C) says whether the call was a no-op; the exit hash of the previous
  call for the same ship says whether the equipment was untouched in between.
  Signature: the table's `.body` fingerprint of the original function. }
type
  TAeqFn = procedure(Ship: Pointer); register;

function AeqHash(Ship: Pointer): LongWord;
procedure AeqEntry(Ship: Pointer); register;
function InstallAutoEquipDiag: Boolean;

implementation


function AeqHash(Ship: Pointer): LongWord;
var h: LongWord; list, lst, item: Pointer; i, cnt: LongInt;
  procedure Mix(v: LongWord); begin h := (h xor v) * $01000193; end;
begin
  h := $811C9DC5;
  list := PPointer(PtrUInt(Ship) + $3B8)^;
  if list <> nil then
  begin
    cnt := PLongInt(PtrUInt(list) + 8)^;
    lst := PPointer(PtrUInt(list) + 4)^;
    Mix(LongWord(cnt));
    for i := 0 to cnt - 1 do
    begin
      item := PPointer(PtrUInt(lst) + PtrUInt(i) * 4)^;
      Mix(LongWord(PtrUInt(item)));
      if item <> nil then Mix(PByte(PtrUInt(item) + $48)^ or (LongWord(PByte(PtrUInt(item) + $49)^) shl 8));
    end;
  end;
  for i := 0 to 11 do Mix(PLongWord(PtrUInt(Ship) + $FC + PtrUInt(i) * 4)^);
  Mix(PByte(PtrUInt(Ship) + $12C)^);
  Result := h;
end;

procedure AeqEntry(Ship: Pointer); register;
var h0, h1, caller: LongWord; t0, t1: Int64; idx, k: LongInt; same, noop: Boolean;
begin
  if gAeqMode = 0 then begin TAeqFn(gAeqTramp)(Ship); Exit; end;
  caller := LongWord(PtrUInt(get_caller_addr(get_frame)));
  h0 := AeqHash(Ship);
  t0 := RdTsc;
  TAeqFn(gAeqTramp)(Ship);
  t1 := RdTsc;
  h1 := AeqHash(Ship);
  noop := h0 = h1;
  idx := LongInt((PtrUInt(Ship) shr 4) and 4095);
  same := (gAeqTab[idx].Ship = Ship) and (gAeqTab[idx].Hash = h0);
  gAeqTab[idx].Ship := Ship; gAeqTab[idx].Hash := h1;
  Inc(gAeqCalls); Inc(gAeqCyc, t1 - t0);
  if noop then Inc(gAeqNoop);
  if same then
  begin
    Inc(gAeqSame);
    if noop then Inc(gAeqSameNoop) else Inc(gAeqSameChg);
  end;
  k := 0;
  while (k < 31) and (gAeqCallers[k].Calls <> 0) and (gAeqCallers[k].Addr <> caller) do Inc(k);
  gAeqCallers[k].Addr := caller; Inc(gAeqCallers[k].Calls); Inc(gAeqCallers[k].Cyc, t1 - t0);
  if noop then Inc(gAeqCallers[k].Noop);
  if same then begin Inc(gAeqCallers[k].Same); if noop then Inc(gAeqCallers[k].SameNoop); end;
end;

function InstallAutoEquipDiag: Boolean;
begin
  Result := False;
  if BODY_AutoEquip = 0 then Exit;
  Result := NdDetourEntry('NextDay.AutoEquipDiag', AEQ_SITE, 6, @AeqEntry, @gAeqTramp);
end;

end.
