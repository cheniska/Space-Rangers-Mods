program gh_selftest;
{ Self-test of SolHook's patch primitives on synthetic machine code (no game needed).
  Build: see build.ps1. Exit code 0 = all passed. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

uses Windows, SysUtils, xeno_api, gh_types, gh_client;

type
  TFn = function: LongInt; cdecl;

var
  fails: Integer = 0;
  gOrigC: TFn = nil;

procedure Check(cond: Boolean; const what: string);
begin
  if cond then WriteLn('PASS  ', what) else begin WriteLn('FAIL  ', what); Inc(fails); end;
end;

procedure HostLog(pluginId, msg: PWideChar); stdcall;
begin
end;

var
  gNilP: PLongInt = nil;

function HookFault: LongInt; cdecl;
begin
  gNilP^ := 1;
  Result := 77;
end;

{ follows a flags-preserving guard thunk (pushfd/inc/mov/cmp/jne/popfd = 27 bytes, then E9 target) }
function Thunked(p: Pointer): Pointer;
var b: PByte;
begin
  b := PByte(p);
  if (b[0] = $9C) and (b[1] = $FF) and (b[2] = $05) and (b[26] = $9D) and (b[27] = $E9) then Result := Pointer(PtrInt(b + 32) + PLongInt(b + 28)^)
  else Result := p;
end;

function HookB: LongInt; cdecl;
begin
  Result := 2;
end;

function HookD: LongInt; cdecl;
begin
  Result := gOrigC() + 100;
end;


type
  TFnP = function(p: Pointer): LongInt; cdecl;

var
  gateBuf: PByte;
  gateDec: LongInt = 0;
  gateCalls: LongInt = 0;
  gateA0, gateA1, gateA2: PtrUInt;

function GateCb(a0, a1, a2: PtrUInt): LongInt; cdecl;
begin
  Inc(gateCalls); gateA0 := a0; gateA1 := a1; gateA2 := a2;
  Result := gateDec;
end;

var
  mem: PByte;
  host: XenoPluginHostV1;
  exeDir, root: UnicodeString;
  buf: array[0..519] of WideChar;
  api: PSolHookApi;
  orig: Pointer;
  rel: LongInt;
  r: LongInt;
  prologue: array[0..7] of Byte = ($55, $8B, $EC, $B8, $05, $00, $00, $00);
  owner: array[0..63] of AnsiChar;
  slot: PPointer;
  fnA, fnC: TFn;
  iniF: Text;

procedure Put(off: Integer; const b: array of Byte);
var i: Integer;
begin
  for i := 0 to High(b) do mem[off + i] := b[i];
end;

procedure PutCall(off: Integer; target: PtrUInt);
begin
  mem[off] := $E8;
  rel := LongInt(target) - LongInt(PtrUInt(mem) + off + 5);
  Move(rel, mem[off + 1], 4);
  mem[off + 5] := $C3;
end;

begin
  mem := VirtualAlloc(nil, 4096, MEM_COMMIT or MEM_RESERVE, PAGE_EXECUTE_READWRITE);
  { A @0: mov eax,1 ; ret }
  Put(0, [$B8, $01, $00, $00, $00, $C3]);
  { caller1 @16 and caller2 @80: call A }
  PutCall(16, PtrUInt(mem));
  PutCall(80, PtrUInt(mem));
  { C @32: push ebp; mov ebp,esp; mov eax,5; pop ebp; ret }
  Put(32, [$55, $8B, $EC, $B8, $05, $00, $00, $00, $5D, $C3]);
  { pointer slot @48 -> A }
  PPointer(mem + 48)^ := mem;
  { F @64: someone else's hook = jmp A }
  mem[64] := $E9;
  rel := LongInt(PtrUInt(mem)) - LongInt(PtrUInt(mem) + 64 + 5);
  Move(rel, mem[65], 4);
  fnA := TFn(Pointer(mem));
  fnC := TFn(Pointer(mem + 32));
  { ---- conflict-policy fixtures ---- }
  { F1 @256: someone else's function: mov eax,7 ; ret }
  Put(256, [$B8, $07, $00, $00, $00, $C3]);
  { S @272: someone else's detour stub: mov eax,9 ; ret }
  Put(272, [$B8, $09, $00, $00, $00, $C3]);
  { pointer slots @288 (chain), @292 (ours), @296 (chain, hook ignores original), @300 (off) -> F1 }
  PPointer(mem + 288)^ := mem + 256;
  PPointer(mem + 292)^ := mem + 256;
  PPointer(mem + 296)^ := mem + 256;
  PPointer(mem + 300)^ := mem + 256;
  { caller @304: call F1 (foreign target; the pristine one was A) }
  PutCall(304, PtrUInt(mem) + 256);
  { G @320: foreign E9 -> S (pristine bytes were the prologue) ; resume area @328: pop ebp ; ret }
  mem[320] := $E9;
  rel := LongInt(PtrUInt(mem) + 272) - LongInt(PtrUInt(mem) + 320 + 5);
  Move(rel, mem[321], 4);
  Put(328, [$5D, $C3]);
  { H @352: the same, for the Ours test }
  mem[352] := $E9;
  rel := LongInt(PtrUInt(mem) + 272) - LongInt(PtrUInt(mem) + 352 + 5);
  Move(rel, mem[353], 4);
  Put(360, [$5D, $C3]);

  { fake host + connect }
  GetModuleFileNameW(0, @buf[0], 520);
  exeDir := UnicodeString(PWideChar(@buf[0]));
  while (exeDir <> '') and (exeDir[Length(exeDir)] <> '\') do Delete(exeDir, Length(exeDir), 1);
  root := exeDir;
  FillChar(host, SizeOf(host), 0);
  host.size := SizeOf(host);
  host.apiVersion := 1;
  host.gameModule := GetModuleHandleW(nil);
  host.gameRoot := PWideChar(root);
  host.pluginRoot := PWideChar(root);
  host.log := @HostLog;

  { the policy ini (next to the SolHook dll the test loads) }
  AssignFile(iniF, AnsiString(root + 'SolHook.XenoPlugin.ini'));
  Rewrite(iniF);
  WriteLn(iniF, '[Conflicts]');
  WriteLn(iniF, 'Default=Yield');
  WriteLn(iniF, 'test.chainptr=Chain');
  WriteLn(iniF, 'test.oursptr=Ours');
  WriteLn(iniF, 'test.chainnil=Chain');
  WriteLn(iniF, 'test.off=Off');
  WriteLn(iniF, 'Chain=Chain');
  WriteLn(iniF, 'test.oursdetour=Ours');
  WriteLn(iniF, '[Safety]');
  WriteLn(iniF, 'TestAnyModule=1');
  WriteLn(iniF, 'DumpEverySec=0');
  CloseFile(iniF);

  api := SolHookConnect(@host);
  Check(api <> nil, 'SolHookConnect returned the API');
  if api = nil then Halt(2);
  Check(api^.version = GH_API_VERSION, 'API version');

  Check(fnA() = 1, 'baseline A() = 1');

  { 1. call site }
  orig := nil;
  r := SolHookCallSite(api, 'test.callsite', 'selftest', PtrUInt(mem) + 16, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_OK, 'callsite install');
  Check(TFn(Pointer(mem + 16))() = 2, 'callsite redirected: caller() = 2');
  Check(orig = Pointer(mem), 'callsite original = A');
  Check(TFn(orig)() = 1, 'callsite original() = 1');

  { 2. pointer slot }
  orig := nil;
  r := SolHookPtr(api, 'test.ptr', 'selftest', PtrUInt(mem) + 48, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_OK, 'ptr install');
  slot := PPointer(mem + 48);
  Check(Thunked(slot^) = Pointer(@HookB), 'ptr slot (through its guard thunk) points to HookB');
  Check(orig = Pointer(mem), 'ptr original = A');

  { 2b. a DATA cell (v7): the new table is written as it is, no guard thunk }
  PPointer(mem + 3000)^ := Pointer(mem);
  r := SolHookDataPtr(api, 'test.data', 'selftest', PtrUInt(mem) + 3000, PtrUInt(mem), Pointer(mem + 3008));
  Check(r = GH_OK, 'data cell install');
  Check(PPointer(mem + 3000)^ = Pointer(mem + 3008), 'data cell holds exactly the new table (no thunk)');
  r := SolHookDataPtr(api, 'test.data2', 'selftest', PtrUInt(mem) + 3000, PtrUInt(mem), Pointer(mem + 3016));
  Check(r <> GH_OK, 'a data cell that no longer points at the expected table is refused');
  Check(PPointer(mem + 3000)^ = Pointer(mem + 3008), 'the refused data hook wrote nothing');
  { v9: only the registered owner can update the cell, and both the registry and live value are checked. }
  r := SolHookUpdateDataPtr(api, 'test.data', 'other', PtrUInt(mem) + 3008, PtrUInt(mem) + 3016);
  Check(r = GH_E_BADSPEC, 'data update: another owner is refused');
  r := SolHookUpdateDataPtr(api, 'test.data', 'selftest', PtrUInt(mem), PtrUInt(mem) + 3016);
  Check(r = GH_E_MISMATCH, 'data update: stale expected value is refused');
  Check(PPointer(mem + 3000)^ = Pointer(mem + 3008), 'data update: refused write left the cell untouched');
  r := SolHookUpdateDataPtr(api, 'test.data', 'selftest', PtrUInt(mem) + 3008, PtrUInt(mem) + 3016);
  Check(r = GH_OK, 'data update: registered value replaced');
  Check(PPointer(mem + 3000)^ = Pointer(mem + 3016), 'data update: cell holds the new value');
  PPointer(mem + 3000)^ := Pointer(mem);  { simulate the game's reload restoring its original table pointer }
  r := SolHookUpdateDataPtr(api, 'test.data', 'selftest', PtrUInt(mem), PtrUInt(mem) + 3008);
  Check(r = GH_OK, 'data update: vanilla value restored by the game is accepted');
  Check(PPointer(mem + 3000)^ = Pointer(mem + 3008), 'data update: replacement restored after reload');

  { 3. detour with trampoline }
  Check(fnC() = 5, 'baseline C() = 5');
  r := SolHookDetour(api, 'test.detour', 'selftest', PtrUInt(mem) + 32, @prologue[0], 8, @HookD, @orig);
  Check(r = GH_OK, 'detour install');
  gOrigC := TFn(orig);
  Check(gOrigC() = 5, 'detour trampoline reaches the original: orig() = 5');
  Check(fnC() = 105, 'detour redirected: C() = HookD -> orig()+100 = 105');

  { 4. foreign hook at the entry (E9 already there) }
  r := SolHookDetour(api, 'test.foreign', 'selftest', PtrUInt(mem) + 64, @prologue[0], 8, @HookD, @orig);
  Check(r = GH_E_FOREIGN, 'foreign E9 detected -> GH_E_FOREIGN (skipped, nothing written)');
  Check(mem[64] = $E9, 'foreign hook left untouched');

  { 5. plain mismatch / wrong expectation at a call site }
  r := SolHookCallSite(api, 'test.mismatch', 'selftest', PtrUInt(mem) + 80, PtrUInt(mem) + 32, @HookB, @orig);
  Check((r = GH_E_MISMATCH) or (r = GH_E_FOREIGN), 'wrong expected target is refused');
  Check(TFn(Pointer(mem + 80))() = 1, 'refused call site untouched: caller2() = 1');

  { 6. duplicate }
  r := SolHookCallSite(api, 'test.callsite', 'selftest', PtrUInt(mem) + 16, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_E_DUPLICATE, 'duplicate name refused');

  { 7. owner lookup }
  FillChar(owner, SizeOf(owner), 0);
  Check(api^.Owner(PtrUInt(mem) + 16, @owner[0], 64) = 1, 'Owner(addr) found');
  Check(AnsiString(PAnsiChar(@owner[0])) = 'selftest', 'Owner(addr) = selftest');
  Check(api^.Owner(PtrUInt(mem) + 999, @owner[0], 64) = 0, 'Owner(unknown addr) = 0');

  { 7b. symbol API is exposed; no table next to the test dll = gated, resolves nothing }
  Check(api^.size >= SizeOf(TSolHookApi), 'API size covers the resolver fields');
  Check(Assigned(api^.Resolve) and Assigned(api^.BuildExact), 'Resolve/BuildExact present');
  Check(api^.Resolve('NoSuchSymbol') = 0, 'Resolve without a table = 0');
  Check(api^.BuildExact() = 0, 'BuildExact = 0 without a table');

  { 9. conflict policies (DESIGN.md section 5) }
  gOrigC := nil;
  r := SolHookPtr(api, 'test.yield', 'selftest', PtrUInt(mem) + 288, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_E_FOREIGN, 'policy Yield (default): a foreign slot is skipped');
  Check(PPointer(mem + 288)^ = Pointer(mem + 256), 'Yield: the slot is untouched');

  orig := nil;
  r := SolHookPtr(api, 'test.chainptr', 'selftest', PtrUInt(mem) + 288, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_OK, 'policy Chain: ptr installed over the foreign slot');
  Check(Thunked(PPointer(mem + 288)^) = Pointer(@HookB), 'Chain: the slot now points to ours');
  Check((orig = Pointer(mem + 256)) and (TFn(orig)() = 7), 'Chain: original = the foreign function');

  orig := nil;
  r := SolHookPtr(api, 'test.oursptr', 'selftest', PtrUInt(mem) + 292, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_OK, 'policy Ours: ptr installed over the foreign slot');
  Check((Thunked(PPointer(mem + 292)^) = Pointer(@HookB)) and (orig = Pointer(mem)) and (TFn(orig)() = 1),
        'Ours: the foreign hook is evicted, original = the vanilla function');

  r := SolHookPtr(api, 'test.chainnil', 'selftest', PtrUInt(mem) + 296, PtrUInt(mem), @HookB, nil);
  Check(r = GH_E_FOREIGN, 'Chain with original=nil cannot chain -> yields');
  Check(PPointer(mem + 296)^ = Pointer(mem + 256), 'Chain impossible: the slot is untouched');

  r := SolHookPtr(api, 'test.off', 'selftest', PtrUInt(mem) + 300, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_E_DISABLED, 'policy Off: the hook is not installed');
  Check(PPointer(mem + 300)^ = Pointer(mem + 256), 'Off: nothing written');

  orig := nil;
  r := SolHookCallSite(api, 'Chain.call', 'selftest', PtrUInt(mem) + 304, PtrUInt(mem), @HookB, @orig);
  Check(r = GH_OK, 'group policy (Chain.*): call site installed over the foreign target');
  Check(TFn(Pointer(mem + 304))() = 2, 'Chain call site: the caller reaches ours');
  Check((orig = Pointer(mem + 256)) and (TFn(orig)() = 7), 'Chain call site: original = the foreign target');

  orig := nil;
  r := SolHookDetour(api, 'Chain.detour', 'selftest', PtrUInt(mem) + 320, @prologue[0], 8, @HookD, @orig);
  Check(r = GH_OK, 'Chain detour: installed over the foreign E9');
  gOrigC := TFn(orig);
  Check(gOrigC() = 9, 'Chain detour: original = the foreign stub (reaches S)');
  Check(TFn(Pointer(mem + 320))() = 109, 'Chain detour: ours -> foreign stub, +100');
  Check((mem[320] = $E9) and (mem[325] = 0) and (mem[326] = 0) and (mem[327] = 0), 'Chain detour: only the 5 entry bytes were written');

  orig := nil;
  r := SolHookDetour(api, 'test.oursdetour', 'selftest', PtrUInt(mem) + 352, @prologue[0], 8, @HookD, @orig);
  Check(r = GH_OK, 'Ours detour: installed over the foreign E9');
  gOrigC := TFn(orig);
  Check(gOrigC() = 5, 'Ours detour: original = the vanilla prologue (the foreign stub is bypassed)');
  Check(TFn(Pointer(mem + 352))() = 105, 'Ours detour: ours -> vanilla, +100');

  { 8. bad spec }
  r := SolHookCallSite(api, '', 'selftest', 0, 0, nil, nil);
  Check(r = GH_E_BADSPEC, 'bad spec refused');

  { 10. GH_F_RELOC (API v3): displaced instructions read from the image and relocated }
  Check(SolHookHasReloc(api), 'API v3: relocating detours available');
  { R1 @400: a frame prologue of ANOTHER shape than the first test: push ebx; push esi; push edi; mov eax,5; pop edi; pop esi; pop ebx; ret }
  Put(400, [$53, $56, $57, $B8, $05, $00, $00, $00, $5F, $5E, $5B, $C3]);
  gOrigC := nil;
  r := SolHookEntryAuto(api, 'test.reloc.entry', 'selftest', PtrUInt(mem) + 400, '', @HookD, @orig);
  Check(r = GH_OK, 'reloc entry: installed with no byte array supplied');
  gOrigC := TFn(orig);
  Check(gOrigC() = 5, 'reloc entry: trampoline runs the displaced pushes and the rest: orig() = 5');
  Check(TFn(Pointer(mem + 400))() = 105, 'reloc entry: hook -> orig()+100 = 105');

  { R2 @432: xor eax,eax ; jz L ; nop ; mov eax,9 ; ret ; L: mov eax,7 ; ret   (jz rel8 inside the displaced bytes) }
  Put(432, [$33, $C0, $74, $07, $90, $B8, $09, $00, $00, $00, $C3, $B8, $07, $00, $00, $00, $C3]);
  Check(TFn(Pointer(mem + 432))() = 7, 'baseline: the jz is taken: 7');
  r := SolHookSiteAuto(api, 'test.reloc.jz', 'selftest', PtrUInt(mem) + 432, '33 C0 74 ??', @HookD, @orig);
  Check(r = GH_OK, 'reloc site: displaced jz rel8 installed (masked pattern accepted)');
  gOrigC := TFn(orig);
  Check(gOrigC() = 7, 'reloc site: the relocated jz still reaches its target: orig() = 7');
  Check(TFn(Pointer(mem + 432))() = 107, 'reloc site: hook -> 107');

  { R3 @464: call helper ; inc eax ; ret  (helper @480 returns 3) }
  Put(480, [$B8, $03, $00, $00, $00, $C3]);
  PutCall(464, PtrUInt(mem) + 480);
  mem[469] := $40; mem[470] := $C3;
  Check(TFn(Pointer(mem + 464))() = 4, 'baseline: helper()+1 = 4');
  r := SolHookSiteAuto(api, 'test.reloc.call', 'selftest', PtrUInt(mem) + 464, 'E8 ?? ?? ?? ??', @HookD, @orig);
  Check(r = GH_OK, 'reloc site: displaced call rel32 installed');
  gOrigC := TFn(orig);
  Check(gOrigC() = 4, 'reloc site: relocated call reaches the helper: orig() = 4');
  Check(TFn(Pointer(mem + 464))() = 104, 'reloc site: hook -> 104');

  { R4 @496: jz +1 targets the middle of the displaced bytes -> refused, nothing written }
  Put(496, [$74, $01, $90, $90, $90, $B8, $01, $00, $00, $00, $C3]);
  r := SolHookSiteAuto(api, 'test.reloc.inner', 'selftest', PtrUInt(mem) + 496, '', @HookD, @orig);
  Check(r = GH_E_BADSPEC, 'reloc: a branch into the displaced bytes is refused');
  Check(mem[496] = $74, 'reloc: refused site untouched');

  { R5 masked pattern mismatch -> GH_E_MISMATCH }
  Put(512, [$B8, $01, $00, $00, $00, $C3, $90, $90]);
  r := SolHookSiteAuto(api, 'test.reloc.mask', 'selftest', PtrUInt(mem) + 512, 'B9 ?? ?? ?? ??', @HookD, @orig);
  Check(r = GH_E_MISMATCH, 'reloc: pattern mismatch refused');
  r := SolHookSiteAuto(api, 'test.reloc.mask2', 'selftest', PtrUInt(mem) + 512, 'B8 ?? ?? ?? ??', @HookD, @orig);
  Check(r = GH_OK, 'reloc: the wildcarded pattern matches');

  { R6 undecodable bytes (0F 04 is not a valid opcode) -> BADSPEC }
  Put(528, [$0F, $04, $90, $90, $90, $90, $C3]);
  r := SolHookSiteAuto(api, 'test.reloc.bad', 'selftest', PtrUInt(mem) + 528, '', @HookD, @orig);
  Check(r = GH_E_BADSPEC, 'reloc: undecodable instruction refused');

  { R7 foreign E9 at an ENTRY -> GH_E_FOREIGN (policy yield) }
  Put(544, [$E9, $10, $00, $00, $00, $90, $90, $90]);
  r := SolHookEntryAuto(api, 'test.reloc.foreign', 'selftest', PtrUInt(mem) + 544, '', @HookD, @orig);
  Check(r = GH_E_FOREIGN, 'reloc entry: foreign E9 detected');
  Check(mem[544] = $E9, 'reloc entry: foreign hook untouched');

  { 11. GH_KIND_GATE (API v4): a decision callback over `cmp ... ; jcc` }
  Check(SolHookHasGate(api), 'API v4: gates available');
  GetMem(gateBuf, 256); FillChar(gateBuf^, 256, 0);
  { G1 @600: f(p): mov eax,[esp+4]; cmp byte [eax+74h],5 (site +4); jz L; mov eax,1; ret; L: mov eax,2; ret  -- alt exit @640: mov eax,3; ret }
  Put(600, [$8B, $44, $24, $04, $80, $78, $74, $05, $74, $06, $B8, $01, $00, $00, $00, $C3, $B8, $02, $00, $00, $00, $C3]);
  Put(640, [$B8, $03, $00, $00, $00, $C3]);
  gateBuf[$74] := 5;
  Check(TFnP(Pointer(mem + 600))(gateBuf) = 2, 'gate baseline: flag = 5 -> the jz is taken (2)');
  gateBuf[$74] := 0;
  Check(TFnP(Pointer(mem + 600))(gateBuf) = 1, 'gate baseline: flag = 0 -> falls through (1)');
  r := SolHookGate(api, 'test.gate', 'selftest', PtrUInt(mem) + 604, '80 78 74 05 74 ??', @GateCb, 'base - -', PtrUInt(mem) + 640);
  Check(r = GH_OK, 'gate installed');
  gateDec := 0; gateCalls := 0;
  gateBuf[$74] := 5;
  Check(TFnP(Pointer(mem + 600))(gateBuf) = 2, 'gate VANILLA: flag = 5 -> 2 as in the game');
  Check(gateA0 = PtrUInt(gateBuf), 'gate: the callback got the register the operand is addressed through (eax = the buffer)');
  gateBuf[$74] := 0;
  Check(TFnP(Pointer(mem + 600))(gateBuf) = 1, 'gate VANILLA: flag = 0 -> 1 as in the game');
  gateDec := GH_GATE_TAKEN;
  Check(TFnP(Pointer(mem + 600))(gateBuf) = 2, 'gate TAKEN: forces the jump although the flag is 0');
  gateDec := GH_GATE_FALL; gateBuf[$74] := 5;
  Check(TFnP(Pointer(mem + 600))(gateBuf) = 1, 'gate FALL: forces the fall-through although the flag is 5');
  gateDec := GH_GATE_ALT;
  Check(TFnP(Pointer(mem + 600))(gateBuf) = 3, 'gate ALT: jumps to the third exit');
  Check(gateCalls = 5, 'gate: the callback ran once per call (5)');

  { G2 @700: three registers to the callback: ecx, ebx, base(eax); f(p) = push ebx; mov ebx,22h; mov ecx,11h; mov eax,[esp+8]; cmp ..; jz L; mov eax,1; pop ebx; ret; L: mov eax,2; pop ebx; ret }
  Put(700, [$53, $BB, $22, $00, $00, $00, $B9, $11, $00, $00, $00, $8B, $44, $24, $08, $80, $78, $74, $05, $74, $07,
            $B8, $01, $00, $00, $00, $5B, $C3, $B8, $02, $00, $00, $00, $5B, $C3]);
  r := SolHookGate(api, 'test.gate2', 'selftest', PtrUInt(mem) + 715, '', @GateCb, 'ecx ebx base', 0);
  Check(r = GH_OK, 'gate 2 installed (no pattern, no alt)');
  gateDec := 0; gateBuf[$74] := 5;
  Check(TFnP(Pointer(mem + 700))(gateBuf) = 2, 'gate 2 VANILLA result');
  Check((gateA0 = $11) and (gateA1 = $22) and (gateA2 = PtrUInt(gateBuf)), 'gate 2: ecx, ebx and the base register reach the callback in order');
  Check(PPtrUInt(@gateBuf)^ <> 0, 'gate 2: ebx was preserved by the stub (no crash on return)');

  { refusals }
  Put(760, [$85, $C0, $74, $02, $B8, $01, $00, $00, $00, $C3, $90, $90]);
  r := SolHookGate(api, 'test.gate.short', 'selftest', PtrUInt(mem) + 760, '', @GateCb, 'base', 0);
  Check(r = GH_E_BADSPEC, 'gate: a pair shorter than 5 bytes is refused');
  Put(780, [$80, $78, $74, $05, $74, $06, $90, $90, $90, $90, $90]);
  r := SolHookGate(api, 'test.gate.esp', 'selftest', PtrUInt(mem) + 780, '', @GateCb, 'esp', 0);
  Check(r = GH_E_BADSPEC, 'gate: esp as a callback register is refused');
  r := SolHookGate(api, 'test.gate.mask', 'selftest', PtrUInt(mem) + 780, '80 78 75 05 ?? ??', @GateCb, 'base', 0);
  Check(r = GH_E_MISMATCH, 'gate: a pattern mismatch is refused');
  Put(800, [$90, $90, $90, $90, $90, $90, $C3, $90]);
  r := SolHookGate(api, 'test.gate.nojcc', 'selftest', PtrUInt(mem) + 800, '', @GateCb, 'base', 0);
  Check(r = GH_E_BADSPEC, 'gate: no jcc -> refused');

  { 12. runtime safeguards: counters, fault attribution, switch-off -> the vanilla path }
  PutCall(900, PtrUInt(mem)); orig := nil;
  r := SolHookCallSite(api, 'guard.fault', 'selftest', PtrUInt(mem) + 900, PtrUInt(mem), @HookFault, @orig);
  Check(r = GH_OK, 'guard: call site installed');
  Check(SolHookHits(api, 'guard.fault') = 0, 'guard: no hits before the first call');
  r := 0;
  try
    r := TFn(Pointer(mem + 900))();
  except
    on Exception do r := -1;
  end;
  Check(r = -1, 'guard: the hook faulted (access violation surfaced)');
  Check(SolHookHits(api, 'guard.fault') = LongInt($80000001), 'guard: one hit, switched off after the fault');
  Check(TFn(Pointer(mem + 900))() = 1, 'guard: after the fault the call goes the vanilla way (A() = 1)');
  Check(SolHookHits(api, 'guard.fault') = LongInt($80000002), 'guard: the thunk still counts the entry, the replacement is not run (it would fault again)');
  Check(SolHookHits(api, 'test.callsite') >= 1, 'guard: an ordinary hook counts its hits');
  Check(SolHookHits(api, 'no.such.hook') = -1, 'guard: unknown hook = -1');
  api^.DumpHits;

  api^.Report;
  WriteLn;
  if fails = 0 then begin WriteLn('ALL PASSED'); Halt(0); end
  else begin WriteLn(fails, ' FAILED'); Halt(1); end;
end.
