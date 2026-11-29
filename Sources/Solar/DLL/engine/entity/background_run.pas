unit background_run;
{ ============================================================================
  background_run -- the game does not freeze while its window is in the background.

  Vanilla: WM_ACTIVATEAPP(0) -> Application.OnDeactivate -> TAD.ApplicationDeactivated -> HandleApplicationDeactivated
  (Rangers.dpr). In FULLSCREEN (WindowedModeRequested = False) it does `RuntimeActive := False`, and the message pump
  (GR_WinMessage) then Sleep(1)-waits for the next window message instead of returning to the game loop: the game stops
  until the window is activated. A game started from another window (browser, file manager) gets that deactivation at
  start, so it sits "not responding" in the task manager until the player clicks it. In windowed mode the function
  returns at once (nothing is paused) -- the same effect this unit gives the fullscreen mode.

  Hook: SolHookEntryAuto on HandleApplicationDeactivated (no arguments, no result; the rest of the function is dead code
  in this build, only the `RuntimeActive := False` line is live). The hook either returns without calling the original
  (RuntimeActive stays True) or calls it.

  Two independent switches (Lang):
    DLLSettings.BugFix.BackgroundStart     (bugfix.pas; SolUtilities sets All=1)  the START-UP deactivation is ignored:
        only within the first STARTUP_MS after SolEngine installed, so a game that is launched while another window is active
        starts running instead of waiting for a click; the window is brought to the foreground once (see below).
        Before Lang is loaded, the switch is OFF and the vanilla deactivation runs.
    DLLSettings.BackgroundRun.Fullscreen   0 (default) | 1   the game keeps running in the background in fullscreen too
        (every deactivation is ignored). OPT-IN: in exclusive fullscreen Direct3D the device may be lost while another
        window is active; the engine's own reset is done on activation (MainWindowProc), the frames drawn in between go
        to a lost device. Not verified in the game.
  Diagnostics: SolHook.log, tag BGR_* (one GeLogNum per decision, the first BGR_MAX_LOG ones).

  Foreground: the window is found among the windows of the CALLING thread (the hook runs inside the window's own message
  dispatch, so SetForegroundWindow / AttachThreadInput act on the right thread -- the reason a watcher thread cannot do
  this), by the window class the game registers ('Rangers MainClassName', GR_Main.pas). Once per process, only inside the
  start-up window, never when the player deactivated the game on purpose later.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function BackgroundRun_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, bugfix;

const
  STARTUP_MS = 30000;                       { how long after install a deactivation counts as the start-up one }
  BGR_MAX_LOG = 12;
  GAME_CLASS: WideString = 'Rangers MainClassName';

type
  TProc0 = procedure; register;

var
  gOrig: Pointer = nil;
  gT0: DWORD = 0;
  gForegroundDone: Boolean = False;
  gLogged: LongInt = 0;

function EnumCb(h: HWND; lp: LPARAM): WINBOOL; stdcall;
var cls: array[0..63] of WideChar;
begin
  Result := True;
  if (GetClassNameW(h, @cls[0], 64) > 0) and (WideString(PWideChar(@cls[0])) = GAME_CLASS) then
  begin
    PHandle(lp)^ := h;
    Result := False;
  end;
end;

{ main (window) thread only }
function FindGameWindow: HWND;
var h: HWND;
begin
  h := 0;
  EnumThreadWindows(GetCurrentThreadId, @EnumCb, LPARAM(@h));
  Result := h;
end;

procedure ForceForeground;
var h, fg: HWND; me, ft: DWORD; ok: Boolean;
begin
  h := FindGameWindow;
  if h = 0 then begin GeLogNum('BackgroundRun', 'BGR_NOWINDOW', 0, 0); Exit; end;
  fg := GetForegroundWindow;
  me := GetCurrentThreadId;
  ft := 0;
  if fg <> 0 then ft := GetWindowThreadProcessId(fg, nil);
  if (ft <> 0) and (ft <> me) then AttachThreadInput(me, ft, True);
  if IsIconic(h) then ShowWindow(h, SW_RESTORE);
  ok := SetForegroundWindow(h);
  BringWindowToTop(h);
  if (ft <> 0) and (ft <> me) then AttachThreadInput(me, ft, False);
  GeLogNum('BackgroundRun', 'BGR_FOREGROUND', LongInt(h), Ord(ok));
end;

procedure Note(const tag: AnsiString; a, b: LongInt);
begin
  if gLogged >= BGR_MAX_LOG then Exit;
  Inc(gLogged);
  GeLogNum('BackgroundRun', tag, a, b);
end;

{ HandleApplicationDeactivated: no arguments, no result }
procedure HkDeactivated; register;
var startup, skip: Boolean; haveLang: Boolean;
begin
  haveLang := LangRoot <> nil;
  startup := (GetTickCount - gT0) < STARTUP_MS;
  skip := False;
  if startup and haveLang then skip := BugFixOn(bfBackgroundStart);
  if (not skip) and haveLang then skip := LangGetInt('DLLSettings.BackgroundRun.Fullscreen', 0) <> 0;
  if skip then
  begin
    Note('BGR_IGNORED', Ord(startup), Ord(haveLang));
    if startup and (not gForegroundDone) then
    begin
      gForegroundDone := True;
      ForceForeground;
    end;
    Exit;
  end;
  TProc0(gOrig)();
end;

function BackgroundRun_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['F_HandleAppDeactivated']) then
  begin GeLog('background_run: symbols missing -> no background run'); Exit; end;
  gT0 := GetTickCount;
  Result := SolHookEntryAuto(Api, 'BackgroundRun.Deactivated', GE_OWNER, GeSym('F_HandleAppDeactivated'), '', @HkDeactivated, @gOrig) = GH_OK;
end;

end.
