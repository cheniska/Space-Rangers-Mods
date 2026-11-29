unit nd_statbonus;
{ ============================================================================
  nd_statbonus -- port of the engine function from the legacy NextDayEngine (source stat_bonus_fast.inc).
  TShip.GetTotalStatBonus fast path
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel;

{ ============================================================================
  TShip.GetTotalStatBonus fast path -- engine original @0x75F60C (35 callers:
  CalculateSpeed, radar/scanner/droid/hook ranges, weapon stats, AI
  evaluations ...), source aShip.pas TShip.GetTotalStatBonus (main branch =
  the exe). Ported from the SpaceRangersHD_FPC _Personal branch, commit
  f46903d "Replace scoped stat caches with per-call permission reuse" (its
  final state, compared against MAIN -- that commit's +16-17% was measured
  against Personal's own earlier cache, not against the exe):

   1. Permission reuse. The original calls IsEquipmentUsable -> Knows-
      HowToUseItem (=CanUseEquipmentTech) once PER inventory item; every
      call re-reads Galaxy.IsEquipmentKnowledgeUnrestricted, does two
      IsClass walks (TTranclucator -> OwnerShip recursion, TKling) and only
      then looks at the item. Everything except the item part depends only
      on the ship and the galaxy rules, which cannot change inside this
      read-only sum (no callbacks, no writes). Resolved once, on the first
      item that needs it; the per-item part (OwnerId = dominator ->
      TechKnowledge >= Level - 4) is unchanged.
   2. Zero for bonus-less equipment. TEquipment.GetStatBonus of an item with
      MicroModuleIndex = 0, SpecialModuleIndex = 0 and no ExtraSpecials is
      0 on every path (source aItem.pas:2009: Result 0, SpecialBonus 0,
      the Akrin block needs SpecialBonus <> 0) -> skip the call. Most items
      carry no modules, so this removes most GetStatBonus calls.
   3. Direct list reads instead of TList.Get (the counts are captured once
      by the original's `for` as well; nothing in the loop mutates a list).

  Output-identical: same list order, same integer additions, same Round of
  the magnetic combat status, same case table (disasm 0x75F6F4-0x75F73D).

  Safety
   * Installed by an entry JMP (5 bytes over the 6-byte prologue 55 8B EC
     83 C4 E4); the original stays reachable through a trampoline (those 6
     bytes + JMP 0x75F612).
   * Install is fail-closed: FNV-1a of all five reimplemented engine
     functions must match this build (values below, from the IDB).
   * Per call: if ANOTHER module later detours one of the four reimplemented
     callees (its first dword no longer the stock `55 8B EC 83`), this call
     goes to the untouched original instead, so a foreign hook is never
     bypassed silently.
   * Hot path (tens of thousands of calls per turn): no RunPort / SEH trace
     frame; exceptions from the engine callees propagate as in the original
     (which has no try/except either).
  ini [NextDay] StatBonusFast=0|1|2|3 (0 -> nothing patched; see the entry point).
  ============================================================================ }
const
  STAT_SIG_COUNT = 5;
function StatSigAddr(i: LongInt): PtrUInt;
function StatBonusFastSignatureOk: Boolean;
function StatEquipBonus(Ship, Item: Pointer; Kind: LongInt): LongInt; inline;
function StatBonusCore(Ship: Pointer; BonusKind: LongInt): LongInt;
function RdTsc: Int64;
procedure ProfAddCycles(var Acc: Int64; Cycles: Int64);
procedure MemoDiagNote(Ship: Pointer; Kind, Res: LongInt; Caller: LongWord);
function TShip_GetTotalStatBonus_Fast(Ship: Pointer; BonusKind: LongInt): LongInt; register;

procedure SetMemoDiagMode(mode: LongInt);

implementation


function StatSigAddr(i: LongInt): PtrUInt;
begin
  case i of
    0: Result := ADDR_TShip_GetTotalStatBonus;
    1: Result := F_TShip_IsEquipmentUsable;
    2: Result := F_TShip_KnowsHowToUseItem;
    3: Result := F_TShip_GetEquipmentStatBonus;
  else Result := F_TEquipment_GetStatBonus;
  end;
end;

{ Install-time check: are all five functions byte-identical to this build? (the table's `.body` fingerprints) }
function StatBonusFastSignatureOk: Boolean;
begin
  Result := (BODY_StatBonus <> 0) and (BODY_EquipUsable <> 0) and (BODY_KnowsUse <> 0) and (BODY_EquipStat <> 0)
        and (BODY_TEquipStat <> 0);
end;

{ a foreign detour (E9 / FF 25) at the start of a function: the stock prologue differs per compiler build, a jump does not }
function Detoured(a: PtrUInt): Boolean; inline;
begin
  Result := (PByte(a)^ = $E9) or ((PByte(a)^ = $FF) and (PByte(a + 1)^ = $25));
end;

{ TShip.GetEquipmentStatBonus (0x75F5C4) + point 2 above. }
function StatEquipBonus(Ship, Item: Pointer; Kind: LongInt): LongInt; inline;
var special: LongInt; extras: Pointer;
begin
  special := PLongInt(PtrUInt(Item) + $54)^;                    { SpecialModuleIndex }
  if special <> 0 then
  begin
    if (Tcedr(Pointer(F_TShip_IsMicroModuleRaciallyRestricted))(Ship, special - 1) and $FF) <> 0 then
      Exit(0);
  end
  else if PLongInt(PtrUInt(Item) + $50)^ = 0 then               { MicroModuleIndex }
  begin
    extras := PPointer(PtrUInt(Item) + $58)^;                   { ExtraSpecials: TList }
    if (extras = nil) or (PLongInt(PtrUInt(extras) + 8)^ = 0) then
      Exit(0);                                                  { no bonus source at all }
  end;
  Result := Tcedr(Pointer(F_TEquipment_GetStatBonus))(Item, Kind);
end;

function StatBonusCore(Ship: Pointer; BonusKind: LongInt): LongInt;
var
  kind, i, cnt, strength, level: LongInt;
  list, lst, item, qShip: Pointer;
  qReady, qUnrestricted, usable: Boolean;
  g: Pointer;
begin
  kind := BonusKind and $FF;                                    { DL only }
  Result := Tcedr(Pointer(F_TShip_GetOwnStatBonus))(Ship, kind);
  gSbOwn := Result;
  qReady := False;
  qUnrestricted := False;
  qShip := Ship;

  list := PPointer(PtrUInt(Ship) + $3B8)^;                      { Inventory }
  cnt := PLongInt(PtrUInt(list) + 8)^;
  lst := PPointer(PtrUInt(list) + 4)^;
  for i := 0 to cnt - 1 do
  begin
    item := PPointer(PtrUInt(lst) + PtrUInt(i) * 4)^;
    if (i <> 0) and (PByte(PtrUInt(item) + $49)^ = 0) then Continue;   { EquippedFlag }
    { IsEquipmentUsable (0x75E980) }
    if item = nil then Continue;
    if (((PByte(PtrUInt(item) + $0C)^ >= 43) and (PByte(PtrUInt(item) + $0C)^ <= 68))
        or (PByte(PtrUInt(item) + $0C)^ = 73))                  { t_FuelTanks..t_CustomWeapon, t_Satellite }
       and (PByte(PtrUInt(item) + $48)^ <> 0) then Continue;     { BrokenFlag }
    { KnowsHowToUseItem (0x75E7B0), ship/galaxy part resolved once }
    if not qReady then
    begin
      g := Pointer(Galaxy);
      qUnrestricted := (g = nil)
        or ((PByte(PtrUInt(g) + $188)^ <> 0) and (PByte(PtrUInt(g) + $19D)^ <> 0)); { IsEquipmentKnowledgeUnrestricted }
      if not qUnrestricted then
        while True do
        begin
          if EngineIsClass(qShip, TTranclucatorClassRef)
             and (PPointer(PtrUInt(qShip) + $4D8)^ <> nil) then         { Tranclucator.OwnerShip }
            qShip := PPointer(PtrUInt(qShip) + $4D8)^
          else
          begin
            qUnrestricted := EngineIsClass(qShip, TKlingClassRef);
            Break;
          end;
        end;
      qReady := True;
    end;
    if qUnrestricted or (PByte(PtrUInt(item) + $1C)^ <> 5 {oiDominator}) then
      usable := True
    else
    begin
      if EngineIsClass(item, TWeaponClassRef) then
        level := PByte(PtrUInt(VCall(item, $50)) + 8)^           { GetWeaponInfo^.TechLevel }
      else
        level := Tce(Pointer(F_TEquipment_GetLevel))(item);
      usable := LongInt(PByte(PtrUInt(qShip) + $3A0)^) >= level - 4;  { TechKnowledge }
    end;
    if usable then
      Inc(Result, StatEquipBonus(Ship, item, kind));
  end;

  gSbInv := Result - gSbOwn;
  list := PPointer(PtrUInt(Ship) + $3BC)^;                      { Artefacts }
  if list <> nil then
  begin
    cnt := PLongInt(PtrUInt(list) + 8)^;
    lst := PPointer(PtrUInt(list) + 4)^;
    for i := 0 to cnt - 1 do
    begin
      item := PPointer(PtrUInt(lst) + PtrUInt(i) * 4)^;
      if (PByte(PtrUInt(item) + $49)^ <> 0) and (PByte(PtrUInt(item) + $48)^ = 0) then
        Inc(Result, StatEquipBonus(Ship, item, kind));
    end;
  end;

  gSbArt := Result - gSbOwn - gSbInv;
  strength := Round(nd_combat_status_strength(Ship, 2 {cseMagnetic}));
  if strength >= 1 then
    case kind of
      4: Dec(Result, strength * 100);                           { bonRadar }
      5, 8: Dec(Result, strength);                              { bonScan, bonDef }
      12: Dec(Result, strength * 10);                           { bonWRadius }
    end;
  gSbMag := Result - gSbOwn - gSbInv - gSbArt;
end;

{ ---- profiling helpers ---------------------------------------------------- }
function RdTsc: Int64; assembler; nostackframe;
asm
  rdtsc                                   { EDX:EAX = Int64 result }
end;

procedure ProfAddCycles(var Acc: Int64; Cycles: Int64);
begin
  EnterCriticalSection(gProfCS);
  Inc(Acc, Cycles);
  LeaveCriticalSection(gProfCS);
end;

{ StatMemoDiag: is (Ship,Kind) asked again, after how many calls, and was the
  answer unchanged? Buckets of the call gap: 1, 2-3, 4-15, 16-63, 64-255, more. }
var gMemoLock: TRTLCriticalSection;

procedure SetMemoDiagMode(mode: LongInt);
begin
  EnterCriticalSection(gMemoLock);
  try
    gMemoDiag := mode;
    if (mode = 0) and (gMemoTab <> nil) then
    begin
      HeapFree(GetProcessHeap,0,gMemoTab);
      gMemoTab := nil;
      gMemoSeq := 0;
    end;
  finally
    LeaveCriticalSection(gMemoLock);
  end;
end;

procedure MemoDiagNote(Ship: Pointer; Kind, Res: LongInt; Caller: LongWord);
var idx, gap: LongWord; b, mask, k: LongInt;
begin
  EnterCriticalSection(gMemoLock);
  try
    if gMemoDiag = 0 then Exit;
    if gMemoTab = nil then
      gMemoTab := HeapAlloc(GetProcessHeap, HEAP_ZERO_MEMORY, SizeOf(TMemoTable));
    if gMemoTab = nil then Exit;
    Inc(gMemoSeq);
    idx := (((LongWord(PtrUInt(Ship)) shr 3) * 31) xor (LongWord(Kind) * 40503)) and 8191;
    if (gMemoTab^[idx].Ship = Ship) and (gMemoTab^[idx].Kind = Kind) then
    begin
      gap := gMemoSeq - gMemoTab^[idx].Seq;
      if gap <= 1 then b := 0 else if gap <= 3 then b := 1 else if gap <= 15 then b := 2
      else if gap <= 63 then b := 3 else if gap <= 255 then b := 4 else b := 5;
      if gMemoTab^[idx].Res = Res then Inc(gMemoSame[b])
      else
      begin
        Inc(gMemoDiff[b]);
        mask := 0;
        if gMemoTab^[idx].Own <> gSbOwn then mask := mask or 1;
        if gMemoTab^[idx].Inv <> gSbInv then mask := mask or 2;
        if gMemoTab^[idx].Art <> gSbArt then mask := mask or 4;
        if gMemoTab^[idx].Mag <> gSbMag then mask := mask or 8;
        if b > 2 then k := 2 else k := b;
        Inc(gMemoMask[k, mask]);
        k := 0;
        while (k < 63) and (gMemoCaller[k].Cnt <> 0) and (gMemoCaller[k].Addr <> Caller) do Inc(k);
        gMemoCaller[k].Addr := Caller; Inc(gMemoCaller[k].Cnt);
      end;
    end
    else
      Inc(gMemoMiss);
    gMemoTab^[idx].Ship := Ship; gMemoTab^[idx].Kind := Kind;
    gMemoTab^[idx].Res := Res; gMemoTab^[idx].Seq := gMemoSeq;
    gMemoTab^[idx].Own := gSbOwn; gMemoTab^[idx].Inv := gSbInv;
    gMemoTab^[idx].Art := gSbArt; gMemoTab^[idx].Mag := gSbMag;
  finally
    LeaveCriticalSection(gMemoLock);
  end;
end;

{ ---- entry point (the JMP at 0x75F60C lands here) ----------------------------
  gStatBonusMode (ini StatBonusFast):
    1 fast core (timed only when gProfile);
    2 verify: BOTH run on the same input, the ORIGINAL's value is returned
      (game = vanilla), mismatches logged; paired RDTSC timing with the run
      order alternating per call so neither side profits from a warm cache;
    3 original through the trampoline (A/B timing baseline, game = vanilla).
  Both versions are read-only, so running one cannot influence the other. }
function TShip_GetTotalStatBonus_Fast(Ship: Pointer; BonusKind: LongInt): LongInt; register;
var fast: LongInt; t0, t1, t2: Int64;
begin
  { a foreign detour on a reimplemented callee -> let the original run it }
  if Detoured(F_TShip_IsEquipmentUsable) or Detoured(F_TShip_KnowsHowToUseItem)
     or Detoured(F_TShip_GetEquipmentStatBonus) or Detoured(F_TEquipment_GetStatBonus) then
    Exit(Tcedr(gStatBonusTrampoline)(Ship, BonusKind));

  case gStatBonusMode of
    2:
      begin
        if (InterlockedIncrement(gStatBonusVerifyCalls) and 1) = 0 then
        begin
          t0 := RdTsc;
          Result := Tcedr(gStatBonusTrampoline)(Ship, BonusKind);
          t1 := RdTsc;
          fast := StatBonusCore(Ship, BonusKind);
          t2 := RdTsc;
          EnterCriticalSection(gProfCS);
          Inc(gProfStatOrigCyc, t1 - t0);
          Inc(gProfStatFastCyc, t2 - t1);
          LeaveCriticalSection(gProfCS);
        end
        else
        begin
          t0 := RdTsc;
          fast := StatBonusCore(Ship, BonusKind);
          t1 := RdTsc;
          Result := Tcedr(gStatBonusTrampoline)(Ship, BonusKind);
          t2 := RdTsc;
          EnterCriticalSection(gProfCS);
          Inc(gProfStatFastCyc, t1 - t0);
          Inc(gProfStatOrigCyc, t2 - t1);
          LeaveCriticalSection(gProfCS);
        end;
        InterlockedIncrement(gProfStatCalls);
        if fast <> Result then
        begin
          InterlockedIncrement(gStatBonusVerifyMismatches);
          if Assigned(StatBonusMismatchLog) then
            StatBonusMismatchLog(Ship, BonusKind and $FF, Result, fast);
        end;
      end;
    3:
      if gProfile then
      begin
        t0 := RdTsc;
        Result := Tcedr(gStatBonusTrampoline)(Ship, BonusKind);
        t1 := RdTsc;
        InterlockedIncrement(gProfStatCalls);
        ProfAddCycles(gProfStatCyc, t1 - t0);
      end
      else
        Result := Tcedr(gStatBonusTrampoline)(Ship, BonusKind);
  else
    if gProfile then
    begin
      t0 := RdTsc;
      Result := StatBonusCore(Ship, BonusKind);
      t1 := RdTsc;
      InterlockedIncrement(gProfStatCalls);
      ProfAddCycles(gProfStatCyc, t1 - t0);
    end
    else
      Result := StatBonusCore(Ship, BonusKind);
    if gMemoDiag <> 0 then MemoDiagNote(Ship, BonusKind and $FF, Result, LongWord(PtrUInt(get_caller_addr(get_frame))));
  end;
end;

initialization
  InitializeCriticalSection(gMemoLock);
finalization
  SetMemoDiagMode(0);
  DeleteCriticalSection(gMemoLock);

end.
