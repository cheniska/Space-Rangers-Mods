# Equipment ActCode and UseCode

Cosmetic variants of vanilla equipment use a separate mechanism and require
no ActCode: see [EQUIPMENT_VARIANTS_AND_HYPER.md](EQUIPMENT_VARIANTS_AND_HYPER.md).

Implemented 2026-10-31 for build `6ADF851C`. Not yet tested in the running game.

Both handlers are attached to the equipment definition in merged Lang:

```
CustomEquipment ^{
    TowUnit ^{
        OnUseCode ^{
            01=RunFunctionFromScript('SolTow', 'Use', ScriptItemActShip(), CurItem());
        }
        UseRequiresEquipped=1
        UseInSpace=1
    }
}
```

`OnActCode`, `OnActCodeTypes` and `OnActStepTypes` retain their existing meaning.
`OnUseCode` supplies the original **Activate** action in the ship screen. It
uses the activated item as `CurItem()` and the owning ship as
`ScriptItemActShip()`. `ScriptItemActParam()` starts at zero and its final value
is returned, as for vanilla UseCode. Existing per-item script UseCode has
priority. No ScriptItem binding is manufactured and no equipment field is
repurposed to hold code or owner pointers.

`UseRequiresEquipped=1` requires installation. The UI also recognizes an item
temporarily picked up from an equipment slot: the original inventory restore
runs before the final ownership/installation check.

`UseInSpace=1` allows activation only while the player is in normal space. The
code runs on the first foreground StarMap frame after closing the ship screen,
so functions such as `StarMapCustomSelectionMode` run on the correct screen.
Pending work is transient, cleared before execution and checked against the
game, Lang root, live ownership, item id, definition and installation. No item
pointer is dereferenced until it has been found in live ownership lists.

The default for both flags is zero. Code and flags are read against the current
Lang; disabling custom equipment removes this behavior. Builds without the new
symbols fail closed. UseCode uses the game's own source concatenator and
executor, as the vanilla use-code runner does.

The existing hooks publish `Ship.ItemInfo` (form, hovered item) and `Space.Frame`
(StarMap form, zero). Equipment use subscribes to these events instead of
installing competing hooks on ShowEquipmentInfo or DrawFrame. The two new
entry hooks are `EquipUse.Run` and `EquipUse.Mouse`.

Coverage is the current seven registry-backed equipment kinds: CargoHook,
Engine, FuelTanks, Radar, Scaner, RepairRobot and DefGenerator. This does not yet
extend the registry/storage to hulls, weapons or arbitrary vanilla items.
Artefacts and scripted miscellaneous items keep their original handlers.

Validation: check_build.ps1 (current EXE, hook audit, integration, tamper), plus
real runner tests for nested item/ship contexts, return parameters and exception
cleanup; SolTowUnit RScript compilation, sr-lab and krlint. Test reports are in
`DLL/research/TowBeam_visual_reference_20261031/`.

## Performance investigation, 2026-11-04

The user-run profile covers game turns 501–508. SolTow-attributed exclusive Run
time is 6130.502 ms and CopyFromFast time 3485.429 ms over eight windows
(1201.991 ms/window combined), with 650397 Run entries and 539555 copies.
These are partial attribution totals with profiling enabled, not an A/B saving.
The vanilla SF_RunFunctionFromScript clones its callee before setting
CurrentScript, so the profiler can label a portion of cross-script cloning and
execution UNRESOLVED. Do not assign all unresolved time to SolTow or treat the
existing mod ranking as complete.

An analysis-only rebuild with a linker map was made under
`TMP/reports/SolTow_profile_analysis/native_map`. Its executable sections match
the installed SolEngine DLL byte for byte; three captured hook targets agree on
the load base. Resolving the recorded samples gives 665 leaf samples in
equip_owner helpers (632 in Contains). Captured stacks include
HkDestroy -> HkConfigAct -> EquipPlacementOf -> Contains during NPC equipment
purchases. This confirms a platform hot path beyond the script-only totals.
`native_samples.json` in the same report directory holds the resolved evidence.
Samples are statistical and do not supply exact milliseconds for this path.

Pre-fix platform findings: HkConfigAct resolves placement before RunEntry checks the
event/step masks. EquipOwnerOf may search ranger, star-ship and planet-warrior
inventories when the supplied context is absent or cannot be found. The normal
equipped step has an O(1) slot check; do not claim every step scans the galaxy.
Candidate corrections are early mask rejection and avoiding owner rediscovery
where an audited event already supplies the authoritative ship. Preserve the
context of unequip/destruction after removal; do not use Item.OwnerId as a ship
owner or cache borrowed ship pointers in item fields.

SolTow findings: all twelve steps dispatch through RunFunctionFromScript;
g_StepOwner calls TN_Init every time, g_NpcStep repeats TN_Has/TN_Hook and runs
TN_Validate even for an empty tow. TN_Validate writes count/text after an empty
loop. Repeated TN_Mass/TN_Count/TN_Ids calls amplify VM cloning; TN_Mass is also
recomputed by candidate checks. TN_Beams is entered on steps 2–8 even before
rejecting a different system or an empty tow. TN_Loaded performs a galaxy scan,
but is an initialization/load path, not the Turn body (which is empty); its
duplicate initialization call does not explain the measured ongoing turns.

Optimization should preserve the simulation and event order: local reuse within
one handler with invalidation after mutation, minimal work for empty tows, and
separation of visual work from the NPC decision/cargo checks. Simply dropping
step callbacks or reducing the NPC simulation is not equivalent. No gameplay
code or installed DLL was changed by this investigation.

## Performance corrections installed, 2026-11-04

The common runner now rejects event/step mask misses before resolving any
placement. It preserves the ship supplied by the event dispatcher. Equip and
unequip use the enclosing ship-method context; only a direct equip/unequip call
with no context falls back to live ownership discovery. Destruction preserves
nil ship, matching TUselessItem.Destroy and the vanilla configuration runner;
it no longer scans every ship when an NPC discards purchased equipment.
Item-info keeps the viewing ship rather than replacing it with a physical owner.
No item fields or borrowed-owner cache were added.

SolTow's Init code replaces 32 calls to TN_Has/TN_Count/TN_Ids with the same
builtin reads. Public helper definitions are retained. StepOwner performs its
initialization check directly, empty tows avoid redundant validation writes and
beam-function calls, and TN_Mass snapshots its count/IDs/star within one call.
NPC planning, all twelve event steps, cargo limits and saved data/graph IDs are
preserved. No event mask, RU/EN Lang value or function name changed.

Validation: engine build/integration (normal, partial install, independent
symbols and tamper) passed; the extended ActCode test additionally checks mask
rejection with an inaccessible galaxy cell, nil destruction context, known
equip/viewer contexts and the direct-equip owner fallback. Offline hook audit
has no mismatches (nine existing dynamic-address D3D sites are unresolved by
that static audit). Both mods passed the targeted build/deploy pipeline with
zero warnings. Deployment reports are `TMP/reports/SolTow_perf_deploy` and
`TMP/reports/SolTow_platform_perf_deploy`; backup is
`backups/SolTow_perf_20261104_190504`. Post-fix gameplay timing is still pending.
