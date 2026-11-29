unit fullhd_guard;
{ The main menu calls native callbacks BEFORE queueing OnPressCode, then its
  ExecuteUiCode runs that queued block. Block native New/Load without showing
  a second message: the button's namespaced GalamapFullHD block shows it once.
  Rejected keyboard shortcuts do not reach the original queueing code, so
  only that path executes the namespaced message synchronously.
  Other OnPressCode children and all acceptable resolutions remain untouched. }
{$mode objfpc}{$H+}
interface
function FullHDGuard_Install: Boolean;
implementation
uses Windows, gh_types, gh_client, sol_engine, sol_lang, gi_tree, fullhd_logic;
type
  TClick = procedure(Self, Sender: Pointer); register;
  TKey = procedure(Self, Sender: Pointer; Key: LongWord); register;
  TFind = function(Self, Name: Pointer): Pointer; register;
  TConcat = procedure(Block, OutString: Pointer); register;
  TExecute = procedure(Source, Scope: Pointer); register;
var
  gNew, gLoad, gKey: Pointer;
  gWidthCell, gHeightCell: PtrUInt;
  gFind: TFind; gConcat: TConcat; gExecute: TExecute;
function Blocked(Self, Sender: Pointer; Notify: Boolean): Boolean;
var W, H, MinW, MinH, I: LongInt; B, Child: Pointer; Name, Code: WideString;
begin
  Result := False;
  MinW := LangGetInt('GalamapFullHD.MinWidth', 0);
  MinH := LangGetInt('GalamapFullHD.MinHeight', 0);
  if (MinW <= 0) or (MinH <= 0) then Exit;
  if not GiValid(PPointer(gWidthCell)^) or not GiValid(PPointer(gHeightCell)^) then
    Result := True
  else
  begin
    W := PLongInt(PPointer(gWidthCell)^)^; H := PLongInt(PPointer(gHeightCell)^)^;
    Result := not FullHDAllowed(W, H, MinW, MinH);
  end;
  if not Result or not Notify then Exit;
  try
    { Keyboard paths supply nil Sender. Both buttons share the message. }
    if not GiValid(Sender) then begin Name := 'New'; Sender := gFind(Self, Pointer(Name)); end;
    if GiValid(Sender) then
    begin
      B := PPointer(PByte(Sender) + GI_OFS_BUTTON_PRESSCODE)^;
      for I := 0 to BlkCount(B) - 1 do
        if BlkChildName(B, I) = 'GalamapFullHD' then
        begin
          Child := BlkChild(B, I); Code := ''; gConcat(Child, @Code);
          if Code <> '' then begin gExecute(Pointer(Code), nil); Exit; end;
        end;
    end;
  except
    GeLog('FullHDGuard: UI message failed; keeping the launch blocked');
  end;
  { Missing UI data must never allow the unsafe start. }
  MessageBoxW(0, 'SolGalamapFullHD requires a game resolution of at least 1920x1080. Disable this mod or increase the game resolution.',
    'Solar', MB_OK or MB_ICONERROR);
end;
procedure NewHook(Self, Sender: Pointer); register;
begin if not Blocked(Self, Sender, False) then TClick(gNew)(Self, Sender); end;
procedure LoadHook(Self, Sender: Pointer); register;
begin if not Blocked(Self, Sender, False) then TClick(gLoad)(Self, Sender); end;
procedure KeyHook(Self, Sender: Pointer; Key: LongWord); register;
begin
  { F3/L opens the load dialog directly, bypassing LoadGameClicked. }
  if ((Key = VK_F3) or (Key = Ord('L')) or (Key = Ord('N')) or (Key = VK_RETURN)) and
     ((GetAsyncKeyState(VK_CONTROL) and $8000) = 0) and
     ((GetAsyncKeyState(VK_SHIFT) and $8000) = 0) and
     ((GetAsyncKeyState(VK_MENU) and $8000) = 0) then
    if Blocked(Self, nil, True) then Exit;
  TKey(gKey)(Self, Sender, Key);
end;
function FullHDGuard_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['TfMainForm.NewGameClicked', 'TfMainForm.LoadGameClicked', 'TfMainForm.MainPanelKeyDown',
    'Gfx.GameScreenWidthCell', 'Gfx.GameScreenHeightCell', 'TMessageLoopGI.GetByName',
    'TBlockParEC.ConcatenateValues', 'F_ExecuteScriptText']) then Exit;
  gWidthCell := GeSym('Gfx.GameScreenWidthCell'); gHeightCell := GeSym('Gfx.GameScreenHeightCell');
  gFind := TFind(GeSym('TMessageLoopGI.GetByName'));
  gConcat := TConcat(GeSym('TBlockParEC.ConcatenateValues'));
  gExecute := TExecute(GeSym('F_ExecuteScriptText'));
  Result := (SolHookEntryAuto(Api, 'FullHDGuard.New', GE_OWNER, GeSym('TfMainForm.NewGameClicked'), '', @NewHook, @gNew) = GH_OK);
  Result := (SolHookEntryAuto(Api, 'FullHDGuard.Load', GE_OWNER, GeSym('TfMainForm.LoadGameClicked'), '', @LoadHook, @gLoad) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'FullHDGuard.Keys', GE_OWNER, GeSym('TfMainForm.MainPanelKeyDown'), '', @KeyHook, @gKey) = GH_OK) and Result;
end;
end.
