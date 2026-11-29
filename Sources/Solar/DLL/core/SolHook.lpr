library SolHook;
{ ============================================================================
  SolHook -- hook engine of the Gal* system (DLL\core\DESIGN.md).
  A Xeno plugin: log, registry, three patch primitives, foreign-hook detection, public API.
  No game logic and no game addresses in here.

  Consumers (SolEngine, UI, diagnostics) call SolHook_EnsureInit(host) first thing in their own
  Initialize -- the loader's Initialize order between plugins of one mod is by file name, so
  SolHook cannot be assumed to have run (DESIGN.md section 10a). Use gh_client.pas.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

uses Windows, xeno_api, gh_types, gh_core;

function XenoPlugin_Query(info: PXenoPluginInfoV1): DWORD; stdcall;
begin
  if (info = nil) or (info^.size < INFO_BASE_SIZE) then Exit(0);
  XenoFillInfo(info, 'SolHook', '0.1', 'Gal* hook engine: patcher, registry, API', 0);
  Result := 1;
end;

function XenoPlugin_Initialize(host: PXenoPluginHostV1): LongWord; stdcall;
begin
  Result := LongWord(GhEnsureInit(host));
end;

function SolHook_EnsureInit(host: PXenoPluginHostV1): LongInt; cdecl;
begin
  Result := GhEnsureInit(host);
end;

function SolHook_GetApi: PSolHookApi; cdecl;
begin
  Result := GhGetApi;
end;

exports
  XenoPlugin_Query      name 'XenoPlugin_Query',
  XenoPlugin_Initialize name 'XenoPlugin_Initialize',
  SolHook_EnsureInit    name 'SolHook_EnsureInit',
  SolHook_GetApi        name 'SolHook_GetApi';

begin
  { a bare LoadLibrary installs nothing }
end.
