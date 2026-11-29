unit intro_console;
{ ============================================================================
  intro_console -- the generation CONSOLE on the Introduction screen (a log of the generator phases + a bar).
  Pure output: it only turns the generator's progress record (gen_progress.GP) and the new-game stage
  (ng_stage) into text for ML labels; it computes nothing about the generation itself.

  Labels (all optional, declared in the mod's Main under ML.Introduction.Panel; positions/sizes/fonts are
  whatever Main says -- edit them there):
    SimLog0      the new-game stage line (always current, also after the console is cleared). Optional: without
                 it the stage text goes into the journal (a line per stage, refreshed in place)
    SimLog1..N   the journal. N = the highest consecutive label: SimLog<N> is the LIVE line (the current event, refreshed in
                 place, never scrolls), SimLog1..N-1 are the WINDOW onto the history above it (bottom-aligned: a fresh
                 console fills from the bottom up). A new line starts when the phase / arm / try / pass changes
    SimProgress  an ASCII bar [####------] (arm-aware: arm 2 of 3 = 33..66 %)
  No label found, or Lang DLLSettings.Console.Journal absent / 0 = the console is off (the labels stay empty).
  The SimTurns counter is independent and uses DLLSettings.Galaxy.SimCounter.

  HISTORY + WHEEL.  The journal is one tape (console_logic: up to 4096 lines; the oldest are dropped on overflow). With Lang
  DLLSettings.Console.Wheel = 1 the mouse wheel on the Introduction screen scrolls the window through the whole tape, one line
  per notch (up = older); scrolling past the newest line returns to the live view. New lines never move a scrolled view.
  The wheel hook chains to the vanilla handler (TfIntroduction.ProcessMouseWheel slot, VMT+0x2C).

  Life cycle: the generation runs -> the journal grows; the generator finishes (GP.Phase = 0 AND the new-game
  stage has moved past "Creating the galaxy") -> the journal freezes with a "Done" line and the bar plays a
  right-to-left marquee that leaves a fixed block per cycle; when the bar is full the journal and the bar are
  cleared (SimLog0 stays). A new generation (GP.Phase <> 0 again) resets everything.

  Lang (GalProgress.*, optional, English defaults): Done, Sim, Generated, BarArm (%1 arm, %2 arms), BarFill, BarEmpty.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

{ one UI frame. Returns True when at least one console label exists (the console owns the generator text). }
function IntroConsole_Frame(root: Pointer): Boolean;

{ the wheel hook on TfIntroduction (inert unless Lang DLLSettings.Console.Wheel = 1) }
function IntroConsole_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, gg_calls, gen_progress, progress_text,
     ng_stage, simstart, console_logic;

const
  LOG_MAX   = 8;                 { SimLog0 .. SimLog8: up to 8 journal labels }
  BAR_WIDTH = 25;
  { the font is proportional: the two bar glyphs must have the same width, or the bar grows while it fills.
    Digits are tabular in the game fonts; Lang GalProgress.BarFill / BarEmpty override them (one char each) }
  BAR_FILL_DEF  = '8';
  BAR_EMPTY_DEF = '0';

  { share of one arm's bar per phase }
  PH1_MAX = 30;                  { sectors: 0..30 }
  PH2_MIN = 30; PH2_MAX = 80;    { stars: 30..80 }
  PH3_VAL = 80;                  { checking }
  PH5_VAL = 90;                  { merging }
  STAGE_PAST_GENERATION = 2;     { new-game stage 1 = "Creating the galaxy" }
  STAGE_FREEZE = 18;             { stage 17 = simulation: the journal lives until it is over }

  FORM_ROOT_OFF = 28;            { TMessageLoopGI.RootUiObject (+0x1C) }
  KEY_WHEEL = 'DLLSettings.Console.Wheel';
  KEY_JOURNAL = 'DLLSettings.Console.Journal';

type
  TFnSetText = procedure(el, wstr: Pointer); register;
  TFnWheel = procedure(Self: Pointer; Ks: LongWord; Pt: PPoint; Delta: LongInt); register;

  TSnap = record
    Phase, Arm, Arms, Try_, Pass, Idx, Tot, SeedRound, SecIdx, SecTot: LongInt;
  end;

var
  gFnSetText: PtrUInt = 0;
  gSymsTried: Boolean = False;
  gLog: PLogChannel = nil;

  gStage: WideString = '';                         { the text currently on SimLog0 }
  gLbl: array[0..LOG_MAX] of Pointer;
  gLast: LongInt = 0;                              { index of the live label (highest consecutive SimLogN); 0 = no journal }
  gT: TTape;
  gBar: Pointer = nil;
  gRoot: Pointer = nil;
  gResolved: Boolean = False;
  gTxtLangRoot: Pointer = nil;
  gAny: Boolean = False;
  gWheelOn: Boolean = False;
  gJournalOn: Boolean = False;     { Lang DLLSettings.Console.Journal: the console is shown at all }

  gTxtDone, gTxtBarArm, gTxtGenerated, gTxtSim: WideString;
  gBarFill, gBarEmpty: WideChar;
  gStgIdx: LongInt = -1;           { new-game stage seen last (journal line per finished stage) }
  gStgLast: WideString = '';
  gStgOnTail: Boolean = False;     { no SimLog0 label: the current stage is the live line of the journal }
  gSumDone: Boolean = False;       { the 'galaxy generated' summary line was written }

  gLastKey, gLastText: WideString;
  gLastPct: LongInt = -1;
  gDirty: Boolean = False;
  gSawGen: Boolean = False;
  gGenSeen: Boolean = False;       { the generator phases were seen on screen (the bar belongs to them) }
  gFrozen: Boolean = False;
  gCleared: Boolean = False;
  gMarqLevel: LongInt = 0;
  gMarqCursor: LongInt = 0;

  gOrigWheel: Pointer = nil;

procedure SetText(el: Pointer; const s: WideString);
begin
  if (el <> nil) and (gFnSetText <> 0) then TFnSetText(Pointer(gFnSetText))(el, Pointer(s));
end;

procedure Snap(out s: TSnap);
begin
  s.Phase := GP.Phase; s.Arm := GP.Arm; s.Arms := GP.Arms; s.Try_ := GP.Try_; s.Pass := GP.Pass;
  s.Idx := GP.Idx; s.Tot := GP.Tot; s.SeedRound := GP.SeedRound; s.SecIdx := GP.SecIdx; s.SecTot := GP.SecTot;
end;

{ a new journal line starts when any of these changes (the text itself changes every star / sector) }
function EventKey(const s: TSnap): WideString;
begin
  Result := GeIntToWS(s.Phase) + ':' + GeIntToWS(s.Arm) + ':' + GeIntToWS(s.Try_) + ':'
          + GeIntToWS(s.Pass) + ':' + GeIntToWS(s.SeedRound);
end;

function ArmPercent(const s: TSnap): LongInt;
begin
  case s.Phase of
    1: if s.SecTot > 0 then Result := s.SecIdx * PH1_MAX div s.SecTot else Result := 0;
    2: if s.Tot > 0 then Result := PH2_MIN + s.Idx * (PH2_MAX - PH2_MIN) div s.Tot else Result := PH2_MIN;
    3: Result := PH3_VAL;
    5: Result := PH5_VAL;
  else Result := 0;                { 4 grow / 6 reseed restart the arm }
  end;
  if Result < 0 then Result := 0;
  if Result > 100 then Result := 100;
end;

function TotalPercent(const s: TSnap): LongInt;
begin
  Result := ArmPercent(s);
  if s.Arms > 1 then Result := ((s.Arm - 1) * 100 + Result) div s.Arms;
  if Result < 0 then Result := 0;
  if Result > 100 then Result := 100;
end;

function BarText(filled, cursor: LongInt): WideString;
var i: LongInt;
begin
  Result := '[';
  for i := 0 to BAR_WIDTH - 1 do
    if (i < filled) or (i = cursor) then Result := Result + gBarFill else Result := Result + gBarEmpty;
  Result := Result + ']';
end;

function ProgressBar(const s: TSnap; pct: LongInt): WideString;
begin
  Result := BarText((pct * BAR_WIDTH + 50) div 100, -1);
  if s.Arms > 1 then
    Result := GenFormat(gTxtBarArm, [s.Arm, s.Arms]) + '  ' + Result;
end;

{ a new live line; the previous one becomes history }
procedure PushLine(const s: WideString);
begin
  TapePush(gT, s);
  gStgOnTail := False;
  gDirty := True;
end;

{ the live line refreshed in place }
procedure SetLive(const s: WideString);
begin
  TapeSetLast(gT, s);
  gDirty := True;
end;

{ the window labels SimLog1..N-1 show the history window, SimLog<N> the live line }
procedure Render;
var i: LongInt;
begin
  if (not gDirty) or (gLast < 1) then begin gDirty := False; Exit; end;
  for i := 1 to gLast - 1 do SetText(gLbl[i], TapeWindow(gT, i - 1));
  SetText(gLbl[gLast], TapeLive(gT));
  gDirty := False;
end;

procedure ClearLabels;
var i: LongInt;
begin
  for i := 1 to gLast do SetText(gLbl[i], '');
end;

function LangText(const key: WideString; const def: WideString): WideString;
var p: Pointer;
begin
  Result := def;
  p := LangGetStr(key);
  if p <> nil then Result := WideString(PWideChar(p));
end;

procedure ResetState;
begin
  gSawGen := False; gGenSeen := False; gFrozen := False; gCleared := False;
  gLastKey := ''; gLastText := ''; gLastPct := -1;
  gStgIdx := -1; gStgLast := ''; gStgOnTail := False; gSumDone := False;
  gMarqLevel := 0; gMarqCursor := 0;
  if gLast > 1 then TapeInit(gT, gLast - 1) else TapeInit(gT, 0);
  gDirty := True;
end;

procedure Resolve(root: Pointer);
var i: LongInt;
begin
  if gResolved and (root = gRoot) and (LangRoot = gTxtLangRoot) then Exit;   { form rebuilt or Lang reloaded: re-read }
  if gLog = nil then gLog := LogChannel('IntroConsole');
  if gFnSetText = 0 then
  begin
    if not gSymsTried then begin gSymsTried := True; gFnSetText := GeSym('TLabelGI.SetText'); end;
    if gFnSetText = 0 then Exit;
  end;
  gRoot := root; gTxtLangRoot := LangRoot;
  gAny := False;
  for i := 0 to LOG_MAX do
  begin
    gLbl[i] := FindNamedObj(root, 'SimLog' + GeIntToWS(i));
    if gLbl[i] <> nil then gAny := True;
  end;
  gLast := 0;
  while (gLast < LOG_MAX) and (gLbl[gLast + 1] <> nil) do Inc(gLast);
  gStage := '';
  gBar := FindNamedObj(root, 'SimProgress');
  if gBar <> nil then gAny := True;
  gTxtDone := LangText('GalProgress.Done', 'Done');
  gTxtSim := LangText('GalProgress.Sim', 'Simulation: %1 / %2');
  gTxtGenerated := LangText('GalProgress.Generated', 'Galaxy generated: %1 arms, %2 sectors');
  gTxtBarArm := LangText('GalProgress.BarArm', 'Arm %1/%2');
  gBarFill := LangText('GalProgress.BarFill', BAR_FILL_DEF)[1];
  gBarEmpty := LangText('GalProgress.BarEmpty', BAR_EMPTY_DEF)[1];
  gJournalOn := LangGetInt(KEY_JOURNAL, 0) <> 0;
  gWheelOn := LangGetInt(KEY_WHEEL, 0) <> 0;
  ResetState;
  if not gJournalOn then
  begin
    SetText(gLbl[0], '');
    ClearLabels;
    SetText(gBar, '');
  end;
  gResolved := True;
  LogAt(gLog, LV_INFO, 'labels: stage=' + AnsiString(GeIntToWS(Ord(gLbl[0] <> nil))) + ' journal=' + AnsiString(GeIntToWS(gLast))
        + ' bar=' + AnsiString(GeIntToWS(Ord(gBar <> nil))) + ' wheel=' + AnsiString(GeIntToWS(Ord(gWheelOn))));
end;

function IntroConsole_Frame(root: Pointer): Boolean;
var s: TSnap; key, txt, stg: WideString; pct: LongInt;
begin
  Result := False;
  if root = nil then Exit;
  Resolve(root);
  if (not gAny) or (not gJournalOn) then Exit;      { no labels, or the journal is switched off }
  Result := True;

  { stage line: always current, even after the rest is cleared }
  stg := NgStage_Text;
  if stg <> gStage then begin gStage := stg; SetText(gLbl[0], stg); end;

  { the settle loop (simulation): the counter is SimTurns' (intro_progress); here it only drives the bar while the
    generator phases are not shown }
  if SimActive and (SimTotal > 0) and (not gFrozen) and (not gCleared) and (not gGenSeen) then
    SetText(gBar, BarText(SimCur * BAR_WIDTH div SimTotal, -1));

  if gCleared then
  begin
    { a new generation after a finished one (the form was reused) }
    if GP.Phase <> 0 then ResetState else Exit;
  end;

  Snap(s);

  { a new generation while frozen: start over }
  if gFrozen and (s.Phase <> 0) then ResetState;

  { generation finished: freeze the journal and start the marquee }
  if (not gFrozen) and gSawGen and (s.Phase = 0) and (not SimActive)
     and ((NgStage_Index >= STAGE_FREEZE) or ((NgStage_Index < 0) and (gStgIdx >= STAGE_PAST_GENERATION))) then
  begin
    PushLine(gTxtDone);
    gFrozen := True;
    gMarqLevel := 0;
    gMarqCursor := BAR_WIDTH - 1;
    SetText(gBar, BarText(0, gMarqCursor));
    LogAt(gLog, LV_INFO, 'frozen');
    Render;
    Exit;
  end;

  if gFrozen then
  begin
    Dec(gMarqCursor);
    if gMarqCursor <= gMarqLevel then
    begin
      Inc(gMarqLevel);
      if gMarqLevel >= BAR_WIDTH then
      begin
        { the bar is full: clear the journal and the bar }
        gCleared := True;
        TapeClear(gT);
        ClearLabels;
        SetText(gBar, '');
        gDirty := False;
        LogAt(gLog, LV_INFO, 'cleared');
        Exit;
      end;
      gMarqCursor := BAR_WIDTH - 1;
    end;
    SetText(gBar, BarText(gMarqLevel, gMarqCursor));
    Render;                          { the wheel may have moved the window }
    Exit;
  end;

  { the generation is running }
  if s.Phase <> 0 then begin gSawGen := True; gGenSeen := True; end;

  { the fast generator is done in milliseconds, before the first frame of this form: the phases above are never
    seen. The journal then shows the result of the generation and one line per finished new-game stage. }
  if (s.Phase = 0) and (not gSawGen) and (not gSumDone) and (s.Arms > 0) then
  begin
    gSumDone := True;
    gSawGen := True;                { the generation is over: the marquee may start after the new-game stages }
    SetText(gBar, BarText(BAR_WIDTH, -1));
    PushLine(GenFormat(gTxtGenerated, [s.Arms, s.SecTot]));
  end;
  if gLbl[0] = nil then
  begin
    { no SimLog0: every new-game stage is a journal line, refreshed in place while it is the last one }
    if NgStage_Index <> gStgIdx then
    begin
      gStgIdx := NgStage_Index;
      if stg <> '' then begin PushLine(stg); gStgOnTail := True; gStgLast := stg; end;
    end
    else if gStgOnTail and (stg <> '') and (stg <> gStgLast) then
    begin
      SetLive(stg);
      gStgLast := stg;
    end;
  end
  else
  begin
    if NgStage_Index <> gStgIdx then
    begin
      if (gStgIdx >= 0) and (gStgLast <> '') then PushLine(gStgLast);
      gStgIdx := NgStage_Index; gStgLast := '';
    end;
    if (NgStage_Index >= 0) and (stg <> '') then gStgLast := stg;
  end;
  if s.Phase <> 0 then
  begin
    key := EventKey(s);
    txt := GenProgressText;
    if txt <> '' then
    begin
      if key <> gLastKey then
      begin
        PushLine(txt); gLastKey := key; gLastText := txt;
      end
      else if txt <> gLastText then
      begin
        SetLive(txt); gLastText := txt;
      end;
    end;
    pct := TotalPercent(s);
    if pct <> gLastPct then
    begin
      gLastPct := pct;
      SetText(gBar, ProgressBar(s, pct));
    end;
  end;
  Render;
end;

{ ---------------------------------------------------------------- the wheel }

{ TfIntroduction.ProcessMouseWheel (virtual): EAX=Self EDX=KeyState ECX=@TPoint, stack Delta, retn 4 }
procedure HkWheel(Self: Pointer; Ks: LongWord; Pt: PPoint; Delta: LongInt); register;
begin
  try
    if gWheelOn and gJournalOn and gResolved and (Delta <> 0) and (PPointer(PtrUInt(Self) + FORM_ROOT_OFF)^ = gRoot) then
      if TapeWheel(gT, Delta) then gDirty := True;       { drawn by the next frame }
  except
    LogProblem(gLog, 'exception in the wheel handler -> ignored');
  end;
  TFnWheel(gOrigWheel)(Self, Ks, Pt, Delta);
end;

function IntroConsole_Install: Boolean;
var slot, orig: PtrUInt;
begin
  Result := False;
  gLog := LogChannel('IntroConsole');
  if not GeSymsOk(['TfIntroduction.ProcessMouseWheel.slot', 'TfIntroduction.ProcessMouseWheel']) then
  begin LogProblem(gLog, 'symbols missing -> no wheel history'); Exit; end;
  slot := GeSym('TfIntroduction.ProcessMouseWheel.slot');
  orig := GeSym('TfIntroduction.ProcessMouseWheel');   { what the slot stores in the build of the table (vfunc); anything else = a foreign hook, SolHook's policy decides }
  Result := SolHookPtr(Api, 'IntroConsole.ProcessMouseWheel', GE_OWNER, slot, orig, @HkWheel, @gOrigWheel) = GH_OK;
end;

end.
