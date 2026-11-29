unit nd_selectbest;
{ ============================================================================
  nd_selectbest -- port of the engine function from the legacy NextDayEngine (source select_best_fast.inc).
  TShip.SelectBestUnequippedWeapon fast path
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack;

{ ============================================================================
  TShip.SelectBestUnequippedWeapon fast path -- engine original @0x760D4C,
  source aShip.pas:8391 (called once per weapon slot by AutoEquipInventory).

  The original keeps the current best weapon `Result` and, for every further
  candidate, evaluates BOTH
        EvaluateItem(Result, PriceMode) < EvaluateItem(Weapon, PriceMode)
  i.e. the score of the unchanged best weapon is recomputed on every step
  (disasm 0x760E9A / 0x760EAC; the first value is stored as a Single,
  `fcomp` then compares the second against it, replaced only when strictly
  greater). Both weapons are unequipped (EquippedFlag = 0 is the loop filter),
  so EvaluateItem takes the read-only branch of CalculateItemEffectiveness
  (no Equip/Unequip), and nothing in the loop changes ship state: the score of
  `Result` can only change when `Result` changes. The fast path computes it
  once per best weapon and reuses the candidate's score when the candidate
  becomes the new best.

  EvaluateItem consumes the global RNG only when Galaxy.IsChaoticRandomEnabled
  (CustomRules.Enabled and ChaoticRandom: SeededRandomIntRange -> Random());
  then the original runs untouched. A non-TWeapon candidate (the original's
  `as TWeapon` would raise) fall back to the original.

  gSelectMode: 1 = fast, 2 = verify (both run, the ORIGINAL pointer is
  returned, a differing pointer is logged), else original via trampoline.
  Fail-closed on the FNV-1a signature of the 391 original bytes.
  ============================================================================ }
type
  TSelectOrigFn = function(Self: Pointer): Pointer; register;
  TEvalFn = function(Self, Item: Pointer; PriceMode: Byte): Extended; register;
function SelectBestSignatureOk: Boolean;
function SelProtected(Item: Pointer): Boolean; inline;
function SelectBestCore(Ship: Pointer; var fallback: Boolean): Pointer;
function TShip_SelectBestUnequippedWeapon_Fast(Ship: Pointer): Pointer; register;

implementation


function SelectBestSignatureOk: Boolean;
begin
  { EVC_SITE = TShip.EvaluateItem (EAX=Self, EDX=Item, CL=PriceMode -> ST0), F_EvsChaos = TGalaxy chaos predicate (EAX=Galaxy -> AL) }
  if (EVC_SITE = 0) or (F_EvsChaos = 0) then Exit(False);
  Result := BODY_SelectBest <> 0;
end;

{ Candidate.NoDropFlag > 0 or (ScriptItem <> nil and ScriptItem.Name <> '') }
function SelProtected(Item: Pointer): Boolean; inline;
var si, nm: Pointer;
begin
  if PByte(PtrUInt(Item) + $34)^ > 0 then Exit(True);
  si := PPointer(PtrUInt(Item) + $2C)^;
  if si = nil then Exit(False);
  nm := PPointer(PtrUInt(si) + 4)^;
  Result := (nm <> nil) and (PLongInt(PtrUInt(nm) - 4)^ <> 0);
end;

{ fallback := True -> the caller must run the original }
function SelectBestCore(Ship: Pointer; var fallback: Boolean): Pointer;
var
  galaxy, list, arr, cand, res: Pointer;
  n, i: LongInt;
  mode: Byte;
  resScore: Single;
  candScore: Extended;
  haveScore, candProt, bestProt: Boolean;
begin
  fallback := False;
  Result := nil;
  galaxy := PPointer(Pointer(G_Galaxy))^;
  if (galaxy <> nil) and ((Tce(Pointer(F_EvsChaos))(galaxy) and $FF) <> 0) then
  begin fallback := True; Exit; end;
  if (Tce(Pointer(F_ShipIsDocked))(Ship) and $FF) <> 0 then mode := 3 else mode := 0;
  list := PPointer(PtrUInt(Ship) + $3B8)^;                      { Inventory }
  n := PLongInt(PtrUInt(list) + 8)^ - 1;
  if n <= 0 then Exit;
  arr := PPointer(PtrUInt(list) + 4)^;
  res := nil;
  haveScore := False;
  resScore := 0;
  for i := 1 to n do
  begin
    cand := PPointer(PtrUInt(arr) + PtrUInt(i) * 4)^;
    if (Byte(PByte(PtrUInt(cand) + $C)^ - 50) < $13) and (PByte(PtrUInt(cand) + $49)^ = 0) then
    begin
      if not EngineIsClass(cand, TWeaponClassRef) then begin fallback := True; Exit; end;
      if res = nil then
      begin
        res := cand;
        haveScore := False;
      end
      else
      begin
        candProt := SelProtected(cand);
        bestProt := SelProtected(res);
        if candProt and not bestProt then
        begin
          res := cand;
          haveScore := False;
        end
        else if (not bestProt) or candProt then
        begin
          { Weapon.Weight <= GetHull.Weight * 0.25  <=>  4 * Weight <= Hull.Weight (exact) }
          if PLongInt(PtrUInt(cand) + $18)^ * 4
               <= PLongInt(PtrUInt(Tce(Pointer(F_TShip_GetHull))(Ship)) + $18)^ then
          begin
            if not haveScore then
            begin
              resScore := TEvalFn(Pointer(EVC_SITE))(Ship, res, mode);
              haveScore := True;
            end;
            candScore := TEvalFn(Pointer(EVC_SITE))(Ship, cand, mode);
            if candScore > resScore then
            begin
              res := cand;
              resScore := candScore;
              haveScore := True;
            end;
          end;
        end;
      end;
    end;
  end;
  Result := res;
end;

function TShip_SelectBestUnequippedWeapon_Fast(Ship: Pointer): Pointer; register;
var f, o: Pointer; fb: Boolean;
begin
  if gSelectMode = 1 then
  begin
    f := SelectBestCore(Ship, fb);
    if not fb then Exit(f);
    Exit(TSelectOrigFn(gSelectTrampoline)(Ship));
  end;
  o := TSelectOrigFn(gSelectTrampoline)(Ship);
  if gSelectMode = 2 then
  begin
    f := SelectBestCore(Ship, fb);
    if not fb then
    begin
      InterlockedIncrement(gSelectVerifyCalls);
      if f <> o then
      begin
        InterlockedIncrement(gSelectVerifyMismatches);
        if Assigned(SelectMismatchLog) then SelectMismatchLog(Ship, o, f);
      end;
    end;
  end;
  Result := o;
end;

end.
