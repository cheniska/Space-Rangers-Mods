unit gh_core;
{ ============================================================================
  SolHook core: log, registry, the three patch primitives, foreign-hook detection.
  No game addresses in here -- callers pass them in a TSolHookSpec.

  Contract of every primitive (same as the rest of the project):
    verify-before-write, fail-closed (a failed verify writes NOTHING and is only logged).
  Foreign-hook detection: when the verify fails, we look at WHAT is there. An E9/FF25 at a
  function entry, or a call/pointer target outside the game executable, is reported as a
  foreign hook (with the module it points into); anything else is a plain mismatch
  (unknown build). Either way the hook is skipped ("Yield"); other policies come later.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses Windows, xeno_api, gh_types, gh_symbols, gh_events, gh_x86;

{ idempotent: the first caller wins, the rest get the same result (DESIGN.md section 10a) }
function GhEnsureInit(host: PXenoPluginHostV1): LongInt;
function GhGetApi: PSolHookApi;

implementation

const
  MAXH = 512;
  MAX_BAD_GROUPS = 512;
  GMH_UNCHANGED_REFCOUNT = 2;
  GMH_FROM_ADDRESS       = 4;

function GetModuleHandleExW(dwFlags: DWORD; lpModuleName: Pointer; var phModule: HMODULE): BOOL;
  stdcall; external 'kernel32.dll' name 'GetModuleHandleExW';

type
  THookRec = record
    name, owner: ShortString;
    kind: LongWord;
    addr: PtrUInt;
    status: LongInt;
    dataPatch: Boolean;
    dataOriginal: PtrUInt;
    dataValue: PtrUInt;
    ownerMod: HMODULE;      { module of the replacement code (fault attribution) }
  end;

type
  TBytesBuf = record
    p: PByte; n: Integer;
  end;

  TExcRec = record
    Code, Flags: DWORD; Rec: Pointer; Addr: Pointer; NParams: DWORD; Info: array[0..14] of PtrUInt;
  end;
  PExcRec = ^TExcRec;
  TExcPtrs = record
    Rec: PExcRec; Ctx: PContext;
  end;
  PExcPtrs = ^TExcPtrs;

function AddVectoredExceptionHandler(first: ULONG; h: Pointer): Pointer; stdcall; external 'kernel32.dll' name 'AddVectoredExceptionHandler';

var
  gInit: Boolean = False;
  gInitResult: LongInt = 1;
  gCS: CRITICAL_SECTION;
  gLogPath: array[0..519] of WideChar;
  gHostLog: XenoHostLogFn = nil;
  gExe: HMODULE = 0;
  gApi: TSolHookApi;
  gRec: array[0..MAXH - 1] of THookRec;
  gN: LongInt = 0;
  { ---- runtime safeguards (API v5): every installed hook is reached through a small guard thunk
    `inc hits[i]; last := i+1; if disabled[i] then <vanilla> else jmp <replacement>`. Cost: three memory operations. ---- }
  gHits: array[0..MAXH - 1] of LongWord;
  gHitsSeen: array[0..MAXH - 1] of LongWord;
  gOff: array[0..MAXH - 1] of Byte;
  gLast: LongWord = 0;
  gGuard: Boolean = True;          { ini [Safety] Guard }
  gAutoDisable: Boolean = True;    { ini [Safety] AutoDisable }
  gDumpSec: LongInt = 60;          { ini [Safety] DumpEverySec (0 = only at unload) }
  gAnyModule: Boolean = False;     { ini [Safety] TestAnyModule: also blame hooks that live in the game exe (selftests only) }
  gTrace: Boolean = False;         { ini [Safety] Trace=1: log the first hit of every hook (seconds since start) }
  gFirstSeen: array[0..MAXH - 1] of Boolean;
  { ---- build check (API v8): hook groups (name up to the first dot) switched off because a function/fact under one of their hooks does
    not match the table. Filled by the pre-pass in InitSymbols (before any hook is placed) and by ApiInstall (dynamically named hooks). ---- }
  gBadGroup: array[0..MAX_BAD_GROUPS - 1] of ShortString;
  gBadHook: array[0..MAX_BAD_GROUPS - 1] of ShortString;
  gBadWhy: array[0..MAX_BAD_GROUPS - 1] of string[127];
  gNBad: LongInt = 0;
  gBadOverflow: Boolean = False;
  gIgnoreFp: Boolean = False;       { ini [Symbols] IgnoreFingerprints=1: no fingerprint check at all (diagnostics only) }
  gIgnoreFacts: Boolean = False;   { ini [Symbols] IgnoreFacts=1: install hooks although a build fact is not verified (diagnostics only) }

{ ---- log ------------------------------------------------------------------ }
function Pad(v, w: LongInt): ShortString;
var s: ShortString;
begin
  Str(v, s);
  while Length(s) < w do s := '0' + s;
  Result := s;
end;

{ The log sink never touches the heap: the line is built in a static buffer under the lock, so any thread of the game (the saver,
  the loader, the generator) may log without racing the heap of this DLL (FPC does not lock it for threads it did not create).
  A caller that concatenates strings still allocates BEFORE it gets here; the thread-sensitive callers hand a PAnsiChar. }
var
  gLogBuf: array[0..4095] of AnsiChar;

procedure GhLogRaw(who, text: PAnsiChar);
var h: THandle; nw: DWORD; t: TSystemTime; n: LongInt;
  procedure PutC(c: AnsiChar);
  begin if n < High(gLogBuf) - 2 then begin gLogBuf[n] := c; Inc(n); end; end;
  procedure PutS(p: PAnsiChar);
  begin if p <> nil then while p^ <> #0 do begin PutC(p^); Inc(p); end; end;
  procedure PutNum(v, w: LongInt);
  var d: LongInt;
  begin
    d := 1;
    while w > 1 do begin d := d * 10; Dec(w); end;
    while d > 0 do begin PutC(AnsiChar(Ord('0') + (v div d) mod 10)); d := d div 10; end;
  end;
begin
  if gLogPath[0] = #0 then Exit;
  GetLocalTime(t);
  EnterCriticalSection(gCS);
  try
    n := 0;
    PutNum(t.wHour, 2); PutC(':'); PutNum(t.wMinute, 2); PutC(':'); PutNum(t.wSecond, 2); PutC('.'); PutNum(t.wMilliseconds, 3);
    PutS(' ['); PutS(who); PutS('] '); PutS(text);
    gLogBuf[n] := #13; gLogBuf[n + 1] := #10; Inc(n, 2);
    h := CreateFileW(@gLogPath[0], FILE_APPEND_DATA, FILE_SHARE_READ or FILE_SHARE_WRITE, nil,
                     OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
    if h <> INVALID_HANDLE_VALUE then
    begin
      WriteFile(h, gLogBuf[0], n, nw, nil);
      CloseHandle(h);
    end;
  finally
    LeaveCriticalSection(gCS);
  end;
end;

procedure GhLog(const who, text: AnsiString);
begin
  GhLogRaw(PAnsiChar(who), PAnsiChar(text));
end;

function Int2S(v: LongInt): AnsiString;
var s: ShortString;
begin
  Str(v, s);
  Result := s;
end;

function Hex8(a: PtrUInt): AnsiString;
begin
  Result := '$' + HexStr(Int64(a), 8);
end;

{ "$00401000 (Rangers.exe+$001000)" -- which module an address belongs to }
function DescribeAddr(a: PtrUInt): AnsiString;
var hm: HMODULE; buf: array[0..519] of WideChar; n, st, i: Integer; nm: AnsiString;
begin
  Result := Hex8(a);
  hm := 0;
  if GetModuleHandleExW(GMH_FROM_ADDRESS or GMH_UNCHANGED_REFCOUNT, Pointer(a), hm) and (hm <> 0) then
  begin
    n := GetModuleFileNameW(hm, @buf[0], 520);
    st := n;
    while (st > 0) and (buf[st - 1] <> '\') do Dec(st);
    nm := '';
    for i := st to n - 1 do
      if Ord(buf[i]) < 128 then nm := nm + AnsiChar(Ord(buf[i])) else nm := nm + '?';
    Result := Result + ' (' + nm + '+$' + HexStr(Int64(a - PtrUInt(hm)), 6) + ')';
  end
  else
    Result := Result + ' (no module)';
end;

function InGameExe(a: PtrUInt): Boolean;
var hm: HMODULE;
begin
  hm := 0;
  Result := GetModuleHandleExW(GMH_FROM_ADDRESS or GMH_UNCHANGED_REFCOUNT, Pointer(a), hm)
            and (hm = gExe);
end;

function Readable(p, n: PtrUInt): Boolean;
var mbi: TMemoryBasicInformation;
begin
  Result := False;
  if p = 0 then Exit;
  if VirtualQuery(Pointer(p), mbi, SizeOf(mbi)) = 0 then Exit;
  if mbi.State <> MEM_COMMIT then Exit;
  if (mbi.Protect and (PAGE_NOACCESS or PAGE_GUARD)) <> 0 then Exit;
  if p + n > PtrUInt(mbi.BaseAddress) + mbi.RegionSize then Exit;
  Result := True;
end;

function WriteMem(addr: PtrUInt; src: Pointer; n: Integer): Boolean;
var old: DWORD;
begin
  Result := False;
  if not VirtualProtect(Pointer(addr), n, PAGE_EXECUTE_READWRITE, old) then Exit;
  Move(src^, Pointer(addr)^, n);
  VirtualProtect(Pointer(addr), n, old, old);
  FlushInstructionCache(GetCurrentProcess, Pointer(addr), n);
  Result := True;
end;

function BytesText(p: PByte; n: Integer): AnsiString;
var i: Integer;
begin
  Result := '';
  for i := 0 to n - 1 do
  begin
    if i > 0 then Result := Result + ' ';
    Result := Result + HexStr(p[i], 2);
  end;
end;

{ ---- registry ------------------------------------------------------------- }
function FindByName(const nm: ShortString): LongInt;
var i: LongInt;
begin
  for i := 0 to gN - 1 do
    if (gRec[i].name = nm) and (gRec[i].status = GH_OK) then Exit(i);
  Result := -1;
end;

function FindByAddr(a: PtrUInt): LongInt;
var i: LongInt;
begin
  for i := 0 to gN - 1 do
    if (gRec[i].addr = a) and (gRec[i].status = GH_OK) then Exit(i);
  Result := -1;
end;

{ ---- conflict policy -------------------------------------------------------
  SolHook.XenoPlugin.ini  [Conflicts]   Default=Yield|Chain|Ours|Off
                                        <Group>=...        group = the hook name up to its first dot (e.g. NextDay)
                                        <Hook name>=...    exact name (e.g. NextDay.TPlanet#0)
  The most specific entry wins. Lang is not loaded at Initialize, so this is an ini beside the DLL. }
var
  gIniPath: UnicodeString = '';
  gDefaultPolicy: LongInt = -1;
  { tests: replaces the ini lookup (returns -1 for "not set") }
  GhPolicyFn: function(const name: ShortString): LongInt = nil;

function PolicyFromText(const t: UnicodeString): LongInt;
var l: UnicodeString; i: Integer;
begin
  l := t;
  for i := 1 to Length(l) do if (l[i] >= 'A') and (l[i] <= 'Z') then l[i] := WideChar(Ord(l[i]) + 32);
  Result := -1;
  if l = 'yield' then Result := GH_POLICY_YIELD
  else if l = 'chain' then Result := GH_POLICY_CHAIN
  else if l = 'ours' then Result := GH_POLICY_OURS
  else if l = 'off' then Result := GH_POLICY_OFF;
end;

function IniPolicy(const key: ShortString): LongInt;
var buf: array[0..31] of WideChar; k: UnicodeString;
begin
  Result := -1;
  if gIniPath = '' then Exit;
  k := UnicodeString(AnsiString(key));
  buf[0] := #0;
  GetPrivateProfileStringW('Conflicts', PWideChar(k), '', @buf[0], 32, PWideChar(gIniPath));
  if buf[0] <> #0 then Result := PolicyFromText(UnicodeString(PWideChar(@buf[0])));
end;

function PolicyFor(const name: ShortString): LongInt;
var p, i: Integer;
begin
  if Assigned(GhPolicyFn) then
  begin
    Result := GhPolicyFn(name);
    if Result >= 0 then Exit;
  end;
  Result := IniPolicy(name);
  if Result >= 0 then Exit;
  p := 0;
  for i := 1 to Length(name) do if name[i] = '.' then begin p := i; Break; end;
  if p > 1 then
  begin
    Result := IniPolicy(Copy(name, 1, p - 1));
    if Result >= 0 then Exit;
  end;
  if gDefaultPolicy < 0 then
  begin
    gDefaultPolicy := IniPolicy('Default');
    if gDefaultPolicy < 0 then gDefaultPolicy := GH_POLICY_YIELD;
  end;
  Result := gDefaultPolicy;
end;

function StatusText(st: LongInt): AnsiString;
begin
  case st of
    GH_OK:           Result := 'installed';
    GH_E_MISMATCH:   Result := 'skipped: bytes mismatch (unknown build or unknown patch)';
    GH_E_FOREIGN:    Result := 'skipped: foreign hook present';
    GH_E_DUPLICATE:  Result := 'skipped: duplicate name/address';
    GH_E_BADSPEC:    Result := 'skipped: bad spec';
    GH_E_WRITE:      Result := 'skipped: write failed';
    GH_E_UNREADABLE: Result := 'skipped: address not readable';
    GH_E_DISABLED:   Result := 'skipped: switched off by policy (Off)';
    GH_E_FACT:       Result := 'skipped: build-specific fact not verified for this build';
    GH_E_FP:         Result := 'skipped: the function under the hook differs from the table fingerprint';
    GH_E_GROUP:      Result := 'skipped: its hook group is switched off (build check)';
  else Result := 'skipped: ?';
  end;
end;

function ModuleOf(a: PtrUInt): HMODULE;
begin
  Result := 0;
  if (a = 0) or not GetModuleHandleExW(GMH_FROM_ADDRESS or GMH_UNCHANGED_REFCOUNT, Pointer(a), Result) then Result := 0;
end;

function Finish(spec: PSolHookSpec; st: LongInt; const detail: AnsiString): LongInt;
begin
  if gN < MAXH then
  begin
    gRec[gN].name := ShortString(AnsiString(spec^.name));
    gRec[gN].owner := ShortString(AnsiString(spec^.owner));
    gRec[gN].kind := spec^.kind;
    gRec[gN].addr := spec^.addr;
    gRec[gN].status := st;
    gRec[gN].dataPatch := (st = GH_OK) and (spec^.kind = GH_KIND_PTR) and
      (spec^.size >= GH_SPEC_V3_SIZE) and ((spec^.flags and GH_F_DATA) <> 0);
    if gRec[gN].dataPatch then
    begin
      gRec[gN].dataOriginal := spec^.expected;
      gRec[gN].dataValue := PtrUInt(spec^.newTarget);
    end
    else begin gRec[gN].dataOriginal := 0; gRec[gN].dataValue := 0; end;
    if (spec^.kind = GH_KIND_GATE) and (spec^.size >= GH_SPEC_V4_SIZE) then gRec[gN].ownerMod := ModuleOf(PtrUInt(spec^.gateFn))
    else gRec[gN].ownerMod := ModuleOf(PtrUInt(spec^.newTarget));
    Inc(gN);
  end;
  GhLog(AnsiString(spec^.owner), AnsiString(spec^.name) + ' @' + Hex8(spec^.addr) + ' ' +
        StatusText(st) + detail);
  Result := st;
end;

procedure PutB(var b: TBytesBuf; v: Byte); begin b.p[b.n] := v; Inc(b.n); end;
procedure PutD(var b: TBytesBuf; v: LongWord); begin Move(v, b.p[b.n], 4); Inc(b.n, 4); end;
procedure PutRel(var b: TBytesBuf; target: PtrUInt);
begin PutD(b, LongWord(LongInt(target) - LongInt(PtrUInt(b.p) + PtrUInt(b.n) + 4))); end;
procedure PutJmp(var b: TBytesBuf; target: PtrUInt); begin PutB(b, $E9); PutRel(b, target); end;
procedure PutJcc(var b: TBytesBuf; cc: Byte; target: PtrUInt); begin PutB(b, $0F); PutB(b, $80 or cc); PutRel(b, target); end;

{ ---- runtime safeguards ---------------------------------------------------------------------------------------------
  GuardThunk(target, vanilla): the address the game must be pointed to instead of `target` (the replacement). The thunk
      pushfd ; inc dword [hits[i]] ; mov dword [last], i+1 ; cmp byte [off[i]], 0 ; jne V ; popfd ; jmp target ; V: popfd ; jmp vanilla
  `vanilla` is what the game ran before the hook (the original slot value / call target / the relocated trampoline); for a gate
  callback (vanilla = 0) the disabled answer is `mov eax,0; ret` = GH_GATE_VANILLA. Index i = the registry slot the hook is about to
  get (Finish assigns gN). Preserve incoming flags, registers and stack on both paths: a mid-function site may still need them.
  A hook that raised an access violation is switched off (see GuardVeh). }
{ ApiInstall serializes all allocations and rollbacks with gCS. Published
  code stays alive for the process. Failed writes return their slots. }
const
  EXEC_PAGE_BYTES = 4096;
  EXEC_CELL_BYTES = 64;
  EXEC_CELLS = EXEC_PAGE_BYTES div EXEC_CELL_BYTES - 1;

type
  PExecPage = ^TExecPage;
  TExecPage = record
    Next: PExecPage;
    Used: QWord;
  end;

var gExecPages: PExecPage;

function ExecAlloc(size: LongInt): PByte;
var page: PExecPage; cells, first: LongInt; mask, candidate: QWord;
begin
  Result := nil;
  cells := (size + EXEC_CELL_BYTES - 1) div EXEC_CELL_BYTES;
  if (cells < 1) or (cells > EXEC_CELLS) then Exit;
  mask := (QWord(1) shl cells) - 1;
  page := gExecPages;
  while page <> nil do
  begin
    for first := 0 to EXEC_CELLS - cells do
    begin
      candidate := mask shl first;
      if (page^.Used and candidate) = 0 then
      begin
        page^.Used := page^.Used or candidate;
        Exit(PByte(PtrUInt(page) + PtrUInt(first + 1) * EXEC_CELL_BYTES));
      end;
    end;
    page := page^.Next;
  end;
  page := VirtualAlloc(nil, EXEC_PAGE_BYTES, MEM_RESERVE or MEM_COMMIT, PAGE_EXECUTE_READWRITE);
  if page = nil then Exit;
  page^.Next := gExecPages;
  page^.Used := mask;
  gExecPages := page;
  Result := PByte(PtrUInt(page) + EXEC_CELL_BYTES);
end;

procedure ExecFree(address: Pointer; size: LongInt);
var link: ^PExecPage; page: PExecPage; offset: PtrUInt;
    cells, first: LongInt; mask: QWord;
begin
  if address = nil then Exit;
  link := @gExecPages;
  while link^ <> nil do
  begin
    page := link^;
    offset := PtrUInt(address) - PtrUInt(page);
    if (offset >= EXEC_CELL_BYTES) and (offset < EXEC_PAGE_BYTES) then
    begin
      cells := (size + EXEC_CELL_BYTES - 1) div EXEC_CELL_BYTES;
      first := offset div EXEC_CELL_BYTES - 1;
      mask := ((QWord(1) shl cells) - 1) shl first;
      page^.Used := page^.Used and not mask;
      if page^.Used = 0 then
      begin
        link^ := page^.Next;
        VirtualFree(page, 0, MEM_RELEASE);
      end;
      Exit;
    end;
    link := @page^.Next;
  end;
end;

function GuardThunk(target, vanilla: PtrUInt): PtrUInt;
var b: TBytesBuf; i: LongInt;
begin
  Result := target;
  if (not gGuard) or (gN >= MAXH) then Exit;
  b.p := ExecAlloc(64);
  if b.p = nil then Exit;
  b.n := 0; i := gN;
  PutB(b, $9C);                                                                         { pushfd BEFORE diagnostic arithmetic }
  PutB(b, $FF); PutB(b, $05); PutD(b, LongWord(PtrUInt(@gHits[i])));                       { inc dword [hits] }
  PutB(b, $C7); PutB(b, $05); PutD(b, LongWord(PtrUInt(@gLast))); PutD(b, LongWord(i + 1)); { mov dword [last], i+1 }
  PutB(b, $80); PutB(b, $3D); PutD(b, LongWord(PtrUInt(@gOff[i]))); PutB(b, $00);          { cmp byte [off], 0 }
  PutB(b, $75); PutB(b, $06);                                                              { jne V: skip popfd + jmp target }
  PutB(b, $9D);                                                                         { popfd: replacement sees the incoming flags }
  PutJmp(b, target);
  PutB(b, $9D);                                                                         { popfd: original sees the incoming flags too }
  if vanilla = 0 then begin PutB(b, $B8); PutD(b, 0); PutB(b, $C3); end                    { mov eax,0; ret (flags unchanged) }
  else PutJmp(b, vanilla);
  FlushInstructionCache(GetCurrentProcess, b.p, b.n);
  Result := PtrUInt(b.p);
end;

{ every access violation (anywhere, also in the game's own code -- Delphi code catches them with try/except and the game then only
  logs "EAccessViolation ... at address X"): where, registers, the last hook entered, and the return addresses found on the stack
  (a dword that points into the game image right after a CALL) -- the call chain that led there }
var gAvTrace: LongInt = 0;

procedure DumpReg(const nm: AnsiString; v: PtrUInt);
var s: AnsiString; k: LongInt;
begin
  if (v < $10000) or (v >= $FFFF0000) or not Readable(v, $30) then Exit;
  s := '   [' + nm + '=' + Hex8(v) + ']:';
  for k := 0 to 11 do s := s + ' ' + Hex8(PLongWord(v + PtrUInt(k) * 4)^);
  GhLog('SolHook', s);
end;

procedure AvTrace(ep: PExcPtrs; eip: PtrUInt);
var s, rw: AnsiString; sp: PPtrUInt; k, n: LongInt; v: PtrUInt; li: LongInt;
begin
  Inc(gAvTrace);
  if ep^.Rec^.Info[0] = 0 then rw := 'read' else rw := 'write';
  li := LongInt(gLast) - 1;
  s := 'AV #' + Int2S(gAvTrace) + ' at ' + DescribeAddr(eip) + ' addr=$' + Hex8(ep^.Rec^.Info[1]) +
       ' (' + rw + ') eax=' + Hex8(ep^.Ctx^.Eax) + ' ecx=' + Hex8(ep^.Ctx^.Ecx) +
       ' edx=' + Hex8(ep^.Ctx^.Edx) + ' ebx=' + Hex8(ep^.Ctx^.Ebx) + ' esi=' + Hex8(ep^.Ctx^.Esi) + ' edi=' + Hex8(ep^.Ctx^.Edi) +
       ' ebp=' + Hex8(ep^.Ctx^.Ebp);
  if (li >= 0) and (li < gN) then s := s + ' lastHook=' + gRec[li].name;
  GhLog('SolHook', s);
  s := '   stack:';
  sp := PPtrUInt(ep^.Ctx^.Esp);
  n := 0;
  try
    for k := 0 to 255 do
    begin
      if not Readable(PtrUInt(sp) + PtrUInt(k) * 4, 4) then Break;
      v := sp[k];
      if (v > $400010) and (v < $900000) and Readable(v - 6, 7) then
        if (PByte(v - 5)^ = $E8) or (PByte(v - 2)^ = $FF) or (PByte(v - 3)^ = $FF) or (PByte(v - 6)^ = $FF) then
        begin
          s := s + ' ' + Hex8(v);
          Inc(n);
          if n >= 14 then Break;
        end;
    end;
  except
  end;
  GhLog('SolHook', s);
  { what the registers point at: 0x30 bytes of every register that holds a readable heap/image address }
  DumpReg('eax', ep^.Ctx^.Eax); DumpReg('ecx', ep^.Ctx^.Ecx); DumpReg('edx', ep^.Ctx^.Edx);
  DumpReg('ebx', ep^.Ctx^.Ebx); DumpReg('esi', ep^.Ctx^.Esi); DumpReg('edi', ep^.Ctx^.Edi);
end;

function GuardVeh(ep: PExcPtrs): LongInt; stdcall;
var code: DWORD; eip: PtrUInt; m: HMODULE; i, j: LongInt; how, how2: AnsiString;
begin
  Result := 0;                                          { EXCEPTION_CONTINUE_SEARCH: we only observe }
  code := ep^.Rec^.Code;
  if (code <> $C0000005) and (code <> $C000001D) and (code <> $C0000096) then Exit;
  eip := PtrUInt(ep^.Ctx^.Eip);
  m := ModuleOf(eip);
  if (code = $C0000005) and (gAvTrace < 40) then AvTrace(ep, eip);
  if (m = 0) or ((m = gExe) and not gAnyModule) then Exit;   { game code / stubs: the game's own business }
  i := LongInt(gLast) - 1; how := 'last entered hook';
  if (i < 0) or (i >= gN) or (gRec[i].ownerMod <> m) then
  begin
    i := -1; how := 'first hook of that module (the last entered one belongs to another module)';
    for j := 0 to gN - 1 do
      if (gRec[j].status = GH_OK) and (gRec[j].ownerMod = m) then begin i := j; Break; end;
  end;
  if (i < 0) or (gOff[i] <> 0) then Exit;
  if gAutoDisable and gGuard then begin gOff[i] := 1; how2 := 'the hook is now OFF (vanilla path)'; end
  else how2 := 'auto-disable is off';
  GhLog('SolHook', 'FAULT code=$' + HexStr(Int64(code), 8) + ' at ' + DescribeAddr(eip) + ' access=' +
        Hex8(ep^.Rec^.Info[1]) + ' -> hook "' + gRec[i].name + '" [' + gRec[i].owner + '] (' + how + ', hits ' +
        Int2S(gHits[i]) + ')' + ' eax=' + Hex8(ep^.Ctx^.Eax) + ' ecx=' + Hex8(ep^.Ctx^.Ecx) + ' edx=' + Hex8(ep^.Ctx^.Edx) +
        ' ebx=' + Hex8(ep^.Ctx^.Ebx) + ' esi=' + Hex8(ep^.Ctx^.Esi) + ' edi=' + Hex8(ep^.Ctx^.Edi) + ' ebp=' + Hex8(ep^.Ctx^.Ebp) +
        ' esp=' + Hex8(ep^.Ctx^.Esp) + '; ' + how2);
end;

{ hit counters -> SolHook.log: only the hooks whose count changed since the last dump (full = everything, at unload) }
procedure DumpHits(full: Boolean);
var i: LongInt; s, never: AnsiString; any: Boolean;
begin
  if gLogPath[0] = #0 then Exit;
  any := False; never := '';
  for i := 0 to gN - 1 do
    if gRec[i].status = GH_OK then
    begin
      if gHits[i] <> gHitsSeen[i] then
      begin
        s := 'hits ' + gRec[i].name + ' +' + Int2S(LongInt(gHits[i] - gHitsSeen[i])) + ' (total ' + Int2S(gHits[i]) + ')';
        if gOff[i] <> 0 then s := s + ' OFF';
        GhLog('SolHook', s);
        gHitsSeen[i] := gHits[i]; any := True;
      end
      else if full and (gHits[i] = 0) then never := never + ' ' + gRec[i].name;
      if full and (gOff[i] <> 0) and (gHits[i] = gHitsSeen[i]) then GhLog('SolHook', 'switched off after a fault: ' + gRec[i].name);
    end;
  if full then
  begin
    if never <> '' then GhLog('SolHook', 'never hit:' + never) else if not any then GhLog('SolHook', 'hits: nothing new');
  end;
end;

{ trace: once a second, announce every hook that fired for the FIRST time (with the seconds since start) }
procedure TraceFirstHits(secs: LongInt);
var i: LongInt;
begin
  for i := 0 to gN - 1 do
    if (gRec[i].status = GH_OK) and (gHits[i] <> 0) and not gFirstSeen[i] then
    begin
      gFirstSeen[i] := True;
      GhLog('SolHook', 'FIRST HIT ' + gRec[i].name + ' @$' + HexStr(gRec[i].addr, 8) + ' +' + Int2S(secs) + 's (hits so far ' + Int2S(gHits[i]) + ')');
    end;
end;

{ ini [Watch] A0..A15 = hex address of a dword: a 20 ms poller logs every change (old -> new, the last hook entered, the
  ms since start) -- finds who overwrites an engine cell without a debugger }
var
  gWatchA: array[0..15] of PtrUInt;
  gWatchV: array[0..15] of LongWord;
  gNWatch: LongInt = 0;

function WatchThread(p: Pointer): PtrInt; stdcall;
var i, li: LongInt; v: LongWord; t0: DWORD; nm: AnsiString;
begin
  t0 := GetTickCount;
  for i := 0 to gNWatch - 1 do
    if Readable(gWatchA[i], 4) then gWatchV[i] := PLongWord(gWatchA[i])^;
  while True do
  begin
    Sleep(20);
    for i := 0 to gNWatch - 1 do
      if Readable(gWatchA[i], 4) then
      begin
        v := PLongWord(gWatchA[i])^;
        if v <> gWatchV[i] then
        begin
          li := LongInt(gLast) - 1;
          if (li >= 0) and (li < gN) then nm := gRec[li].name else nm := '?';
          GhLog('SolHook', 'WATCH $' + Hex8(gWatchA[i]) + ': ' + Hex8(gWatchV[i]) + ' -> ' + Hex8(v) + ' at +' +
                Int2S(LongInt(GetTickCount - t0)) + 'ms, last hook entered: ' + nm);
          gWatchV[i] := v;
        end;
      end;
  end;
  Result := 0;
end;

function DumpThread(p: Pointer): PtrInt; stdcall;
var secs, sinceDump: LongInt;
begin
  secs := 0; sinceDump := 0;
  while True do
  begin
    Sleep(1000);
    Inc(secs); Inc(sinceDump);
    if gTrace then TraceFirstHits(secs);
    if (gDumpSec > 0) and (sinceDump >= gDumpSec) then begin sinceDump := 0; DumpHits(False); end;
  end;
  Result := 0;
end;

{ ---- the three primitives -------------------------------------------------- }
function InstallPtr(spec: PSolHookSpec; pol: LongInt): LongInt;
var cur: PtrUInt; nt: Pointer; how: AnsiString; orig: PtrUInt;
begin
  if not Readable(spec^.addr, 4) then Exit(Finish(spec, GH_E_UNREADABLE, ''));
  cur := PtrUInt(PPointer(spec^.addr)^);
  how := ''; orig := cur;
  if cur <> spec^.expected then
  begin
    if not InGameExe(cur) then
    begin
      if (pol = GH_POLICY_CHAIN) and (spec^.original = nil) then
        Exit(Finish(spec, GH_E_FOREIGN, ' slot=' + DescribeAddr(cur) + ' (Chain impossible: the hook never calls the original -> yield)'));
      if pol = GH_POLICY_CHAIN then how := ' CHAINED over ' + DescribeAddr(cur)
      else if pol = GH_POLICY_OURS then begin how := ' EVICTED ' + DescribeAddr(cur); orig := spec^.expected; end
      else Exit(Finish(spec, GH_E_FOREIGN, ' slot=' + DescribeAddr(cur)));
    end
    else
      Exit(Finish(spec, GH_E_MISMATCH, ' slot=' + DescribeAddr(cur) + ' expected=' + Hex8(spec^.expected)));
  end;
  if (spec^.size >= GH_SPEC_V3_SIZE) and ((spec^.flags and GH_F_DATA) <> 0) then nt := spec^.newTarget      { a data cell: no thunk }
  else nt := Pointer(GuardThunk(PtrUInt(spec^.newTarget), orig));
  if not WriteMem(spec^.addr, @nt, 4) then
  begin
    if nt <> spec^.newTarget then ExecFree(nt, 64);
    Exit(Finish(spec, GH_E_WRITE, ''));
  end;
  if spec^.original <> nil then spec^.original^ := Pointer(orig);
  Result := Finish(spec, GH_OK, ' -> ' + Hex8(PtrUInt(spec^.newTarget)) + how);
end;

function InstallCallSite(spec: PSolHookSpec; pol: LongInt): LongInt;
var guarded: PtrUInt; tgt, orig: PtrUInt; rel: LongInt; how: AnsiString;
begin
  if not Readable(spec^.addr, 5) then Exit(Finish(spec, GH_E_UNREADABLE, ''));
  if PByte(spec^.addr)^ <> $E8 then
    Exit(Finish(spec, GH_E_MISMATCH, ' byte=' + HexStr(PByte(spec^.addr)^, 2) + ' (not E8)'));
  tgt := PtrUInt(LongInt(spec^.addr) + 5 + PLongInt(spec^.addr + 1)^);
  how := ''; orig := tgt;
  if tgt <> spec^.expected then
  begin
    if (not InGameExe(tgt)) or (Readable(tgt, 1) and (PByte(tgt)^ = $E9)) then
    begin
      if (pol = GH_POLICY_CHAIN) and (spec^.original = nil) then
        Exit(Finish(spec, GH_E_FOREIGN, ' target=' + DescribeAddr(tgt) + ' (Chain impossible: the hook never calls the original -> yield)'));
      if pol = GH_POLICY_CHAIN then how := ' CHAINED over ' + DescribeAddr(tgt)
      else if pol = GH_POLICY_OURS then begin how := ' EVICTED ' + DescribeAddr(tgt); orig := spec^.expected; end
      else Exit(Finish(spec, GH_E_FOREIGN, ' target=' + DescribeAddr(tgt)));
    end
    else
      Exit(Finish(spec, GH_E_MISMATCH, ' target=' + DescribeAddr(tgt) + ' expected=' + Hex8(spec^.expected)));
  end;
  guarded := GuardThunk(PtrUInt(spec^.newTarget), orig);
  rel := LongInt(guarded) - LongInt(spec^.addr + 5);
  if not WriteMem(spec^.addr + 1, @rel, 4) then
  begin
    if guarded <> PtrUInt(spec^.newTarget) then ExecFree(Pointer(guarded), 64);
    Exit(Finish(spec, GH_E_WRITE, ''));
  end;
  if spec^.original <> nil then spec^.original^ := Pointer(orig);
  Result := Finish(spec, GH_OK, ' -> ' + Hex8(PtrUInt(spec^.newTarget)) + how);
end;

{ the vanilla trampoline (the displaced bytes + a jump back) and the detour over them }
function WriteDetour(spec: PSolHookSpec; const how: AnsiString): LongInt;
var guarded: PtrUInt; tramp: PByte; jmp: array[0..4] of Byte; rel: LongInt; nops: array[0..31] of Byte;
begin
  tramp := ExecAlloc(spec^.expLen + 5);
  if tramp = nil then Exit(Finish(spec, GH_E_WRITE, ' trampoline alloc'));
  Move(spec^.expBytes^, tramp^, spec^.expLen);
  rel := LongInt(spec^.addr + spec^.expLen) - LongInt(PtrUInt(tramp) + spec^.expLen + 5);
  tramp[spec^.expLen] := $E9;
  Move(rel, tramp[spec^.expLen + 1], 4);
  FlushInstructionCache(GetCurrentProcess, tramp, spec^.expLen + 5);
  { the detour: E9 rel32 + NOP padding }
  jmp[0] := $E9;
  guarded := GuardThunk(PtrUInt(spec^.newTarget), PtrUInt(tramp));
  rel := LongInt(guarded) - LongInt(spec^.addr + 5);
  Move(rel, jmp[1], 4);
  FillChar(nops, SizeOf(nops), $90);
  Move(jmp, nops, 5);
  if not WriteMem(spec^.addr, @nops, spec^.expLen) then
  begin
    if guarded <> PtrUInt(spec^.newTarget) then ExecFree(Pointer(guarded), 64);
    ExecFree(tramp, spec^.expLen + 5);
    Exit(Finish(spec, GH_E_WRITE, ''));
  end;
  if spec^.original <> nil then spec^.original^ := tramp;
  Result := Finish(spec, GH_OK, ' -> ' + Hex8(PtrUInt(spec^.newTarget)) + how);
end;

{ Chain over a foreign entry jump (E9 rel32 or FF25 abs32): the `original` we hand out is a copy of THAT jump, so our hook
  calls the foreign hook, which reaches the vanilla code through its own trampoline. Only the 5 entry bytes are written: the
  foreign hook may resume inside the bytes behind them. }
function ChainDetour(spec: PSolHookSpec): LongInt;
var guarded: PtrUInt; tramp: PByte; rel: LongInt; jmp: array[0..4] of Byte; tgt: PtrUInt; what: AnsiString;
begin
  tramp := ExecAlloc(16);
  if tramp = nil then Exit(Finish(spec, GH_E_WRITE, ' trampoline alloc'));
  if PByte(spec^.addr)^ = $E9 then
  begin
    tgt := PtrUInt(LongInt(spec^.addr) + 5 + PLongInt(spec^.addr + 1)^);
    tramp[0] := $E9;
    rel := LongInt(tgt) - LongInt(PtrUInt(tramp) + 5);
    Move(rel, tramp[1], 4);
    what := DescribeAddr(tgt);
  end
  else
  begin
    Move(PByte(spec^.addr)^, tramp^, 6);     { FF 25 abs32: position independent }
    what := 'FF25 indirect jump';
  end;
  FlushInstructionCache(GetCurrentProcess, tramp, 16);
  jmp[0] := $E9;
  guarded := GuardThunk(PtrUInt(spec^.newTarget), PtrUInt(tramp));
  rel := LongInt(guarded) - LongInt(spec^.addr + 5);
  Move(rel, jmp[1], 4);
  if not WriteMem(spec^.addr, @jmp, 5) then
  begin
    if guarded <> PtrUInt(spec^.newTarget) then ExecFree(Pointer(guarded), 64);
    ExecFree(tramp, 16);
    Exit(Finish(spec, GH_E_WRITE, ''));
  end;
  spec^.original^ := tramp;
  Result := Finish(spec, GH_OK, ' -> ' + Hex8(PtrUInt(spec^.newTarget)) + ' CHAINED over ' + what);
end;

{ ---- GH_F_RELOC: the displaced instructions come from the live image, relocated into the trampoline ----
  The caller no longer supplies (or even needs to know) the bytes the detour overwrites, so the hook does not depend on
  the shape of the code the compiler produced (prologue pushes, frame size, register choice): whole instructions are
  decoded from the image, rel8/rel32 jcc/jmp/call are re-pointed from the trampoline, and a jump goes back behind them. }
function RelocTrampoline(addr: PtrUInt; out tramp: PByte; out dlen: Integer; out why: AnsiString): Boolean;
type TIns = record off, len: Integer; d: TX86Insn; end;
var
  ins: array[0..15] of TIns; n, i, total, pos, k: Integer; src: PByte; tgt: PtrUInt; rel: LongInt;
  inside: Boolean;

  procedure Emit(b: Byte); begin tramp[pos] := b; Inc(pos); end;
  procedure EmitRel(target: PtrUInt);
  var r: LongInt;
  begin
    r := LongInt(target) - LongInt(PtrUInt(tramp) + PtrUInt(pos) + 4);
    Move(r, tramp[pos], 4); Inc(pos, 4);
  end;

begin
  Result := False; tramp := nil; dlen := 0; why := '';
  src := PByte(addr); n := 0; total := 0;
  while total < 5 do
  begin
    if n > High(ins) then begin why := 'too many instructions'; Exit; end;
    if not X86Decode(src + total, 15, ins[n].d) then
    begin why := 'cannot decode the instruction at +' + Int2S(total) + ' (' + BytesText(src + total, 8) + ')'; Exit; end;
    ins[n].off := total; ins[n].len := ins[n].d.len; Inc(total, ins[n].len); Inc(n);
  end;
  dlen := total;
  { a branch inside the displaced bytes that targets another displaced byte cannot be relocated as is }
  for i := 0 to n - 1 do
    if ins[i].d.branch <> xbNone then
    begin
      tgt := PtrUInt(LongInt(addr) + ins[i].off + ins[i].len + ins[i].d.rel);
      inside := (tgt >= addr) and (tgt < addr + PtrUInt(dlen));
      if inside then begin why := 'a displaced branch targets the displaced bytes themselves'; Exit; end;
    end;
  tramp := ExecAlloc(128);
  if tramp = nil then begin why := 'trampoline alloc'; Exit; end;
  pos := 0;
  for i := 0 to n - 1 do
  begin
    tgt := PtrUInt(LongInt(addr) + ins[i].off + ins[i].len + ins[i].d.rel);
    case ins[i].d.branch of
      xbNone: begin Move((src + ins[i].off)^, tramp[pos], ins[i].len); Inc(pos, ins[i].len); end;
      xbJcc8, xbJcc32: begin Emit($0F); Emit($80 or ins[i].d.cc); EmitRel(tgt); end;
      xbJmp8, xbJmp32: begin Emit($E9); EmitRel(tgt); end;
      xbCall32: begin Emit($E8); EmitRel(tgt); end;
      xbLoop8:
        begin   { loop/jecxz rel8 has no rel32 form: <op +2> <jmp short +5> <jmp target> }
          Emit(ins[i].d.op); Emit(2); Emit($EB); Emit(5); Emit($E9); EmitRel(tgt);
        end;
    end;
  end;
  Emit($E9); EmitRel(addr + PtrUInt(dlen));
  k := pos;
  FlushInstructionCache(GetCurrentProcess, tramp, k);
  Result := True;
end;

function RelocMismatch(spec: PSolHookSpec): Boolean;
var i: LongWord;
begin
  Result := False;
  if (spec^.expBytes = nil) or (spec^.expLen = 0) then Exit;
  for i := 0 to spec^.expLen - 1 do
    if ((spec^.expMask = nil) or (spec^.expMask[i] <> 0)) and (PByte(spec^.addr + PtrUInt(i))^ <> spec^.expBytes[i]) then
      Exit(True);
end;

function InstallDetourReloc(spec: PSolHookSpec; pol: LongInt): LongInt;
var guarded: PtrUInt;
  tramp: PByte; dlen: Integer; why: AnsiString; nops: array[0..31] of Byte; rel: LongInt;
  foreign: Boolean; what: AnsiString; isEntry: Boolean;
begin
  if (spec^.expLen > 32) or ((spec^.expLen > 0) and (spec^.expBytes = nil)) then
    Exit(Finish(spec, GH_E_BADSPEC, ' expLen=' + Int2S(spec^.expLen)));
  if not Readable(spec^.addr, 32) and not Readable(spec^.addr, 16) then Exit(Finish(spec, GH_E_UNREADABLE, ''));
  isEntry := (spec^.flags and GH_F_ENTRY) <> 0;
  foreign := isEntry and ((PByte(spec^.addr)^ = $E9) or ((PByte(spec^.addr)^ = $FF) and (PByte(spec^.addr + 1)^ = $25)));
  if foreign then
  begin
    if PByte(spec^.addr)^ = $E9 then
      what := ' E9 -> ' + DescribeAddr(PtrUInt(LongInt(spec^.addr) + 5 + PLongInt(spec^.addr + 1)^))
    else what := ' FF25 indirect jump';
    if (pol = GH_POLICY_CHAIN) and (spec^.original = nil) then
      Exit(Finish(spec, GH_E_FOREIGN, what + ' (Chain impossible: the hook never calls the original -> yield)'));
    if pol = GH_POLICY_CHAIN then Exit(ChainDetour(spec));
    if pol <> GH_POLICY_OURS then Exit(Finish(spec, GH_E_FOREIGN, what));
    { Ours: the foreign jump is replaced; the vanilla bytes are gone, so there is nothing to relocate }
    Exit(Finish(spec, GH_E_FOREIGN, what + ' (Ours cannot evict a foreign entry jump without the vanilla bytes: yield)'));
  end;
  if RelocMismatch(spec) then
    Exit(Finish(spec, GH_E_MISMATCH, ' have=' + BytesText(PByte(spec^.addr), spec^.expLen)));
  if not RelocTrampoline(spec^.addr, tramp, dlen, why) then Exit(Finish(spec, GH_E_BADSPEC, ' reloc: ' + why));
  FillChar(nops, SizeOf(nops), $90);
  nops[0] := $E9;
  guarded := GuardThunk(PtrUInt(spec^.newTarget), PtrUInt(tramp));
  rel := LongInt(guarded) - LongInt(spec^.addr + 5);
  Move(rel, nops[1], 4);
  if not WriteMem(spec^.addr, @nops, dlen) then
  begin
    if guarded <> PtrUInt(spec^.newTarget) then ExecFree(Pointer(guarded), 64);
    ExecFree(tramp, 128);
    Exit(Finish(spec, GH_E_WRITE, ''));
  end;
  if spec^.original <> nil then spec^.original^ := tramp;
  Result := Finish(spec, GH_OK, ' -> ' + Hex8(PtrUInt(spec^.newTarget)) + ' (reloc ' + Int2S(dlen) + ' bytes)');
end;

{ ---- GH_KIND_GATE ----------------------------------------------------------------------------------------------
  The site starts with `[pre instructions] ; jcc`. A stub saves eax/ecx/edx, calls the decision callback (cdecl) with the values of up to
  three registers and acts on the answer:
      VANILLA  the relocated original instructions run (cmp + jcc exactly as the game has them)
      TAKEN    pre instructions, then `jmp <jcc target>`        FALL  pre instructions, then `jmp <instruction after the jcc>`
      ALT      pre instructions, then `jmp gateAlt`
  The pre instructions always run before a forced exit, so the flags are the game's. Nothing about the compiler's register allocation
  is baked in: the register the operand is addressed through is read from the instruction's ModRM. }
function InstallGate(spec: PSolHookSpec): LongInt;
var guarded: PtrUInt;
  ins: array[0..5] of TX86Insn; offs: array[0..5] of Integer; n, i, total, jcc, preLen, k: Integer;
  src: PByte; jccTarget, fallTarget: PtrUInt; tramp: PByte; stub: TBytesBuf; regs: array[0..2] of Integer; r: Integer;
  lTake, lFall, lAlt: Integer; nops: array[0..31] of Byte; rel: LongInt; dlen: Integer; why: AnsiString;

  procedure PutPre;
  begin
    Move(src^, stub.p[stub.n], preLen); Inc(stub.n, preLen);
  end;

  procedure PatchRel(at: Integer; target: Integer);       { rel32 at stub.p[at] -> stub offset `target` }
  var v: LongInt;
  begin
    v := target - (at + 4);
    Move(v, stub.p[at], 4);
  end;

begin
  if (spec^.size < GH_SPEC_V4_SIZE) or (spec^.gateFn = nil) then Exit(Finish(spec, GH_E_BADSPEC, ' gate: no callback / old spec'));
  if not Readable(spec^.addr, 32) and not Readable(spec^.addr, 16) then Exit(Finish(spec, GH_E_UNREADABLE, ''));
  if RelocMismatch(spec) then Exit(Finish(spec, GH_E_MISMATCH, ' have=' + BytesText(PByte(spec^.addr), 12)));
  src := PByte(spec^.addr); n := 0; total := 0; jcc := -1;
  while (n < 6) and (jcc < 0) do
  begin
    if not X86Decode(src + total, 15, ins[n]) then
      Exit(Finish(spec, GH_E_BADSPEC, ' gate: cannot decode the instruction at +' + Int2S(total)));
    offs[n] := total; Inc(total, ins[n].len);
    if ins[n].branch in [xbJcc8, xbJcc32] then jcc := n
    else if ins[n].branch <> xbNone then Exit(Finish(spec, GH_E_BADSPEC, ' gate: a branch other than jcc before the jcc'))
    else if ins[n].usesEsp then Exit(Finish(spec, GH_E_BADSPEC, ' gate: an esp-addressed operand before the jcc'));
    Inc(n);
  end;
  if jcc < 0 then Exit(Finish(spec, GH_E_BADSPEC, ' gate: no jcc within 6 instructions'));
  if total < 5 then Exit(Finish(spec, GH_E_BADSPEC, ' gate: the pair is shorter than 5 bytes'));
  preLen := offs[jcc];
  if preLen = 0 then Exit(Finish(spec, GH_E_BADSPEC, ' gate: nothing to compare before the jcc'));
  jccTarget := PtrUInt(LongInt(spec^.addr) + total + ins[jcc].rel);
  fallTarget := spec^.addr + PtrUInt(total);
  if (jccTarget >= spec^.addr) and (jccTarget < fallTarget) then Exit(Finish(spec, GH_E_BADSPEC, ' gate: the jcc targets its own bytes'));
  { the registers of the three callback arguments }
  for k := 0 to 2 do
  begin
    r := (spec^.gateRegs shr (8 * k)) and $FF;
    if r = GH_GATE_REG_BASE then
    begin
      r := ins[jcc - 1].baseReg;
      if r < 0 then r := ins[0].baseReg;
      if r < 0 then Exit(Finish(spec, GH_E_BADSPEC, ' gate: the compared operand has no base register'));
    end;
    if (r <> GH_GATE_REG_NONE) and ((r > 7) or (r = 4)) then Exit(Finish(spec, GH_E_BADSPEC, ' gate: bad register code'));
    regs[k] := r;
  end;
  if not RelocTrampoline(spec^.addr, tramp, dlen, why) then Exit(Finish(spec, GH_E_BADSPEC, ' gate reloc: ' + why));
  { the stub }
  stub.p := ExecAlloc(512);
  if stub.p = nil then
  begin
    ExecFree(tramp, 128);
    Exit(Finish(spec, GH_E_WRITE, ' stub alloc'));
  end;
  guarded := GuardThunk(PtrUInt(spec^.gateFn), 0);
  stub.n := 0;
  PutB(stub, $6A); PutB(stub, $00);                                      { push 0        (the answer slot) }
  PutB(stub, $50); PutB(stub, $51); PutB(stub, $52);                     { push eax, ecx, edx }
  for k := 2 downto 0 do                                                 { cdecl: last argument first }
    if regs[k] = GH_GATE_REG_NONE then begin PutB(stub, $6A); PutB(stub, $00); end
    else PutB(stub, $50 + regs[k]);
  PutB(stub, $B8); PutD(stub, LongWord(guarded));   { mov eax, callback (through its guard thunk) }
  PutB(stub, $FF); PutB(stub, $D0);                                       { call eax }
  PutB(stub, $83); PutB(stub, $C4); PutB(stub, $0C);                      { add esp, 12 }
  PutB(stub, $89); PutB(stub, $44); PutB(stub, $24); PutB(stub, $0C);     { mov [esp+12], eax }
  PutB(stub, $5A); PutB(stub, $59); PutB(stub, $58);                      { pop edx, ecx, eax }
  PutB(stub, $83); PutB(stub, $3C); PutB(stub, $24); PutB(stub, $01);     { cmp dword [esp], 1 }
  PutB(stub, $0F); PutB(stub, $84); lTake := stub.n; PutD(stub, 0);       { je take }
  PutB(stub, $83); PutB(stub, $3C); PutB(stub, $24); PutB(stub, $02);     { cmp dword [esp], 2 }
  PutB(stub, $0F); PutB(stub, $84); lFall := stub.n; PutD(stub, 0);       { je fall }
  lAlt := -1;
  if spec^.gateAlt <> 0 then
  begin
    PutB(stub, $83); PutB(stub, $3C); PutB(stub, $24); PutB(stub, $03);   { cmp dword [esp], 3 }
    PutB(stub, $0F); PutB(stub, $84); lAlt := stub.n; PutD(stub, 0);      { je alt }
  end;
  PutB(stub, $83); PutB(stub, $C4); PutB(stub, $04);                      { add esp, 4 }
  PutJmp(stub, PtrUInt(tramp));                                           { vanilla: the relocated original pair }
  PatchRel(lTake, stub.n);
  PutB(stub, $83); PutB(stub, $C4); PutB(stub, $04); PutPre; PutJmp(stub, jccTarget);
  PatchRel(lFall, stub.n);
  PutB(stub, $83); PutB(stub, $C4); PutB(stub, $04); PutPre; PutJmp(stub, fallTarget);
  if lAlt >= 0 then
  begin
    PatchRel(lAlt, stub.n);
    PutB(stub, $83); PutB(stub, $C4); PutB(stub, $04); PutPre; PutJmp(stub, spec^.gateAlt);
  end;
  FlushInstructionCache(GetCurrentProcess, stub.p, stub.n);
  { the detour over the displaced bytes }
  FillChar(nops, SizeOf(nops), $90);
  nops[0] := $E9;
  rel := LongInt(PtrUInt(stub.p)) - LongInt(spec^.addr + 5);
  Move(rel, nops[1], 4);
  if not WriteMem(spec^.addr, @nops, dlen) then
  begin
    if guarded <> PtrUInt(spec^.gateFn) then ExecFree(Pointer(guarded), 64);
    ExecFree(stub.p, 512);
    ExecFree(tramp, 128);
    Exit(Finish(spec, GH_E_WRITE, ''));
  end;
  Result := Finish(spec, GH_OK, ' -> gate (pre ' + Int2S(preLen) + ' bytes, regs ' + Int2S(regs[0]) + ',' + Int2S(regs[1]) + ',' + Int2S(regs[2]) + ')');
end;

function InstallDetour(spec: PSolHookSpec; pol: LongInt): LongInt;
var
  i: Integer; foreign: Boolean; what: AnsiString;
begin
  if (spec^.size >= GH_SPEC_V3_SIZE) and ((spec^.flags and GH_F_RELOC) <> 0) then
    Exit(InstallDetourReloc(spec, pol));
  if (spec^.expBytes = nil) or (spec^.expLen < 5) or (spec^.expLen > 32) then
    Exit(Finish(spec, GH_E_BADSPEC, ' expLen=' + Int2S(spec^.expLen)));
  if not Readable(spec^.addr, spec^.expLen) then Exit(Finish(spec, GH_E_UNREADABLE, ''));
  for i := 0 to spec^.expLen - 1 do
    if PByte(spec^.addr + PtrUInt(i))^ <> spec^.expBytes[i] then
    begin
      foreign := (PByte(spec^.addr)^ = $E9) or ((PByte(spec^.addr)^ = $FF) and (PByte(spec^.addr + 1)^ = $25));
      if not foreign then
        Exit(Finish(spec, GH_E_MISMATCH, ' have=' + BytesText(PByte(spec^.addr), spec^.expLen)));
      if PByte(spec^.addr)^ = $E9 then
        what := ' E9 -> ' + DescribeAddr(PtrUInt(LongInt(spec^.addr) + 5 + PLongInt(spec^.addr + 1)^))
      else what := ' FF25 indirect jump';
      if (pol = GH_POLICY_CHAIN) and (spec^.original = nil) then
        Exit(Finish(spec, GH_E_FOREIGN, what + ' (Chain impossible: the hook never calls the original -> yield)'));
      if pol = GH_POLICY_CHAIN then Exit(ChainDetour(spec));
      if pol = GH_POLICY_OURS then Exit(WriteDetour(spec, ' EVICTED' + what));
      Exit(Finish(spec, GH_E_FOREIGN, what));
    end;
  Result := WriteDetour(spec, '');
end;

{ ---- build check: hook groups -------------------------------------------------- }
function GroupOf(const nm: ShortString): ShortString;
var q: Integer;
begin
  q := Pos('.', nm);
  if q > 0 then Result := Copy(nm, 1, q - 1) else Result := nm;
end;

function BadGroupIdx(const g: ShortString): LongInt;
var i: LongInt;
begin
  for i := 0 to gNBad - 1 do
    if gBadGroup[i] = g then Exit(i);
  Result := -1;
end;

procedure MarkGroupBad(const g, hook: ShortString; const why: AnsiString);
var i, n: LongInt;
begin
  if BadGroupIdx(g) >= 0 then Exit;
  if gNBad < MAX_BAD_GROUPS then
  begin
    gBadGroup[gNBad] := g;
    gBadHook[gNBad] := hook;
    gBadWhy[gNBad] := ShortString(why);
    Inc(gNBad);
  end
  else gBadOverflow := True; { no unrecorded group may install hooks }
  GhLog('SolHook', 'BUILD CHECK: hook group "' + AnsiString(g) + '" is switched OFF -- ' + AnsiString(hook) + ': ' + why);
  n := 0;
  for i := 0 to gN - 1 do
    if (gRec[i].status = GH_OK) and (GroupOf(gRec[i].name) = g) then Inc(n);
  if n > 0 then
    GhLog('SolHook', 'BUILD CHECK: WARNING ' + Int2S(n) + ' hook(s) of group "' + AnsiString(g) + '" were already installed before the check failed (dynamically named hooks)');
end;

{ before the first hook: fingerprints of the live functions, then every group whose symbol lies in a bad function (or on an unverified fact) }
procedure BuildCheck;
var checked, bad, i: LongInt; grp, sym, why: AnsiString; a: PtrUInt;
begin
  if gIgnoreFp then begin GhLog('SolHook', 'BUILD CHECK: skipped (ini IgnoreFingerprints=1)'); Exit; end;
  if GsFpCount = 0 then
  begin
    if GsGroupCount > 0 then GhLog('SolHook', 'BUILD CHECK: the table has no fingerprints (fp| lines): functions are not verified');
    Exit;
  end;
  if not GsFpVerifyAll(checked, bad) then Exit;
  for i := 0 to GsGroupCount - 1 do
  begin
    if not GsGroupAt(i, grp, sym) then Continue;
    a := GsResolve(sym);
    if a = 0 then
    begin
      { the table is of this very build, so a symbol that cannot be found means its code differs from what the table was made from }
      MarkGroupBad(ShortString(grp), ShortString(sym), 'symbol ' + sym + ' not found in this exe (its code differs from the table)');
      Continue;
    end;
    why := '';
    if GsFpBlocks(a, why) or ((not gIgnoreFacts) and GsFactBlocks(a, why)) then
      MarkGroupBad(ShortString(grp), ShortString(sym), why);
  end;
  GhLog('SolHook', 'BUILD CHECK: ' + Int2S(checked) + ' functions verified, ' + Int2S(bad) + ' differ, ' + Int2S(gNBad) + ' hook group(s) switched off');
end;

function ApiBroken(index: LongInt; buf: PAnsiChar; cap: LongInt): LongInt; cdecl;
var t: AnsiString; n: LongInt;
begin
  if index < 0 then Exit(gNBad);
  if (index >= gNBad) or (buf = nil) or (cap <= 0) then Exit(-1);
  t := AnsiString(gBadGroup[index]) + '|' + AnsiString(gBadHook[index]) + '|' + AnsiString(gBadWhy[index]);
  n := Length(t);
  if n > cap - 1 then n := cap - 1;
  if n > 0 then Move(t[1], buf^, n);
  buf[n] := #0;
  Result := n;
end;

{ ---- API ------------------------------------------------------------------ }
function ApiUpdateData(name, owner: PAnsiChar; expected, value: PtrUInt): LongInt; cdecl;
var i: LongInt;
begin
  Result := GH_E_BADSPEC;
  if (name = nil) or (owner = nil) or (value = 0) then Exit;
  EnterCriticalSection(gCS);
  try
    i := FindByName(ShortString(AnsiString(name)));
    if (i < 0) or (not gRec[i].dataPatch) or
       (gRec[i].owner <> ShortString(AnsiString(owner))) then Exit;
    if not Readable(gRec[i].addr, 4) then Exit(GH_E_UNREADABLE);
    if ((gRec[i].dataValue <> expected) and (gRec[i].dataOriginal <> expected)) or
       (PtrUInt(PPointer(gRec[i].addr)^) <> expected) then
    begin
      GhLog('SolHook', 'UpdateData ' + AnsiString(name) + ': live/registered value differs from expected');
      Exit(GH_E_MISMATCH);
    end;
    if gBadOverflow or (BadGroupIdx(GroupOf(gRec[i].name)) >= 0) then Exit(GH_E_GROUP);
    if not WriteMem(gRec[i].addr, @value, 4) then Exit(GH_E_WRITE);
    gRec[i].dataValue := value;
    GhLog(AnsiString(owner), 'UpdateData ' + AnsiString(name) + ' -> ' + Hex8(value));
    Result := GH_OK;
  finally
    LeaveCriticalSection(gCS);
  end;
end;

function ApiInstall(spec: PSolHookSpec): LongInt; cdecl;
var tmp: TSolHookSpec; pol: LongInt; why: AnsiString; hn, grp: ShortString;
begin
  if (spec = nil) or (spec^.size < 36) or (spec^.name = nil) or (spec^.owner = nil)
     or (spec^.addr = 0) or (spec^.newTarget = nil) then
  begin
    GhLog('SolHook', 'Install: bad spec');
    Exit(GH_E_BADSPEC);
  end;
  EnterCriticalSection(gCS);
  try
    if (FindByName(ShortString(AnsiString(spec^.name))) >= 0) or (FindByAddr(spec^.addr) >= 0) then
    begin
      tmp := spec^;
      Exit(Finish(@tmp, GH_E_DUPLICATE, ''));
    end;
    hn := ShortString(AnsiString(spec^.name));
    grp := GroupOf(hn);
    if gBadOverflow then
    begin
      tmp := spec^;
      Exit(Finish(@tmp, GH_E_GROUP, ' (bad-group registry full: all further installs disabled)'));
    end;
    if BadGroupIdx(grp) >= 0 then
    begin
      tmp := spec^;
      Exit(Finish(@tmp, GH_E_GROUP, ' (group ' + AnsiString(grp) + ': ' + AnsiString(gBadWhy[BadGroupIdx(grp)]) + ')'));
    end;
    if (not gIgnoreFp) and GsFpBlocks(spec^.addr, why) then
    begin
      tmp := spec^;
      MarkGroupBad(grp, hn, why);
      Exit(Finish(@tmp, GH_E_FP, ' ' + why));
    end;
    if (not gIgnoreFacts) and GsFactBlocks(spec^.addr, why) then
    begin
      tmp := spec^;
      MarkGroupBad(grp, hn, why);
      Exit(Finish(@tmp, GH_E_FACT, ' ' + why));
    end;
    pol := PolicyFor(ShortString(AnsiString(spec^.name)));
    if pol = GH_POLICY_OFF then
    begin
      tmp := spec^;
      Exit(Finish(@tmp, GH_E_DISABLED, ''));
    end;
    case spec^.kind of
      GH_KIND_PTR:      Result := InstallPtr(spec, pol);
      GH_KIND_CALLSITE: Result := InstallCallSite(spec, pol);
      GH_KIND_DETOUR:   Result := InstallDetour(spec, pol);
      GH_KIND_GATE:     Result := InstallGate(spec);
    else
      Result := Finish(spec, GH_E_BADSPEC, ' kind=' + Int2S(spec^.kind));
    end;
  finally
    LeaveCriticalSection(gCS);
  end;
end;

function ApiOwner(addr: PtrUInt; ownerOut: PAnsiChar; cap: LongInt): LongInt; cdecl;
var i, n: LongInt;
begin
  Result := 0;
  EnterCriticalSection(gCS);
  try
    i := FindByAddr(addr);
    if i < 0 then Exit;
    if (ownerOut <> nil) and (cap > 0) then
    begin
      n := Length(gRec[i].owner);
      if n > cap - 1 then n := cap - 1;
      Move(gRec[i].owner[1], ownerOut^, n);
      ownerOut[n] := #0;
    end;
    Result := 1;
  finally
    LeaveCriticalSection(gCS);
  end;
end;

procedure ApiLog(who, msg: PAnsiChar); cdecl;
begin
  if (who = nil) or (msg = nil) then Exit;
  GhLogRaw(who, msg);          { no heap: callable from any thread }
end;

procedure ApiReport; cdecl;
var i, ok, skipped: LongInt; s: ShortString; u: UnicodeString;
begin
  ok := 0; skipped := 0;
  EnterCriticalSection(gCS);
  try
    for i := 0 to gN - 1 do
      if gRec[i].status = GH_OK then Inc(ok) else Inc(skipped);
  finally
    LeaveCriticalSection(gCS);
  end;
  Str(ok, s);
  u := 'hooks installed=' + UnicodeString(s);
  Str(skipped, s);
  u := u + ' skipped=' + UnicodeString(s) + ' (details: SolHook.log)';
  GhLog('SolHook', AnsiString(u));
  if Assigned(gHostLog) then gHostLog('SolHook', PWideChar(u));
end;

function ApiResolve(name: PAnsiChar): PtrUInt; cdecl;
begin
  Result := 0;
  if name = nil then Exit;
  EnterCriticalSection(gCS);
  try
    Result := GsResolve(AnsiString(name));
  finally
    LeaveCriticalSection(gCS);
  end;
end;

function ApiBuildExact: LongInt; cdecl;
begin
  Result := Ord(GsExactBuild);
end;

function ApiConst(name: PAnsiChar; def: LongInt): LongInt; cdecl;
begin
  Result := def;
  if name = nil then Exit;
  EnterCriticalSection(gCS);
  try
    Result := GsConst(AnsiString(name), def);
  finally
    LeaveCriticalSection(gCS);
  end;
end;

function ApiHits(name: PAnsiChar): LongInt; cdecl;
var i: LongInt;
begin
  Result := -1;
  if name = nil then Exit;
  EnterCriticalSection(gCS);
  try
    i := FindByName(ShortString(AnsiString(name)));
    if i < 0 then Exit;
    Result := LongInt(gHits[i] and $7FFFFFFF);
    if gOff[i] <> 0 then Result := Result or LongInt($80000000);
  finally
    LeaveCriticalSection(gCS);
  end;
end;

procedure ApiDumpHits; cdecl;
begin
  DumpHits(False);
end;

function GhGetApi: PSolHookApi;
begin
  Result := @gApi;
end;

{ directory of THIS dll (the symbol tables and SolHook.XenoPlugin.ini live next to it) }
function OwnDir: UnicodeString;
var hm: HMODULE; buf: array[0..519] of WideChar; n: Integer;
begin
  Result := '';
  hm := 0;
  if not GetModuleHandleExW(GMH_FROM_ADDRESS or GMH_UNCHANGED_REFCOUNT, @GhGetApi, hm) then Exit;
  n := GetModuleFileNameW(hm, @buf[0], 520);
  while (n > 0) and (buf[n - 1] <> '\') do Dec(n);
  SetLength(Result, n);
  if n > 0 then Move(buf[0], Result[1], n * SizeOf(WideChar));
end;

function FindAnyTable(const dir: UnicodeString): UnicodeString;
var fd: TWin32FindDataW; h: THandle;
begin
  Result := '';
  h := FindFirstFileW(PWideChar(dir + 'SolSymbols.*.gsym'), fd);
  if h = INVALID_HANDLE_VALUE then Exit;
  Result := dir + UnicodeString(PWideChar(@fd.cFileName[0]));
  Windows.FindClose(h);
end;

{ attach the game image and load the symbol table that belongs to its build }
procedure InitSymbols;
var
  dir, ini, tbl: UnicodeString; tds: LongWord; allow, report: Boolean;
begin
  GsLog := @GhLog;
  if not GsAttach(Pointer(gExe), PtrUInt(gExe)) then
  begin
    GhLog('SolHook', 'symbols: cannot parse the game image');
    Exit;
  end;
  tds := GsImageTds;
  dir := OwnDir;
  ini := dir + 'SolHook.XenoPlugin.ini';
  allow := GetPrivateProfileIntW('Symbols', 'AllowOtherBuild', 0, PWideChar(ini)) <> 0;
  report := GetPrivateProfileIntW('Symbols', 'Report', 0, PWideChar(ini)) <> 0;
  tbl := dir + 'SolSymbols.' + UnicodeString(HexStr(Int64(tds), 8)) + '.gsym';
  if GetFileAttributesW(PWideChar(tbl)) = INVALID_FILE_ATTRIBUTES then
  begin
    GhLog('SolHook', 'symbols: no table for build ' + HexStr(Int64(tds), 8) + ' (' + AnsiString(tbl) + ')');
    if allow then tbl := FindAnyTable(dir) else tbl := '';
    if tbl = '' then Exit;
    GhLog('SolHook', 'symbols: AllowOtherBuild=1, using ' + AnsiString(tbl));
  end;
  GsLoadTable(tbl, allow);
  if report then GsResolveAll;
  gIgnoreFp := GetPrivateProfileIntW('Symbols', 'IgnoreFingerprints', 0, PWideChar(ini)) <> 0;
  gIgnoreFacts := GetPrivateProfileIntW('Symbols', 'IgnoreFacts', 0, PWideChar(ini)) <> 0;
  BuildCheck;
end;

function GhEnsureInit(host: PXenoPluginHostV1): LongInt;
var i, n: Integer; root: PWideChar; nm: PWideChar; tid: DWORD; worker: THandle; wbuf: array[0..31] of WideChar;
begin
  if gInit then Exit(gInitResult);
  gInit := True;
  InitializeCriticalSection(gCS);
  gInitResult := 1;
  if not XenoHostOk(host) then Exit(1);
  gExe := host^.gameModule;
  gHostLog := host^.log;

  { <game root>\SolHook.log, truncated per start }
  gLogPath[0] := #0;
  root := host^.gameRoot;
  n := 0;
  if root <> nil then
    while (root[n] <> #0) and (n < 480) do begin gLogPath[n] := root[n]; Inc(n); end;
  if (n > 0) and (gLogPath[n - 1] <> '\') then begin gLogPath[n] := '\'; Inc(n); end;
  nm := 'SolHook.log';
  i := 0;
  while nm[i] <> #0 do begin gLogPath[n] := nm[i]; Inc(n); Inc(i); end;
  gLogPath[n] := #0;
  DeleteFileW(@gLogPath[0]);

  FillChar(gApi, SizeOf(gApi), 0);
  gApi.size := SizeOf(TSolHookApi);
  gApi.version := GH_API_VERSION;
  gApi.Install := @ApiInstall;
  gApi.Owner := @ApiOwner;
  gApi.Log := @ApiLog;
  gApi.Report := @ApiReport;
  gApi.Resolve := @ApiResolve;
  gApi.BuildExact := @ApiBuildExact;
  gIniPath := OwnDir + 'SolHook.XenoPlugin.ini';
  EvInit;
  EvLog := @GhLog;
  gApi.Subscribe := @ApiSubscribe;
  gApi.Unsubscribe := @ApiUnsubscribe;
  gApi.EventId := @ApiEventId;
  gApi.RaiseEvent := @ApiRaiseEvent;
  gApi.HasSubscribers := @ApiHasSubscribers;
  gApi.Hits := @ApiHits;
  gApi.DumpHits := @ApiDumpHits;
  gApi.Const_ := @ApiConst;
  gApi.Broken := @ApiBroken;
  gApi.UpdateData := @ApiUpdateData;
  gGuard := GetPrivateProfileIntW('Safety', 'Guard', 1, PWideChar(gIniPath)) <> 0;
  gAutoDisable := GetPrivateProfileIntW('Safety', 'AutoDisable', 1, PWideChar(gIniPath)) <> 0;
  gDumpSec := GetPrivateProfileIntW('Safety', 'DumpEverySec', 60, PWideChar(gIniPath));
  gAnyModule := GetPrivateProfileIntW('Safety', 'TestAnyModule', 0, PWideChar(gIniPath)) <> 0;
  gIgnoreFacts := GetPrivateProfileIntW('Symbols', 'IgnoreFacts', 0, PWideChar(gIniPath)) <> 0;
  AddVectoredExceptionHandler(1, @GuardVeh);
  gTrace := GetPrivateProfileIntW('Safety', 'Trace', 0, PWideChar(gIniPath)) <> 0;
  gNWatch := 0;
  for i := 0 to 15 do
  begin
    FillChar(wbuf, SizeOf(wbuf), 0);
    GetPrivateProfileStringW('Watch', PWideChar(UnicodeString('A') + UnicodeString(Int2S(i))), '', @wbuf[0], 32, PWideChar(gIniPath));
    if wbuf[0] <> #0 then
    begin
      gWatchA[gNWatch] := 0;
      for n := 0 to 31 do
      begin
        if wbuf[n] = #0 then Break;
        if (wbuf[n] >= '0') and (wbuf[n] <= '9') then gWatchA[gNWatch] := gWatchA[gNWatch] * 16 + PtrUInt(Ord(wbuf[n]) - 48)
        else if (wbuf[n] >= 'A') and (wbuf[n] <= 'F') then gWatchA[gNWatch] := gWatchA[gNWatch] * 16 + PtrUInt(Ord(wbuf[n]) - 55)
        else if (wbuf[n] >= 'a') and (wbuf[n] <= 'f') then gWatchA[gNWatch] := gWatchA[gNWatch] * 16 + PtrUInt(Ord(wbuf[n]) - 87);
      end;
      Inc(gNWatch);
    end;
  end;
  if gNWatch > 0 then
  begin
    worker := CreateThread(nil, 0, @WatchThread, nil, 0, tid);
    if worker <> 0 then CloseHandle(worker);
  end;
  if (gDumpSec > 0) or gTrace then
  begin
    worker := CreateThread(nil, 0, @DumpThread, nil, 0, tid);
    if worker <> 0 then CloseHandle(worker);
  end;

  GhLog('SolHook', 'init: api v' + Int2S(GH_API_VERSION) + ', game module ' +
        Hex8(PtrUInt(gExe)));
  InitSymbols;
  gInitResult := 0;
  Result := 0;
end;

finalization
  if gInit and (gLogPath[0] <> #0) then DumpHits(True);

end.
