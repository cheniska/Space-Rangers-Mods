unit nd_perf_asteroid;
{ ============================================================================
  nd_perf_asteroid -- TStar.NextDay stage 2910 asteroid-vs-ship scan (AsteroidScanFast).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, gh_client, sol_engine, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_profile, nd_dispatch, nd_hook, nd_planet, nd_star_digest, nd_star, nd_repel, nd_statbonus, nd_attack, nd_selectbest, nd_galaxy, nd_ship, nd_normalship, nd_pirate, nd_ranger, nd_transport, nd_warrior, nd_kling, nd_tranclucator, nd_ruins, nd_player;

{ ---- TStar.NextDay Stage 2910: asteroid-vs-ship scan (aGalaxy.pas ~16004) ----
  for each asteroid (every 4th step) the engine walks Self.Ships and tests
    Ship.InNormalSpace and not Ship.IsHullDestroyed and
    (CalcDistanceSquared(Asteroid.Position, Ship.Position) <= 2500) and
    (Player = Ship or Ship.ScriptShip = nil or Ship.HasScriptStateText)
  calling two engine functions per ship BEFORE the cheap distance test. All
  four predicates are pure, so the distance (same Single arithmetic as
  CalcDistanceSquared 0x87387C: Single(dx), Single(dy), Single(dx*dx+dy*dy),
  `fcomp 2500.0; ja` = skip only if d > 2500, NaN passes) is tested first.
  The patch replaces the loop at 0x7CB263..0x7CB270 (inc eax / mov var_178 /
  mov var_18,0) by a JMP into AstScanStub; the stub stores the index into
  [ebp-18h] and Ship into [ebp-8] and resumes at the loop exit 0x7CB2E7. }
type
  TFnShipBool = function(Self: Pointer): Boolean; register;
  TFnPlayer   = function: Pointer; register;
  TFnCalcD    = function(a, b: Pointer): Double; register;

function AstShipMatches(sh: Pointer): Boolean;
function AstScanFast(Star, Ast: Pointer; Quantity: LongInt; ShipOut: PPointer): LongInt; register;
function AstScanRef(Star, Ast: Pointer; Quantity: LongInt; ShipOut: PPointer): LongInt;
function AstScanEntry(Star, Ast: Pointer; Quantity: LongInt; ShipOut: PPointer): LongInt; register;
procedure AstScanStub;
function InstallAsteroidScanFast: Boolean;

implementation


function AstShipMatches(sh: Pointer): Boolean;
var pl: Pointer;
begin
  Result := False;
  pl := TFnPlayer(Pointer(AST_F_PLAYER))();
  if (pl = sh) or (PPointer(PtrUInt(sh) + $3CC)^ = nil)
     or TFnShipBool(Pointer(AST_F_SCRTXT))(sh) then Result := True;
end;

function AstScanFast(Star, Ast: Pointer; Quantity: LongInt; ShipOut: PPointer): LongInt; register;
var
  ships, sh: Pointer;
  la: PPointer;
  i: LongInt;
  ax, ay, bx, by_, dx, dy, d: Single;
begin
  ships := PPointer(PtrUInt(Star) + $2C)^;
  la := PPointer(PPointer(PtrUInt(ships) + 4)^);
  ax := PSingle(PtrUInt(Ast) + $C)^;
  ay := PSingle(PtrUInt(Ast) + $10)^;
  sh := nil;
  for i := 0 to Quantity - 1 do
  begin
    sh := PPointer(PtrUInt(la) + PtrUInt(i) * 4)^;
    bx := PSingle(PtrUInt(sh) + $14)^;
    by_ := PSingle(PtrUInt(sh) + $18)^;
    dx := ax - bx;
    dy := ay - by_;
    d := dx * dx + dy * dy;
    if not (d > 2500.0) then
      if TFnShipBool(Pointer(AST_F_INSPACE))(sh)
         and (not TFnShipBool(Pointer(AST_F_HULLDES))(sh))
         and AstShipMatches(sh) then
      begin
        ShipOut^ := sh;
        Exit(i);
      end;
  end;
  ShipOut^ := sh;
  Result := Quantity;
end;

function AstScanRef(Star, Ast: Pointer; Quantity: LongInt; ShipOut: PPointer): LongInt;
var
  ships, sh: Pointer;
  la: PPointer;
  i: LongInt;
  d: Double;
begin
  ships := PPointer(PtrUInt(Star) + $2C)^;
  la := PPointer(PPointer(PtrUInt(ships) + 4)^);
  sh := nil;
  for i := 0 to Quantity - 1 do
  begin
    sh := PPointer(PtrUInt(la) + PtrUInt(i) * 4)^;
    if TFnShipBool(Pointer(AST_F_INSPACE))(sh) and (not TFnShipBool(Pointer(AST_F_HULLDES))(sh)) then
    begin
      d := TFnCalcD(Pointer(AST_F_CALCD))(Pointer(PtrUInt(Ast) + $C), Pointer(PtrUInt(sh) + $14));
      if not (d > 2500.0) and AstShipMatches(sh) then
      begin
        ShipOut^ := sh;
        Exit(i);
      end;
    end;
  end;
  ShipOut^ := sh;
  Result := Quantity;
end;

function AstScanEntry(Star, Ast: Pointer; Quantity: LongInt; ShipOut: PPointer): LongInt; register;
var r, f: LongInt; shf, shr_: Pointer;
begin
  if gAstMode = 2 then
  begin
    f := AstScanFast(Star, Ast, Quantity, @shf);
    r := AstScanRef(Star, Ast, Quantity, @shr_);
    InterlockedIncrement(gAstVerified);
    if (f <> r) or (shf <> shr_) then
    begin
      if InterlockedIncrement(gAstMismatches) <= 50 then
      begin
        if gCSReady then EnterCriticalSection(gCS);
        LBReset;
        LBPutS('ASTSCAN MISMATCH star=$'); LBPutHex(PtrUInt(Star));
        LBPutS(' ast=$'); LBPutHex(PtrUInt(Ast));
        LBPutS(' n='); LBPutI(Quantity);
        LBPutS(' fast='); LBPutI(f); LBPutS(' ref='); LBPutI(r);
        LogLineEnd;
        if gCSReady then LeaveCriticalSection(gCS);
      end;
    end;
    ShipOut^ := shr_;
    Result := r;
  end
  else
    Result := AstScanFast(Star, Ast, Quantity, ShipOut);
end;

{ BUILD-SPECIFIC FACTS of TStar.NextDay (2026-10-06, O+; the earlier O- build in brackets), pinned by the install pattern where it can be:
    Star = [ebp-0Ch] (same), the `result` ship slot = [ebp-8] (EDI points at it; same address), the Ast argument = [ebp-8Ch]
    (was [ebp-88h]), the hidden loop counter = [ebp-160h] (was [ebp-178h]), the loop index = [ebp-18h] (same). }
procedure AstScanStub; assembler; nostackframe;
asm
  cmp   dword ptr [gAstMode], 0
  je    @orig
  lea   ecx, [eax+1]       { eax = Count-1 here (dec eax; jl) }
  lea   eax, [ebp-8]
  push  eax
  mov   eax, [ebp-$0C]
  mov   edx, [ebp-$8C]
  call  AstScanEntry
  mov   [ebp-$18], eax
  mov   eax, AST_CONT_DONE
  jmp   eax
@orig:
  inc   eax
  mov   [ebp-$160], eax
  mov   dword ptr [ebp-$18], 0
  mov   ecx, AST_CONT_ORIG
  jmp   ecx
end;

function InstallAsteroidScanFast: Boolean;
const
  { inc eax; mov [ebp-160h],eax; mov dword [ebp-18h],0 : pins the hidden counter and the loop index slots the stub uses }
  SigPattern = '40 89 85 A0 FE FF FF C7 45 E8 00 00 00 00';
begin
  Result := False;
  if GeSym('ADDR_TStar_NextDay') = 0 then Exit;
  Result := SolHookSiteAuto(Api, 'NextDay.AsteroidScanFast', GE_OWNER, AST_SITE, SigPattern, @AstScanStub, nil) = GH_OK;
end;

end.
