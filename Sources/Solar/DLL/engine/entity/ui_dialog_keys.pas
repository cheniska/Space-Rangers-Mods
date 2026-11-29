unit ui_dialog_keys;
{ Numbered answers for Gov / RuinsTalk / Talk / PlanetQuest, including script
  injected choices. Lang DLLSettings.Dialog.NumberKeys (absent = vanilla).
  F1 opens the journal as a child of the active dialog when
  DLLSettings.Dialog.Journal=1 (absent = vanilla).
  SolUtilities owns the translated option and the default. UserSettingsConfig
  stores the choice made in fine settings; the native Apply saves it normally.
  Digits 1..9 select immediately. Hold Shift, type ANY answer number, release
  Shift to select. No answer ids, callback values or engine flags are changed. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface
function UiDialogKeys_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function UiDialogKeys_SelfTest: LongInt;
{$ENDIF}
implementation
uses Windows, gh_types, gh_client, sol_engine, sol_lang, gi_tree, dialog_keys_logic, ui_keybindings;
const
  KEY_LANG = 'DLLSettings.Dialog.NumberKeys';
  KEY_JOURNAL = 'DLLSettings.Dialog.Journal';
  KEY_USER = 'SolDialogNumberKeys';
  ML_ROOT = $18; ML_CONTENT = $1C; ML_CHILD = $0C; ML_EXIT = $60;
  CFG_ACTIVE_GROUP = $D0;
  CHOICE_CALLBACK = $08; CHOICE_FALLBACK = $10;
  CHOICE_VALUE = $18; CHOICE_TEXT = $20;
  PANEL_NAMES: array[0..3] of WideString = ('TalkPA','TalkPA','TalkPA','ActionListWindow');
  CLICK_SYMBOLS: array[0..4] of AnsiString = ('TfGov.ChoiceMouseUp',
    'TfRuinsTalk.ChoiceMouseUp','TfTalk.ChoiceMouseUp','TfPlanetQuest.ChoiceMouseUp',
    'TfPlanetQuest.DisabledChoiceMouseUp');
type
  TFnKey = procedure(Self, Sender: Pointer; key: LongWord); register;
  TFnKeyUp = procedure(Self: Pointer; key: LongWord); register;
  TFnSelf = procedure(Self: Pointer); register;
  TFn0 = procedure; register;
  TFnText = procedure(Self, text: Pointer); register;
  TFnFind = function(Self, name: Pointer; required_: LongInt): Pointer; register;
  TFnClick = procedure(Self, Sender: Pointer; key: LongWord; pt: PPoint); register;
  TFnAnswer = procedure(Self: Pointer; value: LongWord); register;
  TFnAnswerText = procedure(Self, text: Pointer); register;
  TFnLabel = function(Self, name, text: Pointer; flag: Boolean): Pointer; register;
  TFnChoice = procedure(Self: Pointer; value: LongInt; text: Pointer; selected, disabled: Boolean); register;
  TFnGetOption = function(Self, name: Pointer): LongInt; register;
  TFnHasOption = function(Self, name: Pointer): Boolean; register;
  TFnApply = procedure(Self, Sender: Pointer); register;
  TFnRunJournal = function(ParentLoop: Pointer): Boolean; register;
var
  gReady: Boolean = False;
  gOrigKeys: array[0..3] of Pointer;
  gClicks: array[0..4] of PtrUInt;
  gOrigText, gOrigKeyUp, gOrigLabel, gOrigApply: Pointer;
  gFind, gAddChoice, gGetOption, gHasOption, gTalkRestart, gBreak, gRunJournal: PtrUInt;
  gHeld: array[0..255] of Boolean;
  gNumber: TDialogNumber;
  gPendingForm, gPendingPanel, gPendingFirst: Pointer;
  gPendingKind: LongInt = -1;
  gRevision, gPendingRevision: LongWord;
{$IFDEF GE_TESTHOOKS}
  gTestMode, gTestEnabled, gTestShift, gTestCtrl, gTestAlt: Boolean;
  gTestJournalEnabled: Boolean;
{$ENDIF}

function KeyPressed(key: LongInt): Boolean;
begin
{$IFDEF GE_TESTHOOKS}
  if gTestMode then
  begin
    case key of VK_SHIFT: Exit(gTestShift); VK_CONTROL: Exit(gTestCtrl); VK_MENU: Exit(gTestAlt); end;
    Exit(False);
  end;
{$ENDIF}
  Result := GetKeyState(key) < 0;
end;
function Available: Boolean;
begin
{$IFDEF GE_TESTHOOKS}
  if gTestMode then Exit(gTestEnabled);
{$ENDIF}
  Result := gReady and (LangGetStr(KEY_LANG) <> nil);
end;
function Enabled: Boolean;
begin
{$IFDEF GE_TESTHOOKS}
  if gTestMode then Exit(gTestEnabled);
{$ENDIF}
  { Read on every use: both LangRoot replacement and in-place Lang reload work. }
  Result := Available;
  if Result then Result := UserGetInt(KEY_USER, LangGetInt(KEY_LANG, 0)) <> 0;
end;
procedure CancelNumber;
begin
  DialogNumberClear(gNumber); gPendingForm := nil; gPendingPanel := nil;
  gPendingFirst := nil; gPendingKind := -1;
end;
function TryOpenJournal(form: Pointer; key: LongWord): Boolean;
begin
  Result := False;
  if (key <> VK_F1) or not gReady or (gRunJournal = 0) or
     KeyPressed(VK_CONTROL) or KeyPressed(VK_SHIFT) or KeyPressed(VK_MENU) then Exit;
{$IFDEF GE_TESTHOOKS}
  if gTestMode then
  begin if not gTestJournalEnabled then Exit; end
  else
{$ENDIF}
  if LangGetInt(KEY_JOURNAL, 0) = 0 then Exit;
  if (form = nil) or (PPointer(PtrUInt(form) + ML_ROOT)^ = nil) or
     (PPointer(PtrUInt(form) + ML_CHILD)^ <> nil) or
     (PLongInt(PtrUInt(form) + ML_EXIT)^ <> 0) then Exit;
  CancelNumber;
  TFnRunJournal(Pointer(gRunJournal))(form);
  Result := True;
end;
function RowKind(row: Pointer): LongInt;
var i: LongInt; code: PtrUInt;
begin
  Result := -1;
  if not GiValid(row) then Exit;
  code := PtrUInt(PPointer(PtrUInt(row) + GI_OFS_LUP)^);
  for i := 0 to 4 do if (code <> 0) and (code = gClicks[i]) then
  begin Result := i; Exit; end;
end;
function IsRow(row: Pointer; kind: LongInt): Boolean;
var k: LongInt;
begin k := RowKind(row); Result := (k = kind) or ((kind = 3) and (k = 4)); end;
function Collect(panel: Pointer; kind: LongInt): TDialogRows;
var c: Pointer; guard, n: LongInt;
begin
  Result := nil;
  if not GiValid(panel) then Exit;
  c := GiFirstChild(panel); guard := 0;
  while GiValid(c) and (guard < GI_MAX_SIBLINGS) do
  begin
    if IsRow(c, kind) then
    begin n := Length(Result); SetLength(Result, n+1); Result[n] := c; end;
    c := GiNextSibling(c); Inc(guard);
  end;
  { A corrupt/cyclic tree must not produce a partial, differently numbered menu. }
  if GiValid(c) then begin Result := nil; Exit; end;
  DialogSortRows(Result);
end;
function FindPanel(form: Pointer; kind: LongInt): Pointer;
var root: Pointer;
begin
  Result := nil;
  root := PPointer(PtrUInt(form) + ML_CONTENT)^;
  if GiValid(root) then Result := TFnFind(Pointer(gFind))(root, Pointer(PANEL_NAMES[kind]), 0);
end;
function CanSelect(form, row: Pointer): Boolean;
var o: Pointer; guard: LongInt;
begin
  Result := False;
  if (PLongInt(PtrUInt(form) + ML_EXIT)^ <> 0) or
     (PPointer(PtrUInt(form) + ML_CHILD)^ <> nil) then Exit;
  o := row; guard := 0;
  while GiValid(o) and (guard < GI_MAX_SIBLINGS) do
  begin
    if not GiActive(o) then Exit;
    o := PPointer(PtrUInt(o) + GI_OFS_PARENT)^; Inc(guard);
  end;
  Result := not GiValid(o);
end;
procedure SelectRow(form, row: Pointer; kind: LongInt);
var data, choice, code: Pointer; pt: TPoint;
begin
  if not CanSelect(form, row) then Exit;
  if kind = 2 then
  begin
    { TfTalk.ChoiceMouseUp requires a mouse-down flag and a cursor hit test.
      Keyboard input uses its exact callback/refresh tail, without modifying
      ChoiceMousePressed or any other mouse/engine field. }
    choice := Pointer(PtrUInt(LongWord(GiUserValue(row))));
    if not GiValid(choice) then Exit;
    code := PPointer(PtrUInt(choice) + CHOICE_CALLBACK)^;
    if code <> nil then
      TFnAnswer(code)(PPointer(PtrUInt(choice) + CHOICE_CALLBACK + SizeOf(Pointer))^,
        PLongWord(PtrUInt(choice) + CHOICE_VALUE)^)
    else
    begin
      code := PPointer(PtrUInt(choice) + CHOICE_FALLBACK)^;
      if code = nil then Exit;
      TFnAnswerText(code)(PPointer(PtrUInt(choice) + CHOICE_FALLBACK + SizeOf(Pointer))^,
        PPointer(PtrUInt(choice) + CHOICE_TEXT)^);
    end;
    TFnSelf(Pointer(gTalkRestart))(form);
    TFn0(Pointer(gBreak))();
  end
  else
  begin
    { Delphi record-by-value ABI: Point is passed by address on the stack.
      The engine callback retains all availability/animation/CRC checks. }
    code := PPointer(PtrUInt(row) + GI_OFS_LUP)^;
    data := PPointer(PtrUInt(row) + GI_OFS_LUP + SizeOf(Pointer))^;
    pt.X := 0; pt.Y := 0;
    TFnClick(code)(data, row, 0, @pt);
  end;
end;
function HandleKey(form: Pointer; key: LongWord; kind: LongInt): Boolean;
var digit, index: LongInt; panel: Pointer; rows: TDialogRows; shift: Boolean;
begin
  Result := False;
  if not Enabled then begin CancelNumber; Exit; end;
  if KeyPressed(VK_CONTROL) or KeyPressed(VK_MENU) then
  begin CancelNumber; Exit; end;
  digit := DialogDigit(key);
  if digit < 0 then
  begin
    if (key <> VK_SHIFT) and (key <> VK_LSHIFT) and (key <> VK_RSHIFT) then CancelNumber;
    Exit;
  end;
  Result := True;
  if gHeld[key] then Exit;
  gHeld[key] := True;
  panel := FindPanel(form, kind);
  rows := Collect(panel, kind);
  if Length(rows) = 0 then begin CancelNumber; Exit; end;
  if not CanSelect(form, rows[0]) then begin CancelNumber; Exit; end;
  shift := KeyPressed(VK_SHIFT);
  if shift then
  begin
    if (gPendingForm <> form) or (gPendingPanel <> panel) or (gPendingFirst <> rows[0]) or
       (gPendingRevision <> gRevision) then CancelNumber;
    gPendingForm := form; gPendingPanel := panel; gPendingFirst := rows[0];
    gPendingKind := kind; gPendingRevision := gRevision;
    DialogNumberPush(gNumber, digit);
  end
  else
  begin
    CancelNumber; index := digit;
    if (index >= 1) and (index <= Length(rows)) then SelectRow(form, rows[index-1], kind);
  end;
end;
procedure HkGov(Self, Sender: Pointer; key: LongWord); register;
begin if not TryOpenJournal(Self, key) and not HandleKey(Self, key, 0) then TFnKey(gOrigKeys[0])(Self, Sender, key); end;
procedure HkRuins(Self, Sender: Pointer; key: LongWord); register;
begin if not TryOpenJournal(Self, key) and not HandleKey(Self, key, 1) then TFnKey(gOrigKeys[1])(Self, Sender, key); end;
procedure HkTalk(Self, Sender: Pointer; key: LongWord); register;
begin if not TryOpenJournal(Self, key) and not HandleKey(Self, key, 2) then TFnKey(gOrigKeys[2])(Self, Sender, key); end;
procedure HkQuest(Self, Sender: Pointer; key: LongWord); register;
begin if not TryOpenJournal(Self, key) and not HandleKey(Self, key, 3) then TFnKey(gOrigKeys[3])(Self, Sender, key); end;

procedure HkKeyUp(Self: Pointer; key: LongWord); register;
var form, panel: Pointer; rows: TDialogRows; index, kind: LongInt;
begin
  form := GiMessageLoop(Self);
  if GiValid(form) and (PPointer(PtrUInt(form) + ML_ROOT)^ = Self) then
    key := UiKeyBindings_TranslateUp(form,key);
  if key=0 then Exit; { suppressed old binding has no matching key-down }
  TFnKeyUp(gOrigKeyUp)(Self, key);
  if not GiValid(form) then Exit;
  if PPointer(PtrUInt(form) + ML_ROOT)^ <> Self then Exit; { only once, after recursive broadcast }
  if key <= High(gHeld) then gHeld[key] := False;
  if (key <> VK_SHIFT) and (key <> VK_LSHIFT) and (key <> VK_RSHIFT) then Exit;
  if KeyPressed(VK_SHIFT) then Exit; { the other Shift is still held }
  if (gPendingForm <> form) or not Enabled or
     KeyPressed(VK_CONTROL) or KeyPressed(VK_MENU) then
  begin CancelNumber; Exit; end;
  kind := gPendingKind;
  if (kind < 0) or (kind > 3) then begin CancelNumber; Exit; end;
  panel := FindPanel(form, kind); rows := Collect(panel, kind);
  index := DialogNumberResult(gNumber, Length(rows));
  if (panel <> gPendingPanel) or (Length(rows) = 0) or
     (gPendingRevision <> gRevision) then index := 0
  else if rows[0] <> gPendingFirst then index := 0;
  CancelNumber; { the action may rebuild the menu, open a modal form or raise EBreakMessageGI }
  if index > 0 then SelectRow(form, rows[index-1], kind);
end;

procedure HkText(Self, text: Pointer); register;
var row, panel: Pointer; kind, i, number, p: LongInt; rows: TDialogRows;
    numbered, original: WideString;
begin
  row := PPointer(PtrUInt(Self) + GI_OFS_PARENT)^;
  kind := RowKind(row); number := 0;
  if (kind >= 0) and Enabled then
  begin
    panel := PPointer(PtrUInt(row) + GI_OFS_PARENT)^;
    if kind = 4 then kind := 3;
    if GiValid(panel) and (GiName(panel) <> nil) and
       (WideString(GiName(panel)) = PANEL_NAMES[kind]) then
    begin
      rows := Collect(panel, kind);
      for i := 0 to High(rows) do if rows[i] = row then begin number := i+1; Break; end;
      Inc(gRevision);
    end;
  end;
  if number = 0 then begin TFnText(gOrigText)(Self, text); Exit; end;
  original := WideString(PWideChar(text));
  { Keep the engine's embedded bullet: mouse handlers rely on its child tree. }
  p := 0;
  if Copy(original,1,8) = '<Object=' then p := Pos('>', original);
  numbered := Copy(original,1,p) + GeIntToWS(number) + '. ' + Copy(original,p+1,Length(original));
  TFnText(gOrigText)(Self, Pointer(numbered));
end;

function HkLabel(Self, name, text: Pointer; flag: Boolean): Pointer; register;
var key, caption, yes_, no_: WideString; on_: Boolean;
begin
  if Available and (name <> nil) and (WideString(PWideChar(name)) = 'DefaultOrder') then
  begin
    key := KEY_USER; caption := WideString(PWideChar(LangGetStr('FormCfgSettings.SolDialogNumberKeys')));
    yes_ := WideString(PWideChar(LangGetStr('FormCfgSettings.Yes')));
    no_ := WideString(PWideChar(LangGetStr('FormCfgSettings.No')));
    TFnLabel(gOrigLabel)(Self, Pointer(key), Pointer(caption), False);
    on_ := Enabled;
    TFnChoice(Pointer(gAddChoice))(Self, 1, Pointer(yes_), on_, False);
    TFnChoice(Pointer(gAddChoice))(Self, 0, Pointer(no_), not on_, False);
  end;
  Result := TFnLabel(gOrigLabel)(Self, name, text, flag);
end;
procedure HkApply(Self, Sender: Pointer); register;
var oldGroup: LongInt; key: WideString;
begin
  UiKeyBindings_Save;
  if Available then
  begin
    oldGroup := PLongInt(PtrUInt(Self) + CFG_ACTIVE_GROUP)^;
    PLongInt(PtrUInt(Self) + CFG_ACTIVE_GROUP)^ := 0;
    try
      key := KEY_USER;
      if TFnHasOption(Pointer(gHasOption))(Self, Pointer(key)) then
        UserSetInt(KEY_USER, TFnGetOption(Pointer(gGetOption))(Self, Pointer(key)));
    finally
      PLongInt(PtrUInt(Self) + CFG_ACTIVE_GROUP)^ := oldGroup;
    end;
  end;
  TFnApply(gOrigApply)(Self, Sender);
end;

function UiDialogKeys_Install: Boolean;
var i: LongInt;
begin
  Result := False;
  if not GeSymsOk(['TfGov.MainPanelKeyDown','TfRuinsTalk.MainPanelKeyDown','TfTalk.MainPanelKeyDown',
    'TfPlanetQuest.QuestKeyDown','TfGov.ChoiceMouseUp','TfRuinsTalk.ChoiceMouseUp','TfTalk.ChoiceMouseUp',
    'TfPlanetQuest.ChoiceMouseUp','TfPlanetQuest.DisabledChoiceMouseUp','TObjectGI.BroadcastKeyUp',
    'TfTalk.RestartTextPresentation','F_BreakUiMessage','TLabelGI.SetText','TObjectGI.FindByNameRecursive',
    'TfCfgSettings.AddOptionLabel','TfCfgSettings.AddOptionChoice','TfCfgSettings.ApplyClicked',
    'TfCfgSettings.GetOptionValue','TfCfgSettings.HasOptionValue','Cfg.UserSettingsRootCell','Par.SetOrAdd']) then
  begin GeLog('DialogKeys: symbols missing -> vanilla dialogs and settings'); Exit; end;
  for i := 0 to 4 do gClicks[i] := GeSym(CLICK_SYMBOLS[i]);
  gFind := GeSym('TObjectGI.FindByNameRecursive');
  gAddChoice := GeSym('TfCfgSettings.AddOptionChoice'); gGetOption := GeSym('TfCfgSettings.GetOptionValue');
  gHasOption := GeSym('TfCfgSettings.HasOptionValue');
  gTalkRestart := GeSym('TfTalk.RestartTextPresentation'); gBreak := GeSym('F_BreakUiMessage');
  gRunJournal := GeSym('F_RunJournal');
  Result := SolHookEntryAuto(Api, 'DialogKeys.Gov', GE_OWNER, GeSym('TfGov.MainPanelKeyDown'), '', @HkGov, @gOrigKeys[0]) = GH_OK;
  Result := (SolHookEntryAuto(Api, 'DialogKeys.Ruins', GE_OWNER, GeSym('TfRuinsTalk.MainPanelKeyDown'), '', @HkRuins, @gOrigKeys[1]) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'DialogKeys.Talk', GE_OWNER, GeSym('TfTalk.MainPanelKeyDown'), '', @HkTalk, @gOrigKeys[2]) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'DialogKeys.Quest', GE_OWNER, GeSym('TfPlanetQuest.QuestKeyDown'), '', @HkQuest, @gOrigKeys[3]) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'DialogKeys.KeyUp', GE_OWNER, GeSym('TObjectGI.BroadcastKeyUp'), '', @HkKeyUp, @gOrigKeyUp) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'DialogKeys.Text', GE_OWNER, GeSym('TLabelGI.SetText'), '', @HkText, @gOrigText) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'DialogKeys.Option', GE_OWNER, GeSym('TfCfgSettings.AddOptionLabel'), '', @HkLabel, @gOrigLabel) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'DialogKeys.Apply', GE_OWNER, GeSym('TfCfgSettings.ApplyClicked'), '', @HkApply, @gOrigApply) = GH_OK) and Result;
  gReady := Result;
  CancelNumber;
end;
{$IFDEF GE_TESTHOOKS}
{$I ui_dialog_keys_test.inc}
{$ENDIF}
end.
