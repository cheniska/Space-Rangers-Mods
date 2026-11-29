unit nd_attack;
{ ============================================================================
  nd_attack -- port of the engine function from the legacy NextDayEngine (source attack_strength_fast.inc).
  TShip.CalculateAttackStrength fast path
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus;

{ ============================================================================
  TShip.CalculateAttackStrength fast path -- engine original @0x75046C
  (source aShip.pas:3063), 6.4% of the settle simulation (it runs inside
  RefreshDerivedStats -> CalculateStrength, i.e. after every equip change).

  The original, per USABLE weapon, calls
      GetEffectiveSkillLevel(psAccuracy)   -- 24 infection checks + stat bonus
      GetWeaponMaxDamage(w)  (twice)       -- + GetWeaponMinDamage(w)
  although the skill level does not depend on the weapon and the two
  GetWeaponMaxDamage calls are identical. All three are read-only getters
  (disasm 0x77BAA0 / 0x75B0A4 / 0x75B068: no writes, no RNG, no callbacks),
  and nothing in the loop changes ship or weapon state, so the fast path
  evaluates the skill once (first usable weapon). On the verified native
  minimum-damage path, a no-spread weapon also reuses the computed maximum.
  Everything else preserves the original operation order, including
  its x87 rounding points (disasm 0x7504A0-0x750651):
    r   := RemapClamped(skill, 0, 6, (max+min) div 2, max)   stored as Double
    acc := double( count * r + acc )                         ext -> double
    e   := mult * ((UsableWeaponCount + 7) * acc)            extended
    e   := 1e-7 (tbyte 3FE7:D6BF94D5E57A42BC) when not (e >= 1e-7)
    result := double(e)
  TKling ships (KlingType multipliers / +400) run the original untouched.

  gAttackMode: 1 = fast, 2 = verify (both run, the ORIGINAL value is returned,
  bit-different results are logged), anything else = original through the
  trampoline. Fail-closed on the FNV-1a signature of the 486 original bytes.
  ============================================================================ }
type
  TAttackOrigFn = function(Self: Pointer): Double; register;
function AttackStrengthSignatureOk: Boolean;
function AttackStrengthCore(Ship: Pointer): Double;
function TShip_CalculateAttackStrength_Fast(Ship: Pointer): Double; register;
{$IFDEF GE_TESTHOOKS}
function NextDay_TestHotPaths: LongInt;
{$ENDIF}

implementation

uses SysUtils, sol_engine;

const
  DAMAGE_NO_SPREAD = 1 shl 20;
  { Delphi O+ GetWeaponMinDamage. The two rel32 targets are verified separately. }
  MIN_DAMAGE_HEAD: array[0..8] of Byte =
    ($53,$56,$8B,$DA,$8B,$F0,$8B,$C3,$E8);
  MIN_DAMAGE_BRANCH: array[0..11] of Byte =
    ($A9,$00,$00,$10,$00,$74,$0C,$8B,$D3,$8B,$C6,$E8);
  MIN_DAMAGE_TAIL: array[0..8] of Byte =
    ($5E,$5B,$C3,$8B,$43,$68,$5E,$5B,$C3);

var
  WeaponDamageFlagsFn: PtrUInt;
  ReuseWeaponMax: Boolean;

function StockMinDamage: Boolean;
var p: PByte;
begin
  p := PByte(F_TShip_GetWeaponMinDamage);
  Result := (p <> nil) and (WeaponDamageFlagsFn <> 0) and
    CompareMem(p, @MIN_DAMAGE_HEAD, SizeOf(MIN_DAMAGE_HEAD)) and
    (PtrUInt(p + $0D) + PtrUInt(PLongInt(p + $09)^) = WeaponDamageFlagsFn) and
    CompareMem(p + $0D, @MIN_DAMAGE_BRANCH, SizeOf(MIN_DAMAGE_BRANCH)) and
    (PtrUInt(p + $1D) + PtrUInt(PLongInt(p + $19)^) = F_TShip_GetWeaponMaxDamage) and
    CompareMem(p + $1D, @MIN_DAMAGE_TAIL, SizeOf(MIN_DAMAGE_TAIL));
end;

function CanReuseWeaponMax: Boolean; inline;
begin
  { Both helpers start with PUSH EBX, ESI, EDI, EBP on the validated builds.
    Honor an entry detour on any of the three helpers. }
  Result := ReuseWeaponMax and
    (PLongWord(F_TShip_GetWeaponMinDamage)^ = $DA8B5653) and
    (PLongWord(F_TShip_GetWeaponMaxDamage)^ = $55575653) and
    (PLongWord(WeaponDamageFlagsFn)^ = $55575653);
end;

function ReuseMinimumDamage(Weapon: TWeapon; Flags, Maximum: LongInt): LongInt; inline;
begin
  if (Flags and DAMAGE_NO_SPREAD) <> 0 then Result := Maximum
  else Result := Weapon.MinDamage;
end;

function AttackStrengthSignatureOk: Boolean;
begin
  { the two engine helpers the core calls (EAX=Self, EDX=Weapon -> EAX) must be resolved too }
  if (F_TShip_GetWeaponMaxDamage = 0) or (F_TShip_GetWeaponMinDamage = 0) then Exit(False);
  WeaponDamageFlagsFn := GeSym('TWeapon.GetDamageFlags');
  ReuseWeaponMax := StockMinDamage;
  Result := BODY_Attack <> 0;
end;

function AttackStrengthCore(Ship: Pointer): Double;
var
  acc, r: Double;
  e, k, c: Extended;
  i, n, mx, mn, skill, mult: LongInt;
  w: Pointer;
  haveSkill, canReuseMax: Boolean;
  kb: array[0..9] of Byte;
begin
  PLongWord(@acc)^ := $9ABCAF48;                 { 1e-7 as Double: 3E7AD7F2 9ABCAF48 }
  PLongWord(PtrUInt(@acc) + 4)^ := $3E7AD7F2;
  n := PByte(PtrUInt(Ship) + $12C)^;             { WeaponCount }
  haveSkill := False;
  canReuseMax := CanReuseWeaponMax;
  skill := 0;
  for i := 1 to n do
  begin
    w := PPointer(PtrUInt(Ship) + $114 + PtrUInt(i) * 4)^;
    if (Tcedr(Pointer(F_TShip_IsEquipmentUsable))(Ship, LongInt(w)) and $FF) <> 0 then
    begin
      if not haveSkill then
      begin
        skill := Tcedc(Pointer(F_ShipGetEffectiveSkillLevel))(Ship, 0, 0) and $7F;
        haveSkill := True;
      end;
      mx := Tcedr(Pointer(F_TShip_GetWeaponMaxDamage))(Ship, LongInt(w));
      if canReuseMax and (PPointer(w)^ = TWeaponClassRef) then
        mn := ReuseMinimumDamage(TWeapon(w), Tce(Pointer(WeaponDamageFlagsFn))(w), mx)
      else
        mn := Tcedr(Pointer(F_TShip_GetWeaponMinDamage))(Ship, LongInt(w));
      r := RemapClamped(skill, 0.0, 6.0, (mx + mn) div 2, mx);
      e := TWeaponAttackCount(w);
      e := e * r;
      e := e + acc;
      acc := e;
    end;
  end;
  mult := Tce(Pointer(F_TShip_GetAttackMultiplier))(Ship);
  e := mult;
  k := PByte(PtrUInt(Ship) + $12D)^ + 7;        { UsableWeaponCount + 7 }
  k := k * acc;
  e := e * k;
  kb[0] := $BC; kb[1] := $42; kb[2] := $7A; kb[3] := $E5; kb[4] := $D5;
  kb[5] := $94; kb[6] := $BF; kb[7] := $D6; kb[8] := $E7; kb[9] := $3F;
  c := PExtended(@kb[0])^;                       { 1e-7 as Extended }
  if not (e >= c) then e := c;
  acc := e;
  Result := acc;
end;

function TShip_CalculateAttackStrength_Fast(Ship: Pointer): Double; register;
var f, o: Double;
begin
  if (gAttackMode = 1) and not EngineIsClass(Ship, TKlingClassRef) then
    Exit(AttackStrengthCore(Ship));
  o := TAttackOrigFn(gAttackTrampoline)(Ship);
  if (gAttackMode = 2) and not EngineIsClass(Ship, TKlingClassRef) then
  begin
    f := AttackStrengthCore(Ship);
    InterlockedIncrement(gAttackVerifyCalls);
    if PInt64(@f)^ <> PInt64(@o)^ then
    begin
      InterlockedIncrement(gAttackVerifyMismatches);
      if Assigned(AttackMismatchLog) then AttackMismatchLog(Ship, PInt64(@o)^, PInt64(@f)^);
    end;
  end;
  Result := o;
end;

{$IFDEF GE_TESTHOOKS}
function NextDay_TestHotPaths: LongInt;
var weapon: array[0..127] of Byte;
    items: array[0..3] of Pointer;
    list: record
      Vmt: Pointer;
      Items: PPointer;
      Count, Capacity: LongInt;
    end;
begin
  AttackStrengthSignatureOk;
  if (WeaponDamageFlagsFn <> 0) and not CanReuseWeaponMax then Exit(1);
  FillChar(weapon, SizeOf(weapon), 0);
  TWeapon(@weapon).MinDamage := 17;
  if ReuseMinimumDamage(TWeapon(@weapon), 0, 31) <> 17 then Exit(2);
  if ReuseMinimumDamage(TWeapon(@weapon), DAMAGE_NO_SPREAD, 31) <> 31 then Exit(3);
  FillChar(list, SizeOf(list), 0);
  if TEngineList(@list).IndexOf(nil) <> -1 then Exit(4);
  list.Items := @items[0];
  list.Count := Length(items);
  list.Capacity := list.Count;
  items[0] := @weapon;
  items[1] := nil;
  items[2] := @weapon;
  items[3] := @list;
  if TEngineList(@list).IndexOf(@weapon) <> 0 then Exit(5);
  if TEngineList(@list).IndexOf(nil) <> 1 then Exit(6);
  if TEngineList(@list).IndexOf(@list) <> 3 then Exit(7);
  if TEngineList(@list).IndexOf(@items) <> -1 then Exit(8);
  Result := 0;
end;
{$ENDIF}

end.
