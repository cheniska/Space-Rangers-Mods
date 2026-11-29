unit equip_fix;
{ ============================================================================
  equip_fix -- null-source guards for equipment generation and pirate raids. Prevents the vanilla crash in a star
  with NO inhabited planets (Owner = 6 everywhere), exactly the state empty_galaxy leaves the extra clusters in:
    - Loot_GenEquipmentDrop: the `a3` source-planet pick can come back nil -> branch to the function's own
      return-null epilogue
    - TPlanet_NextDay_PirateRaidGroup: the same nil pick once the settle sim populates an arm and the raid AI scans
      its stars -> skip this star's raid
  Both are no-ops for a non-nil source (the original runs unchanged) and are bug fixes: they act only when Lang
  DLLSettings.BugFix.EquipLootNull / EquipRaidNull are on (see bugfix.pas). Transcribed from the legacy GalaxyGrowth.pas.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function EquipFix_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, bugfix;

var
  gLootOrig: Pointer = nil;       { SolHook trampolines: the displaced instructions of each site + the way back }
  gLootNull: Pointer = nil;
  gRaidOrig: Pointer = nil;
  gRaidSkip: Pointer = nil;
  gLootOn: Boolean = False;       { Lang DLLSettings.BugFix.EquipLootNull (read by the hook, registers saved) }
  gRaidOn: Boolean = False;       { Lang DLLSettings.BugFix.EquipRaidNull }

procedure RefreshLootFlag; register;
begin gLootOn := BugFixOn(bfEquipLootNull); end;

procedure RefreshRaidFlag; register;
begin gRaidOn := BugFixOn(bfEquipRaidNull); end;

{ TRuins.GenerateEquipmentOffer, right after its prologue pushes (the site is `mov [ebp-8],ecx; mov [ebp-4],edx`): ECX = a3, the
  source planet. A nil source goes to the function's own return-null epilogue with the return accumulator = 0.
  BUILD-SPECIFIC FACT (2026-10-06, O+): the accumulator is EDI (the epilogue does `mov eax,edi; pop edi; ...`); before that
  build it was the frame slot [ebp-10h]. Everything else runs the vanilla instructions through the SolHook trampoline. }
procedure LootDropNullTramp; assembler; nostackframe;
asm
  pushad
  pushfd
  call RefreshLootFlag
  popfd
  popad
  cmp  byte ptr [gLootOn], 0         { fix off: the original, unchanged }
  je   @src_ok
  test ecx, ecx                      { a3 (source planet) }
  jnz  @src_ok
  xor  edi, edi                      { return accumulator := 0 (the epilogue returns it; the pushed edi is restored there) }
  jmp  dword ptr [gLootNull]
@src_ok:
  jmp  dword ptr [gLootOrig]
end;

{ TPlanet.NextDay_PirateRaidGroup: EAX = the planet the pick returned (the site is the instruction that stores it as `self`).
  A nil pick skips this star's raid. The vanilla instructions run through the SolHook trampoline. }
procedure RaidGroupNullTramp; assembler; nostackframe;
asm
  pushad
  pushfd
  call RefreshRaidFlag
  popfd
  popad
  cmp  byte ptr [gRaidOn], 0         { fix off: the original, unchanged }
  je   @self_ok
  test eax, eax
  jnz  @self_ok
  jmp  dword ptr [gRaidSkip]
@self_ok:
  jmp  dword ptr [gRaidOrig]
end;

function EquipFix_Install: Boolean;
const
  LootPattern = '89 4D F8 89 55 FC';   { mov [ebp-8],ecx; mov [ebp-4],edx : the argument saves, a3 is still in ECX }
  RaidPattern = '8B F0 0F B6 46 74';   { mov esi,eax; movzx eax,byte [esi+74h] : eax = the pick, esi = self }
var aLoot, aLootNull, aRaid, aRaidSkip: PtrUInt;
begin
  Result := False;
  aLoot := GeSym('SITE_LOOTDROP_NULLGUARD_ADDR');
  aLootNull := GeSym('LOOTDROP_NULL_EPILOGUE');
  aRaid := GeSym('SITE_RAIDGROUP_NULLGUARD_ADDR');
  aRaidSkip := GeSym('RAIDGROUP_SKIP');
  if (aLoot = 0) or (aLootNull = 0) or (aRaid = 0) or (aRaidSkip = 0) then
  begin GeLog('equip_fix: symbols missing -> no null-source guards'); Exit; end;
  gLootNull := Pointer(aLootNull);
  gRaidSkip := Pointer(aRaidSkip);
  Result := (SolHookSiteAuto(Api, 'EquipFix.LootDropNull', GE_OWNER, aLoot, LootPattern, @LootDropNullTramp, @gLootOrig) = GH_OK)
        and (SolHookSiteAuto(Api, 'EquipFix.RaidGroupNull', GE_OWNER, aRaid, RaidPattern, @RaidGroupNullTramp, @gRaidOrig) = GH_OK);
end;

end.
