unit coalition_state;
{ Sets the Coalition defeat and pirate ending flags together. No hook. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}

interface

function CoalitionState_Install: Boolean;

implementation

uses sol_engine, script_fns;

const
  { TGalaxy fields, SpaceRangersHD_decomp/source/game/aGalaxy.pas. }
  GAL_PIRATE_WIN_TURN = $140;
  GAL_PIRATE_WIN_TYPE = $144;
  GAL_COALITION_DEFEATED_TURN = $148;
  GAL_CURRENT_TURN = $4C;
  PIRATE_WIN_COALITION_DEFEAT = 5;

var
  gGalaxyCell: PtrUInt = 0;

{ SolCoalitionState(state): 0 = Coalition restored, 1 = defeated with pirate
  ending 5. Returns 1 on success, 0 for invalid state or missing galaxy.
  This writes state fields only; game news and achievements are unaffected. }
function HandleState(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var galaxy: Pointer; state, turn, ok: LongInt;
begin
  ok := 0;
  if (argCount >= 1) and (gGalaxyCell <> 0) then
  begin
    state := SvGet(argArray[1]);
    if (state = 0) or (state = 1) then
    begin
      galaxy := PPointer(gGalaxyCell)^;
      if galaxy <> nil then
      begin
        if state = 0 then
        begin
          PLongInt(PtrUInt(galaxy) + GAL_COALITION_DEFEATED_TURN)^ := 0;
          PLongInt(PtrUInt(galaxy) + GAL_PIRATE_WIN_TURN)^ := 0;
          PLongInt(PtrUInt(galaxy) + GAL_PIRATE_WIN_TYPE)^ := 0;
        end
        else
        begin
          turn := PLongInt(PtrUInt(galaxy) + GAL_CURRENT_TURN)^;
          PLongInt(PtrUInt(galaxy) + GAL_COALITION_DEFEATED_TURN)^ := turn;
          PLongInt(PtrUInt(galaxy) + GAL_PIRATE_WIN_TURN)^ := turn;
          PLongInt(PtrUInt(galaxy) + GAL_PIRATE_WIN_TYPE)^ := PIRATE_WIN_COALITION_DEFEAT;
        end;
        ok := 1;
        GeLogNum('CoalitionState', 'SET', state, PLongInt(PtrUInt(galaxy) + GAL_CURRENT_TURN)^);
      end;
    end;
  end;
  SvSet(argArray[0], ok);
  Result := LongInt(argArray[0]);
end;

function RegisterFns(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolCoalitionState', @HandleState);
  Result := 1;
end;

function CoalitionState_Install: Boolean;
begin
  gGalaxyCell := GeSym('P_Galaxy');
  Result := gGalaxyCell <> 0;
  if Result then ScriptFns_AddRegistrar(@RegisterFns)
  else GeLog('CoalitionState: P_Galaxy missing -> builtin unavailable');
end;

end.
