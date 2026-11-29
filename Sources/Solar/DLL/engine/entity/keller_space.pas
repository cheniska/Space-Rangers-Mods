unit keller_space;
{ Optional Keller defeat in normal space. The stock boss remains at one hull
  point. After the turn film the original whole-ship frames and four fragment
  sequences play on the space map; the script dialogue chooses the outcome.
  No game object is freed while ApplyDamage is on stack. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}{$ASMMODE INTEL}
interface
function KellerSpace_Install: Boolean;
function KellerSpace_Available: Boolean;
function KellerSpace_Enabled: Boolean;
function KellerSpace_SaveChoice(value: LongInt): Boolean;
implementation
uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang, script_fns, gi_tree;
const
  KEY_LANG = 'DLLSettings.Keller.SpaceKill';
  KEY_USER = 'SolKellerSpaceKill';
  SHIP_STAR = $24; SHIP_SCRIPT_SHIP = $3CC; SHIP_DESTROY_QUEUED = $460;
  BINDING_SCRIPT = $04; BINDING_STATE = $20; STATE_DIALOG_VARIABLE = $28;
  SHIP_POS_X = $14; SHIP_POS_Y = $18; SHIP_GRAPHIC = $450;
  SHIP_ORDER = $428; SHIP_IN_HYPERSPACE = $459;
  HULL_HP = $60; MISSILE_OWNER_SHIP = $3C; PLAYER_BOSS_KILLS = $56C;
  GALAXY_TURN = $4C; GALAXY_KELLER_MISSION_STATE = $CC;
  ORDER_JUMP_HOLE = 4;
  MAP_MODE = $D8; MAP_CONTROLS = $1F4;
  ARCADE_TICK_MS = 20; WHOLE_MS = 4000;
  OUTWARD_TICKS = 150; TOTAL_TICKS = 300; DIALOG_TICK = 51;
  FRAGMENT_DISTANCE = 100;
type
  TPointI = record X, Y: LongInt end;
  TPointF = record X, Y: Single end;
  TFnDamage = function(ship, source: Pointer; damage: LongInt; hitRange: Single;
    damageColor: PCardinal; flags: LongInt): LongInt; register;
  TFnHull = function(ship: Pointer): Pointer; register;
  TFnPlayer = function: Pointer; register;
  TFnIsClass = function(obj, classRef: Pointer): Boolean; register;
  TFnOne = procedure(ship: Pointer); register;
  TFnShipBool = function(ship: Pointer): Boolean; register;
  TFnOrderNone = procedure(ship: Pointer; silent: Boolean); register;
  TFnRunTalk = procedure(form: Pointer); register;
  TFnPublishShipContext = procedure(script, binding: Pointer); register;
  TFnCallDialogByVariable = procedure(script: Pointer; name: WideString); register;
  TFnDir = procedure(out path: WideString); register;
  TFnSave = procedure(root, filename: Pointer; ansiText, sorted: Boolean); register;
  TFnMapAnim = procedure(form, position, imagePath: Pointer; delayMs: LongInt); register;
  TFnSetAlpha = procedure(graphic: Pointer; alpha: Byte); register;
  TFnSetPosition = procedure(control, position: Pointer); register;
  TFnSetDuration = procedure(control: Pointer; durationMs: LongInt); register;
  TFnSetSequence = procedure(control, sequence: Pointer); register;
  TFnStopPlayback = procedure(control: Pointer); register;
  TFnSetFrame = procedure(control: Pointer; frame: LongInt); register;
  TFnFree = procedure(obj: Pointer); register;
var
  gOrigDamage: Pointer = nil;
  gOrigKellerDay: Pointer = nil;
  gOrigLethalSite: Pointer = nil;
  gKellerCell: PtrUInt = 0;
  gReady: Boolean = False;
  gPending, gKillIssued: Boolean;
  gPromptGalaxy: Pointer = nil;
  gPromptTurn: LongInt = -1;
  gLastOneHpTraceTurn: LongInt = -9999;
  gDamageTraceCount: LongInt = 0;
  gLastWaitingMapMode: LongInt = -1;
  gBreakupStage: LongInt = 0; { 0 idle, 1 waiting, 2 whole, 3 fragments, 4 Keller_Out }
  gBreakupShip, gBreakupGalaxy, gHiddenGraphic: Pointer;
  gOriginalAlpha: Byte;
  gBreakupStart: LongWord;
  gCenter: TPointI;
  gWhole, gOut, gMapPanel: Pointer;
  gDialogShown: Boolean;
  gLastWholeFrame, gLastFragmentTick: LongInt;
  gFragments: array[0..3] of Pointer;
  gMapAnimFn, gSetAlphaFn, gSetPositionFn, gSetDurationFn: PtrUInt;
  gSetSequenceFn, gStopFn, gFrameFn, gFreeFn: PtrUInt;
  gIsClassFn, gMissileClassCell: PtrUInt;
threadvar
  gLethalHitShip: Pointer;

function KellerSpace_Available: Boolean;
begin
  Result := gReady and (LangGetInt(KEY_LANG, 0) <> 0);
end;

function KellerSpace_Enabled: Boolean;
begin
  Result := KellerSpace_Available and (UserGetInt(KEY_USER, 0) <> 0);
end;

function KellerShip: Pointer;
var cell: Pointer;
begin
  Result := nil;
  if gKellerCell = 0 then Exit;
  cell := PPointer(gKellerCell)^; { Keller_p -> address of aKling.KellerShip }
  if PtrUInt(cell) > $10000 then Result := PPointer(cell)^;
end;

procedure MarkKellerLethalHit(ship: Pointer); register;
begin
  GeLogNum('KellerSpace', 'SITE_SHIP_MATCH', LongInt(ship), Ord(ship = KellerShip));
  if (ship <> nil) and (ship = KellerShip) then gLethalHitShip := ship;
end;

{ TShip.ApplyDamage+0x816, build 6ADF851C. The earlier comparison has
  established rounded damage >= hull HP; EBX is Self. The displaced MOV
  loads Keller_p, then the original CMP and clamp continue unchanged. }
procedure HkLethalSite; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, ebx
  call MarkKellerLethalHit
  popad
  popfd
  jmp dword ptr [gOrigLethalSite]
end;

function PlayerShip: Pointer;
var fn: PtrUInt;
begin
  Result := nil;
  fn := GeSym('F_Player');
  if fn <> 0 then Result := TFnPlayer(Pointer(fn))();
end;

function IsPlayerDamageSource(source, player: Pointer): Boolean;
var classRef: Pointer;
begin
  Result := False;
  if (source = nil) or (player = nil) then Exit;
  if source = player then Exit(True); { beam weapon or direct ship damage }
  classRef := PPointer(gMissileClassCell)^;
  if (classRef <> nil) and TFnIsClass(Pointer(gIsClassFn))(source, classRef) then
    Result := PPointer(PtrUInt(source) + MISSILE_OWNER_SHIP)^ = player;
end;

procedure HkKellerDay(ship: Pointer); register;
var player, galaxy: Pointer; galaxyCell: PtrUInt;
begin
  TFnOne(gOrigKellerDay)(ship);
  if (ship = nil) or (ship <> KellerShip) or not KellerSpace_Enabled then Exit;
  player := PlayerShip;
  if (player = nil) or
     (PPointer(PtrUInt(player) + SHIP_STAR)^ <> PPointer(PtrUInt(ship) + SHIP_STAR)^) or
     not TFnShipBool(Pointer(GeSym('F_TShip_InNormalSpace')))(player) or
     (PByte(PtrUInt(ship) + SHIP_IN_HYPERSPACE)^ <> 0) or
     (PByte(PtrUInt(ship) + SHIP_ORDER)^ <> ORDER_JUMP_HOLE) then Exit;
  galaxyCell := GeSym('P_Galaxy');
  if galaxyCell = 0 then Exit;
  galaxy := PPointer(galaxyCell)^;
  if (galaxy = nil) or
     (PLongInt(PtrUInt(galaxy) + GALAXY_KELLER_MISSION_STATE)^ <> 4) then Exit;
  TFnOrderNone(Pointer(GeSym('F_ShipChangeState')))(ship, True);
  PLongInt(PtrUInt(galaxy) + GALAXY_KELLER_MISSION_STATE)^ := 3;
  GeLog('KellerSpace: suppressed Keller hole retreat while player is in the system');
end;

function HullHp(ship: Pointer): LongInt;
var fn: PtrUInt; hull: Pointer;
begin
  Result := 0;
  fn := GeSym('F_TShip_GetHull');
  if (ship = nil) or (fn = 0) then Exit;
  hull := TFnHull(Pointer(fn))(ship);
  if hull <> nil then Result := PLongInt(PtrUInt(hull) + HULL_HP)^;
end;

function CurrentTurn(out galaxy: Pointer): LongInt;
var cell: PtrUInt;
begin
  Result := -1; galaxy := nil;
  cell := GeSym('P_Galaxy');
  if cell <> 0 then galaxy := PPointer(cell)^;
  if galaxy <> nil then Result := PLongInt(PtrUInt(galaxy) + GALAXY_TURN)^;
end;

procedure RestoreGraphic;
var graphic: Pointer;
begin
  if gHiddenGraphic = nil then Exit;
  graphic := nil;
  if (KellerShip = gBreakupShip) and (gBreakupShip <> nil) then
    graphic := PPointer(PtrUInt(gBreakupShip) + SHIP_GRAPHIC)^;
  GeLogNum('KellerSpace', 'RESTORE_GRAPHIC_MATCH', LongInt(graphic), Ord(graphic = gHiddenGraphic));
  if graphic = gHiddenGraphic then
  begin
    GeLogNum('KellerSpace', 'RESTORE_ALPHA_BEFORE_TARGET', PByte(PtrUInt(graphic) + $68)^, gOriginalAlpha);
    TFnSetAlpha(Pointer(gSetAlphaFn))(graphic, gOriginalAlpha);
    GeLogNum('KellerSpace', 'RESTORE_ALPHA_AFTER', PByte(PtrUInt(graphic) + $68)^, 0);
  end;
  gHiddenGraphic := nil;
end;

procedure ClearBreakup;
var i: LongInt;
begin
  gBreakupStage := 0;
  gBreakupShip := nil;
  gBreakupGalaxy := nil;
  gMapPanel := nil;
  gWhole := nil;
  gOut := nil;
  gDialogShown := False;
  gLastWholeFrame := -1;
  gLastFragmentTick := -1;
  gLastWaitingMapMode := -1;
  for i := 0 to 3 do gFragments[i] := nil;
end;

function OnCurrentMap(form, control: Pointer): Boolean;
var panel, child: Pointer; n: LongInt;
begin
  Result := False;
  if (form = nil) or (control = nil) then Exit;
  panel := PPointer(PtrUInt(form) + MAP_CONTROLS)^;
  if (panel <> gMapPanel) or not GiValid(panel) then Exit;
  child := GiFirstChild(panel);
  n := 0;
  while GiValid(child) and (n < GI_MAX_SIBLINGS) do
  begin
    if child = control then begin Result := True; Exit; end;
    child := GiNextSibling(child);
    Inc(n);
  end;
end;

procedure FreeVisual(form: Pointer; var control: Pointer);
begin
  if OnCurrentMap(form, control) then TFnFree(Pointer(gFreeFn))(control);
  control := nil;
end;

procedure FreeAllVisuals(form: Pointer);
var i: LongInt;
begin
  FreeVisual(form, gWhole);
  FreeVisual(form, gOut);
  for i := 0 to 3 do FreeVisual(form, gFragments[i]);
end;

function NewMapAnimation(form: Pointer; const position: TPointI; const path: WideString): Pointer;
var
  panel, child: Pointer;
  existing: array of Pointer;
  count, i, scanned: LongInt;
  found: Boolean;
  worldPosition: TPointF;
begin
  Result := nil;
  panel := PPointer(PtrUInt(form) + MAP_CONTROLS)^;
  if not GiValid(panel) then Exit;
  { AddMapAnimation creates a child and SetDepthByName then moves it to its
    depth-sorted position. Save existing animation controls before the call. }
  count := 0;
  scanned := 0;
  child := GiFirstChild(panel);
  while GiValid(child) and (scanned < GI_MAX_SIBLINGS) do
  begin
    if GiUserValue(child) = 102 then
    begin
      SetLength(existing, count + 1);
      existing[count] := child;
      Inc(count);
    end;
    child := GiNextSibling(child);
    Inc(scanned);
  end;
  worldPosition.X := position.X;
  worldPosition.Y := position.Y;
  TFnMapAnim(Pointer(gMapAnimFn))(form, @worldPosition, Pointer(path), 0);
  scanned := 0;
  child := GiFirstChild(panel);
  while GiValid(child) and (scanned < GI_MAX_SIBLINGS) do
  begin
    if GiUserValue(child) = 102 then
    begin
      found := False;
      for i := 0 to count - 1 do
        if existing[i] = child then
        begin
          found := True;
          Break;
        end;
      if not found then
      begin
        Result := child;
        Exit;
      end;
    end;
    child := GiNextSibling(child);
    Inc(scanned);
  end;
  GeLogNum('KellerSpace', 'MAP_ANIM_NOT_FOUND', count, scanned);
end;

procedure HideGraphic(ship: Pointer);
var graphic: Pointer;
begin
  graphic := PPointer(PtrUInt(ship) + SHIP_GRAPHIC)^;
  if graphic = nil then Exit;
  gOriginalAlpha := PByte(PtrUInt(graphic) + $68)^; { TRuinsSE.Alpha }
  gHiddenGraphic := graphic;
  TFnSetAlpha(Pointer(gSetAlphaFn))(graphic, 0);
end;

procedure StartWholeAnimation(form, ship: Pointer);
var animation: Pointer; sequence: WideString;
begin
  gMapPanel := PPointer(PtrUInt(form) + MAP_CONTROLS)^;
  gCenter.X := Round(PSingle(PtrUInt(ship) + SHIP_POS_X)^);
  gCenter.Y := Round(PSingle(PtrUInt(ship) + SHIP_POS_Y)^);
  animation := NewMapAnimation(form, gCenter, 'Bm.Ruins.Keller');
  if animation = nil then
  begin
    GeLog('KellerSpace: whole-ship animation was not created');
    RestoreGraphic;
    ClearBreakup;
    Exit;
  end;
  gWhole := animation;
  sequence := '[20,0-99][20,0-99]'; { arcade's full-ship death sequence }
  TFnSetSequence(Pointer(gSetSequenceFn))(animation, Pointer(sequence));
  TFnStopPlayback(Pointer(gStopFn))(animation);
  TFnSetFrame(Pointer(gFrameFn))(animation, 0);
  HideGraphic(ship);
  gBreakupStart := GetTickCount;
  gLastWholeFrame := -1;
  gBreakupStage := 2;
  GeLog('KellerSpace: whole-ship breakup animation started');
end;

procedure StartFragments(form: Pointer);
const
  PATHS: array[0..3] of WideString =
    ('Bm.Ruins.Keller_P1', 'Bm.Ruins.Keller_P2',
     'Bm.Ruins.Keller_P3', 'Bm.Ruins.Keller_P4');
var i: LongInt;
begin
  FreeVisual(form, gWhole);
  for i := 0 to 3 do
  begin
    gFragments[i] := NewMapAnimation(form, gCenter, PATHS[i]);
    if gFragments[i] <> nil then
    begin
      TFnStopPlayback(Pointer(gStopFn))(gFragments[i]);
      TFnSetFrame(Pointer(gFrameFn))(gFragments[i], 0);
    end;
  end;
  for i := 0 to 3 do
    if gFragments[i] = nil then
    begin
      GeLog('KellerSpace: fragment animation was not created');
      FreeAllVisuals(form);
      RestoreGraphic;
      ClearBreakup;
      Exit;
    end;
  gBreakupStart := GetTickCount;
  gDialogShown := False;
  gKillIssued := False;
  gLastFragmentTick := -1;
  gBreakupStage := 3;
  GeLog('KellerSpace: four fragment animations started');
end;

procedure PositionFragments(tick: LongInt);
const
  DX: array[0..3] of LongInt = (0, -87, 87, -100);
  DY: array[0..3] of LongInt = (-100, 50, 50, 0);
var i, distance, frame: LongInt; p: TPointI;
begin
  if tick < 0 then tick := 0;
  if tick > TOTAL_TICKS then tick := TOTAL_TICKS;
  if tick < OUTWARD_TICKS then
  begin
    distance := (FRAGMENT_DISTANCE * tick) div OUTWARD_TICKS;
    frame := (50 * tick) div OUTWARD_TICKS;
  end
  else
  begin
    distance := (FRAGMENT_DISTANCE * (TOTAL_TICKS - tick)) div OUTWARD_TICKS;
    frame := 50 + (50 * (tick - OUTWARD_TICKS)) div OUTWARD_TICKS;
    if frame > 99 then frame := 99;
  end;
  for i := 0 to 3 do
    if gFragments[i] <> nil then
    begin
      p.X := gCenter.X + (DX[i] * distance) div 100;
      p.Y := gCenter.Y + (DY[i] * distance) div 100;
      TFnSetFrame(Pointer(gFrameFn))(gFragments[i], frame);
      TFnSetPosition(Pointer(gSetPositionFn))(gFragments[i], @p);
    end;
end;

procedure FinishKill(ship, player: Pointer);
begin
  if PByte(PtrUInt(ship) + SHIP_DESTROY_QUEUED)^ = 0 then
  begin
    PByte(PtrUInt(ship) + SHIP_DESTROY_QUEUED)^ := 1;
    Inc(PLongInt(PtrUInt(player) + PLAYER_BOSS_KILLS)^);
    GeLog('KellerSpace: scripted space kill queued after breakup');
  end;
end;

procedure OnSpaceFrame(form, unused: PtrUInt); cdecl;
var ship, player, galaxy, talkShipSlot, talkScriptedSlot, dialogIndexSlot: Pointer;
    binding, script, state: Pointer; dialogVariable: WideString;
    elapsed, pausedAt: LongWord;
    tick, turn, cancelReason: LongInt; talked: Boolean;
begin
  if (not gReady) or (gBreakupStage = 0) or (form = 0) then Exit;
  ship := KellerShip;
  player := PlayerShip;
  turn := CurrentTurn(galaxy);
  cancelReason := 0;
  if ship = nil then cancelReason := 1
  else if ship <> gBreakupShip then cancelReason := 2
  else if galaxy <> gBreakupGalaxy then cancelReason := 3
  else if player = nil then cancelReason := 4
  else if HullHp(player) < 1 then cancelReason := 5
  else if HullHp(ship) < 1 then cancelReason := 6
  else if PPointer(PtrUInt(ship) + SHIP_STAR)^ <>
          PPointer(PtrUInt(player) + SHIP_STAR)^ then cancelReason := 7
  else if not KellerSpace_Enabled then cancelReason := 8;
  if cancelReason <> 0 then
  begin
    GeLogNum('KellerSpace', 'CANCEL_STAGE_REASON', gBreakupStage, cancelReason);
    RestoreGraphic;
    FreeAllVisuals(Pointer(form));
    ClearBreakup;
    Exit;
  end;
  if gBreakupStage = 1 then
    if gLastWaitingMapMode <> PByte(form + MAP_MODE)^ then
    begin
      gLastWaitingMapMode := PByte(form + MAP_MODE)^;
      GeLogNum('KellerSpace', 'WAIT_MAP_MODE_TURN', gLastWaitingMapMode, turn);
    end;
  if PByte(form + MAP_MODE)^ <> 1 then Exit; { wait until the turn film ends }
  if gPending then Exit; { RunTalkDialogs reenters Space.Frame: keep the breakup frozen }
  try
    if gBreakupStage = 1 then StartWholeAnimation(Pointer(form), ship);
    if gBreakupStage = 1 then Exit; { no map animation could be created }
    if ((gBreakupStage = 2) and not OnCurrentMap(Pointer(form), gWhole)) or
       ((gBreakupStage = 3) and not OnCurrentMap(Pointer(form), gFragments[0])) then
    begin
      GeLogNum('KellerSpace', 'MISSING_MAP_ANIMATION_STAGE', gBreakupStage, turn);
      FreeAllVisuals(Pointer(form));
      RestoreGraphic;
      ClearBreakup;
      Exit;
    end;
    elapsed := GetTickCount - gBreakupStart;
    if gBreakupStage = 2 then
    begin
      if elapsed < WHOLE_MS then
      begin
        tick := elapsed div ARCADE_TICK_MS;
        if tick <> gLastWholeFrame then
        begin
          TFnSetFrame(Pointer(gFrameFn))(gWhole, tick);
          gLastWholeFrame := tick;
        end;
        Exit;
      end;
      StartFragments(Pointer(form));
      if gBreakupStage <> 3 then Exit;
      elapsed := 0;
    end;
    if gBreakupStage = 3 then
    begin
      tick := LongInt(elapsed div ARCADE_TICK_MS);
      if not gDialogShown and (tick > DIALOG_TICK) then
      begin
        tick := DIALOG_TICK;
        gBreakupStart := GetTickCount - DIALOG_TICK * ARCADE_TICK_MS;
      end;
      if gKillIssued and (tick > OUTWARD_TICKS) then
      begin
        GeLogNum('KellerSpace', 'FINISH_KILL_TICK', tick, turn);
        FreeAllVisuals(Pointer(form));
        FinishKill(ship, player);
        ClearBreakup;
        Exit;
      end;
      if not gKillIssued and (tick >= TOTAL_TICKS) then
      begin
        GeLogNum('KellerSpace', 'FINISH_ASSEMBLY_TICK', tick, turn);
        FreeAllVisuals(Pointer(form));
        RestoreGraphic;
        if PLongInt(PtrUInt(galaxy) + $124)^ <> 0 then
        begin
          gOut := NewMapAnimation(Pointer(form), gCenter, 'Bm.Ruins.Keller_Out');
          if gOut <> nil then
          begin
            HideGraphic(ship);
            TFnSetDuration(Pointer(gSetDurationFn))(gOut, 2160);
            gBreakupStart := GetTickCount;
            gBreakupStage := 4;
            Exit;
          end;
        end;
        ClearBreakup;
        Exit;
      end;
      if tick <> gLastFragmentTick then
      begin
        PositionFragments(tick);
        gLastFragmentTick := tick;
      end;
      if gDialogShown or (tick < DIALOG_TICK) then Exit;
      gDialogShown := True;
      pausedAt := GetTickCount;
      GeLogNum('KellerSpace', 'DIALOG_OPEN_TICK', tick, turn);
      gPending := True;
      gKillIssued := False;
      try
        { Space.Frame runs on the UI thread. OpenPlayerConversation waits for
          that thread, so use the same immediate path as SE_Dialog instead. }
        GeLogNum('KellerSpace', 'DIALOG_PLAYER_PTR_HP', LongInt(player), HullHp(player));
        GeLogNum('KellerSpace', 'DIALOG_SHIP_PTR_HP', LongInt(ship), HullHp(ship));
        { These symbols resolve pointer CELLS, not the dialogue variables. }
        talkShipSlot := PPointer(GeSym('Keller.TalkShip'))^;
        talkScriptedSlot := PPointer(GeSym('Keller.TalkScripted'))^;
        dialogIndexSlot := PPointer(GeSym('ScriptRuntime.ScriptDialogIndexPointer'))^;
        GeLogNum('KellerSpace', 'DIALOG_SLOTS_SHIP_SCRIPTED', LongInt(talkShipSlot), LongInt(talkScriptedSlot));
        GeLogNum('KellerSpace', 'DIALOG_SLOT_INDEX', LongInt(dialogIndexSlot), 0);
        if (PtrUInt(talkShipSlot) < $10000) or
           (PtrUInt(talkScriptedSlot) < $10000) or
           (PtrUInt(dialogIndexSlot) < $10000) then
          raise Exception.Create('invalid dialogue slots');
        binding := PPointer(PtrUInt(ship) + SHIP_SCRIPT_SHIP)^;
        if PtrUInt(binding) < $10000 then
          raise Exception.Create('Keller has no script binding');
        script := PPointer(PtrUInt(binding) + BINDING_SCRIPT)^;
        state := PPointer(PtrUInt(binding) + BINDING_STATE)^;
        if (PtrUInt(script) < $10000) or (PtrUInt(state) < $10000) then
          raise Exception.Create('Keller script state is unavailable');
        dialogVariable := PWideString(PtrUInt(state) + STATE_DIALOG_VARIABLE)^;
        if dialogVariable = '' then
          raise Exception.Create('Keller dialog variable is empty');
        { Arcade defeat publishes the Keller binding and selects its named
          dialog before opening the scripted talk screen. }
        PLongInt(dialogIndexSlot)^ := -1;
        TFnPublishShipContext(Pointer(GeSym('TScript.PublishShipContext')))(script, binding);
        TFnCallDialogByVariable(Pointer(GeSym('ScriptRuntime.TScript.CallDialogByVariable')))(script, dialogVariable);
        GeLogNum('KellerSpace', 'DIALOG_SELECTED_INDEX_NAME_LENGTH',
          PLongInt(dialogIndexSlot)^, Length(dialogVariable));
        if PLongInt(dialogIndexSlot)^ < 0 then
          raise Exception.Create('Keller dialogue was not selected');
        PPointer(talkShipSlot)^ := ship;
        PByte(talkScriptedSlot)^ := 1;
        GeLogNum('KellerSpace', 'DIALOG_UI_ENTER', gBreakupStage, turn);
        TFnRunTalk(Pointer(GeSym('TfStarMap.RunTalkDialogs')))(Pointer(form));
        talked := True;
        GeLogNum('KellerSpace', 'DIALOG_UI_RETURN', gBreakupStage, Ord(gKillIssued));
        GeLogNum('KellerSpace', 'DIALOG_RESULT_KILL', Ord(talked), Ord(gKillIssued));
        if talked then begin gPromptGalaxy := galaxy; gPromptTurn := turn; end;
      finally
        gPending := False;
        gBreakupStart := GetTickCount - (pausedAt - gBreakupStart);
      end;
      Exit;
    end;
    if (gBreakupStage = 4) and (elapsed >= 2160) then
    begin
      FreeAllVisuals(Pointer(form));
      RestoreGraphic;
      ClearBreakup;
    end;
  except
    on e: Exception do
    begin
    GeLog('KellerSpace: breakup or scripted conversation failed: ' + AnsiString(e.ClassName) + ': ' + AnsiString(e.Message));
    RestoreGraphic;
    FreeAllVisuals(Pointer(form));
    ClearBreakup;
    end;
  end;
end;

function HandlerPending(args: PPointer; n: LongInt; ctx: Pointer): LongInt; register;
begin
  if gPending then GeLogNum('KellerSpace', 'SCRIPT_DEFEAT_QUERY', n, Ord(KellerSpace_Enabled));
  SvSet(args[0], Ord(gPending and KellerSpace_Enabled));
  Result := LongInt(args[0]);
end;

function HandlerKill(args: PPointer; n: LongInt; ctx: Pointer): LongInt; register;
var ship, player: Pointer;
begin
  GeLogNum('KellerSpace', 'SCRIPT_KILL_CALL', n, Ord(gPending));
  SvSet(args[0], 0);
  if (n <> 0) or not gPending or gKillIssued or not KellerSpace_Enabled then
  begin Result := LongInt(args[0]); Exit; end;
  ship := KellerShip; player := PlayerShip;
  if (ship = nil) or (player = nil) or (HullHp(ship) < 1) or
     (PPointer(PtrUInt(ship) + SHIP_STAR)^ <> PPointer(PtrUInt(player) + SHIP_STAR)^) then
  begin Result := LongInt(args[0]); Exit; end;
  if PByte(PtrUInt(ship) + SHIP_DESTROY_QUEUED)^ = 0 then
  begin
    gKillIssued := True;
    SvSet(args[0], 1);
    GeLog('KellerSpace: scripted space kill requested');
  end;
  Result := LongInt(args[0]);
end;

function Registrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolKellerSpaceDefeat', @HandlerPending);
  RegisterScriptFn(registry, 'SolKellerSpaceKill', @HandlerKill);
  Result := 2;
end;

function HkDamage(ship, source: Pointer; damage: LongInt; hitRange: Single;
  damageColor: PCardinal; flags: LongInt): LongInt; register;
var player, galaxy, savedHit: Pointer; turn, gateMask, beforeHp, afterHp: LongInt;
    lethalHit, traceHit, playerOrigin: Boolean;
begin
  beforeHp := 0;
  playerOrigin := False;
  if (ship <> nil) and (ship = KellerShip) then
  begin
    beforeHp := HullHp(ship);
    playerOrigin := IsPlayerDamageSource(source, PlayerShip);
  end;
  savedHit := gLethalHitShip;
  gLethalHitShip := nil;
  Result := TFnDamage(gOrigDamage)(ship, source, damage, hitRange, damageColor, flags);
  lethalHit := gLethalHitShip = ship;
  gLethalHitShip := savedHit;
  if (ship <> nil) and (ship = KellerShip) then
  begin
    afterHp := HullHp(ship);
    turn := CurrentTurn(galaxy);
    Inc(gDamageTraceCount);
    traceHit := (gDamageTraceCount <= 48) or
      ((afterHp = 1) and (turn <> gLastOneHpTraceTurn));
    if traceHit then
    begin
      if afterHp = 1 then gLastOneHpTraceTurn := turn;
      player := PlayerShip;
      gateMask := Ord(KellerSpace_Enabled);
      if (player <> nil) and (HullHp(player) > 0) then gateMask := gateMask or 2;
      if (player <> nil) and
         (PPointer(PtrUInt(player) + SHIP_STAR)^ = PPointer(PtrUInt(ship) + SHIP_STAR)^) then
        gateMask := gateMask or 4;
      if damage > 0 then gateMask := gateMask or 8;
      if Result > 0 then gateMask := gateMask or 16;
      if PByte(PtrUInt(ship) + SHIP_DESTROY_QUEUED)^ = 0 then gateMask := gateMask or 32;
      if (galaxy = gPromptGalaxy) and (turn = gPromptTurn) then gateMask := gateMask or 64;
      if lethalHit then gateMask := gateMask or 128;
      if gPending then gateMask := gateMask or 256;
      if gBreakupStage = 0 then gateMask := gateMask or 512;
      if beforeHp > 1 then gateMask := gateMask or 1024;
      if playerOrigin then gateMask := gateMask or 2048;
      GeLogNum('KellerSpace', 'DAMAGE_HP_BEFORE_AFTER', beforeHp, afterHp);
      GeLogNum('KellerSpace', 'DAMAGE_INPUT_RESULT', damage, Result);
      GeLogNum('KellerSpace', 'DAMAGE_SOURCE_PLAYER', LongInt(source), Ord(playerOrigin));
      GeLogNum('KellerSpace', 'DAMAGE_GATE_MASK_STAGE', gateMask, gBreakupStage);
    end;
  end;
  if (ship = nil) or (ship <> KellerShip) or
     gPending or (gBreakupStage <> 0) or not KellerSpace_Enabled or
     not playerOrigin or
     (not lethalHit and not ((beforeHp > 1) and (Result > 0))) or
     (HullHp(ship) <> 1) or
     (PByte(PtrUInt(ship) + SHIP_DESTROY_QUEUED)^ <> 0) then Exit;
  player := PlayerShip;
  if (player = nil) or (HullHp(player) < 1) or
     (PPointer(PtrUInt(player) + SHIP_STAR)^ <> PPointer(PtrUInt(ship) + SHIP_STAR)^) then Exit;
  turn := CurrentTurn(galaxy);
  if (galaxy = gPromptGalaxy) and (turn = gPromptTurn) then Exit;
  gBreakupShip := ship;
  gBreakupGalaxy := galaxy;
  gBreakupStage := 1;
  GeLog('KellerSpace: one-hull defeat queued after turn film');
end;

function KellerSpace_SaveChoice(value: LongInt): Boolean;
var rootCell, saveFn, dirFn: PtrUInt; root: Pointer; dir: WideString;
begin
  Result := False;
  if not KellerSpace_Available then Exit;
  rootCell := GeSym('Cfg.UserSettingsRootCell');
  saveFn := GeSym('TBlockParEC.SaveTextFile');
  dirFn := GeSym('F_GetGameUserDirectory');
  if (rootCell = 0) or (saveFn = 0) or (dirFn = 0) then Exit;
  root := PPointer(PPointer(rootCell)^)^;
  if root = nil then Exit;
  if value <> 0 then value := 1;
  UserSetInt(KEY_USER, value);
  dir := '';
  TFnDir(Pointer(dirFn))(dir);
  if dir = '' then Exit;
  dir := dir + 'cfg.txt';
  TFnSave(Pointer(saveFn))(root, PWideChar(dir), True, False);
  Result := True;
end;

function KellerSpace_Install: Boolean;
begin
  Result := False;
  ScriptFns_AddRegistrar(@Registrar);
  if not GeSymsOk(['TShip.ApplyDamage','TfStarMap.RunTalkDialogs',
    'G_KellerShip','F_Player','F_TShip_GetHull','P_Galaxy',
    'F_IsClass','CR_TMissile',
    'TKling.KellerNextDayLogic','F_ShipChangeState','F_TShip_InNormalSpace',
    'SITE_KELLER_LETHAL_CLAMP',
    'Cfg.UserSettingsRootCell','TBlockParEC.SaveTextFile','F_GetGameUserDirectory',
    'Keller.TalkShip','Keller.TalkScripted','ScriptRuntime.ScriptDialogIndexPointer',
    'TScript.PublishShipContext','ScriptRuntime.TScript.CallDialogByVariable',
    'TfStarMap.AddMapAnimation','TRuinsSE.SetAlpha','TObjectGI.SetPosition',
    'TgaiGI.SetOneCycleDuration','TgaiGI.LoadFrameSequenceFromText',
    'TgaiGI.StopAutoPlayback','TgaiGI.SetSequenceFrame','TObject.Free']) then
  begin GeLog('KellerSpace: symbols missing; vanilla'); Exit; end;
  gKellerCell := GeSym('G_KellerShip');
  gMapAnimFn := GeSym('TfStarMap.AddMapAnimation');
  gSetAlphaFn := GeSym('TRuinsSE.SetAlpha');
  gSetPositionFn := GeSym('TObjectGI.SetPosition');
  gSetDurationFn := GeSym('TgaiGI.SetOneCycleDuration');
  gSetSequenceFn := GeSym('TgaiGI.LoadFrameSequenceFromText');
  gStopFn := GeSym('TgaiGI.StopAutoPlayback');
  gFrameFn := GeSym('TgaiGI.SetSequenceFrame');
  gFreeFn := GeSym('TObject.Free');
  gIsClassFn := GeSym('F_IsClass');
  gMissileClassCell := GeSym('CR_TMissile');
  Result := SolHookEntryAuto(Api, 'KellerSpace.Damage', GE_OWNER,
    GeSym('TShip.ApplyDamage'), '', @HkDamage, @gOrigDamage) = GH_OK;
  Result := (SolHookEntryAuto(Api, 'KellerSpace.KellerDay', GE_OWNER,
    GeSym('TKling.KellerNextDayLogic'), '', @HkKellerDay, @gOrigKellerDay) = GH_OK) and Result;
  Result := (SolHookSiteAuto(Api, 'KellerSpace.LethalClamp', GE_OWNER,
    GeSym('SITE_KELLER_LETHAL_CLAMP'), 'A1 FC 3A 81 00 3B 18 75 69',
    @HkLethalSite, @gOrigLethalSite) = GH_OK) and Result;
  Result := GeOn('Space.Frame', @OnSpaceFrame) and Result;
  gReady := Result;
end;
end.
