unit galaxy_aspect;
{ Apply the optional FullHD aspect before generating a new ordinary galaxy.
  An existing galaxy restores its own dimensions after loading or Lang reload.
  CustomGalaxy applies its options on the same new-game event. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function GalaxyAspect_Install: Boolean;

implementation

uses SysUtils, sol_engine, sol_lang, sol_log, log_logic, lang_reload, gg_syms,
  gg_types, aspect_logic, galaxy_custom;

var
  gLog: PLogChannel = nil;
  gInstalled: Boolean = False;

procedure RestoreGeometry(galaxy: Pointer);
begin
  if PtrUInt(galaxy) < $10000 then Exit;
  try
    if not CgRestoreGalaxyGeometry(galaxy) then
      LogProblem(gLog, 'could not restore saved galaxy dimensions');
  except
    LogProblem(gLog, 'exception while restoring saved galaxy dimensions');
  end;
end;

procedure OnLangReload;
begin
  RestoreGeometry(LiveGalaxy);
end;

procedure OnGalaxyLoaded(arg1, arg2: PtrUInt); cdecl;
begin
  RestoreGeometry(Pointer(arg1));
end;

procedure OnNewGameThread(arg1, arg2: PtrUInt); cdecl;
var w, h, x, y, nx, ny: LongInt;
begin
  try
    if LangGetInt('DLLSettings.Galaxy.Custom', 0) <> 0 then Exit;
    x := LangGetInt('Constellations.GalaxySizeX', 145);
    y := LangGetInt('Constellations.GalaxySizeY', 100);
    w := LangGetInt('DLLSettings.GalaxyAspect.Width', 0);
    h := LangGetInt('DLLSettings.GalaxyAspect.Height', 0);
    if AspectFit(x, y, w, h, nx, ny) then
      LogAt(gLog, LV_INFO, 'new game: galaxy size ' + IntToStr(x) + ' x ' +
        IntToStr(y) + ' -> ' + IntToStr(nx) + ' x ' + IntToStr(ny));
    { A previous party may have left its dimensions in these globals. }
    PLongInt(P_LangMapX)^ := nx;
    PLongInt(P_LangMapY)^ := ny;
  except
    LogProblem(gLog, 'exception while preparing new galaxy dimensions');
  end;
end;

function GalaxyAspect_Install: Boolean;
begin
  if gInstalled then Exit(True);
  gLog := LogChannel('GalaxyAspect');
  if not GgSymsResolve(['P_Galaxy', 'P_LangMapX', 'P_LangMapY']) then
  begin
    LogProblem(gLog, 'symbols are missing -> the engine size');
    Exit(False);
  end;
  gInstalled := LangReload_Subscribe(@OnLangReload) and
    GeOn(EV_NEWGAME_THREAD, @OnNewGameThread) and
    GeOn(EV_GALAXY_LOADED, @OnGalaxyLoaded);
  Result := gInstalled;
end;

end.
