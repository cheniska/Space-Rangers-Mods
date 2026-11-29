unit lang_reload;
(* ============================================================================
  lang_reload -- ONE hook on MB_Galaxy_Initialization (the engine reloads its Lang there: the vanilla names and tables are set again) and a
  list of entities that want to redo their work after it. An entity calls LangReload_Subscribe(proc) from its Install; the hook is put on the
  first call, the later calls only add to the list. The procs run after the engine's own function, in the order they subscribed; a proc that raises
  does not stop the others.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

type
  TLangReloadProc = procedure;

{ False = the hook could not be put (the symbol is missing or SolHook refused): the proc will never run }
function LangReload_Subscribe(proc: TLangReloadProc): Boolean;

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_log, log_logic;

type
  TFnInit = function: LongInt; register;       { MB_Galaxy_Initialization: no arguments are read }

const
  MAX_PROCS = 16;

var
  gProcs: array[0..MAX_PROCS - 1] of TLangReloadProc;
  gCount: LongInt = 0;
  gOrig: Pointer = nil;
  gHooked: Boolean = False;
  gTried: Boolean = False;
  gLog: PLogChannel = nil;
  gReloadEvent: LongInt = -1;

function Hk: LongInt; register;
var i: LongInt;
begin
  Result := TFnInit(gOrig)();                   { the engine reloads its Lang and names its tables }
  SolEventRaiseIfAny(Api, gReloadEvent, 0, 0);
  for i := 0 to gCount - 1 do
    try
      gProcs[i]();
    except
      LogProblem(gLog, 'a Lang-reload subscriber raised an exception (number ' + IntToStr(i) + ')');
    end;
end;

function LangReload_Subscribe(proc: TLangReloadProc): Boolean;
var i: LongInt;
begin
  Result := False;
  if not Assigned(proc) then Exit;
  if gLog = nil then gLog := LogChannel('LangReload');
  for i := 0 to gCount - 1 do
    if gProcs[i] = proc then begin Result := gHooked; Exit; end;      { subscribed already }
  if gCount >= MAX_PROCS then begin LogProblem(gLog, 'too many Lang-reload subscribers'); Exit; end;
  if not gTried then
  begin
    gTried := True;
    gReloadEvent := SolEventId(Api, EV_LANG_RELOADED);
    if GeSymsOk(['F_MB_Galaxy_Initialization']) then
      gHooked := SolHookEntryAuto(Api, 'LangReload', GE_OWNER, GeSym('F_MB_Galaxy_Initialization'), '', @Hk, @gOrig) = GH_OK
    else LogProblem(gLog, 'F_MB_Galaxy_Initialization is missing -> no Lang-reload subscriber will run');
  end;
  if not gHooked then Exit;
  gProcs[gCount] := proc;
  Inc(gCount);
  Result := True;
end;

end.
