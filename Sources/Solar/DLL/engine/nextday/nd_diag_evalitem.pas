unit nd_diag_evalitem;
{ ============================================================================
  nd_diag_evalitem -- TShip.EvaluateItem diagnostics / skip experiment (EvalItemDiag, EvalItemSkip). Off by default.
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TShip.EvaluateItem (0x7645E0) DIAGNOSTIC (EvalItemDiag=1) ----
  Observation only: the original runs unchanged through a trampoline. For calls from
  TShip.AutoEquipInventory (return 0x766409 = the Score call of the per-kind loop,
  0x7664C2 = the price-mode-0 re-check) it counts how many have a single inventory
  candidate of the item kind whose acceptance does not depend on the Score
  (kind FuelTanks..Engine = 0x2B..0x2C, NoDrop > 0 or ScriptItem <> nil): there the
  loop picks the item whatever the Score is, so the call could be skipped.
  Fields: Item+$0C ItemType, +$2C ScriptItem, +$34 NoDrop; Ship+$3B8 Inventory (TList).
  Signature: the table's `.body` fingerprint of the original function. }
type
  TEvcFn = function(Self, Item: Pointer; Mode: Byte): Single; register;
  TEvsChaos = function(Self: Pointer): LongInt; register;

function EvsSize(Obj: Pointer): LongInt;
procedure EvsReport(const what: PAnsiChar; off, kind: LongInt);
function EvcEntry(Self, Item: Pointer; Mode: Byte): Single; register;
function InstallEvalItemDiag: Boolean;

implementation


function EvsSize(Obj: Pointer): LongInt;
begin
  Result := PLongInt(PtrUInt(PPointer(Obj)^) - 40)^;     { Delphi vmtInstanceSize }
end;

procedure EvsReport(const what: PAnsiChar; off, kind: LongInt);
begin
  if gCSReady then EnterCriticalSection(gCS);
  LBReset;
  LBPutS('EVALSKIP MISMATCH object='); LBPutS(what); LBPutS(' offset=$'); LBPutHex(LongWord(off));
  LBPutS(' kind='); LBPutI(kind);
  LogLineEnd;
  if gCSReady then LeaveCriticalSection(gCS);
end;

function EvcEntry(Self, Item: Pointer; Mode: Byte): Single; register;
var caller: LongWord; t0, t1: Int64; k, i, cnt, n, ss, si, sg, d: LongInt; kind: Byte; lst, list, gal: Pointer; sure: Boolean;
    snapshot, snapS, snapI, snapG: PByte;
begin
  if (gEvcMode = 0) and (gEvsMode = 0) then Exit(TEvcFn(gEvcTramp)(Self, Item, Mode));
  caller := LongWord(PtrUInt(get_caller_addr(get_frame)));
  k := 6;
  if caller = EVC_RET2 then k := 5
  else if caller = EVC_RET1 then
  begin
    kind := PByte(PtrUInt(Item) + $0C)^;
    sure := (kind = $2B) or (kind = $2C);
    n := 0;
    list := PPointer(PtrUInt(Self) + $3B8)^;
    if list <> nil then
    begin
      cnt := PLongInt(PtrUInt(list) + 8)^;
      lst := PPointer(PtrUInt(list) + 4)^;
      for i := 1 to cnt - 1 do
        if PByte(PtrUInt(PPointer(PtrUInt(lst) + PtrUInt(i) * 4)^) + $0C)^ = kind then Inc(n);
    end;
    if n <= 1 then
    begin
      if sure then k := 0
      else if (PByte(PtrUInt(Item) + $34)^ > 0) or (PPointer(PtrUInt(Item) + $2C)^ <> nil) then k := 1
      else k := 2;
    end
    else if sure then k := 3
    else k := 4;
  end;
  { skip / verify: only the A1 class (single candidate, kind FuelTanks..Engine, Score irrelevant) }
  if (gEvsMode <> 0) and (k = 0) then
  begin
    gal := PPointer(Pointer(G_Galaxy))^;
    if (gal = nil) or ((TEvsChaos(Pointer(F_EvsChaos))(gal) and $FF) <> 0) then
    begin
      InterlockedIncrement(gEvsChaotic);
      Exit(TEvcFn(gEvcTramp)(Self, Item, Mode));
    end;
    if gEvsMode = 1 then
    begin
      InterlockedIncrement(gEvsHits);
      Exit(0);
    end;
    ss := EvsSize(Self); si := EvsSize(Item); sg := EvsSize(gal);
    if (ss <= 0) or (ss > 16384) or (si <= 0) or (si > 16384)
       or (sg <= 0) or (sg > 16384) then
    begin
      InterlockedIncrement(gEvsBig);
      Exit(TEvcFn(gEvcTramp)(Self, Item, Mode));
    end;
    snapshot := HeapAlloc(GetProcessHeap, 0, ss + si + sg);
    if snapshot = nil then Exit(TEvcFn(gEvcTramp)(Self, Item, Mode));
    snapS := snapshot;
    snapI := PByte(PtrUInt(snapS) + PtrUInt(ss));
    snapG := PByte(PtrUInt(snapI) + PtrUInt(si));
    try
      Move(Self^, snapS^, ss); Move(Item^, snapI^, si); Move(gal^, snapG^, sg);
      Result := TEvcFn(gEvcTramp)(Self, Item, Mode);
      InterlockedIncrement(gEvsHits);
      d := -1;
      for i := 0 to ss - 1 do if PByte(PtrUInt(Self) + PtrUInt(i))^ <> PByte(PtrUInt(snapS) + PtrUInt(i))^ then begin d := i; Break; end;
      if d >= 0 then begin if InterlockedIncrement(gEvsMismatches) <= 50 then EvsReport('ship', d, kind); Exit; end;
      for i := 0 to si - 1 do if PByte(PtrUInt(Item) + PtrUInt(i))^ <> PByte(PtrUInt(snapI) + PtrUInt(i))^ then begin d := i; Break; end;
      if d >= 0 then begin if InterlockedIncrement(gEvsMismatches) <= 50 then EvsReport('item', d, kind); Exit; end;
      for i := 0 to sg - 1 do if PByte(PtrUInt(gal) + PtrUInt(i))^ <> PByte(PtrUInt(snapG) + PtrUInt(i))^ then begin d := i; Break; end;
      if d >= 0 then begin if InterlockedIncrement(gEvsMismatches) <= 50 then EvsReport('galaxy', d, kind); Exit; end;
    finally
      HeapFree(GetProcessHeap, 0, snapshot);
    end;
    Exit;
  end;
  if gEvcMode = 0 then Exit(TEvcFn(gEvcTramp)(Self, Item, Mode));
  t0 := RdTsc;
  Result := TEvcFn(gEvcTramp)(Self, Item, Mode);
  t1 := RdTsc;
  Inc(gEvcCnt[k]); Inc(gEvcCyc[k], t1 - t0);
  if k = 6 then
  begin
    k := 0;
    while (k < 15) and (gEvcCallers[k].Cnt <> 0) and (gEvcCallers[k].Addr <> caller) do Inc(k);
    gEvcCallers[k].Addr := caller; Inc(gEvcCallers[k].Cnt); Inc(gEvcCallers[k].Cyc, t1 - t0);
  end;
end;

function InstallEvalItemDiag: Boolean;
begin
  Result := False;
  if BODY_EvalItem = 0 then Exit;
  Result := NdDetourEntry('NextDay.EvalItemDiag', EVC_SITE, 6, @EvcEntry, @gEvcTramp);
end;

end.
