unit ui_numberbox;
{ ============================================================================
  ui_numberbox -- typed input for the NumberBox dialog (TfCount1, form 'Number').
  The same feature as ui_countbox (CountBox / TfCount2), for the other number dialog:
    * keyboard : digits 0-9 (main row and numpad), Backspace, Delete (clear)
    * on-screen: a 3x4 keypad (buttons Key0..Key9, KeyBack, KeyClear), a KeyEdit label
  Everything funnels into the dialog's own `Value` field followed by the engine's own RefreshValue,
  so the slider, the red "over limit" colour, the Ok-button lock and the returned value behave
  exactly as for the mouse.

  The form is the CountBox one (the mod widens the bg to 363 and shifts the inner panel 40 px left;
  mods re-skinning Number by index -- ExpPanel, ExpPanelPlus, ExpArts, ShuWarriors -- only touch
  children, whose coordinates are panel-relative). Objects drawn outside a panel's Size are clipped
  (TObjectGI.Draw intersects with the parent), so at open time the inner panel is also WIDENED if a
  later mod rewrote its Size back to vanilla (never shrinks, never moves).
  Difference from ui_countbox: NumberBox can show strings instead of numbers (Items, script argument
  8+): typing a number there means nothing, so in that mode the keypad is hidden and the keys stay vanilla.

  Activation is by CONTENT: the hook is inert unless the opened form contains an object named
  "Key0" (shipped by the Solar\SolCountKeypad mod). Without that mod the dialog is vanilla.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function UiNumberBox_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine;

const
  { struct layout of this build (TfCount1 has the same field offsets as TfCount2; checked in
    TfCount1.MainKeyDown / RefreshValue of the 2026-10-06 build) }
  NF_OFF_MIN       = $DC;     { TfCount1.Minimum }
  NF_OFF_MAX       = $E0;     { TfCount1.Maximum }
  NF_OFF_VALUE     = $E8;     { TfCount1.Value }
  NF_OFF_ITEMS     = $EC;     { TfCount1.Items: TList of PWideString labels, nil = plain numbers }
  ML_OFF_ROOT      = $1C;     { TMessageLoopGI root UI object (FindByNameRecursive searches it) }
  OBJ_OFF_PARENT   = $14;     { TObjectGI.Parent }
  OBJ_OFF_POS      = $20;     { TObjectGI.LocalPosition (TPoint) }
  OBJ_OFF_SIZE     = $28;     { TObjectGI.ClientSize (TPoint) }
  OBJ_KEYDOWN_CODE = $100;    { TObjectGI.KeyDownCallback (TMethod) }
  BTN_UP_CODE      = $130;    { TGraphButtonGI.UpCallback (TMethod) }
  BTN_UP_DATA      = $134;
  { BUILD-SPECIFIC FACT: TObjectGI.SetActive is virtual slot +0x28, EAX=obj DL=flag
    (TfCount1.OnOpen: `mov dl,1; mov ecx,[eax]; call [ecx+28h]`) }
  VMT_SETACTIVE    = $28;

  KB_BACK  = 11;              { button codes: 1..10 = digit 0..9 }
  KB_CLEAR = 12;

  KEYPAD_COUNT = 15;
  KeypadNames: array[1..KEYPAD_COUNT] of WideString =
    ('Key0', 'Key1', 'Key2', 'Key3', 'Key4', 'Key5', 'Key6', 'Key7', 'Key8', 'Key9',
     'KeyBack', 'KeyClear', 'KeyEdit', 'KeyEditBG', 'KeyPlate');

type
  TFnSelf    = procedure(Self: Pointer); register;
  TFnKeyDown = procedure(Self, Sender: Pointer; Key: LongWord); register;
  TFnFindObj = function(obj, name: Pointer; flag: LongInt): Pointer; register;
  TFnSetText = procedure(lbl, wstr: Pointer); register;
  TFnSetSize = procedure(obj: Pointer; pt: Pointer); register;
  TFnSetAct  = procedure(obj: Pointer; flag: Boolean); register;

var
  { resolved by name at install time }
  gOrigKeyDown: PtrUInt = 0;      { TfCount1.MainKeyDown }
  gRefresh: PtrUInt = 0;          { TfCount1.RefreshValue }
  gSetText: PtrUInt = 0;          { TLabelGI.SetText }
  gFindObj: PtrUInt = 0;          { TObjectGI.FindByNameRecursive }
  gSetSize: PtrUInt = 0;          { TObjectGI.SetSize }
  { returned by SolHook: how to reach the vanilla behaviour }
  gOrigOpen: Pointer = nil;       { TfCount1.OnOpen }
  gOrigTimers: Pointer = nil;     { TfCount1.ProcessCallbackTimers }

  gForm   : Pointer = nil;        { the open dialog (modal, one at a time) }
  gTyped  : Int64 = 0;            { digits typed so far }
  gActive : Boolean = False;      { gTyped is the current entry }
  gLast   : LongInt = -1;         { Value we wrote last; any other Value = changed by mouse/arrows }
  gEdit   : Pointer = nil;        { TLabelGI "KeyEdit": the input field showing the number }
  gShown  : Int64 = -1;           { what the field currently shows (value*2 + typing flag) }

function FindObj(root: Pointer; const nm: WideString): Pointer;
begin
  Result := TFnFindObj(Pointer(gFindObj))(root, Pointer(nm), 0);
end;

procedure SetActive(obj: Pointer; on: Boolean);
begin
  TFnSetAct(PPointer(PtrUInt(PPointer(obj)^) + VMT_SETACTIVE)^)(obj, on);
end;

{ the input field mirrors the dialog: the digits being typed (with a caret) or, otherwise,
  the current Value (slider / +- / Max / wheel keep it in sync through the per-frame hook) }
procedure UpdateEdit(form: Pointer);
var cur: LongInt; typing: Boolean; num, key: Int64; ws: WideString;
    buf: array[0..24] of WideChar; n, i, j: LongInt; t: Int64; neg: Boolean;
begin
  if gEdit = nil then Exit;
  cur := PLongInt(PtrUInt(form) + NF_OFF_VALUE)^;
  typing := gActive and (cur = gLast);
  if typing then num := gTyped else num := cur;
  key := num * 2;
  if typing then Inc(key);
  if key = gShown then Exit;
  gShown := key;
  { Int64 -> UTF-16 digits (no SysUtils); NumberBox allows a negative Minimum }
  neg := num < 0;
  if neg then t := -num else t := num;
  n := 0;
  repeat
    buf[n] := WideChar(Ord('0') + (t mod 10)); Inc(n); t := t div 10;
  until t = 0;
  if neg then begin buf[n] := '-'; Inc(n); end;
  SetLength(ws, n + 1);
  j := 1;
  for i := n - 1 downto 0 do begin ws[j] := buf[i]; Inc(j); end;
  if typing then ws[j] := '_' else SetLength(ws, n);
  TFnSetText(Pointer(gSetText))(gEdit, Pointer(ws));
end;

{ clamp the typed number into [Minimum..Maximum], hand it to the dialog and let
  the engine redraw (slider, colours, Ok lock, +/- and Max buttons) }
procedure ApplyTyped(form: Pointer);
var mn, mx: LongInt; v: Int64;
begin
  mn := PLongInt(PtrUInt(form) + NF_OFF_MIN)^;
  mx := PLongInt(PtrUInt(form) + NF_OFF_MAX)^;
  v := gTyped;
  if v > mx then v := mx;
  if v < mn then v := mn;
  PLongInt(PtrUInt(form) + NF_OFF_VALUE)^ := LongInt(v);
  gLast := LongInt(v);
  TFnSelf(Pointer(gRefresh))(form);
  UpdateEdit(form);
end;

{ a fresh entry starts when Value was changed by anything but us }
procedure SyncEntry(form: Pointer; fromValue: Boolean);
var cur: LongInt;
begin
  cur := PLongInt(PtrUInt(form) + NF_OFF_VALUE)^;
  if (not gActive) or (cur <> gLast) then
  begin
    if fromValue and (cur > 0) then gTyped := cur else gTyped := 0;
    gActive := True;
  end;
end;

procedure TypeDigit(form: Pointer; d: LongInt);
var mx: LongInt;
begin
  mx := PLongInt(PtrUInt(form) + NF_OFF_MAX)^;
  SyncEntry(form, False);
  gTyped := gTyped * 10 + d;
  if gTyped > mx then gTyped := mx;
  ApplyTyped(form);
end;

procedure TypeBackspace(form: Pointer);
begin
  SyncEntry(form, True);
  gTyped := gTyped div 10;
  ApplyTyped(form);
end;

procedure TypeClear(form: Pointer);
begin
  gTyped := 0;
  gActive := True;
  ApplyTyped(form);
end;

{ MainPanel.KeyDownCallback: EAX=Self (TfCount1) EDX=Sender ECX=virtual key }
procedure HkKeyDown(Self, Sender: Pointer; Key: LongWord); register;
begin
  if (Key >= $30) and (Key <= $39) then TypeDigit(Self, LongInt(Key) - $30)
  else if (Key >= $60) and (Key <= $69) then TypeDigit(Self, LongInt(Key) - $60)
  else if Key = VK_BACK then TypeBackspace(Self)
  else if Key = VK_DELETE then TypeClear(Self)
  else TFnKeyDown(Pointer(gOrigKeyDown))(Self, Sender, Key);
end;

{ keypad button UpCallback: EAX = TMethod.Data (our button code), EDX = Sender }
procedure HkKeyButton(Code: PtrUInt; Sender: Pointer); register;
begin
  if gForm = nil then Exit;
  if (Code >= 1) and (Code <= 10) then TypeDigit(gForm, LongInt(Code) - 1)
  else if Code = KB_BACK then TypeBackspace(gForm)
  else if Code = KB_CLEAR then TypeClear(gForm);
end;

{ widen/heighten `panel` so that every keypad object lying in it is inside its Size (never shrinks,
  never moves it); with SolCountKeypad's own Size this is a no-op }
procedure FitPanel(root, panel: Pointer);
var i: LongInt; o: Pointer; need: TPoint; r, b: LongInt; cur: PPoint;
begin
  cur := PPoint(PtrUInt(panel) + OBJ_OFF_SIZE);
  need := cur^;
  for i := 1 to KEYPAD_COUNT do
  begin
    o := FindObj(root, KeypadNames[i]);
    if (o = nil) or (PPointer(PtrUInt(o) + OBJ_OFF_PARENT)^ <> panel) then Continue;
    r := PPoint(PtrUInt(o) + OBJ_OFF_POS)^.X + PPoint(PtrUInt(o) + OBJ_OFF_SIZE)^.X;
    b := PPoint(PtrUInt(o) + OBJ_OFF_POS)^.Y + PPoint(PtrUInt(o) + OBJ_OFF_SIZE)^.Y;
    if r > need.X then need.X := r;
    if b > need.Y then need.Y := b;
  end;
  if (need.X <> cur^.X) or (need.Y <> cur^.Y) then
    TFnSetSize(Pointer(gSetSize))(panel, @need);
end;

procedure SetupKeypad(form: Pointer);
var root, panel, btn, key0: Pointer; i, nBtn: LongInt; nTxt: ShortString;
begin
  gForm := nil; gTyped := 0; gActive := False; gLast := -1; gEdit := nil; gShown := -1;
  root := PPointer(PtrUInt(form) + ML_OFF_ROOT)^;
  if root = nil then Exit;
  key0 := FindObj(root, KeypadNames[1]);
  if key0 = nil then Exit;                               { keypad not in the form -> vanilla }

  { strings instead of numbers: no keypad, vanilla keys }
  if PPointer(PtrUInt(form) + NF_OFF_ITEMS)^ <> nil then
  begin
    for i := 1 to KEYPAD_COUNT do
    begin
      btn := FindObj(root, KeypadNames[i]);
      if btn <> nil then SetActive(btn, False);
    end;
    Exit;
  end;

  panel := PPointer(PtrUInt(key0) + OBJ_OFF_PARENT)^;   { the dialog's inner panel (the wrapper tag is transparent) }
  if panel <> nil then FitPanel(root, panel);

  panel := FindObj(root, 'MainPanel');
  if panel = nil then Exit;
  if PPointer(PtrUInt(panel) + OBJ_KEYDOWN_CODE)^ <> Pointer(gOrigKeyDown) then
  begin GeLog('NumberBox: MainPanel.KeyDownCallback is not the vanilla handler -> keypad not wired'); Exit; end;
  nBtn := 0;
  for i := 1 to 12 do
  begin
    btn := FindObj(root, KeypadNames[i]);
    if btn = nil then Continue;
    PPointer(PtrUInt(btn) + BTN_UP_DATA)^ := Pointer(PtrUInt(i));
    PPointer(PtrUInt(btn) + BTN_UP_CODE)^ := Pointer(@HkKeyButton);
    Inc(nBtn);
  end;
  PPointer(PtrUInt(panel) + OBJ_KEYDOWN_CODE)^ := Pointer(@HkKeyDown);
  gForm := form;
  gEdit := FindObj(root, 'KeyEdit');
  UpdateEdit(form);
  Str(nBtn, nTxt);
  GeLog('NumberBox: keypad wired (' + AnsiString(nTxt) + ' buttons)');
end;

{ TfCount1.OnOpen (virtual, EAX=Self): vanilla first, then wire the keypad }
procedure HkOnOpen(Self: Pointer); register;
begin
  TFnSelf(gOrigOpen)(Self);
  SetupKeypad(Self);
end;

{ TfCount1.ProcessCallbackTimers (per frame): vanilla, then keep the input field in sync }
procedure HkTimers(Self: Pointer); register;
begin
  TFnSelf(gOrigTimers)(Self);
  if (Self = gForm) and (gEdit <> nil) then UpdateEdit(Self);
end;

function UiNumberBox_Install: Boolean;
var slotOpen, slotTimers, origOpen, origTimers: PtrUInt; r1, r2: LongInt;
begin
  Result := False;
  if not GeSymsOk(['TfCount1.OnOpen.slot', 'TfCount1.OnOpen',
                   'TfCount1.ProcessCallbackTimers.slot', 'TfCount1.ProcessCallbackTimers',
                   'TfCount1.MainKeyDown', 'TfCount1.RefreshValue',
                   'TLabelGI.SetText', 'TObjectGI.FindByNameRecursive', 'TObjectGI.SetSize']) then
  begin GeLog('NumberBox: symbols missing -> vanilla NumberBox'); Exit; end;

  slotOpen := GeSym('TfCount1.OnOpen.slot');         origOpen := GeSym('TfCount1.OnOpen');
  slotTimers := GeSym('TfCount1.ProcessCallbackTimers.slot');
  origTimers := GeSym('TfCount1.ProcessCallbackTimers');
  gOrigKeyDown := GeSym('TfCount1.MainKeyDown');
  gRefresh := GeSym('TfCount1.RefreshValue');
  gSetText := GeSym('TLabelGI.SetText');
  gFindObj := GeSym('TObjectGI.FindByNameRecursive');
  gSetSize := GeSym('TObjectGI.SetSize');

  { all-or-nothing: both slots must still hold the vanilla pointers before anything is written
    (the vanilla value is the table's vfunc symbol of THIS build) }
  if (PtrUInt(PPointer(slotOpen)^) <> origOpen) or (PtrUInt(PPointer(slotTimers)^) <> origTimers) then
  begin GeLog('NumberBox: a TfCount1 VMT slot is not vanilla (foreign hook?) -> not installed'); Exit; end;

  r1 := SolHookPtr(Api, 'NumberBox.OnOpen', GE_OWNER, slotOpen, origOpen, @HkOnOpen, @gOrigOpen);
  r2 := SolHookPtr(Api, 'NumberBox.ProcessCallbackTimers', GE_OWNER, slotTimers, origTimers,
                   @HkTimers, @gOrigTimers);
  Result := (r1 = GH_OK) and (r2 = GH_OK);
end;

end.
