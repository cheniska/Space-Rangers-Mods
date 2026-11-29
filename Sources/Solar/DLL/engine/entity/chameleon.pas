unit chameleon;
{ ============================================================================
  chameleon -- NPC chameleon (dominator disguise), FIELD-BASED. The vanilla camo state lives in base-TShip fields
  every ship has and TShip.Load/Save stream (+$461 ChameleonActive, +$462 ChameleonSeries 0..2, +$468..$46A
  detected[series]); the visual path is not player-gated, so the fields alone disguise any TNormalShip. The AI
  predicate @5EF330 (kling target select / weapon assign / trajectory / missile reacquire / ...) is gated on
  target == Player():
    - the HOOK only lifts that gate: for a non-player target with +$461 set it evaluates the same vanilla test on the
      target's own fields, READ-ONLY (no detected[s]:=1 write on a miss -- the script marks detection through
      ShipChameleonDetected). Everything else runs the untouched original => vanilla until a script masks a ship.
    - the SCRIPT FUNCTIONS write the fields (explicit content action, like the vanilla PlayerChameleon* ones) and
      refresh the model with the call the vanilla hotkey makes. State persists in saves for free.
  Script functions: ShipChameleonCurType, ShipChameleonDetected, IsShipChameleonActive.
  Transcribed from the legacy GalaxyGrowth.pas.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function Chameleon_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, gg_syms, gg_calls, script_fns;

const
  CAM_SHIP_TYPE_OFF    = $10;   { SE_ShipTypeN byte; t_Kling == 0 }
  CAM_T_KLING          = 0;
  CAM_ACTIVE_OFF       = $461;
  CAM_SERIES_OFF       = $462;
  CAM_DETECTED_OFF     = $468;  { byte[3] }
  CAM_SCRIPTVIS_OFF    = $49C;  { ScriptChameleon: a custom Chameleon() visual owns the model }
  CAM_KLING_SERIES_OFF = $4D1;  { TKling.Series (0..2) }

type
  TFnShipBool = function(ship: Pointer): Boolean; register;
  TFnObjCls   = function(obj, cls: Pointer): Boolean; register;
  { C-compatible payload for the optional XenoDomRangers bridge.  It is
    stack-owned by ChameleonDecide and consumed synchronously by SolHook. }
  TSolChameleonQueryV1 = packed record
    attacker: Pointer;
    target: Pointer;
    result: LongInt;
    handled: LongInt;
  end;

var
  fIsClass, fHasIndep, fOutside, fApplyVisual, vNormalShip: PtrUInt;
  gOrig: Pointer = nil;           { SolHook trampoline: the vanilla predicate }
  gChameleonEventId: LongInt = -2; { -2 = not queried; -1 = old SolHook/no event }

{ a live NPC that can wear the disguise: any TNormalShip descendant except the player }
function CamNpcOk(ship: Pointer): Boolean;
begin
  Result := (PtrUInt(ship) >= $10000) and (ship <> PlayerShipC)
        and TFnObjCls(Pointer(fIsClass))(ship, Pointer(vNormalShip));
end;

{ called once the attacker is a confirmed dominator (ShipTypeN == 0). -1 => the untouched original; 0/1 => verdict.
  Mirrors @5EF330 with the player-only parts ($DEC logic level) at 0. }
function ChameleonDecide(attacker, target: Pointer): LongInt; register;
var s: LongInt; q: TSolChameleonQueryV1;
begin
  Result := -1;
  if (PtrUInt(target) < $10000) or (PByte(PtrUInt(target) + CAM_ACTIVE_OFF)^ = 0) then Exit;
  if target = PlayerShipC then Exit;
  if (gChameleonEventId >= 0) and (Api <> nil) then
  begin
    q.attacker := attacker;
    q.target := target;
    q.result := -1;
    q.handled := 0;
    SolEventRaiseIfAny(Api, gChameleonEventId, PtrUInt(@q), 0);
    if q.handled <> 0 then
    begin
      Result := q.result;
      Exit;
    end;
  end;
  s := PByte(PtrUInt(attacker) + CAM_KLING_SERIES_OFF)^;
  if s > 2 then Exit;
  Result := 0;
  if TFnShipBool(Pointer(fHasIndep))(attacker) then Exit;
  if TFnShipBool(Pointer(fOutside))(target) then Exit;
  if PByte(PtrUInt(target) + CAM_DETECTED_OFF + PtrUInt(s))^ <> 0 then Exit;
  if PByte(PtrUInt(target) + CAM_SERIES_OFF)^ = s then Result := 1;
end;

{ entry hook; eax = attacker, edx = target -> al = 0/1. The delegate path continues in the vanilla body through the SolHook
  trampoline (the displaced prologue is whatever this build has). The original reads only eax/edx. }
procedure ChameleonTramp; assembler; nostackframe;
asm
  test eax, eax
  jz   @cam_orig
  cmp  byte ptr [eax+CAM_SHIP_TYPE_OFF], CAM_T_KLING
  jne  @cam_orig
  push eax
  push edx
  call ChameleonDecide               { register: eax = attacker, edx = target }
  cmp  eax, 0FFFFFFFFh
  je   @cam_pop_orig
  add  esp, 8
  ret                                { al = verdict (0/1) }
@cam_pop_orig:
  pop  edx
  pop  eax
@cam_orig:
  jmp  dword ptr [gOrig]
end;

{ ShipChameleonCurType(ship) -> series 0..2, or -1 when not disguised.
  ShipChameleonCurType(ship, t): t = 0..2 disguise as that series, t < 0 remove.
  The return is the value BEFORE the set; the model is refreshed with the vanilla hotkey's call. Returns -2 if the
  ship can't be disguised (nil, the player, not a TNormalShip) or a custom Chameleon(ship,...) visual owns it. }
function Handler_ChamCurType(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ship: Pointer; typ, ret: LongInt;
begin
  ret := -2;
  if argCount >= 1 then
  begin
    ship := Pointer(SvGetFlt(argArray[1]));
    if CamNpcOk(ship) then
    begin
      if PByte(PtrUInt(ship) + CAM_ACTIVE_OFF)^ <> 0 then
        ret := PByte(PtrUInt(ship) + CAM_SERIES_OFF)^
      else
        ret := -1;
      if argCount >= 2 then
      begin
        typ := SvGet(argArray[2]);
        if PByte(PtrUInt(ship) + CAM_SCRIPTVIS_OFF)^ <> 0 then ret := -2
        else if typ <= 2 then
        begin
          if typ >= 0 then
          begin
            PByte(PtrUInt(ship) + CAM_SERIES_OFF)^ := Byte(typ);
            PByte(PtrUInt(ship) + CAM_ACTIVE_OFF)^ := 1;
          end
          else
            PByte(PtrUInt(ship) + CAM_ACTIVE_OFF)^ := 0;
          TFnShipBool(Pointer(fApplyVisual))(ship);
        end;
      end;
    end;
  end;
  SvSet(argArray[0], ret);
  Result := LongInt(argArray[0]);
end;

{ ShipChameleonDetected(ship, series) -> 0/1 (-1 bad args); (ship, series, v) sets it and returns the new value.
  Mirrors vanilla PlayerChameleonDetected. }
function Handler_ChamDetected(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ship: Pointer; series, ret: LongInt; p: PByte;
begin
  ret := -1;
  if argCount >= 2 then
  begin
    ship := Pointer(SvGetFlt(argArray[1]));
    series := SvGet(argArray[2]);
    if CamNpcOk(ship) and (series >= 0) and (series <= 2) then
    begin
      p := PByte(PtrUInt(ship) + CAM_DETECTED_OFF + PtrUInt(series));
      if argCount >= 3 then
      begin
        if SvGet(argArray[3]) <> 0 then p^ := 1 else p^ := 0;
      end;
      ret := p^;
    end;
  end;
  SvSet(argArray[0], ret);
  Result := LongInt(argArray[0]);
end;

{ IsShipChameleonActive(ship) -> 1 while disguised, else 0 }
function Handler_ChamIsActive(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var ship: Pointer; ret: LongInt;
begin
  ret := 0;
  if argCount >= 1 then
  begin
    ship := Pointer(SvGetFlt(argArray[1]));
    if CamNpcOk(ship) and (PByte(PtrUInt(ship) + CAM_ACTIVE_OFF)^ <> 0) then ret := 1;
  end;
  SvSet(argArray[0], ret);
  Result := LongInt(argArray[0]);
end;

function ChameleonRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'ShipChameleonCurType',  @Handler_ChamCurType);
  RegisterScriptFn(registry, 'ShipChameleonDetected', @Handler_ChamDetected);
  RegisterScriptFn(registry, 'IsShipChameleonActive', @Handler_ChamIsActive);
  Result := 3;
end;

function Chameleon_Install: Boolean;
var site: PtrUInt; dummy: Pointer;
begin
  Result := False;
  if (gChameleonEventId = -2) and SolHookHasEvents(Api) then
    gChameleonEventId := SolEventId(Api, EV_CHAMELEON_NPC)
  else if not SolHookHasEvents(Api) then
    gChameleonEventId := -1;
  site := GeSym('SITE_CHAMELEON_ADDR');
  fIsClass := GeSym('F_IsClass');
  fHasIndep := GeSym('F_ShipHasIndepScriptFaction');
  fOutside := GeSym('F_ShipIsOutsideStarSpace');
  fApplyVisual := GeSym('F_ShipApplyFanatismVisual');
  vNormalShip := GeSym('VMT_TNormalShip');
  if (site = 0) or (fIsClass = 0) or (fHasIndep = 0) or (fOutside = 0) or (fApplyVisual = 0) or (vNormalShip = 0)
     or (not GgSymsResolve(['F_Player'])) then
  begin GeLog('chameleon: symbols missing -> no NPC chameleon'); Exit; end;
  dummy := nil;
  ScriptFns_AddRegistrar(@ChameleonRegistrar);
  Result := SolHookEntryAuto(Api, 'Chameleon.AttackerPredicate', GE_OWNER, site, '', @ChameleonTramp, @gOrig) = GH_OK;
end;

end.
