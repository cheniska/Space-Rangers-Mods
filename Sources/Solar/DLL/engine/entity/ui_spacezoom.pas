unit ui_spacezoom;
{ ============================================================================
  ui_spacezoom -- mouse-wheel zoom of the in-system space view (TfStarMap).
  Ported from src\galaxy_gen\SpaceZoom.pas onto SolHook + the symbol table, then split by responsibility:

    entity\ui_spacezoom   this unit: Lang config, patch installation, per-frame setup, wheel, pass dispatch
    spacezoom\sz_view     screen <-> zoomed coordinates (mouse, cursor, edge scrolling, minimap rectangle)
    spacezoom\sz_soft     software back-end (scratch buffer)        spacezoom\sz_hw   hardware back-end (D3D9)
    spacezoom\sz_state    shared state, world/HUD classification of the live tree
    common\sz_logic       pure rules (layer table, pass plan, zoom arithmetic; host-tested)
    common\gi_tree        TObjectGI tree layout and walking

  The engine has no scale anywhere in its object tree: every world sprite is blitted 1:1 relative to the scrolling
  map panel (TfStarMap.MapControls == the TPanelGI named "MainPanel", form+0x1F4). This unit adds a zoom factor about
  the centre of that panel WITHOUT touching the HUD:

   * wheel (no Shift)  : zoom in/out, snaps at 100 %  (Shift+wheel = vanilla follow-mode cycling)
   * Home              : back to the default scale (key configurable)

  LAYERS and PARALLAX. The world is drawn in passes (sz_logic.TSzPlan): every named layer of the Lang layer table
  with Percent < 100 is its own pass at zoom 1 + (z - 1) * Percent / 100, then the world at the full zoom, then the
  HUD unscaled. The backdrop PICTURE (drawn by StarField.DrawBackground before the bracket) never zooms.

  Lang (all optional; nothing is on unless Enable = 1):
     SpaceZoom.Enable / Min / Max / Step / ResetKey / Diag
     SpaceZoom.Layer.<i>.Name / .Exact / .Percent      i = 0.. ; absent -> the built-in table (sz_logic)

  The feature is OFF unless Lang `SpaceZoom.Enable` = 1; only the two TfStarMap VMT slots (DrawFrame,
  ProcessMouseWheel) are patched at load, the rest at the first frame after the config is readable (the Lang config
  is not loaded while plugins initialize, and the D3D device does not exist yet). Every patch site is verified
  against the vanilla value first (fail-closed).

  Lang `DLLSettings.NextDay.RenderProfile`: 0 off, 1 frame totals, 2 frame totals plus all
  DrawFrame Stage=0..17 intervals. Level 3 also counts TRotateImage5GI.Draw calls,
  clipped bounds and repeated/overlapping clips for each sprite within a frame.
  Level 4 times the alpha blit and rotation build call sites inside that draw.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

function UiSpaceZoom_Install: Boolean;
function UiSpaceZoom_DrawFrameInstalled: Boolean;

{ test builds only (SolEngine_Test_* export): run the first-frame patch step without a Lang config }
function UiSpaceZoom_TestInstallRest: Boolean;
function UiSpaceZoom_TestInstallStages: Boolean;
function UiSpaceZoom_TestInstallSprite: Boolean;
function UiSpaceZoom_TestInstallInner: Boolean;

implementation

uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang, gi_tree, sz_logic, sz_state, sz_view, sz_soft, sz_hw,
     nd_config, nd_profile, render_alpha, route_waypoints, space_split;

type
  TFnWheel = procedure(Self: Pointer; Ks: LongWord; Pt: PPoint; Delta: LongInt); register;
  TFnSpriteDraw = procedure(Self: Pointer; Clip: PRect); register;

var
  gCfgRoot: Pointer = nil;         { Lang root the config was read from: a reloaded Lang re-reads every setting }
  gPatched: Boolean = False;       { SzInstallPatches done once; on/off afterwards only flips gCfg }
  gSymsOk: Boolean = False;
  gKeyPrev: Boolean = False;
  gOrigWheel: Pointer = nil;
  gOrigDrawFrame: Pointer = nil;
  gOrigClose: Pointer = nil;
  gReleaseScratchPending: Boolean = False;
  gEvSpaceFrame: LongInt = -1;

const
  RP_OFF_MODE = $D8; { TfStarMap.Mode: fStarMap.pas, 0 inactive / 1 orders / 2 playback }
  RP_REPORT_FRAMES = 256;
  RP_STAGE_COUNT = 18; { fStarMap.pas DrawFrame Stage=0..17 }
  RP_SPRITE_SLOTS = 2048;
  RP_SPRITE_RECTS = 8;

type
  TRpBucket = record
    Count, Slow16, Slow33: LongInt;
    SumUs, DrawSumUs, CpuSumUs, MaxUs: Int64;
  end;
  TRpSpriteBucket = record
    Calls, Sprites, RepeatCalls, SameRectCalls, OverlapCalls, LostRects: Int64;
    ClipPixels, PairOverlapPixels: Int64;
  end;
  TRpSpriteSlot = record
    Stamp: LongWord;
    Obj: Pointer;
    N: LongInt;
    Rects: array[0..RP_SPRITE_RECTS - 1] of TRect;
  end;
  TRpSpriteTable = array[0..RP_SPRITE_SLOTS - 1] of TRpSpriteSlot;
  PRpSpriteTable = ^TRpSpriteTable;
  TRpInnerStat = record
    Calls, Ticks, MaxTicks: Int64;
  end;

var
  gRpOn: Boolean = False;
  gRpLevel: LongInt = 0;
  gRpFreq: Int64 = 0;
  gRpFrames: LongInt = 0;
  gRpBucket: array[0..3] of TRpBucket; { mode: orders/playback x renderer: software/hardware }
  gRpStageSum: array[0..3, 0..RP_STAGE_COUNT - 1] of Int64;
  gRpStageSlowSum: array[0..3, 0..RP_STAGE_COUNT - 1] of Int64;
  gRpStageMax: array[0..3, 0..RP_STAGE_COUNT - 1] of Int64;
  gRpStageCount: array[0..3, 0..RP_STAGE_COUNT - 1] of LongInt;
  gRpStageFrame: array[0..RP_STAGE_COUNT - 1] of Int64;
  gRpStageOrig: array[1..RP_STAGE_COUNT - 1] of Pointer;
  gRpStagesTried: Boolean = False;
  gRpStagesInstalled: Boolean = False;
  gRpStageActive: Boolean = False;
  gRpStageBucket, gRpStageLast: LongInt;
  gRpStageT0: Int64;
  gRpSpriteOrig: Pointer = nil;
  gRpSpriteTried: Boolean = False;
  gRpSpriteInstalled: Boolean = False;
  gRpSpriteStamp: LongWord = 0;
  gRpSpriteSlots: PRpSpriteTable = nil;
  gRpSpriteBucket: array[0..3] of TRpSpriteBucket;
  gRpInnerTried: Boolean = False;
  gRpInnerInstalled: Boolean = False;
  gRpInnerOrig: array[0..3] of Pointer;
  gRpInnerStart: array[0..1] of Int64;
  gRpInnerFrame: array[0..1] of TRpInnerStat;
  gRpInnerBucket, gRpInnerSlowBucket: array[0..3, 0..1] of TRpInnerStat;

const
  RP_STAGE_NAME: array[0..RP_STAGE_COUNT - 1] of AnsiString = (
    'setup', 'minimap', 'redraw1', 'bounds', 'invalidate', 'restore_pixels',
    'restore_lines', 'erase', 'background', 'prepare', 'queued_rects',
    'begin_present', 'finish_queued', 'commit', 'reset_lines',
    'reset_pixels', 'end_present', 'redraw2');

procedure RpStageMark(stage: LongInt);
var t, delta: Int64;
begin
  if not gRpStageActive then Exit;
  QueryPerformanceCounter(t);
  if (t >= gRpStageT0) and (gRpStageLast >= 0) and (gRpStageLast < RP_STAGE_COUNT) then
  begin
    delta := t - gRpStageT0;
    Inc(gRpStageSum[gRpStageBucket, gRpStageLast], delta);
    Inc(gRpStageFrame[gRpStageLast], delta);
    if delta > gRpStageMax[gRpStageBucket, gRpStageLast] then
      gRpStageMax[gRpStageBucket, gRpStageLast] := delta;
    Inc(gRpStageCount[gRpStageBucket, gRpStageLast]);
  end;
  gRpStageT0 := t;
  gRpStageLast := stage;
end;

procedure RpInnerBegin(kind: LongInt);
begin
  if not gRpStageActive or not gRpInnerInstalled or (gRpLevel < 4) then Exit;
  QueryPerformanceCounter(gRpInnerStart[kind]);
end;

procedure RpInnerEnd(kind: LongInt);
var t, delta: Int64;
begin
  if not gRpStageActive or not gRpInnerInstalled or (gRpLevel < 4) or
     (gRpInnerStart[kind] = 0) then Exit;
  QueryPerformanceCounter(t);
  delta := t - gRpInnerStart[kind];
  gRpInnerStart[kind] := 0;
  if delta < 0 then Exit;
  Inc(gRpInnerFrame[kind].Calls);
  Inc(gRpInnerFrame[kind].Ticks, delta);
  if delta > gRpInnerFrame[kind].MaxTicks then gRpInnerFrame[kind].MaxTicks := delta;
end;

procedure RpStageBegin(bucket: LongInt);
begin
  gRpStageActive := gRpOn and gRpStagesInstalled;
  if not gRpStageActive then Exit;
  if gRpSpriteInstalled and (gRpSpriteSlots <> nil) and (gRpLevel >= 3) then
  begin
    Inc(gRpSpriteStamp);
    if gRpSpriteStamp = 0 then
    begin
      FillChar(gRpSpriteSlots^, SizeOf(TRpSpriteTable), 0);
      gRpSpriteStamp := 1;
    end;
  end;
  gRpStageBucket := bucket;
  gRpStageLast := 0;
  FillChar(gRpStageFrame, SizeOf(gRpStageFrame), 0);
  FillChar(gRpInnerFrame, SizeOf(gRpInnerFrame), 0);
  FillChar(gRpInnerStart, SizeOf(gRpInnerStart), 0);
  QueryPerformanceCounter(gRpStageT0);
end;

{ The sprite's clip is passed by reference in EDX (Delphi register ABI). Count
  only calls during the original DrawFrame; forward the untouched arguments. }
procedure HkRpSpriteDraw(Self: Pointer; Clip: PRect); register;
var r, old: TRect; slot: ^TRpSpriteSlot; b: ^TRpSpriteBucket;
    idx, probe, j, leftEdge, topEdge, rightEdge, bottomEdge: LongInt;
    overlap: Boolean;
begin
  if gRpStageActive and gRpSpriteInstalled and (gRpSpriteSlots <> nil) and (gRpLevel >= 3) and
     (Self <> nil) and (Clip <> nil) then
  begin
    b := @gRpSpriteBucket[gRpStageBucket];
    Inc(b^.Calls);
    r := Clip^;
    old := GiHitBounds(Self)^;
    if old.Left > r.Left then r.Left := old.Left;
    if old.Top > r.Top then r.Top := old.Top;
    if old.Right < r.Right then r.Right := old.Right;
    if old.Bottom < r.Bottom then r.Bottom := old.Bottom;
    if (r.Right > r.Left) and (r.Bottom > r.Top) then
    begin
      Inc(b^.ClipPixels, Int64(r.Right - r.Left) * (r.Bottom - r.Top));
      idx := (PtrUInt(Self) shr 4) and (RP_SPRITE_SLOTS - 1);
      slot := nil;
      for probe := 0 to RP_SPRITE_SLOTS - 1 do
      begin
        if (gRpSpriteSlots^[idx].Stamp <> gRpSpriteStamp) or
           (gRpSpriteSlots^[idx].Obj = Self) then
        begin
          slot := @gRpSpriteSlots^[idx];
          Break;
        end;
        idx := (idx + 1) and (RP_SPRITE_SLOTS - 1);
      end;
      if slot = nil then Inc(b^.LostRects)
      else if slot^.Stamp <> gRpSpriteStamp then
      begin
        slot^.Stamp := gRpSpriteStamp;
        slot^.Obj := Self;
        slot^.N := 1;
        slot^.Rects[0] := r;
        Inc(b^.Sprites);
      end
      else
      begin
        Inc(b^.RepeatCalls);
        overlap := False;
        for j := 0 to slot^.N - 1 do
        begin
          old := slot^.Rects[j];
          if (old.Left = r.Left) and (old.Top = r.Top) and
             (old.Right = r.Right) and (old.Bottom = r.Bottom) then
            Inc(b^.SameRectCalls);
          leftEdge := old.Left; if r.Left > leftEdge then leftEdge := r.Left;
          topEdge := old.Top; if r.Top > topEdge then topEdge := r.Top;
          rightEdge := old.Right; if r.Right < rightEdge then rightEdge := r.Right;
          bottomEdge := old.Bottom; if r.Bottom < bottomEdge then bottomEdge := r.Bottom;
          if (rightEdge > leftEdge) and (bottomEdge > topEdge) then
          begin
            overlap := True;
            Inc(b^.PairOverlapPixels, Int64(rightEdge - leftEdge) * (bottomEdge - topEdge));
          end;
        end;
        if overlap then Inc(b^.OverlapCalls);
        if slot^.N < RP_SPRITE_RECTS then
        begin
          slot^.Rects[slot^.N] := r;
          Inc(slot^.N);
        end
        else Inc(b^.LostRects);
      end;
    end;
  end;
  TFnSpriteDraw(gRpSpriteOrig)(Self, Clip);
end;

procedure RpInstallSprite;
var site: PtrUInt;
begin
  gRpSpriteTried := True;
  site := GeSym('TRotateImage5GI.Draw');
  if site = 0 then
  begin GeLog('RENDER_SPRITE unavailable: symbol missing'); Exit; end;
  gRpSpriteInstalled := SolHookEntryAuto(Api, 'SpaceZoom.RenderSpriteDraw', GE_OWNER,
    site, '', @HkRpSpriteDraw, @gRpSpriteOrig) = GH_OK;
  if gRpSpriteInstalled then GeLog('RENDER_SPRITE installed: TRotateImage5GI.Draw')
  else GeLog('RENDER_SPRITE unavailable: hook failed');
end;

function UiSpaceZoom_TestInstallSprite: Boolean;
begin
  if not gRpSpriteTried then RpInstallSprite;
  Result := gRpSpriteInstalled;
end;

{ Build-specific call/return sites inside TRotateImage5GI.Draw. The SolHook
  trampolines execute the displaced call/instruction; these markers leave all
  registers and EFLAGS unchanged. 0=alpha begin, 1=alpha end,
  2=rotation begin, 3=rotation end. }
procedure HkRpInnerAlphaBegin; assembler; nostackframe;
asm
  pushfd
  pushad
  xor eax, eax
  call RpInnerBegin
  popad
  popfd
  jmp dword ptr [gRpInnerOrig + 0]
end;

procedure HkRpInnerAlphaEnd; assembler; nostackframe;
asm
  pushfd
  pushad
  xor eax, eax
  call RpInnerEnd
  popad
  popfd
  jmp dword ptr [gRpInnerOrig + 4]
end;

procedure HkRpInnerRotateBegin; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 1
  call RpInnerBegin
  popad
  popfd
  jmp dword ptr [gRpInnerOrig + 8]
end;

procedure HkRpInnerRotateEnd; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 1
  call RpInnerEnd
  popad
  popfd
  jmp dword ptr [gRpInnerOrig + 12]
end;

procedure RpInstallInner;
const
  Names: array[0..3] of AnsiString = (
    'TRotateImage5GI.AlphaCall', 'TRotateImage5GI.AlphaReturn',
    'TRotateImage5GI.RotateCall', 'TRotateImage5GI.RotateReturn');
  Patterns: array[0..3] of AnsiString = (
    'E8 ?? ?? ?? ??', '33 C0 5A 59 59',
    'E8 ?? ?? ?? ??', '8B 45 FC 80 B8 39 01 00 00 FF');
var i: LongInt; sites: array[0..3] of PtrUInt; hooks: array[0..3] of Pointer;
    ok: Boolean;
begin
  gRpInnerTried := True;
  for i := 0 to 3 do
  begin
    sites[i] := GeSym(Names[i]);
    if sites[i] = 0 then
    begin GeLog('RENDER_INNER unavailable: call-site symbol missing'); Exit; end;
  end;
  hooks[0] := @HkRpInnerAlphaBegin; hooks[1] := @HkRpInnerAlphaEnd;
  hooks[2] := @HkRpInnerRotateBegin; hooks[3] := @HkRpInnerRotateEnd;
  ok := True;
  for i := 0 to 3 do
    if SolHookSiteAuto(Api, 'SpaceZoom.RenderInner' + IntToStr(i), GE_OWNER,
        sites[i], Patterns[i], hooks[i], @gRpInnerOrig[i]) <> GH_OK then ok := False;
  gRpInnerInstalled := ok;
  if ok then GeLog('RENDER_INNER installed: alpha and rotation call timers')
  else GeLog('RENDER_INNER unavailable: call-site hook failed');
end;

function UiSpaceZoom_TestInstallInner: Boolean;
begin
  if not gRpInnerTried then RpInstallInner;
  Result := gRpInnerInstalled;
end;

procedure RpStageFinish;
begin
  RpStageMark(RP_STAGE_COUNT);
  gRpStageActive := False;
end;

{ Each site is the existing `Stage := N` instruction in the current build's
  TfStarMap.DrawFrame. The wrapper preserves all registers and flags, then
  resumes the displaced original instruction through SolHook's trampoline. }
procedure HkRpStage1; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 1
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 0]
end;

procedure HkRpStage2; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 2
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 4]
end;

procedure HkRpStage3; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 3
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 8]
end;

procedure HkRpStage4; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 4
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 12]
end;

procedure HkRpStage5; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 5
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 16]
end;

procedure HkRpStage6; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 6
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 20]
end;

procedure HkRpStage7; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 7
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 24]
end;

procedure HkRpStage8; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 8
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 28]
end;

procedure HkRpStage9; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 9
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 32]
end;

procedure HkRpStage10; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 10
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 36]
end;

procedure HkRpStage11; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 11
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 40]
end;

procedure HkRpStage12; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 12
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 44]
end;

procedure HkRpStage13; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 13
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 48]
end;

procedure HkRpStage14; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 14
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 52]
end;

procedure HkRpStage15; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 15
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 56]
end;

procedure HkRpStage16; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 16
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 60]
end;

procedure HkRpStage17; assembler; nostackframe;
asm
  pushfd
  pushad
  mov eax, 17
  call RpStageMark
  popad
  popfd
  jmp dword ptr [gRpStageOrig + 64]
end;

procedure RpInstallStages;
var i: LongInt; site: PtrUInt; ok: Boolean; name, pat: AnsiString;
    hooks: array[1..RP_STAGE_COUNT - 1] of Pointer;
begin
  gRpStagesTried := True;
  for i := 1 to RP_STAGE_COUNT - 1 do
    if GeSym('TfStarMap.DrawFrame.Stage' + IntToStr(i)) = 0 then
    begin GeLog('RENDER_PHASE unavailable: stage symbols missing'); Exit; end;
  hooks[1] := @HkRpStage1; hooks[2] := @HkRpStage2; hooks[3] := @HkRpStage3;
  hooks[4] := @HkRpStage4; hooks[5] := @HkRpStage5; hooks[6] := @HkRpStage6;
  hooks[7] := @HkRpStage7; hooks[8] := @HkRpStage8; hooks[9] := @HkRpStage9;
  hooks[10] := @HkRpStage10; hooks[11] := @HkRpStage11; hooks[12] := @HkRpStage12;
  hooks[13] := @HkRpStage13; hooks[14] := @HkRpStage14; hooks[15] := @HkRpStage15;
  hooks[16] := @HkRpStage16; hooks[17] := @HkRpStage17;
  ok := True;
  for i := 1 to RP_STAGE_COUNT - 1 do
  begin
    name := 'TfStarMap.DrawFrame.Stage' + IntToStr(i);
    site := GeSym(name);
    pat := 'C7 45 FC ' + IntToHex(i, 2) + ' 00 00 00';
    if SolHookSiteAuto(Api, 'SpaceZoom.RenderStage' + IntToStr(i), GE_OWNER,
        site, pat, hooks[i], @gRpStageOrig[i]) <> GH_OK then ok := False;
  end;
  gRpStagesInstalled := ok;
  if ok then GeLog('RENDER_PHASE installed: 17 stage markers')
  else GeLog('RENDER_PHASE unavailable: stage hook failed');
end;

function UiSpaceZoom_TestInstallStages: Boolean;
begin
  if not gRpStagesTried then RpInstallStages;
  Result := gRpStagesInstalled;
end;

procedure RpReport;
var i, j: LongInt; tag, line: AnsiString;
begin
  for i := 0 to 3 do
    if gRpBucket[i].Count <> 0 then
    begin
      if (i and 2) <> 0 then tag := 'playback' else tag := 'orders';
      if (i and 1) <> 0 then tag := tag + '/hw' else tag := tag + '/soft';
      GeLog('RENDER_FRAME ' + tag + ' n=' + IntToStr(gRpBucket[i].Count) +
        ' avg_us=' + IntToStr(gRpBucket[i].SumUs div gRpBucket[i].Count) +
        ' draw_avg_us=' + IntToStr(gRpBucket[i].DrawSumUs div gRpBucket[i].Count) +
        ' cpu_avg_us=' + IntToStr(gRpBucket[i].CpuSumUs div gRpBucket[i].Count) +
        ' max_us=' + IntToStr(gRpBucket[i].MaxUs) +
        ' over16ms=' + IntToStr(gRpBucket[i].Slow16) +
        ' over33ms=' + IntToStr(gRpBucket[i].Slow33));
      if gRpStagesInstalled and (gRpLevel >= 2) then
      begin
        line := 'RENDER_PHASE ' + tag + ' n=' + IntToStr(gRpBucket[i].Count);
        for j := 0 to RP_STAGE_COUNT - 1 do
          if gRpStageCount[i,j] <> 0 then
            line := line + ' ' + RP_STAGE_NAME[j] + '=' +
              IntToStr((gRpStageSum[i,j] * 1000000) div gRpFreq div gRpBucket[i].Count) +
              '/' + IntToStr((gRpStageMax[i,j] * 1000000) div gRpFreq) +
              '/' + IntToStr(gRpStageCount[i,j]);
        GeLog(line); { mean us per frame / max us / execution count }
        if gRpBucket[i].Slow16 <> 0 then
        begin
          line := 'RENDER_PHASE_SLOW ' + tag + ' n=' + IntToStr(gRpBucket[i].Slow16);
          for j := 0 to RP_STAGE_COUNT - 1 do
            if gRpStageSlowSum[i,j] <> 0 then
              line := line + ' ' + RP_STAGE_NAME[j] + '=' +
                IntToStr((gRpStageSlowSum[i,j] * 1000000) div gRpFreq div gRpBucket[i].Slow16);
          GeLog(line); { mean contribution on frames slower than 16.667 ms }
        end;
      end;
      if gRpSpriteInstalled and (gRpLevel >= 3) then
        with gRpSpriteBucket[i] do
          GeLog('RENDER_SPRITE ' + tag + ' n=' + IntToStr(gRpBucket[i].Count) +
            ' calls=' + IntToStr(Calls) + ' sprites=' + IntToStr(Sprites) +
            ' repeats=' + IntToStr(RepeatCalls) + ' same_rect_pairs=' + IntToStr(SameRectCalls) +
            ' overlap_calls=' + IntToStr(OverlapCalls) +
            ' clip_px=' + IntToStr(ClipPixels) +
            ' pair_overlap_px=' + IntToStr(PairOverlapPixels) +
            ' lost_rects=' + IntToStr(LostRects));
      if gRpInnerInstalled and (gRpLevel >= 4) then
      begin
        line := 'RENDER_INNER ' + tag + ' n=' + IntToStr(gRpBucket[i].Count);
        for j := 0 to 1 do
        begin
          if j = 0 then line := line + ' alpha=' else line := line + ' rotate=';
          with gRpInnerBucket[i,j] do
            line := line + IntToStr(Calls) + '/' +
              IntToStr((Ticks * 1000000) div gRpFreq) + '/' +
              IntToStr((MaxTicks * 1000000) div gRpFreq);
        end;
        GeLog(line); { calls / sum us / max single call us }
        if gRpBucket[i].Slow16 > 0 then
        begin
          line := 'RENDER_INNER_SLOW ' + tag + ' n=' + IntToStr(gRpBucket[i].Slow16);
          for j := 0 to 1 do
          begin
            if j = 0 then line := line + ' alpha=' else line := line + ' rotate=';
            with gRpInnerSlowBucket[i,j] do
              line := line + IntToStr(Calls) + '/' +
                IntToStr((Ticks * 1000000) div gRpFreq) + '/' +
                IntToStr((MaxTicks * 1000000) div gRpFreq);
          end;
          GeLog(line);
        end;
      end;
    end;
  FillChar(gRpBucket, SizeOf(gRpBucket), 0);
  FillChar(gRpStageSum, SizeOf(gRpStageSum), 0);
  FillChar(gRpStageSlowSum, SizeOf(gRpStageSlowSum), 0);
  FillChar(gRpStageMax, SizeOf(gRpStageMax), 0);
  FillChar(gRpStageCount, SizeOf(gRpStageCount), 0);
  FillChar(gRpSpriteBucket, SizeOf(gRpSpriteBucket), 0);
  FillChar(gRpInnerBucket, SizeOf(gRpInnerBucket), 0);
  FillChar(gRpInnerSlowBucket, SizeOf(gRpInnerSlowBucket), 0);
  line := RenderAlpha_Report;
  if line <> '' then GeLog(line);
  gRpFrames := 0;
end;

function RpCpu100ns: Int64;
var createTime, exitTime, kernelTime, userTime: TFileTime;
begin
  Result := 0;
  if not GetThreadTimes(GetCurrentThread, createTime, exitTime, kernelTime, userTime) then Exit;
  Result := (Int64(kernelTime.dwHighDateTime) shl 32) + kernelTime.dwLowDateTime +
            (Int64(userTime.dwHighDateTime) shl 32) + userTime.dwLowDateTime;
end;

procedure RpRecord(t0, drawTicks, cpu0: Int64; bucket: LongInt);
var t1, us: Int64; j: LongInt;
begin
  Inc(gRpBucket[bucket].CpuSumUs, (RpCpu100ns - cpu0) div 10);
  QueryPerformanceCounter(t1);
  if (t1 < t0) or (gRpFreq <= 0) then Exit;
  us := ((t1 - t0) * 1000000) div gRpFreq;
  Inc(gRpBucket[bucket].Count);
  Inc(gRpBucket[bucket].SumUs, us);
  Inc(gRpBucket[bucket].DrawSumUs, (drawTicks * 1000000) div gRpFreq);
  if us > gRpBucket[bucket].MaxUs then gRpBucket[bucket].MaxUs := us;
  if us > 16667 then
  begin
    Inc(gRpBucket[bucket].Slow16);
    if gRpStagesInstalled and (gRpLevel >= 2) then
      for j := 0 to RP_STAGE_COUNT - 1 do
        Inc(gRpStageSlowSum[bucket,j], gRpStageFrame[j]);
  end;
  if us > 33333 then Inc(gRpBucket[bucket].Slow33);
  if gRpInnerInstalled and (gRpLevel >= 4) then
    for j := 0 to 1 do
    begin
      Inc(gRpInnerBucket[bucket,j].Calls, gRpInnerFrame[j].Calls);
      Inc(gRpInnerBucket[bucket,j].Ticks, gRpInnerFrame[j].Ticks);
      if gRpInnerFrame[j].MaxTicks > gRpInnerBucket[bucket,j].MaxTicks then
        gRpInnerBucket[bucket,j].MaxTicks := gRpInnerFrame[j].MaxTicks;
      if us > 16667 then
      begin
        Inc(gRpInnerSlowBucket[bucket,j].Calls, gRpInnerFrame[j].Calls);
        Inc(gRpInnerSlowBucket[bucket,j].Ticks, gRpInnerFrame[j].Ticks);
        if gRpInnerFrame[j].MaxTicks > gRpInnerSlowBucket[bucket,j].MaxTicks then
          gRpInnerSlowBucket[bucket,j].MaxTicks := gRpInnerFrame[j].MaxTicks;
      end;
    end;
  Inc(gRpFrames);
  if gRpFrames >= RP_REPORT_FRAMES then RpReport;
end;

{ ---------------------------------------------------------------- pass dispatch }

procedure HkDUR(Self: Pointer; Clip: PRectT); register;
var ml, list, node: Pointer;
begin
  { A frozen screen (MessageBox, the cheat input, the game menu ...) repaints its update rects OUTSIDE TfStarMap.DrawFrame: the
    vanilla DrawUpdateRects of the map panel would draw the UNZOOMED world there, next to the zoomed picture that is still on the
    screen (two planets).  While zoomed the world is only painted by the zoomed frame; the rects stay for the next frame. }
  if (Self = gMapCtl) and gActive and (not gInFrame) and (not gCtx) then Exit;
  if (Self = gMapCtl) and gActive and gInFrame and (not gCtx) then
  begin
    ml := PPointer(PtrUInt(Self) + GI_OFS_MLOOP)^;
    list := nil; node := nil;
    if GiValid(ml) then list := PPointer(PtrUInt(ml) + SM_OFF_UPDATERECTS)^;
    if GiValid(list) then node := PPointer(PtrUInt(list) + 4)^;
    if GiValid(node) then
    begin
      if gHw then SzHwDraw(Self, Clip, node) else SzSoftDraw(Self, Clip, node);
      Exit;
    end;
  end;
  TFnRect(gOrigDUR)(Self, Clip);
end;

{ ---------------------------------------------------------------- patches }

type
  TPanelHook = record
    nm: AnsiString;       { TPanelGI.<nm> and TPanelGI.<nm>.slot in the symbol table }
    hook: Pointer;
    orig: PPointer;
    slot, fn: PtrUInt;
  end;

var
  gPanel: array[0..10] of TPanelHook;

procedure FillPanelTable;
  procedure Put(i: Integer; const nm: AnsiString; hk: Pointer; orig: PPointer);
  begin
    gPanel[i].nm := nm; gPanel[i].hook := hk; gPanel[i].orig := orig;
    gPanel[i].slot := GeSym('TPanelGI.' + nm + '.slot');
    gPanel[i].fn := GeSym('TPanelGI.' + nm);
  end;
begin
  Put(0, 'ProcessMouseMove', @HkMove, @gOrigMove);
  Put(1, 'ProcessLeftDown', @HkLDown, @gOrigLDown);
  Put(2, 'ProcessLeftUp', @HkLUp, @gOrigLUp);
  Put(3, 'ProcessRightDown', @HkRDown, @gOrigRDown);
  Put(4, 'ProcessRightUp', @HkRUp, @gOrigRUp);
  Put(5, 'ProcessLeftDblClick', @HkLDbl, @gOrigLDbl);
  Put(6, 'ProcessRightDblClick', @HkRDbl, @gOrigRDbl);
  Put(7, 'Erase', @HkErase, @gOrigErase);
  Put(8, 'Prepare', @HkPrep, @gOrigPrep);
  Put(9, 'DrawUpdateRects', @HkDUR, @gOrigDUR);
  Put(10, 'Commit', @HkCommit, @gOrigCommit);
end;

{ the first-frame patch step: everything except the two TfStarMap slots. All-or-nothing checks first. }
function SzInstallPatches: Boolean;
var i: Integer; ok: Boolean;
begin
  Result := False;
  if not gSymsOk then Exit;

  { vanilla verification of the TPanelGI VMT slots before any write }
  for i := 0 to High(gPanel) do
    if PtrUInt(PPointer(gPanel[i].slot)^) <> gPanel[i].fn then
    begin GeLogNum('SpaceZoom', 'SPZ_VMT_PANEL', i, 0); Exit; end;

  if not SzViewInstall then Exit;

  if gHw then
  begin
    if not SzHwInit then begin GeLogNum('SpaceZoom', 'SPZ_HW_FAIL', 0, 0); Exit; end;
  end
  else
    SzSoftInstall;

  ok := True;
  for i := 0 to High(gPanel) do
    ok := (SolHookPtr(Api, 'SpaceZoom.TPanelGI.' + gPanel[i].nm, GE_OWNER, gPanel[i].slot, gPanel[i].fn,
                      gPanel[i].hook, gPanel[i].orig) = GH_OK) and ok;
  if not ok then begin GeLogNum('SpaceZoom', 'SPZ_PANEL_PATCH_FAIL', 0, 0); Exit; end;
  Result := True;
end;

function UiSpaceZoom_TestInstallRest: Boolean;
begin
  gHw := False;
  SzLayersDefault(gLayers);
  Result := SzInstallPatches;
end;

{ ---------------------------------------------------------------- config }

{ the layer table: Lang SpaceZoom.Layer.<i>.* when present, else the built-in one }
procedure SzLoadLayers;
var i: LongInt; prefix: WideString; p: Pointer;
begin
  gLayers.n := 0;
  for i := 0 to SZ_MAX_LAYERS - 1 do
  begin
    prefix := 'SpaceZoom.Layer.' + GeIntToWS(i) + '.';
    p := LangGetStr(prefix + 'Name');
    if p = nil then Break;
    if not SzLayersAdd(gLayers, WideString(PWideChar(p)), LangGetInt(prefix + 'Exact', 0) <> 0,
                       LangGetInt(prefix + 'Percent', 100)) then
      GeLogNum('SpaceZoom', 'SPZ_LAYER_SKIP', i, 0);
  end;
  if gLayers.n = 0 then SzLayersDefault(gLayers);
  GeLogNum('SpaceZoom', 'SPZ_LAYERS', gLayers.n, 0);
end;

procedure SzLoadConfig;
var v: LongInt; was: Boolean;
begin
  was := gCfg = 1;
  gCfg := -1; gCfgRoot := LangRoot;
  { Independent of SpaceZoom.Enable: the existing DrawFrame hook owns this timer. }
  gRpLevel := LangGetInt('DLLSettings.NextDay.RenderProfile', 0);
  RenderAlpha_LoadConfig;
  if gRpLevel > 4 then gRpLevel := 4;
  gRpOn := (gRpLevel > 0) and (gRpFreq > 0);
  if (gRpLevel >= 2) and (not gRpStagesTried) then RpInstallStages;
  if (gRpLevel >= 3) and (not gRpSpriteTried) then RpInstallSprite;
  if gRpSpriteInstalled and (gRpLevel >= 3) then
  begin
    if gRpSpriteSlots = nil then
      gRpSpriteSlots := HeapAlloc(GetProcessHeap, HEAP_ZERO_MEMORY, SizeOf(TRpSpriteTable));
  end
  else if (gRpSpriteSlots <> nil) and not gInFrame then
  begin
    HeapFree(GetProcessHeap, 0, gRpSpriteSlots);
    gRpSpriteSlots := nil;
  end;
  if (gRpLevel >= 4) and (not gRpInnerTried) then RpInstallInner;
  FillChar(gRpBucket, SizeOf(gRpBucket), 0);
  FillChar(gRpSpriteBucket, SizeOf(gRpSpriteBucket), 0);
  FillChar(gRpInnerBucket, SizeOf(gRpInnerBucket), 0);
  FillChar(gRpInnerSlowBucket, SizeOf(gRpInnerSlowBucket), 0);
  gRpFrames := 0;
  if was then
  begin
    SzSoftReleaseScratch;
    SzHwReleaseScratch;
    gZoom := 1.0; gActive := False; gMiniDirty := True; SzSetFullFrame;
  end;
  if LangGetInt('SpaceZoom.Enable', 0) <= 0 then begin GeLogNum('SpaceZoom', 'SPZ_OFF', 0, 0); Exit; end;
  gMin := SzClamp(LangGetInt('SpaceZoom.Min', 40), 10, 100) / 100.0;
  gMax := SzClamp(LangGetInt('SpaceZoom.Max', 300), 100, 800) / 100.0;
  gStep := 1.0 + SzClamp(LangGetInt('SpaceZoom.Step', 12), 2, 50) / 100.0;
  v := LangGetInt('SpaceZoom.ResetKey', VK_HOME);
  if (v > 0) and (v < 255) then gResetVk := v;
  gDiag := LangGetInt('SpaceZoom.Diag', 0) <> 0;
  SzLoadLayers;
  gHw := SzHardware;

  if (not gPatched) and (not SzInstallPatches) then Exit;
  gPatched := True;

  gCfg := 1;
  GeLogNum('SpaceZoom', 'SPZ_ON', Round(gMin * 100), Round(gMax * 100));
  GeLogNum('SpaceZoom', 'SPZ_MODE', Ord(gHw), 0);
end;

{ ---------------------------------------------------------------- frame and wheel }

{ per-frame: key poll, geometry, plan, forced full redraw }
procedure HkSpaceClose(Self: Pointer); register;
begin
  SpaceSplit_OnClose(Self);
  try
    TFnSelf(gOrigClose)(Self);
  finally
    if Self = gForm then
    begin
      if gInFrame then gReleaseScratchPending := True
      else
      begin
        SzSoftReleaseScratch;
        SzHwReleaseScratch;
      end;
    end;
  end;
end;

procedure DoDrawFrame(Self: Pointer; measure: Boolean; var drawTicks: Int64; var SplitPreview: Boolean);
var k, fg: Boolean; rw, rh: LongInt; was: Boolean; cell: Pointer; hw: HWND; r0, r1: Int64;
begin
  SolEventRaiseIfAny(Api, gEvSpaceFrame, PtrUInt(Self), 0);
  SplitPreview := SpaceSplit_BeforeDraw(Self);
  if (gCfg = 0) or (LangRoot <> gCfgRoot) then SzLoadConfig;
  was := gWasActive;
  if gCfg = 1 then
  begin
    gForm := Self;
    gFrameTick := GetTickCount;
    gMapCtl := PPointer(PtrUInt(Self) + SM_OFF_MAPCTL)^;
    if not GiValid(gMapCtl) then gMapCtl := nil;

    { the reset key counts only while the game window has the focus }
    fg := False;
    cell := PPointer(gCellHwnd)^;
    if GiValid(cell) then
    begin
      hw := HWND(PPointer(cell)^);
      fg := (hw <> 0) and (GetForegroundWindow = hw);
    end;
    if fg then
    begin
      k := (GetAsyncKeyState(gResetVk) and $8000) <> 0;
      if k and (not gKeyPrev) then begin gZoom := 1.0; gMiniDirty := True; GeLogNum('SpaceZoom', 'SPZ_RESET', 0, 0); end;
      gKeyPrev := k;
    end
    else gKeyPrev := False;

    if gMiniDirty then begin gMiniDirty := False; SzRefreshMinimap; end;
    gZoomF := gZoom;
    gActive := (gMapCtl <> nil) and (Abs(gZoomF - 1.0) > 0.0005);
    if gActive then
    begin
      gR := GiHitBounds(gMapCtl)^;
      rw := gR.Right - gR.Left; rh := gR.Bottom - gR.Top;
      if (rw < 64) or (rh < 64) then gActive := False
      else
      begin
        gCx := gR.Left + rw div 2; gCy := gR.Top + rh div 2;
        SzBuildPlan(gLayers, gZoomF, gPlan);
        SzPassGeometry(gZoomF);
        if (not gHw) and (not SzSoftPrepare) then
        begin
          gActive := False;
          GeLogNum('SpaceZoom', 'SPZ_NOSCRATCH', 0, 0);
          gZoom := 1.0;
        end;
      end;
    end;
    if not gActive and was then
    begin
      SzSoftReleaseScratch;
      SzHwReleaseScratch;
    end;
    if gActive or was then SzSetFullFrame;
    gSkipRestore := Ord((gActive or was) and (not gHw));
    gWasActive := gActive;
    gInFrame := True;
    try
      if measure then QueryPerformanceCounter(r0);
      if measure then RpStageBegin(gRpStageBucket);
      try
        TFnSelf(gOrigDrawFrame)(Self);
      finally
        if measure then RpStageFinish;
        if measure then begin QueryPerformanceCounter(r1); drawTicks := r1 - r0; end;
      end;
    finally
      gInFrame := False;
      if gReleaseScratchPending then
      begin
        gReleaseScratchPending := False;
        SzSoftReleaseScratch;
        SzHwReleaseScratch;
      end;
    end;
    Exit;
  end;
  if measure then QueryPerformanceCounter(r0);
  if measure then RpStageBegin(gRpStageBucket);
  try
    TFnSelf(gOrigDrawFrame)(Self);
  finally
    if measure then RpStageFinish;
    if measure then begin QueryPerformanceCounter(r1); drawTicks := r1 - r0; end;
  end;
end;

procedure HkDrawFrame(Self: Pointer); register;
var t0, drawTicks, cpu0: Int64; bucket: LongInt; measure, SplitPreview: Boolean;
begin
  RouteWaypoints_OnFrame(Self);
  if gSampOn and (gSampTarget = 1) and (gSampTid = 0) then SamplerStart;
  measure := gRpOn;
  drawTicks := 0;
  if measure then
  begin
    bucket := 0;
    if PByte(PtrUInt(Self) + RP_OFF_MODE)^ = 2 then bucket := 2;
    if SzHardware then Inc(bucket);
    gRpStageBucket := bucket;
    QueryPerformanceCounter(t0);
    cpu0 := RpCpu100ns;
  end;
  SplitPreview := False;
  try
    DoDrawFrame(Self, measure, drawTicks, SplitPreview);
  finally
    if SplitPreview then SpaceSplit_AfterDraw;
    if measure and gRpOn then RpRecord(t0, drawTicks, cpu0, bucket);
  end;
end;

{ wheel over the space view: zoom (Shift+wheel = vanilla follow-mode cycling) }
procedure HkWheel(Self: Pointer; Ks: LongWord; Pt: PPoint; Delta: LongInt); register;
var nz: Double;
begin
  if (gCfg = 0) or (LangRoot <> gCfgRoot) then SzLoadConfig;
  if (gCfg = 1) and (Delta <> 0) and ((Ks and MK_SHIFT) = 0) then
  begin
    nz := SzNextZoom(gZoom, gStep, Delta, gMin, gMax);
    if Abs(nz - gZoom) > 0.0001 then
    begin
      gZoom := nz;
      GeLogNum('SpaceZoom', 'SPZ_WHEEL', Delta, Round(nz * 100));
      SzRefreshMinimap;
    end;
    Exit;
  end;
  TFnWheel(gOrigWheel)(Self, Ks, Pt, Delta);
end;

{ ---------------------------------------------------------------- install }

function UiSpaceZoom_DrawFrameInstalled: Boolean;
begin
  Result := gOrigDrawFrame <> nil;
end;

function UiSpaceZoom_Install: Boolean;
var slotDF, fnDF, slotW, fnW: PtrUInt;
begin
  Result := False;
  { resolve everything the feature will need, now: a missing symbol disables the whole feature }
  gSymsOk := GeSymsOk([
    'TfStarMap.DrawFrame.slot', 'TfStarMap.DrawFrame', 'TfStarMap.ProcessMouseWheel.slot',
    'TfStarMap.ProcessMouseWheel', 'TfStarMap.IsMapPointBlocked', 'TMessageLoopGI.GetCursorPoint',
    'TfStarMap.ScrollMap', 'Gfx.ScrollInteriorRectCell',
    'TfStarMap.DrawFrame.CallRestorePixels', 'TfStarMap.DrawFrame.CallRestoreLines',
    'TMessageLoopGI.RestoreSavedPixels16', 'TMessageLoopGI.RestoreSavedLines',
    'TObjectGI.UpdateAbsolutePosition', 'TObjectGI.UpdateSubtreeHitBounds', 'TObjectGI.IsOccludedAtPoint',
    'Gfx.ScreenRenderBuffer', 'Gfx.HardwareRenderingEnabledCell', 'Gfx.FullFrameRedrawCell',
    'Gfx.D3DDeviceCell', 'Gfx.HwndCell', 'Gfx.GameScreenWidthCell', 'Gfx.GameScreenHeightCell',
    'TPanelGI.ProcessMouseMove.slot', 'TPanelGI.ProcessMouseMove', 'TPanelGI.ProcessLeftDown.slot',
    'TPanelGI.ProcessLeftDown', 'TPanelGI.ProcessLeftUp.slot', 'TPanelGI.ProcessLeftUp',
    'TPanelGI.ProcessRightDown.slot', 'TPanelGI.ProcessRightDown', 'TPanelGI.ProcessRightUp.slot',
    'TPanelGI.ProcessRightUp', 'TPanelGI.ProcessLeftDblClick.slot', 'TPanelGI.ProcessLeftDblClick',
    'TPanelGI.ProcessRightDblClick.slot', 'TPanelGI.ProcessRightDblClick', 'TPanelGI.Erase.slot',
    'TPanelGI.Erase', 'TPanelGI.Prepare.slot', 'TPanelGI.Prepare', 'TPanelGI.DrawUpdateRects.slot',
    'TPanelGI.DrawUpdateRects', 'TPanelGI.Commit.slot', 'TPanelGI.Commit']);
  if not gSymsOk then begin GeLog('SpaceZoom: symbols missing -> vanilla space view'); Exit; end;

  gAddrScreenBuf := GeSym('Gfx.ScreenRenderBuffer');
  gCellHw := GeSym('Gfx.HardwareRenderingEnabledCell');
  gCellFullFrame := GeSym('Gfx.FullFrameRedrawCell');
  gCellDevice := GeSym('Gfx.D3DDeviceCell');
  gCellHwnd := GeSym('Gfx.HwndCell');
  gCellScrW := GeSym('Gfx.GameScreenWidthCell');
  gCellScrH := GeSym('Gfx.GameScreenHeightCell');
  QueryPerformanceFrequency(gRpFreq);
  gFnUpdateAbs := GeSym('TObjectGI.UpdateAbsolutePosition');
  gFnUpdateHit := GeSym('TObjectGI.UpdateSubtreeHitBounds');
  SzViewResolve;
  SzLayersDefault(gLayers);
  FillPanelTable;

  slotDF := GeSym('TfStarMap.DrawFrame.slot');   fnDF := GeSym('TfStarMap.DrawFrame');
  gEvSpaceFrame := SolEventId(Api, 'Space.Frame');
  slotW := GeSym('TfStarMap.ProcessMouseWheel.slot'); fnW := GeSym('TfStarMap.ProcessMouseWheel');
  if (PtrUInt(PPointer(slotDF)^) <> fnDF) or (PtrUInt(PPointer(slotW)^) <> fnW) then
  begin GeLog('SpaceZoom: a TfStarMap VMT slot is not vanilla -> not installed'); Exit; end;

  if SolHookPtr(Api, 'SpaceZoom.TfStarMap.DrawFrame', GE_OWNER, slotDF, fnDF, @HkDrawFrame, @gOrigDrawFrame) <> GH_OK then Exit;
  if (gOrigClose = nil) and GeSymsOk(['TfStarMap.OnClose', 'TfStarMap.OnClose.slot']) then
    if SolHookPtr(Api, 'SpaceZoom.TfStarMap.OnClose', GE_OWNER, GeSym('TfStarMap.OnClose.slot'),
        GeSym('TfStarMap.OnClose'), @HkSpaceClose, @gOrigClose) <> GH_OK then
      GeLog('SpaceZoom: cannot install close-time scratch cleanup');
  if SolHookPtr(Api, 'SpaceZoom.TfStarMap.ProcessMouseWheel', GE_OWNER, slotW, fnW, @HkWheel, @gOrigWheel) <> GH_OK then Exit;
  GeLogNum('SpaceZoom', 'SPZ_INSTALL', 1, 0);
  Result := True;
end;

end.
