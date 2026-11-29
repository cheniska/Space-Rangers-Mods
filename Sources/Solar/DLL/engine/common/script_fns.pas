unit script_fns;
{ ============================================================================
  Native script-function registry of the engine layer -- the ONE owner of the MB_about_Scripts
  bootstrap site (a second installer on the same 7-byte site would be a double hook).

  The engine builds the script namespace in MB_about_Scripts and, right after TVarArrayEC_Init,
  this module's hook runs every registered REGISTRAR: a function that receives the registry and calls
  RegisterScriptFn for each of its script functions. Entities add their registrar at Initialize
  (the hook fires later, during Game_InitScripts).

  The engine's native calling convention (argArray@EAX, argCount@EDX, ctx@ECX, result@EAX) IS FPC's
  `register` parameter order, so any function of TScriptFnHandler's shape can be registered with one
  call, no ABI wrapper needed. All native script functions of the Gal* system are registered here.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

type
  TScriptFnHandler = function(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
  { returns how many functions it registered }
  TRegistrarFn = function(registry: Pointer): LongInt; cdecl;

{ add a registrar; safe to call before Initialize (static storage), ignored when the hook is already gone }
procedure ScriptFns_AddRegistrar(fn: TRegistrarFn);
{$IFDEF GE_TESTHOOKS}
function ScriptFns_RegistrarCount: LongInt;
{$ENDIF}

{ install the MB_about_Scripts hook (SolHook DETOUR) }
function ScriptFns_Install: Boolean;

{ register `handler` under `name` into `registry`; callable from RScript exactly like a stock builtin }
procedure RegisterScriptFn(registry: Pointer; const name: WideString; handler: TScriptFnHandler);

{ script-value helpers (the engine's own TVarEC accessors) }
function SvGet(v: Pointer): LongInt;
procedure SvSet(dst: Pointer; val: LongInt);
procedure SvSetStr(dst: Pointer; const val: WideString);
{ sv_get_flt: the argument as an index OR an object pointer (script "sector"/"star" values) }
function SvGetFlt(v: Pointer): LongInt;
{ sv_set_int: the return value as an object handle }
procedure SvSetInt(dst: Pointer; val: LongInt);
{ sv_get_str: evaluate the argument into a fresh WideString (the caller clears it with WStrClr) }
procedure SvGetStr(v, outp: Pointer);
{$IFDEF GE_TESTHOOKS}
type TScriptValueTestState = record GetInt,SetInt,GetStr,SetStr: PtrUInt; end;
{ Integration image has no initialized game RTS. Test accessors model its
  documented type-preserving assignments, while exercising production handlers. }
procedure SvTestAccessors(var state: TScriptValueTestState;
  getInt,setInt,getStr,setStr: Pointer);
procedure SvTestRestore(const state: TScriptValueTestState);
{$ENDIF}

implementation

uses Windows, gh_types, gh_client, sol_engine;

const
  MAX_REGISTRARS = 32;

type
  TFnVarGetStr2 = function(v: Pointer): LongInt; register;           { sv_get: plain int arg }
  TFnVarSetRef2 = procedure(dst: Pointer; val: LongInt); register;   { sv_set }
  TFnSetH       = procedure(a, b: Pointer); register;
  TFnVarGetLib2 = procedure(v, outp: Pointer); register;      { sv_get_str }

var
  gRegistrars: array[0..MAX_REGISTRARS - 1] of TRegistrarFn;
  gNReg: LongInt = 0;
  gOrigMb: Pointer = nil;           { SolHook trampoline: the displaced `mov cl,5; mov edx,imm32` + jump back }
  gFnVarGetStr: PtrUInt = 0;
  gFnVarGetFloat: PtrUInt = 0;
  gFnVarSetInt: PtrUInt = 0;
  gFnVarGetLib: PtrUInt = 0;
  gFnVarSetRef: PtrUInt = 0;
  gFnVarSetStr: PtrUInt = 0;
  gFnVarArrayAdd: PtrUInt = 0;
  gFnSetExternFun: PtrUInt = 0;
  gRegistryEvent: LongInt = -1;

procedure ScriptFns_AddRegistrar(fn: TRegistrarFn);
var i: LongInt;
begin
  if not Assigned(fn) then Exit;
  for i := 0 to gNReg - 1 do
    if gRegistrars[i] = fn then Exit;
  if gNReg >= MAX_REGISTRARS then
  begin
    GeLog('script_fns: registrar table is full');
    Exit;
  end;
  gRegistrars[gNReg] := fn;
  Inc(gNReg);
end;

{$IFDEF GE_TESTHOOKS}
function ScriptFns_RegistrarCount: LongInt;
begin
  Result := gNReg;
end;
{$ENDIF}

function SvGet(v: Pointer): LongInt;
begin
  Result := TFnVarGetStr2(Pointer(gFnVarGetStr))(v);
end;

procedure SvSet(dst: Pointer; val: LongInt);
begin
  TFnVarSetRef2(Pointer(gFnVarSetRef))(dst, val);
end;

procedure SvSetStr(dst: Pointer; const val: WideString);
begin
  if gFnVarSetStr = 0 then gFnVarSetStr := GeSym('F_VarSetStr');
  if gFnVarSetStr <> 0 then TFnSetH(Pointer(gFnVarSetStr))(dst, Pointer(val));
end;

function SvGetFlt(v: Pointer): LongInt;
begin
  Result := TFnVarGetStr2(Pointer(gFnVarGetFloat))(v);
end;

procedure SvSetInt(dst: Pointer; val: LongInt);
begin
  TFnVarSetRef2(Pointer(gFnVarSetInt))(dst, val);
end;

procedure SvGetStr(v, outp: Pointer);
begin
  TFnVarGetLib2(Pointer(gFnVarGetLib))(v, outp);
end;

{$IFDEF GE_TESTHOOKS}
procedure SvTestAccessors(var state: TScriptValueTestState;
  getInt,setInt,getStr,setStr: Pointer);
begin
  state.GetInt:=gFnVarGetStr; state.SetInt:=gFnVarSetRef;
  state.GetStr:=gFnVarGetLib; state.SetStr:=gFnVarSetStr;
  gFnVarGetStr:=PtrUInt(getInt); gFnVarSetRef:=PtrUInt(setInt);
  gFnVarGetLib:=PtrUInt(getStr); gFnVarSetStr:=PtrUInt(setStr);
end;
procedure SvTestRestore(const state: TScriptValueTestState);
begin
  gFnVarGetStr:=state.GetInt; gFnVarSetRef:=state.SetInt;
  gFnVarGetLib:=state.GetStr; gFnVarSetStr:=state.SetStr;
end;
{$ENDIF}

function ScriptFnAddRaw(registry, name: Pointer): Pointer; cdecl; assembler;
asm
  push ebx
  mov  eax, registry
  mov  edx, name
  mov  cl, 5
  mov  ebx, dword ptr [gFnVarArrayAdd]
  call ebx
  pop  ebx
end;

procedure RegisterScriptFn(registry: Pointer; const name: WideString; handler: TScriptFnHandler);
begin
  { Pointer(handler), NOT @handler: in objfpc mode @procvar is the address of the parameter's own
    stack slot, which registered every function onto a dead stack cell (first call jumped into the
    stack, 2026-09-25). }
  TFnSetH(Pointer(gFnSetExternFun))(ScriptFnAddRaw(registry, Pointer(name)), Pointer(handler));
  SolEventRaiseIfAny(Api, gRegistryEvent, PtrUInt(registry), 0);
end;

procedure DispatchRegistrars(registry: Pointer); cdecl;
var i, n, total: LongInt; s: ShortString;
begin
  total := 0;
  for i := 0 to gNReg - 1 do
  begin
    n := gRegistrars[i](registry);
    Inc(total, n);
  end;
  Str(total, s);
  GeLog('script functions registered: ' + AnsiString(s));
  SolEventRaiseIfAny(Api, gRegistryEvent, PtrUInt(registry), 0);
end;

{ mid-function hook @MB_about_Scripts right after TVarArrayEC_Init: registry = EDI.
  BUILD-SPECIFIC FACT (2026-10-06, O+): the registry object is held in EDI (mov edi,eax at the top, `mov eax,edi` before
  every use); before that build it was the frame slot [ebp-4]. The pattern below pins `mov cl,5` (the first displaced
  instruction); the register is vouched for by the symbol (the instruction before the site is `call TVarArrayEC_Init`
  preceded by `mov eax,edi`).
  The displaced instructions run in the trampoline SolHook built (mov cl,5; mov edx,imm32). }
procedure MbScriptsHook; assembler; nostackframe;
asm
  pushad
  pushfd
  mov  eax, edi
  push eax
  call DispatchRegistrars
  add  esp, 4
  popfd
  popad
  jmp  dword ptr [gOrigMb]
end;

function ScriptFns_Install: Boolean;
const
  SitePattern = 'B1 05 BA ?? ?? ?? ??';   { mov cl,5 ; mov edx,imm32 (the address of the first function name) }
var site: PtrUInt;
begin
  Result := False;
  gFnVarGetStr := GeSym('F_VarGetStr');
  gRegistryEvent := SolEventId(Api, EV_SCRIPT_REGISTRY_CHANGED);
  gFnVarGetFloat := GeSym('F_VarGetFloat');
  gFnVarSetInt := GeSym('F_VarSetInt');
  gFnVarGetLib := GeSym('F_VarGetLibraryFun');
  gFnVarSetRef := GeSym('F_VarGetRef');
  gFnVarArrayAdd := GeSym('F_TVarArrayAdd');
  gFnSetExternFun := GeSym('F_TVarSetExternFun');
  site := GeSym('SITE_MB_SCRIPTS_ADDR');
  if (gFnVarGetStr = 0) or (gFnVarGetFloat = 0) or (gFnVarSetInt = 0) or (gFnVarGetLib = 0) or (gFnVarSetRef = 0) or (gFnVarArrayAdd = 0)
     or (gFnSetExternFun = 0) or (site = 0) then
  begin GeLog('script_fns: symbols missing -> no native script functions'); Exit; end;
  Result := SolHookSiteAuto(Api, 'ScriptFns.MB_about_Scripts', GE_OWNER, site, SitePattern,
                            @MbScriptsHook, @gOrigMb) = GH_OK;
end;

end.
