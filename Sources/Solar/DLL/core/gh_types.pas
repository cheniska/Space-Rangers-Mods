unit gh_types;
{ SolHook public API types (v1) -- shared by SolHook itself and by every client plugin.
  Rules for evolving it (see DESIGN.md section 6): the size field comes first, new fields are
  ONLY appended at the end, a client checks `size` before touching a field. }

{$mode objfpc}{$H+}
{$A8}

interface

const
  GH_API_VERSION = 9;     { 9 = verified updates of registered DATA cells; 8 = build check; 7 = GH_F_DATA pointer cells; 6 = table constants; 5 = runtime safeguards; 4 = gates; 3 = reloc detours; 2 = events; 1 = three primitives }
  { size of the v1 record (everything before the events): a client that needs no events accepts any API of at least this size }
  GH_API_V1_SIZE = 32;
  GH_MAX_EVENTS = 64;
  GH_MAX_SUBSCRIBERS = 16;

  { hook kinds (DESIGN.md section 4: three primitives) }
  GH_KIND_PTR      = 1;   { pointer slot: VMT slot / callback field (4 bytes) }
  GH_KIND_CALLSITE = 2;   { E8 rel32 call site: redirect the call target }
  GH_KIND_DETOUR   = 3;   { function entry: E9 rel32 + trampoline to the original }
  GH_KIND_GATE     = 4;   { a `cmp/test ... ; jcc` pair: a decision callback may override the branch (see TSolGateFn) }

  { spec flags (GH_KIND_DETOUR, API v3; honoured only when spec.size >= GH_SPEC_V3_SIZE) }
  GH_F_RELOC = 1;   { the displaced instructions are NOT supplied by the caller: SolHook reads them from the live image,
                      decodes whole instructions (>= 5 bytes), relocates rel8/rel32 jcc/jmp/call into the trampoline and
                      jumps back. expBytes/expMask become an OPTIONAL masked sanity check (expLen = bytes compared).
                      Nothing about the prologue shape / frame layout of a particular compiler build is baked into the hook. }
  GH_F_ENTRY = 2;   { with GH_F_RELOC: addr is a function entry, so an E9 / FF25 there is somebody else's hook (policy applies) }
  GH_F_DATA = 4;    { GH_KIND_PTR (API v7, honoured only when spec.size >= GH_SPEC_V3_SIZE): the slot is a DATA cell (the address of a table, not
                      of code): newTarget is written as it is -- no guard thunk, no hit counting -- and `expected` is the table the cell
                      pointed at. A client checks version >= 7 first: an older SolHook would ignore the flag and put a thunk there. }
  GH_SPEC_V3_SIZE = 48;
  GH_SPEC_V4_SIZE = 60;

  { GH_KIND_GATE: decisions of the callback }
  GH_GATE_VANILLA = 0;    { run the original instructions: the branch decides as in the game }
  GH_GATE_TAKEN   = 1;    { behave as if the jcc is TAKEN (the original `cmp` still runs, so the flags are the game's) }
  GH_GATE_FALL    = 2;    { behave as if the jcc is NOT taken }
  GH_GATE_ALT     = 3;    { run the `cmp`, then jump to spec.gateAlt (a third exit that exists elsewhere in the function) }
  { register codes of gateRegs (one byte per callback argument): 0..7 = eax ecx edx ebx esp ebp esi edi }
  GH_GATE_REG_BASE = $FE; { the register the compared operand is addressed through (`cmp byte [eax+74h],5` -> eax) }
  GH_GATE_REG_NONE = $FF; { pass 0 }

  { Install results }
  GH_OK            = 0;   { installed }
  GH_E_MISMATCH    = 1;   { skipped: bytes are not what the spec expects (unknown build / unknown patch) }
  GH_E_FOREIGN     = 2;   { skipped: somebody else's hook is already there }
  GH_E_DUPLICATE   = 3;   { skipped: this name or address is already registered }
  GH_E_BADSPEC     = 4;   { skipped: malformed spec }
  GH_E_WRITE       = 5;   { skipped: could not write the patch }
  GH_E_UNREADABLE  = 6;   { skipped: the address is not readable }
  GH_E_DISABLED    = 7;   { skipped: switched off by the conflict policy (Off) }
  GH_E_FACT        = 8;   { skipped: a build-specific fact of this hook's site is not verified for this build (table `fact|` lines) }
  GH_E_FP          = 9;   { skipped: the function around the hook address differs from the table's fingerprint (another build or a foreign patch) }
  GH_E_GROUP       = 10;  { skipped: another hook of the same group (name up to the first dot) failed the build check; the whole group is off }

  { conflict policies (DESIGN.md section 5): what to do when somebody else's hook is already at the address }
  GH_POLICY_YIELD  = 0;   { skip our hook (default) }
  GH_POLICY_CHAIN  = 1;   { install ours, `original` = the foreign entry (needs `original` <> nil: a hook that never calls
                            the original cannot sit in a chain and yields instead) }
  GH_POLICY_OURS   = 2;   { install ours and evict the foreign hook, `original` = the vanilla code }
  GH_POLICY_OFF    = 3;   { never install this hook }

{$PUSH}
{$PACKRECORDS C}
type
  PSolHookSpec = ^TSolHookSpec;
  TSolHookSpec = record
    size: LongWord;          { SizeOf(TSolHookSpec) of the caller }
    name: PAnsiChar;         { unique hook name, e.g. 'CountKeypad.OnOpen' }
    owner: PAnsiChar;        { plugin id for the log/registry, e.g. 'SolEngine' }
    kind: LongWord;          { GH_KIND_* }
    addr: PtrUInt;           { PTR: slot address; CALLSITE: address of the E8; DETOUR: function entry }
    expected: PtrUInt;       { PTR: original slot value; CALLSITE: original call target }
    expBytes: PByte;         { DETOUR: the prologue bytes that must be there }
    expLen: LongWord;        { DETOUR: how many bytes are overwritten (5..32, whole instructions,
                               position-independent: they are copied into the trampoline) }
    newTarget: Pointer;      { our replacement }
    original: PPointer;      { out: what to call to reach the original behaviour
                               (PTR/CALLSITE: the old target; DETOUR: the trampoline). NIL = the replacement never calls
                               the original, so it cannot be chained over a foreign hook (policy Chain then yields) }
    { ---- appended in API v3 (2026-10-14): read only when size >= GH_SPEC_V3_SIZE ---- }
    flags: LongWord;         { GH_F_* }
    expMask: PByte;          { DETOUR + GH_F_RELOC: per-byte mask for expBytes ($FF compare, $00 wildcard); NIL = compare all }
    { ---- appended in API v4 (2026-10-14): read only when size >= GH_SPEC_V4_SIZE ---- }
    gateFn: Pointer;         { GATE: TSolGateFn }
    gateRegs: LongWord;      { GATE: three register codes, byte 0 = first argument }
    gateAlt: PtrUInt;        { GATE: target of decision GH_GATE_ALT (0 = the decision is not available) }
  end;

  { GATE callback: the values of up to three registers at the site (see gateRegs) -> a GH_GATE_* decision. cdecl, may use the heap/log/Lang. }
  TSolGateFn = function(a0, a1, a2: PtrUInt): LongInt; cdecl;

  TSolHookInstallFn = function(spec: PSolHookSpec): LongInt; cdecl;
  { copies the owner name of the hook registered at `addr` into ownerOut; 1 = found, 0 = none }
  TSolHookOwnerFn   = function(addr: PtrUInt; ownerOut: PAnsiChar; cap: LongInt): LongInt; cdecl;
  TSolHookLogFn     = procedure(who, msg: PAnsiChar); cdecl;
  TSolHookReportFn  = procedure; cdecl;
  { symbol name -> game address; 0 = unresolved (the reason is in SolHook.log) }
  TSolHookResolveFn = function(name: PAnsiChar): PtrUInt; cdecl;
  { 1 = the running exe is exactly the build the symbol table was made for }
  TSolHookBuildExactFn = function: LongInt; cdecl;
  { ---- events (v2): named, process-wide notifications; payload = two pointer-sized words whose meaning the event defines ---- }
  TSolEventProc = procedure(arg1, arg2: PtrUInt); cdecl;
  { subscribe `proc` to the event `name` (created on first use); 1 = subscribed (also when it already was), 0 = refused (table full) }
  TSolHookSubscribeFn = function(name: PAnsiChar; proc: TSolEventProc; owner: PAnsiChar): LongInt; cdecl;
  TSolHookUnsubscribeFn = function(name: PAnsiChar; proc: TSolEventProc): LongInt; cdecl;
  { event name -> id for the fast calls below; -1 = the table is full }
  TSolHookEventIdFn = function(name: PAnsiChar): LongInt; cdecl;
  { raise: every subscriber runs synchronously on the calling thread, in subscription order; registers are the caller's business }
  TSolHookRaiseFn = procedure(id: LongInt; arg1, arg2: PtrUInt); cdecl;
  { 1 = somebody listens to the event (publishers on a hot path ask before building a payload) }
  TSolHookHasSubsFn = function(id: LongInt): LongInt; cdecl;

  { how many times the replacement of the hook `name` was entered (the guard thunk counts); -1 = no such installed hook;
    bit 31 set = the hook was switched off after a fault (the low bits still count) }
  TSolHookHitsFn = function(name: PAnsiChar): LongInt; cdecl;
  TSolHookConstFn = function(name: PAnsiChar; def: LongInt): LongInt; cdecl;
  { build check (API v8): index < 0 -> the number of switched-off hook groups; index >= 0 -> copies the line
    `group|first hook|reason` of that group into buf (cap bytes, zero terminated) and returns its length }
  TSolHookBrokenFn = function(index: LongInt; buf: PAnsiChar; cap: LongInt): LongInt; cdecl;
  { API v9: change a DATA cell previously installed under this name/owner; expected must match both the registry and live cell. }
  TSolHookUpdateDataFn = function(name, owner: PAnsiChar; expected, value: PtrUInt): LongInt; cdecl;

  PSolHookApi = ^TSolHookApi;
  TSolHookApi = record
    size: LongWord;
    version: LongWord;
    Install: TSolHookInstallFn;
    Owner: TSolHookOwnerFn;
    Log: TSolHookLogFn;
    Report: TSolHookReportFn;
    { appended 2026-10-04 (symbol resolver) }
    Resolve: TSolHookResolveFn;
    BuildExact: TSolHookBuildExactFn;
    { appended 2026-10-04 (events, version 2) }
    Subscribe: TSolHookSubscribeFn;
    Unsubscribe: TSolHookUnsubscribeFn;
    EventId: TSolHookEventIdFn;
    RaiseEvent: TSolHookRaiseFn;
    HasSubscribers: TSolHookHasSubsFn;
    { appended 2026-10-14 (version 5, runtime safeguards) }
    Hits: TSolHookHitsFn;
    DumpHits: TSolHookReportFn;
    { ---- appended in API v6 ---- }
    Const_: TSolHookConstFn;
    { ---- appended in API v8 ---- }
    Broken: TSolHookBrokenFn;
    { ---- appended in API v9 ---- }
    UpdateData: TSolHookUpdateDataFn;
  end;
{$POP}

implementation

end.
