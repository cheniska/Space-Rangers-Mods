unit generator;
{ ============================================================================
  generator -- the galaxy GENERATOR entity: the single owner of the TGalaxy.GenerateConstellationsAndStars
  hook, and the one place that decides WHICH implementation generates an arm.

  Structure (each part is its own unit and knows nothing about the others):
    generator.pas     this unit: the hook + the vanilla gate + the provider choice
    galaxy_arms.pas   how many arms, their gap, merging them into one galaxy      (calls a provider per arm)
    galaxy_custom.pas the editable numbers (stars/sectors/map size) and their files (CgSectors ...)
    gen_classic.pas   provider: the faithful Pascal port of the vanilla algorithm
    gen_fast.pas      provider: the optional fast layout (gen_layout_sim.pas is its pure-Pascal core)

  Vanilla gate (additive-only rule): the port replaces the engine's generator ONLY when the loaded Lang
  asks for it -- Constellations.GalaxyCountConstellations, GalaxyArmCount or GalaxyFastGen present. With
  none of them the ORIGINAL function runs (through the trampoline SolHook built).

  Provider choice per arm: the fast provider when Lang Constellations.GalaxyFastGen=1 (and it succeeds),
  otherwise the classic one. A third-party generator would plug in here the same way.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function Generator_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, gg_syms, gg_types, gg_calls, gen_common, gen_progress,
     gen_classic, gen_fast, galaxy_arms;

var
  gOrigGen: Pointer = nil;     { SolHook trampoline: the relocated displaced prologue + the jump back }

{ one arm: fast layout if asked for and successful, else the classic port }
procedure Provide(gal: Pointer; race: Byte; baseX, baseY, generic: LongInt);
begin
  if (baseX = 0) and (baseY = 0) and FastGenEnabled then
    if FastGenerate(gal, race, generic) then Exit;
  ClassicGenerate(gal, race, baseX, baseY, generic);
end;

{ the hook body proper. eax=gal, dl=playerRace on entry (see GenEntryHook). }
procedure GenHookBody(gal: Pointer; race: Byte); register;
begin
  ArmsGenerate(gal, race, @Provide);
end;

function GenUsePort: Boolean;
const ABSENT = Low(LongInt);
begin
  Result := (LangGetInt('Constellations.GalaxyCountConstellations', ABSENT) <> ABSENT)
         or (LangGetInt('Constellations.GalaxyArmCount', ABSENT) <> ABSENT)
         or (LangBlock('Constellations.AddedArms') <> nil)
         or (LangGetInt('Constellations.GalaxyFastGen', ABSENT) <> ABSENT);
end;

{ entry stub @TGalaxy.GenerateConstellationsAndStars. eax=gal, dl=playerRace. }
procedure GenEntryHook; assembler; nostackframe;
asm
  push  eax
  push  edx
  push  ecx
  call  GenUsePort
  test  al, al
  pop   ecx
  pop   edx
  pop   eax
  jnz   @port
  jmp   dword ptr [gOrigGen]         { vanilla: EAX/DL/stack untouched }
@port:
  movzx edx, dl
  push  edx
  push  eax
  call  GenHookBody
  add   esp, 8
  ret
end;

function Generator_Install: Boolean;
var entry: PtrUInt;
begin
  Result := False;
  if not GenSymsResolve then
  begin GeLog('generator: symbols missing -> vanilla generation'); Exit; end;
  FillChar(GP, SizeOf(GP), 0);

  { the symbol table already identified the function; SolHook relocates whatever prologue this build has }
  entry := ADDR_GenerateConstellationsAndStars;
  Result := SolHookEntryAuto(Api, 'Generator.GenerateConstellationsAndStars', GE_OWNER, entry, '',
                             @GenEntryHook, @gOrigGen) = GH_OK;
end;

end.
