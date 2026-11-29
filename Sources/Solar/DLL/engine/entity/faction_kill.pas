unit faction_kill;
{ ============================================================================
  faction_kill -- the player kills a ship of a custom faction: the script is told WHERE, so it can move the relations.

  Stock TRanger.ApplyAttackReputationChanges (called on every fatal hit of a ranger) does nothing for such a victim:
      * `if Victim.HasScriptBindings then Exit`                      -- a ship bound to a script group (every tagged ship);
      * the planet loop requires `Star.Status.CustomFaction = ''`    -- a tagged system's planets are never touched.
  So no number of kills changed what the planets of a custom faction think of the player. The original runs untouched; after it,
  when the killer is the player and the victim has a script binding with its own faction name, the victim's star is queued.
  Script function CustomFactionKillPop() returns the oldest queued star (0 when none); the mod script applies its own rule
  (planets / ships of that faction in the system, RelationToRanger). Severity is not passed: the player's own kill only.
  Additive: nothing is queued for untagged victims; the queue is process-runtime and dropped by CustomFactionSpawnClear's twin
  CustomFactionKillClear().
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function FactionKill_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_log, gg_syms, gg_types, gg_calls, faction_info, script_fns, spawn_logic, faction_registry;

type
  { EAX=killer ranger, EDX=victim, [stack] Severity: double }
  TFnRep = procedure(killer, victim: Pointer; severity: Double); register;

var
  gLog: PLogChannel = nil;
  gQueue: TShipQueue;
  gOrigRep: Pointer;

procedure AfterKill(killer, victim: Pointer);
var binding, star: Pointer; tag: WideString;
begin
  if (not IsObj(killer)) or (not IsObj(victim)) or (killer = victim) then Exit;
  if killer <> PlayerShipC then Exit;
  binding := ShipScriptObjP(victim)^;
  if not IsObj(binding) then Exit;
  tag := TagText(ScriptTagP(binding)^);
  if tag = '' then Exit;
  { only the factions the mod script registered: the ships of other mods' factions (a foreign CustomFaction tag) are not ours }
  if FregFind(GFactions, PWideChar(tag), Length(tag)) < 0 then Exit;
  star := ShipCurStarP(victim)^;
  if not IsObj(star) then Exit;
  if not QueuePush(gQueue, PtrUInt(star)) then
    LogProblem(gLog, 'the kill queue is full (the script does not pop it)');
end;

procedure HkRep(killer, victim: Pointer; severity: Double); register;
begin
  TFnRep(gOrigRep)(killer, victim, severity);
  try
    AfterKill(killer, victim);
  except
    LogProblem(gLog, 'exception while queueing a kill -> ignored');
  end;
end;

function Handler_KillPop(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  SvSetInt(argArray[0], LongInt(QueuePop(gQueue)));
  Result := LongInt(argArray[0]);
end;

function Handler_KillClear(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  QueueClear(gQueue);
  SvSet(argArray[0], 0);
  Result := LongInt(argArray[0]);
end;

function KillRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'CustomFactionKillPop',   @Handler_KillPop);
  RegisterScriptFn(registry, 'CustomFactionKillClear', @Handler_KillClear);
  Result := 2;
end;

function FactionKill_Install: Boolean;
var a: PtrUInt;
begin
  Result := False;
  gLog := LogChannel('FactionKill', LOG_FAMILY);
  QueueClear(gQueue);
  if not GeSymsOk(['F_TRanger_ApplyAttackReputation']) then
  begin LogProblem(gLog, 'symbol missing -> kills of faction ships are not reported'); Exit; end;
  a := GeSym('F_TRanger_ApplyAttackReputation');
  ScriptFns_AddRegistrar(@KillRegistrar);
  Result := SolHookEntryAuto(Api, 'FactionKill.AttackReputation', GE_OWNER, a, '', @HkRep, @gOrigRep) = GH_OK;
end;

end.
