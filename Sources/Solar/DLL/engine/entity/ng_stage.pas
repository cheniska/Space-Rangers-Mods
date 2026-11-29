unit ng_stage;
{ ============================================================================
  ng_stage -- the new-game THREAD: stage readout and the start event.

  TThreadCreateNewGame_Execute_inner keeps its progress in the stack local `Stage` ([ebp-34h] in the 2026-10-06 O+ build,
  [ebp-5Ch] before; 0..19, the Pascal source's "Stage := N" labels). One hook at the top of the routine records its
  ebp; the UI side then reads that slot (NgStage_Text). A second hook (just before NewGameGenerationStage := 8)
  clears it so a finished thread's dead stack is never touched.
  The loop counters of the stages that show one (5, 13, 15) are NOT in the frame in the O+ build (esi = index, edi =
  iterations left): three tiny hooks on the loops' back-edges publish them (esi + edi is the loop's total).

  The top-of-thread hook is also the START EVENT: subscribers (galaxy_custom: apply the custom numbers before
  the engine reads the star count / map size) are called on the new-game thread, registers preserved.

  Hooks are SolHook relocating detours (the displaced instructions run in SolHook's trampoline).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

{ "the new-game thread has started" is the SolHook event EV_NEWGAME_THREAD (called ON that thread, before the engine reads
  the star count / map size): subscribe with GeOn }

{ the current stage line for the screen ('' when no new game is being generated) }
function NgStage_Text: WideString;

{ the current stage number 0..19, -1 when no new game is being generated }
function NgStage_Index: LongInt;

{ The stage frame is live until generation publishes its final stage. }
function NgStage_Frame: PtrUInt;

function NgStage_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, progress_text, galaxy_arms;

const
  NG_STAGE_OFF = $34;     { [ebp-34h] (2026-10-06 O+; was [ebp-5Ch]) }
  NG_STAGE_MAX = 19;

var
  gNGFrame: PtrUInt = 0;
  gStgTpl: array[0..NG_STAGE_MAX] of WideString;
  gStgTplOk: array[0..NG_STAGE_MAX] of Boolean;
  gStgTplRoot: Pointer = nil;
  gEvStart: LongInt = -1;      { SolHook event Game.NewGameThread }
  gOrigSet: Pointer = nil;     { SolHook trampoline: displaced `mov [ebp-34h],eax ; xor edx,edx` + jump back }
  gOrigClear: Pointer = nil;   { SolHook trampoline: displaced `mov eax,[NewGameGenerationStage cell]` + jump back }
  { loop counters published by the back-edge hooks: stage they belong to + the raw esi / edi of the last back-edge }
  gLoopStage: LongInt = -1;
  gLoopEsi: LongInt = 0;
  gLoopEdi: LongInt = 0;
  gArmDomGuardDone: LongInt = 0;
  gOrigLoop5, gOrigLoop13, gOrigLoop15: Pointer;

{ English fallbacks; Lang key GalProgress.St<N> overrides (%1 = current, %2 = total for the stages that
  have a counter) }
function NGStageDefault(st: LongInt): WideString;
begin
  case st of
    0:  Result := 'Preparing';
    1:  Result := 'Creating the galaxy';
    2, 3, 4: Result := 'System backgrounds';
    5:  Result := 'Systems and planets %1/%2';
    6:  Result := 'Tech level, star distances';
    7:  Result := 'Creating the player';
    8:  Result := 'Wealth statistics';
    9:  Result := 'Dominators: first ships';
    10: Result := 'Dominator territory';
    11: Result := 'Pirate territory';
    12: Result := 'Quests and sector tiers';
    13: Result := 'Populating planets %1/%2';
    14: Result := 'Stations and bases';
    15: Result := 'Rangers development %1/%2';
    16: Result := 'Start handlers';
    17: Result := 'Simulation';
    18: Result := 'Player ship';
    19: Result := 'Starting equipment';
  else Result := '';
  end;
end;

function NGStageTemplate(st: LongInt): WideString;
var p: Pointer;
begin
  if gStgTplRoot <> LangRoot then            { Lang reloaded: the templates are re-read }
  begin
    gStgTplRoot := LangRoot;
    FillChar(gStgTplOk, SizeOf(gStgTplOk), 0);
  end;
  if not gStgTplOk[st] then
  begin
    gStgTpl[st] := NGStageDefault(st);
    p := LangGetStr('GalProgress.St' + GeIntToWS(st));
    if p <> nil then gStgTpl[st] := WideString(PWideChar(p));
    gStgTplOk[st] := True;
  end;
  Result := gStgTpl[st];
end;

function NgStage_Frame: PtrUInt;
begin Result := gNGFrame; end;

function NgStage_Index: LongInt;
var fr: PtrUInt;
begin
  Result := -1;
  fr := gNGFrame;
  if fr = 0 then Exit;
  if IsBadReadPtr(Pointer(fr - NG_STAGE_OFF), 4) then Exit;
  Result := PLongInt(fr - NG_STAGE_OFF)^;
  if (Result < 0) or (Result > NG_STAGE_MAX) then Result := -1;
end;

{ the template without its counter ("... %1/%2" -> "..."): used while a counter stage has not published a value yet }
function WithoutCounter(const t: WideString): WideString;
var i, n: LongInt;
begin
  Result := '';
  n := Length(t); i := 1;
  while i <= n do
  begin
    if (i + 4 <= n) and (t[i] = '%') and (t[i + 1] = '1') and (t[i + 2] = '/') and (t[i + 3] = '%') and (t[i + 4] = '2') then
    begin
      Inc(i, 5);
      while (Length(Result) > 0) and (Result[Length(Result)] = ' ') do SetLength(Result, Length(Result) - 1);
    end
    else begin Result := Result + t[i]; Inc(i); end;
  end;
end;

function NgStage_Text: WideString;
var fr: PtrUInt; st, cur, tot, es, ed: LongInt;
begin
  Result := '';
  fr := gNGFrame;
  if fr = 0 then Exit;
  if IsBadReadPtr(Pointer(fr - NG_STAGE_OFF), 4) then Exit;
  st := PLongInt(fr - NG_STAGE_OFF)^;
  if (st < 0) or (st > NG_STAGE_MAX) then Exit;
  cur := 0; tot := 0;
  if gLoopStage = st then
  begin
    es := gLoopEsi; ed := gLoopEdi;
    if (st = 5) or (st = 13) then begin cur := es + 1; tot := es + ed; end      { 0-based loops: esi = index of the finished pass }
    else if st = 15 then begin cur := es; tot := es + ed - 1; end;               { 1-based loop }
    if (tot <= 0) or (tot > 100000) or (cur < 0) or (cur > tot) then begin cur := 0; tot := 0; end;
  end;
  if tot > 0 then Result := GenFormat(NGStageTemplate(st), [cur, tot])
  else Result := GenFormat(WithoutCounter(NGStageTemplate(st)), [0, 0]);
end;

procedure RunStartHandlers; register;
begin
  gArmDomGuardDone := 0;
  SolEventRaiseIfAny(Api, gEvStart, 0, 0);
end;

procedure RunArmDomGuard; register;
begin
  if gArmDomGuardDone <> 0 then Exit;
  gArmDomGuardDone := 1;
  ArmsExcludeInitialDominators;
end;

{ top of Execute_inner: registers are preserved around our work, then the displaced instructions run }
procedure NGFrameSetHook; assembler; nostackframe;
asm
  mov  dword ptr [gNGFrame], ebp
  pushfd
  pushad
  call RunStartHandlers
  popad
  popfd
  jmp  dword ptr [gOrigSet]
end;

{ back-edges of the outer loops of the stages with a counter: publish esi / edi, then the displaced `inc esi; dec edi; jnz` runs }
procedure NGLoop5Hook; assembler; nostackframe;
asm
  mov  dword ptr [gLoopStage], 5
  mov  dword ptr [gLoopEsi], esi
  mov  dword ptr [gLoopEdi], edi
  jmp  dword ptr [gOrigLoop5]
end;

procedure NGLoop13Hook; assembler; nostackframe;
asm
  mov  dword ptr [gLoopStage], 13
  mov  dword ptr [gLoopEsi], esi
  mov  dword ptr [gLoopEdi], edi
  pushfd
  pushad
  call RunArmDomGuard
  popad
  popfd
  jmp  dword ptr [gOrigLoop13]
end;

procedure NGLoop15Hook; assembler; nostackframe;
asm
  mov  dword ptr [gLoopStage], 15
  mov  dword ptr [gLoopEsi], esi
  mov  dword ptr [gLoopEdi], edi
  jmp  dword ptr [gOrigLoop15]
end;

{ just before NewGameGenerationStage := 8 }
procedure NGFrameClearHook; assembler; nostackframe;
asm
  mov  dword ptr [gNGFrame], 0
  jmp  dword ptr [gOrigClear]
end;

function NgStage_Install: Boolean;
const
  { what the hooks rely on (?? = an absolute address / not pinned): the stage slot of this build, the cell load }
  SetPattern   = '89 45 CC';             { mov [ebp-34h],eax }
  ClearPattern = 'A1 ?? ?? ?? ??';       { mov eax,[NewGameGenerationStage cell] }
  LoopPattern  = '46 4F 0F 85';          { inc esi; dec edi; jnz rel32 }
  LoopPattern15 = '46 4F 75';            { inc esi; dec edi; jnz rel8 }
var aSet, aClear, a5, a13, a15: PtrUInt;
begin
  Result := False;
  gEvStart := SolEventId(Api, EV_NEWGAME_THREAD);
  aSet := GeSym('NG_SET_ADDR');
  aClear := GeSym('NG_CLEAR_ADDR');
  if (aSet = 0) or (aClear = 0) then begin GeLog('ng_stage: symbols missing -> no stage readout'); Exit; end;
  Result := (SolHookSiteAuto(Api, 'NewGame.StageSet', GE_OWNER, aSet, SetPattern,
                             @NGFrameSetHook, @gOrigSet) = GH_OK)
        and (SolHookSiteAuto(Api, 'NewGame.StageClear', GE_OWNER, aClear, ClearPattern,
                             @NGFrameClearHook, @gOrigClear) = GH_OK);
  { the counters are optional: a missing site only means "Systems and planets" without the n/m }
  a5 := GeSym('NG_LOOP_STAGE5_ADDR'); a13 := GeSym('NG_LOOP_STAGE13_ADDR'); a15 := GeSym('NG_LOOP_STAGE15_ADDR');
  if Result and (a5 <> 0) then
    SolHookSiteAuto(Api, 'NewGame.LoopStage5', GE_OWNER, a5, LoopPattern, @NGLoop5Hook, @gOrigLoop5);
  if Result and (a13 <> 0) then
    SolHookSiteAuto(Api, 'NewGame.LoopStage13', GE_OWNER, a13, LoopPattern, @NGLoop13Hook, @gOrigLoop13);
  if Result and (a15 <> 0) then
    SolHookSiteAuto(Api, 'NewGame.LoopStage15', GE_OWNER, a15, LoopPattern15, @NGLoop15Hook, @gOrigLoop15);
end;

end.
