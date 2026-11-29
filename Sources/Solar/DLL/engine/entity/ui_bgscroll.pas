unit ui_bgscroll;
(* ============================================================================
  ui_bgscroll -- a pendulum scroll for a background image that is WIDER than the screen (hangar, equipment shop, goods shop).

  Ported from the third-party BackgroundScrollPilot (pendulum idea, the three screens, the control names) onto SolHook + the symbol
  table; what changed is HOW it is hooked and what it guards:
    * no raw addresses, no own patcher: the six VMT slots (OnOpen + ProcessCallbackTimers of TfHangar / TfEquipmentShop /
      TfGoodsShop2) are patched through the SolHook registry (verify-before-write, foreign-hook detection, one entry each in the
      hook report); the vanilla functions run through the `original` pointers SolHook hands back,
    * no engine timer: the pendulum is driven by the form's own per-frame ProcessCallbackTimers (it runs only while the screen is
      the active one) and paced by the system clock (Interval ms per step; a stalled frame never makes a jump),
    * the move is done AFTER the vanilla OnOpen (the engine has set the background image by then),
    * the control's BASE position is remembered the first time it is seen and restored whenever there is nothing to scroll
      (the third-party code assumed (0,0) and overwrote the layout's own position),
    * the range is recomputed every frame from the control's width and the live screen width (another resolution, another image),
    * the start offset/direction come from the clock (the third-party code used Random without Randomize: the same start every run),
    * the control is validated every frame (a plausible pointer, a live vtable, and it belongs to THIS screen).

  ACTIVATION BY CONTENT.  Nothing moves unless the open screen has a control whose name is in the list; the vanilla layout has none
  (its backgrounds are BGCity / BGCity2 at 1024x768): a mod ships a Main layout with a wide control named e.g. HangarBackground.
  Lang:
      DLLSettings.BgScroll.Enable      = 1     switches the feature on (absent / 0 = every screen is vanilla)
      DLLSettings.BgScroll.IntervalMs  = 40    ms per step (10..1000)
      DLLSettings.BgScroll.Step        = 1     pixels per step (1..16)
      DLLSettings.BgScroll.Name.<i>    = ...   control names to look for, i = 0..7, the first one found wins;
                                               none given = HangarBackground, EquipmentBackground, MarketBackground
  The values are read again whenever the Lang config is reloaded (cache by LangRoot).
  LOG.  Channel BgScroll (sol_log): Lang DLLSettings.Log.BgScroll / .All = 1 writes every screen setup, = 2 more. Problems are
  always written.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function UiBgScroll_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, gi_tree, bgscroll_logic;

const
  FORM_COUNT = 3;
  FORM_HANGAR = 0;
  FORM_EQUIP  = 1;
  FORM_GOODS  = 2;

  ML_OFF_ROOT  = $1C;     { TMessageLoopGI.RootUiObject (FindByNameRecursive searches it) }
  VMT_SETPOS   = $0C;     { TObjectGI.SetPosition (virtual): EAX=Self EDX=@TPoint }
  IMG_LO       = $400000; { the executable image of this build (a live vtable lies inside) }
  IMG_HI       = $900000;
  MAX_NAMES    = 8;
  MAX_BASES    = 16;

  KEY_ENABLE   = 'DLLSettings.BgScroll.Enable';
  KEY_INTERVAL = 'DLLSettings.BgScroll.IntervalMs';
  KEY_STEP     = 'DLLSettings.BgScroll.Step';
  KEY_NAME     = 'DLLSettings.BgScroll.Name.';

  DefaultNames: array[0..2] of WideString =
    ('HangarBackground', 'EquipmentBackground', 'MarketBackground');

  FormTag: array[0..FORM_COUNT - 1] of AnsiString = ('TfHangar', 'TfEquipmentShop', 'TfGoodsShop2');

type
  TFnSelf   = procedure(Self: Pointer); register;
  TFnFind   = function(obj, name: Pointer; flag: LongInt): Pointer; register;
  TFnSetPos = procedure(Self: Pointer; P: PPoint); register;

  TFormState = record
    OrigOpen, OrigTimers: Pointer;
    Form: Pointer;          { the screen the control belongs to }
    Ctrl: Pointer;          { the background control being scrolled; nil = idle }
    BaseX, BaseY: LongInt;  { where the layout put the control }
    Pend: TBgPendulum;
    Last: LongWord;         { the last accounted tick }
  end;

  TCfg = record
    Root: Pointer;          { the Lang root this was read from }
    Loaded, Enabled: Boolean;
    Interval, Step: LongInt;
    NameCount: LongInt;
    Names: array[0..MAX_NAMES - 1] of WideString;
  end;

var
  gLog: PLogChannel = nil;
  gFind: PtrUInt = 0;
  gScrWCell: PtrUInt = 0;
  gForms: array[0..FORM_COUNT - 1] of TFormState;
  gCfg: TCfg;
  gBaseCtrl: array[0..MAX_BASES - 1] of Pointer;
  gBaseX, gBaseY: array[0..MAX_BASES - 1] of LongInt;
  gBaseCount: LongInt = 0;
  gSeedCounter: LongWord = 0;

function Num(v: LongInt): AnsiString;
var s: ShortString;
begin
  Str(v, s);
  Result := AnsiString(s);
end;

{ ---- config (cached by the Lang root) ---- }

procedure LoadCfg;
var i: LongInt; p: Pointer; ws: WideString;
begin
  gCfg.Root := LangRoot;
  gCfg.Loaded := gCfg.Root <> nil;
  gCfg.Enabled := False;
  gCfg.Interval := BS_DEF_INTERVAL_MS;
  gCfg.Step := BS_DEF_STEP;
  gCfg.NameCount := 0;
  for i := 0 to MAX_NAMES - 1 do gCfg.Names[i] := '';
  if not gCfg.Loaded then Exit;
  gCfg.Enabled := LangGetInt(KEY_ENABLE, 0) <> 0;
  gCfg.Interval := BsClampInterval(LangGetInt(KEY_INTERVAL, BS_DEF_INTERVAL_MS));
  gCfg.Step := BsClampStep(LangGetInt(KEY_STEP, BS_DEF_STEP));
  for i := 0 to MAX_NAMES - 1 do
  begin
    p := LangGetStr(WideString(KEY_NAME) + GeIntToWS(i));
    if p = nil then Continue;
    ws := WideString(PWideChar(p));
    if ws = '' then Continue;
    gCfg.Names[gCfg.NameCount] := ws;
    Inc(gCfg.NameCount);
  end;
  if gCfg.NameCount = 0 then
    for i := 0 to High(DefaultNames) do
    begin
      gCfg.Names[gCfg.NameCount] := DefaultNames[i];
      Inc(gCfg.NameCount);
    end;
  LogAt(gLog, LV_INFO, 'config: enabled=' + Num(Ord(gCfg.Enabled)) + ' interval=' + Num(gCfg.Interval) + ' step=' + Num(gCfg.Step) + ' names=' + Num(gCfg.NameCount));
end;

procedure EnsureCfg;
begin
  if (not gCfg.Loaded) or (gCfg.Root <> LangRoot) then LoadCfg;
end;

{ ---- control helpers ---- }

function ScreenWidth: LongInt;
var p: Pointer;
begin
  Result := 0;
  if gScrWCell = 0 then Exit;
  p := PPointer(gScrWCell)^;
  if GiValid(p) then Result := PLongInt(p)^;
end;

function CtrlValid(ctrl, form: Pointer): Boolean;
var vmt: Pointer;
begin
  Result := False;
  if (not GiValid(ctrl)) or (form = nil) then Exit;
  vmt := PPointer(ctrl)^;
  if (PtrUInt(vmt) < IMG_LO) or (PtrUInt(vmt) >= IMG_HI) then Exit;
  Result := GiMessageLoop(ctrl) = form;       { the control still belongs to THIS screen }
end;

procedure SetPos(ctrl: Pointer; x, y: LongInt);
var pt: TPoint; vmt: PPointer;
begin
  if (GiLocalPos(ctrl)^.X = x) and (GiLocalPos(ctrl)^.Y = y) then Exit;
  pt.X := x; pt.Y := y;
  vmt := PPointer(ctrl)^;
  TFnSetPos(vmt[VMT_SETPOS div 4])(ctrl, @pt);
end;

{ the base (layout) position of a control: remembered the first time it is seen }
procedure BaseOf(ctrl: Pointer; out x, y: LongInt);
var i: LongInt;
begin
  for i := 0 to gBaseCount - 1 do
    if gBaseCtrl[i] = ctrl then begin x := gBaseX[i]; y := gBaseY[i]; Exit; end;
  x := GiLocalPos(ctrl)^.X; y := GiLocalPos(ctrl)^.Y;
  if gBaseCount < MAX_BASES then
  begin
    gBaseCtrl[gBaseCount] := ctrl; gBaseX[gBaseCount] := x; gBaseY[gBaseCount] := y;
    Inc(gBaseCount);
  end;
end;

{ put the control back where the layout has it and stop scrolling it }
procedure Park(var s: TFormState);
begin
  if (s.Ctrl <> nil) and CtrlValid(s.Ctrl, s.Form) then SetPos(s.Ctrl, s.BaseX, s.BaseY);
  s.Ctrl := nil;
end;

function FindByName(root: Pointer; const nm: WideString): Pointer;
begin
  Result := TFnFind(Pointer(gFind))(root, Pointer(nm), 0);
end;

{ ---- the two per-screen steps ---- }

procedure DoOpen(i: LongInt; form: Pointer);
var s: ^TFormState; root, ctrl: Pointer; k, mx: LongInt;
begin
  s := @gForms[i];
  if (s^.Ctrl <> nil) then Park(s^);
  s^.Form := form;
  EnsureCfg;
  if not gCfg.Enabled then Exit;
  root := PPointer(PtrUInt(form) + ML_OFF_ROOT)^;
  if not GiValid(root) then Exit;
  ctrl := nil;
  for k := 0 to gCfg.NameCount - 1 do
  begin
    ctrl := FindByName(root, gCfg.Names[k]);
    if GiValid(ctrl) then Break;
    ctrl := nil;
  end;
  if (ctrl = nil) or (not CtrlValid(ctrl, form)) then
  begin
    LogAt(gLog, LV_TRACE, FormTag[i] + ': no background control from the list -> vanilla');
    Exit;
  end;
  BaseOf(ctrl, s^.BaseX, s^.BaseY);
  mx := BsMaxOffset(GiWidth(ctrl), ScreenWidth);
  if mx <= 0 then
  begin
    SetPos(ctrl, s^.BaseX, s^.BaseY);          { nothing to scroll: where the layout has it }
    LogAt(gLog, LV_INFO, FormTag[i] + ': the background is not wider than the screen');
    Exit;
  end;
  Inc(gSeedCounter);
  BsStart(s^.Pend, mx, GetTickCount xor (gSeedCounter * 2654435761) xor LongWord(PtrUInt(ctrl)));
  s^.Last := GetTickCount;
  s^.Ctrl := ctrl;
  SetPos(ctrl, s^.BaseX - s^.Pend.Offset, s^.BaseY);
  LogAt(gLog, LV_INFO, FormTag[i] + ': scrolling, range ' + Num(mx) + ' px, start ' + Num(s^.Pend.Offset));
end;

procedure DoTick(i: LongInt; form: Pointer);
var s: ^TFormState; mx, n, was: LongInt;
begin
  s := @gForms[i];
  if (s^.Ctrl = nil) or (s^.Form <> form) then Exit;
  if not CtrlValid(s^.Ctrl, form) then
  begin
    LogProblem(gLog, FormTag[i] + ': the background control is no longer valid -> stopped');
    s^.Ctrl := nil;
    Exit;
  end;
  EnsureCfg;
  if not gCfg.Enabled then begin Park(s^); Exit; end;
  mx := BsMaxOffset(GiWidth(s^.Ctrl), ScreenWidth);
  if mx <> s^.Pend.Max then
  begin
    BsSetMax(s^.Pend, mx);
    if mx = 0 then begin SetPos(s^.Ctrl, s^.BaseX, s^.BaseY); Exit; end;
    SetPos(s^.Ctrl, s^.BaseX - s^.Pend.Offset, s^.BaseY);
  end;
  if mx = 0 then Exit;
  n := BsStepsDue(s^.Last, GetTickCount, gCfg.Interval);
  if n = 0 then Exit;
  was := s^.Pend.Offset;
  BsAdvance(s^.Pend, n, gCfg.Step);
  if s^.Pend.Offset <> was then SetPos(s^.Ctrl, s^.BaseX - s^.Pend.Offset, s^.BaseY);
end;

procedure OpenStep(i: LongInt; Self: Pointer);
begin
  try
    DoOpen(i, Self);
  except
    gForms[i].Ctrl := nil;
    LogProblem(gLog, FormTag[i] + ': exception while setting up the background -> vanilla');
  end;
end;

procedure TimerStep(i: LongInt; Self: Pointer);
begin
  try
    DoTick(i, Self);
  except
    gForms[i].Ctrl := nil;
    LogProblem(gLog, FormTag[i] + ': exception while scrolling the background -> stopped');
  end;
end;

{ TfXxx.OnOpen (virtual, EAX=Self): the vanilla one first, then the scroll }
procedure HkOpenHangar(Self: Pointer); register;
begin TFnSelf(gForms[FORM_HANGAR].OrigOpen)(Self); OpenStep(FORM_HANGAR, Self); end;
procedure HkOpenEquip(Self: Pointer); register;
begin TFnSelf(gForms[FORM_EQUIP].OrigOpen)(Self); OpenStep(FORM_EQUIP, Self); end;
procedure HkOpenGoods(Self: Pointer); register;
begin TFnSelf(gForms[FORM_GOODS].OrigOpen)(Self); OpenStep(FORM_GOODS, Self); end;

{ TfXxx.ProcessCallbackTimers (virtual, per frame while the screen is the active one): the vanilla one, then one pendulum tick }
procedure HkTimersHangar(Self: Pointer); register;
begin TFnSelf(gForms[FORM_HANGAR].OrigTimers)(Self); TimerStep(FORM_HANGAR, Self); end;
procedure HkTimersEquip(Self: Pointer); register;
begin TFnSelf(gForms[FORM_EQUIP].OrigTimers)(Self); TimerStep(FORM_EQUIP, Self); end;
procedure HkTimersGoods(Self: Pointer); register;
begin TFnSelf(gForms[FORM_GOODS].OrigTimers)(Self); TimerStep(FORM_GOODS, Self); end;

function UiBgScroll_Install: Boolean;
var
  i: LongInt;
  slotOpen, slotTim: array[0..FORM_COUNT - 1] of PtrUInt;
  hkOpen, hkTim: array[0..FORM_COUNT - 1] of Pointer;
  origOpen, origTim: PtrUInt;
begin
  Result := False;
  gLog := LogChannel('BgScroll');
  if not GeSymsOk(['TfHangar.OnOpen.slot', 'TfHangar.ProcessCallbackTimers.slot',
                   'TfEquipmentShop.OnOpen.slot', 'TfEquipmentShop.ProcessCallbackTimers.slot',
                   'TfGoodsShop2.OnOpen.slot', 'TfGoodsShop2.ProcessCallbackTimers.slot',
                   'TfHangar.OnOpen', 'TfHangar.ProcessCallbackTimers', 'TfEquipmentShop.OnOpen',
                   'TfEquipmentShop.ProcessCallbackTimers', 'TfGoodsShop2.OnOpen', 'TfGoodsShop2.ProcessCallbackTimers',
                   'TObjectGI.FindByNameRecursive', 'Gfx.GameScreenWidthCell']) then
  begin LogProblem(gLog, 'symbols missing -> vanilla backgrounds'); Exit; end;
  gFind := GeSym('TObjectGI.FindByNameRecursive');
  gScrWCell := GeSym('Gfx.GameScreenWidthCell');
  hkOpen[FORM_HANGAR] := @HkOpenHangar;  hkTim[FORM_HANGAR] := @HkTimersHangar;
  hkOpen[FORM_EQUIP]  := @HkOpenEquip;   hkTim[FORM_EQUIP]  := @HkTimersEquip;
  hkOpen[FORM_GOODS]  := @HkOpenGoods;   hkTim[FORM_GOODS]  := @HkTimersGoods;
  FillChar(gForms, SizeOf(gForms), 0);
  FillChar(gCfg, SizeOf(gCfg), 0);

  { all-or-nothing: every slot must still hold a vanilla function before anything is written }
  for i := 0 to FORM_COUNT - 1 do
  begin
    slotOpen[i] := GeSym(FormTag[i] + '.OnOpen.slot');
    slotTim[i] := GeSym(FormTag[i] + '.ProcessCallbackTimers.slot');
    { the vanilla value of each slot is a table symbol (vfunc) of THIS build, not prologue bytes of one build }
    if PtrUInt(PPointer(slotOpen[i])^) <> GeSym(FormTag[i] + '.OnOpen') then
    begin LogProblem(gLog, FormTag[i] + '.OnOpen is not the vanilla function (foreign hook?) -> not installed'); Exit; end;
    if PtrUInt(PPointer(slotTim[i])^) <> GeSym(FormTag[i] + '.ProcessCallbackTimers') then
    begin LogProblem(gLog, FormTag[i] + '.ProcessCallbackTimers is not the vanilla function (foreign hook?) -> not installed'); Exit; end;
  end;

  Result := True;
  for i := 0 to FORM_COUNT - 1 do
  begin
    origOpen := PtrUInt(PPointer(slotOpen[i])^);
    origTim := PtrUInt(PPointer(slotTim[i])^);
    if SolHookPtr(Api, 'BgScroll.' + FormTag[i] + '.OnOpen', GE_OWNER, slotOpen[i], origOpen,
                  hkOpen[i], @gForms[i].OrigOpen) <> GH_OK then Result := False;
    if SolHookPtr(Api, 'BgScroll.' + FormTag[i] + '.ProcessCallbackTimers', GE_OWNER, slotTim[i], origTim,
                  hkTim[i], @gForms[i].OrigTimers) <> GH_OK then Result := False;
  end;
  if not Result then LogProblem(gLog, 'a hook was refused by SolHook (see the hook report) -> that screen stays vanilla or half-wired');
end;

end.
