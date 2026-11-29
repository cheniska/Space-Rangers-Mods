unit gh_client;
{ Client side of SolHook for plugin authors (ours and third-party).
  Call SolHookConnect(host) from your XenoPlugin_Initialize; it loads SolHook from the same folder
  (the loader has already loaded it -- same module instance), runs its idempotent init and returns
  the API, or nil when SolHook is missing / too old: then install NOTHING (fail-closed). }

{$mode objfpc}{$H+}
{$A8}

interface

uses Windows, xeno_api, gh_types;

function SolHookConnect(host: PXenoPluginHostV1): PSolHookApi;

{ events (API v2): False on a SolHook that predates them }
function SolHookHasEvents(api: PSolHookApi): Boolean;
function SolEventSubscribe(api: PSolHookApi; const name, owner: AnsiString; proc: TSolEventProc): Boolean;
function SolEventId(api: PSolHookApi; const name: AnsiString): LongInt;   { -1 = no events / table full }
procedure SolEventRaise(api: PSolHookApi; id: LongInt; arg1, arg2: PtrUInt);
{ raise only when somebody listens (cheap on a hot path) }
procedure SolEventRaiseIfAny(api: PSolHookApi; id: LongInt; arg1, arg2: PtrUInt);

{ small helper for filling a spec; returns GH_* }
function SolHookPtr(api: PSolHookApi; const name, owner: AnsiString; slot, expected: PtrUInt;
  newTarget: Pointer; original: PPointer): LongInt;
function SolHookCallSite(api: PSolHookApi; const name, owner: AnsiString; site, expectedTarget: PtrUInt;
  newTarget: Pointer; original: PPointer): LongInt;
{ API v7: re-aim a DATA cell (a dword holding the address of a table): `cell` = the address of the dword, `expected` = the table it points at now,
  `value` = the new table. No code is generated; refused (GH_E_BADSPEC) by an SolHook older than v7. }
function SolHookHasData(api: PSolHookApi): Boolean;
function SolHookDataPtr(api: PSolHookApi; const name, owner: AnsiString; cell, expected: PtrUInt; value: Pointer): LongInt;
{ API v9: change a data cell already registered through SolHookDataPtr. }
function SolHookUpdateDataPtr(api: PSolHookApi; const name, owner: AnsiString; expected, value: PtrUInt): LongInt;
function SolHookDetour(api: PSolHookApi; const name, owner: AnsiString; entry: PtrUInt;
  expBytes: PByte; expLen: LongWord; newTarget: Pointer; original: PPointer): LongInt;

{ API v3: a detour that does NOT depend on the shape of the original code. SolHook reads the displaced instructions from the
  live image, relocates relative branches/calls into the trampoline and jumps back, so `original` is a callable copy of the
  vanilla code from the hook address on. `pattern` is an OPTIONAL sanity check, hex bytes with ?? wildcards
  ('80 78 74 05 ??'), never a copy of a particular compiler's prologue -- leave it '' for a function entry whose symbol
  the table already verified. Refused (GH_E_BADSPEC) by a SolHook older than v3.
  SolHookEntryAuto: addr is a function entry (an E9/FF25 there is a foreign hook, the conflict policy applies);
  SolHookSiteAuto: addr is any instruction boundary inside a function. }
function SolHookHasReloc(api: PSolHookApi): Boolean;
function SolHookEntryAuto(api: PSolHookApi; const name, owner: AnsiString; entry: PtrUInt; const pattern: AnsiString;
  newTarget: Pointer; original: PPointer): LongInt;
function SolHookSiteAuto(api: PSolHookApi; const name, owner: AnsiString; site: PtrUInt; const pattern: AnsiString;
  newTarget: Pointer; original: PPointer): LongInt;

{ API v4: a GATE over a `[cmp/test ...] ; jcc` pair (the site is the first instruction of the pair). Nothing about the compiler's register
  allocation is baked into the hook: `regs` names up to three registers whose values the callback receives -- 'base' = the register the compared
  operand is addressed through (read from the instruction), or eax..edi, or '-' = 0 -- and the callback answers with a GH_GATE_* decision
  (vanilla / taken / fall / alt). `alt` is the address of a third exit (0 = none). `pattern` is the optional masked sanity check of the pair.
  Refused (GH_E_BADSPEC) by a SolHook older than v4. }
function SolHookHasGate(api: PSolHookApi): Boolean;
{ API v5: how often the replacement of the hook `name` was entered (-1 = no such installed hook; bit 31 = the hook was switched off after a fault).
  0 when SolHook is older. }
function SolHookHits(api: PSolHookApi; const name: AnsiString): LongInt;
{ build-specific constant of the symbol table of the running build (`const|name|value`); def if absent / old core }
function SolHookConst(api: PSolHookApi; const name: AnsiString; def: LongInt): LongInt;
{ API v8 (build check): number of hook groups SolHook switched off because a function/fact under them does not match the table of this
  build (0 for an older SolHook); SolHookBrokenAt returns the line `group|first hook|reason` of group i }
function SolHookBrokenCount(api: PSolHookApi): LongInt;
function SolHookBrokenAt(api: PSolHookApi; i: LongInt): AnsiString;
function SolHookGate(api: PSolHookApi; const name, owner: AnsiString; site: PtrUInt; const pattern: AnsiString;
  decide: TSolGateFn; const regs: AnsiString; alt: PtrUInt): LongInt;

implementation

type
  TEnsureFn = function(host: PXenoPluginHostV1): LongInt; cdecl;
  TGetApiFn = function: PSolHookApi; cdecl;

function SolHookConnect(host: PXenoPluginHostV1): PSolHookApi;
var path: UnicodeString; h: HMODULE; ens: TEnsureFn; ga: TGetApiFn;
begin
  Result := nil;
  if (host = nil) or (host^.pluginRoot = nil) then Exit;
  path := UnicodeString(host^.pluginRoot);
  if (path <> '') and (path[Length(path)] <> '\') then path := path + '\';
  path := path + 'SolHook.XenoPlugin.dll';
  h := LoadLibraryW(PWideChar(path));
  if h = 0 then Exit;
  ens := TEnsureFn(GetProcAddress(h, 'SolHook_EnsureInit'));
  ga := TGetApiFn(GetProcAddress(h, 'SolHook_GetApi'));
  if (not Assigned(ens)) or (not Assigned(ga)) then Exit;
  if ens(host) <> 0 then Exit;
  Result := ga();
  { a client accepts a v1 API too: the events are optional (SolHookHasEvents) }
  if (Result <> nil) and ((Result^.size < GH_API_V1_SIZE) or (Result^.version < 1)) then
    Result := nil;
end;

function SolHookHasEvents(api: PSolHookApi): Boolean;
begin
  Result := (api <> nil) and (api^.version >= 2) and
    (api^.size >= PtrUInt(@PSolHookApi(nil)^.HasSubscribers) + SizeOf(Pointer));
end;

function SolEventSubscribe(api: PSolHookApi; const name, owner: AnsiString; proc: TSolEventProc): Boolean;
begin
  Result := SolHookHasEvents(api) and (api^.Subscribe(PAnsiChar(name), proc, PAnsiChar(owner)) = 1);
end;

function SolEventId(api: PSolHookApi; const name: AnsiString): LongInt;
begin
  if SolHookHasEvents(api) then Result := api^.EventId(PAnsiChar(name)) else Result := -1;
end;

procedure SolEventRaise(api: PSolHookApi; id: LongInt; arg1, arg2: PtrUInt);
begin
  if (id >= 0) and SolHookHasEvents(api) then api^.RaiseEvent(id, arg1, arg2);
end;

procedure SolEventRaiseIfAny(api: PSolHookApi; id: LongInt; arg1, arg2: PtrUInt);
begin
  if (id >= 0) and SolHookHasEvents(api) and (api^.HasSubscribers(id) <> 0) then api^.RaiseEvent(id, arg1, arg2);
end;

function Run(api: PSolHookApi; var s: TSolHookSpec; const name, owner: AnsiString): LongInt;
begin
  s.size := SizeOf(TSolHookSpec);
  s.name := PAnsiChar(name);
  s.owner := PAnsiChar(owner);
  if api = nil then Exit(GH_E_BADSPEC);
  Result := api^.Install(@s);
end;

function SolHookPtr(api: PSolHookApi; const name, owner: AnsiString; slot, expected: PtrUInt;
  newTarget: Pointer; original: PPointer): LongInt;
var s: TSolHookSpec;
begin
  FillChar(s, SizeOf(s), 0);
  s.kind := GH_KIND_PTR; s.addr := slot; s.expected := expected;
  s.newTarget := newTarget; s.original := original;
  Result := Run(api, s, name, owner);
end;

function SolHookCallSite(api: PSolHookApi; const name, owner: AnsiString; site, expectedTarget: PtrUInt;
  newTarget: Pointer; original: PPointer): LongInt;
var s: TSolHookSpec;
begin
  FillChar(s, SizeOf(s), 0);
  s.kind := GH_KIND_CALLSITE; s.addr := site; s.expected := expectedTarget;
  s.newTarget := newTarget; s.original := original;
  Result := Run(api, s, name, owner);
end;

function SolHookHasData(api: PSolHookApi): Boolean;
begin
  Result := (api <> nil) and (api^.version >= 7);
end;

function SolHookDataPtr(api: PSolHookApi; const name, owner: AnsiString; cell, expected: PtrUInt; value: Pointer): LongInt;
var s: TSolHookSpec;
begin
  if not SolHookHasData(api) then Exit(GH_E_BADSPEC);
  FillChar(s, SizeOf(s), 0);
  s.kind := GH_KIND_PTR; s.addr := cell; s.expected := expected;
  s.newTarget := value; s.flags := GH_F_DATA;
  Result := Run(api, s, name, owner);
end;

function SolHookUpdateDataPtr(api: PSolHookApi; const name, owner: AnsiString; expected, value: PtrUInt): LongInt;
begin
  if (api = nil) or (api^.version < 9) or
     (api^.size < PtrUInt(@PSolHookApi(nil)^.UpdateData) + SizeOf(Pointer)) or
     not Assigned(api^.UpdateData) then Exit(GH_E_BADSPEC);
  Result := api^.UpdateData(PAnsiChar(name), PAnsiChar(owner), expected, value);
end;

function SolHookDetour(api: PSolHookApi; const name, owner: AnsiString; entry: PtrUInt;
  expBytes: PByte; expLen: LongWord; newTarget: Pointer; original: PPointer): LongInt;
var s: TSolHookSpec;
begin
  FillChar(s, SizeOf(s), 0);
  s.kind := GH_KIND_DETOUR; s.addr := entry; s.expBytes := expBytes; s.expLen := expLen;
  s.newTarget := newTarget; s.original := original;
  Result := Run(api, s, name, owner);
end;

function SolHookHasReloc(api: PSolHookApi): Boolean;
begin
  Result := (api <> nil) and (api^.version >= 3);
end;

{ "80 78 74 05 ??" -> bytes + mask; False on a malformed pattern }
function ParsePattern(const pat: AnsiString; var bytes, mask: array of Byte; out n: LongWord): Boolean;
var i, hi: Integer; c: AnsiChar; v: Integer; cur: Integer; wild: Boolean; have: Integer;

  function HexVal(ch: AnsiChar): Integer;
  begin
    case ch of
      '0'..'9': Result := Ord(ch) - 48;
      'A'..'F': Result := Ord(ch) - 55;
      'a'..'f': Result := Ord(ch) - 87;
    else Result := -1;
    end;
  end;

begin
  Result := False; n := 0; i := 1; hi := Length(pat);
  while i <= hi do
  begin
    while (i <= hi) and (pat[i] = ' ') do Inc(i);
    if i > hi then Break;
    if n > High(bytes) then Exit;
    c := pat[i];
    if c = '?' then
    begin
      bytes[n] := 0; mask[n] := 0; Inc(n);
      while (i <= hi) and (pat[i] = '?') do Inc(i);
    end
    else
    begin
      cur := HexVal(c);
      if (cur < 0) or (i + 1 > hi) then Exit;
      v := HexVal(pat[i + 1]);
      if v < 0 then Exit;
      bytes[n] := Byte(cur * 16 + v); mask[n] := $FF; Inc(n);
      Inc(i, 2);
    end;
    if (i <= hi) and (pat[i] <> ' ') then Exit;
  end;
  Result := True;
end;

function AutoDetour(api: PSolHookApi; const name, owner: AnsiString; addr: PtrUInt; const pattern: AnsiString;
  newTarget: Pointer; original: PPointer; flags: LongWord): LongInt;
var s: TSolHookSpec; bytes, mask: array[0..31] of Byte; n: LongWord;
begin
  FillChar(s, SizeOf(s), 0);
  if not SolHookHasReloc(api) then Exit(GH_E_BADSPEC);
  n := 0;
  if pattern <> '' then
  begin
    if not ParsePattern(pattern, bytes, mask, n) then Exit(GH_E_BADSPEC);
    s.expBytes := @bytes[0]; s.expMask := @mask[0]; s.expLen := n;
  end;
  s.kind := GH_KIND_DETOUR; s.addr := addr; s.flags := flags;
  s.newTarget := newTarget; s.original := original;
  Result := Run(api, s, name, owner);
end;

function SolHookHasGate(api: PSolHookApi): Boolean;
begin
  Result := (api <> nil) and (api^.version >= 4);
end;

function SolHookHits(api: PSolHookApi; const name: AnsiString): LongInt;
begin
  Result := 0;
  if (api <> nil) and (api^.version >= 5) and (api^.size >= PtrUInt(@PSolHookApi(nil)^.DumpHits) + SizeOf(Pointer)) and Assigned(api^.Hits) then
    Result := api^.Hits(PAnsiChar(name));
end;

function SolHookBrokenCount(api: PSolHookApi): LongInt;
begin
  Result := 0;
  if (api <> nil) and (api^.version >= 8) and (api^.size >= PtrUInt(@PSolHookApi(nil)^.Broken) + SizeOf(Pointer)) and Assigned(api^.Broken) then
    Result := api^.Broken(-1, nil, 0);
end;

function SolHookBrokenAt(api: PSolHookApi; i: LongInt): AnsiString;
var buf: array[0..399] of AnsiChar; n: LongInt;
begin
  Result := '';
  if (api <> nil) and (api^.version >= 8) and (api^.size >= PtrUInt(@PSolHookApi(nil)^.Broken) + SizeOf(Pointer)) and Assigned(api^.Broken) then
  begin
    n := api^.Broken(i, @buf[0], SizeOf(buf));
    if n > 0 then SetString(Result, PAnsiChar(@buf[0]), n);
  end;
end;

function SolHookConst(api: PSolHookApi; const name: AnsiString; def: LongInt): LongInt;
begin
  Result := def;
  if (api <> nil) and (api^.version >= 6) and (api^.size >= PtrUInt(@PSolHookApi(nil)^.Const_) + SizeOf(Pointer)) and Assigned(api^.Const_) then
    Result := api^.Const_(PAnsiChar(name), def);
end;

function RegCode(const s: AnsiString): LongInt;
begin
  if s = 'eax' then Result := 0 else if s = 'ecx' then Result := 1 else if s = 'edx' then Result := 2
  else if s = 'ebx' then Result := 3 else if s = 'ebp' then Result := 5 else if s = 'esi' then Result := 6
  else if s = 'edi' then Result := 7 else if s = 'base' then Result := GH_GATE_REG_BASE
  else if s = '-' then Result := GH_GATE_REG_NONE else Result := -1;
end;

function SolHookGate(api: PSolHookApi; const name, owner: AnsiString; site: PtrUInt; const pattern: AnsiString;
  decide: TSolGateFn; const regs: AnsiString; alt: PtrUInt): LongInt;
var s: TSolHookSpec; bytes, mask: array[0..31] of Byte; n: LongWord; i, k, st, c: LongInt; tok: AnsiString; packed_: LongWord;
begin
  FillChar(s, SizeOf(s), 0);
  if (not SolHookHasGate(api)) or (not Assigned(decide)) then Exit(GH_E_BADSPEC);
  { the register list: 'base ebx -' (up to three names; missing ones = '-') }
  packed_ := LongWord(GH_GATE_REG_NONE) or (LongWord(GH_GATE_REG_NONE) shl 8) or (LongWord(GH_GATE_REG_NONE) shl 16);
  k := 0; st := 1;
  for i := 1 to Length(regs) + 1 do
    if (i > Length(regs)) or (regs[i] = ' ') then
    begin
      if i > st then
      begin
        tok := Copy(regs, st, i - st);
        c := RegCode(tok);
        if (c < 0) or (k > 2) then Exit(GH_E_BADSPEC);
        packed_ := (packed_ and not (LongWord($FF) shl (8 * k))) or (LongWord(c) shl (8 * k));
        Inc(k);
      end;
      st := i + 1;
    end;
  n := 0;
  if pattern <> '' then
  begin
    if not ParsePattern(pattern, bytes, mask, n) then Exit(GH_E_BADSPEC);
    s.expBytes := @bytes[0]; s.expMask := @mask[0]; s.expLen := n;
  end;
  s.kind := GH_KIND_GATE; s.addr := site; s.flags := GH_F_RELOC;
  s.newTarget := Pointer(decide);            { SolHook requires a target; the gate callback is the replacement }
  s.gateFn := Pointer(decide); s.gateRegs := packed_; s.gateAlt := alt;
  Result := Run(api, s, name, owner);
end;

function SolHookEntryAuto(api: PSolHookApi; const name, owner: AnsiString; entry: PtrUInt; const pattern: AnsiString;
  newTarget: Pointer; original: PPointer): LongInt;
begin
  Result := AutoDetour(api, name, owner, entry, pattern, newTarget, original, GH_F_RELOC or GH_F_ENTRY);
end;

function SolHookSiteAuto(api: PSolHookApi; const name, owner: AnsiString; site: PtrUInt; const pattern: AnsiString;
  newTarget: Pointer; original: PPointer): LongInt;
begin
  Result := AutoDetour(api, name, owner, site, pattern, newTarget, original, GH_F_RELOC);
end;

end.
