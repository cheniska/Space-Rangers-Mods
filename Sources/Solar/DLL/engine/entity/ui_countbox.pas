unit ui_countbox;
{ ============================================================================
  ui_countbox -- typed input for the CountBox dialog (TfCount2, form 'Count').
  Ported from src\galaxy_gen\CountKeypad.pas onto SolHook + the symbol table (the behaviour is
  unchanged; what changed is HOW it is hooked):
    * every game address comes from the symbol table by NAME (nothing hard-coded),
    * the two VMT slots are patched through the SolHook registry (verify-before-write, foreign-hook
      detection, one entry in the hook report),
    * the vanilla functions are called through the `original` pointers SolHook hands back.

  Vanilla CountBox only has the slider, +/-, Max and the arrow/Home/End keys. This unit adds, WITHOUT
  touching the value logic of the dialog:
    * keyboard : digits 0-9 (main row and numpad), Backspace, Delete (clear)
    * on-screen: a 3x4 keypad (buttons Key0..Key9, KeyBack, KeyClear) and a KeyEdit label
  Everything funnels into the dialog's own `Value` field followed by the engine's own RefreshValue,
  so the slider, the red "over limit" colours, the Ok-button lock and the returned value behave
  exactly as for the mouse.

  Activation is by CONTENT: the hook is inert unless the opened form contains an object named
  "Key0" (shipped by the Solar\SolCountKeypad mod). Without that mod the dialog is vanilla.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function UiCountBox_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine;

const
  { struct layout of this build (verified by the symbol table's build gate, not by this unit) }
  CF_OFF_MIN       = $DC;     { TfCount2.Minimum }
  CF_OFF_MAX       = $E0;     { TfCount2.Maximum }
  CF_OFF_VALUE     = $E8;     { TfCount2.Value }
  ML_OFF_ROOT      = $1C;     { TMessageLoopGI root UI object (FindByNameRecursive searches it) }
  OBJ_KEYDOWN_CODE = $100;    { TObjectGI.KeyDownCallback (TMethod) }
  BTN_UP_CODE      = $130;    { TGraphButtonGI.UpCallback (TMethod) }
  BTN_UP_DATA      = $134;

  KB_BACK  = 11;              { button codes: 1..10 = digit 0..9 }
  KB_CLEAR = 12;

type
  TFnSelf    = procedure(Self: Pointer); register;
  TFnKeyDown = procedure(Self, Sender: Pointer; Key: LongWord); register;
  TFnFindObj = function(obj, name: Pointer; flag: LongInt): Pointer; register;
  TFnSetText = procedure(lbl, wstr: Pointer); register;

var
  { resolved by name at install time }
  gOrigKeyDown: PtrUInt = 0;      { TfCount2.MainPanelKeyDown }
  gRefresh: PtrUInt = 0;          { TfCount2.RefreshValue }
  gSetText: PtrUInt = 0;          { TLabelGI.SetText }
  gFindObj: PtrUInt = 0;          { TObjectGI.FindByNameRecursive }
  { returned by SolHook: how to reach the vanilla behaviour }
  gOrigOpen: Pointer = nil;       { TfCount2.OnOpen }
  gOrigTimers: Pointer = nil;     { TfCount2.ProcessCallbackTimers }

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

{ the input field mirrors the dialog: the digits being typed (with a caret) or, otherwise,
  the current Value (slider / +- / Max / wheel keep it in sync through the per-frame hook) }
procedure UpdateEdit(form: Pointer);
var cur: LongInt; typing: Boolean; num, key: Int64; ws: WideString;
    buf: array[0..24] of WideChar; n, i, j: LongInt; t: Int64;
begin
  if gEdit = nil then Exit;
  cur := PLongInt(PtrUInt(form) + CF_OFF_VALUE)^;
  typing := gActive and (cur = gLast);
  if typing then num := gTyped else num := cur;
  key := num * 2;
  if typing then Inc(key);
  if key = gShown then Exit;
  gShown := key;
  { Int64 -> UTF-16 digits (no SysUtils) }
  n := 0; t := num;
  if t < 0 then t := 0;
  repeat
    buf[n] := WideChar(Ord('0') + (t mod 10)); Inc(n); t := t div 10;
  until t = 0;
  SetLength(ws, n + 1);
  j := 1;
  for i := n - 1 downto 0 do begin ws[j] := buf[i]; Inc(j); end;
  if typing then ws[j] := '_' else SetLength(ws, n);
  TFnSetText(Pointer(gSetText))(gEdit, Pointer(ws));
end;

{ clamp the typed number into [Minimum..Maximum], hand it to the dialog and let
  the engine redraw (slider, colours, Ok lock, sum) }
procedure ApplyTyped(form: Pointer);
var mn, mx: LongInt; v: Int64;
begin
  mn := PLongInt(PtrUInt(form) + CF_OFF_MIN)^;
  mx := PLongInt(PtrUInt(form) + CF_OFF_MAX)^;
  v := gTyped;
  if v > mx then v := mx;
  if v < mn then v := mn;
  PLongInt(PtrUInt(form) + CF_OFF_VALUE)^ := LongInt(v);
  gLast := LongInt(v);
  TFnSelf(Pointer(gRefresh))(form);
  UpdateEdit(form);
end;

{ a fresh entry starts when Value was changed by anything but us }
procedure SyncEntry(form: Pointer; fromValue: Boolean);
var cur: LongInt;
begin
  cur := PLongInt(PtrUInt(form) + CF_OFF_VALUE)^;
  if (not gActive) or (cur <> gLast) then
  begin
    if fromValue then gTyped := cur else gTyped := 0;
    gActive := True;
  end;
end;

procedure TypeDigit(form: Pointer; d: LongInt);
var mx: LongInt;
begin
  mx := PLongInt(PtrUInt(form) + CF_OFF_MAX)^;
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

{ MainPanel.KeyDownCallback: EAX=Self (TfCount2) EDX=Sender ECX=virtual key }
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

procedure SetupKeypad(form: Pointer);
const
  Names: array[1..12] of WideString =
    ('Key0', 'Key1', 'Key2', 'Key3', 'Key4', 'Key5', 'Key6', 'Key7', 'Key8', 'Key9',
     'KeyBack', 'KeyClear');
var root, panel, btn: Pointer; i, nBtn: LongInt; nTxt: ShortString;
begin
  gForm := nil; gTyped := 0; gActive := False; gLast := -1; gEdit := nil; gShown := -1;
  root := PPointer(PtrUInt(form) + ML_OFF_ROOT)^;
  if root = nil then Exit;
  if FindObj(root, Names[1]) = nil then Exit;          { keypad not in the form -> vanilla }
  panel := FindObj(root, 'MainPanel');
  if panel = nil then Exit;
  if PPointer(PtrUInt(panel) + OBJ_KEYDOWN_CODE)^ <> Pointer(gOrigKeyDown) then
  begin GeLog('CountBox: MainPanel.KeyDownCallback is not the vanilla handler -> keypad not wired'); Exit; end;
  nBtn := 0;
  for i := 1 to 12 do
  begin
    btn := FindObj(root, Names[i]);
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
  GeLog('CountBox: keypad wired (' + AnsiString(nTxt) + ' buttons)');
end;

{ TfCount2.OnOpen (virtual, EAX=Self): vanilla first, then wire the keypad }
procedure HkOnOpen(Self: Pointer); register;
begin
  TFnSelf(gOrigOpen)(Self);
  SetupKeypad(Self);
end;

{ TfCount2.ProcessCallbackTimers (per frame): vanilla, then keep the input field in sync }
procedure HkTimers(Self: Pointer); register;
begin
  TFnSelf(gOrigTimers)(Self);
  if (Self = gForm) and (gEdit <> nil) then UpdateEdit(Self);
end;

function UiCountBox_Install: Boolean;
var slotOpen, slotTimers, origOpen, origTimers: PtrUInt; r1, r2: LongInt;
begin
  Result := False;
  if not GeSymsOk(['TfCount2.OnOpen.slot', 'TfCount2.OnOpen',
                   'TfCount2.ProcessCallbackTimers.slot', 'TfCount2.ProcessCallbackTimers',
                   'TfCount2.MainPanelKeyDown', 'TfCount2.RefreshValue',
                   'TLabelGI.SetText', 'TObjectGI.FindByNameRecursive']) then
  begin GeLog('CountBox: symbols missing -> vanilla CountBox'); Exit; end;

  slotOpen := GeSym('TfCount2.OnOpen.slot');         origOpen := GeSym('TfCount2.OnOpen');
  slotTimers := GeSym('TfCount2.ProcessCallbackTimers.slot');
  origTimers := GeSym('TfCount2.ProcessCallbackTimers');
  gOrigKeyDown := GeSym('TfCount2.MainPanelKeyDown');
  gRefresh := GeSym('TfCount2.RefreshValue');
  gSetText := GeSym('TLabelGI.SetText');
  gFindObj := GeSym('TObjectGI.FindByNameRecursive');

  { all-or-nothing: both slots must still hold the vanilla pointers before anything is written }
  if (PtrUInt(PPointer(slotOpen)^) <> origOpen) or (PtrUInt(PPointer(slotTimers)^) <> origTimers) then
  begin GeLog('CountBox: a TfCount2 VMT slot is not vanilla (foreign hook?) -> not installed'); Exit; end;

  r1 := SolHookPtr(Api, 'CountBox.OnOpen', GE_OWNER, slotOpen, origOpen, @HkOnOpen, @gOrigOpen);
  r2 := SolHookPtr(Api, 'CountBox.ProcessCallbackTimers', GE_OWNER, slotTimers, origTimers,
                   @HkTimers, @gOrigTimers);
  Result := (r1 = GH_OK) and (r2 = GH_OK);
end;

end.
