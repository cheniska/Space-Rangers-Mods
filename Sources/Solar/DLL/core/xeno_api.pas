unit xeno_api;
{ Pascal translation of xeno_plugin_api.h (Xeno Host API V1) -- the ONE copy for all Gal* plugins.
  Layout verified against the copies in GalaxyGen.lpr / NextDayEngine.lpr (same struct, same ABI). }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses Windows;

const
  XENO_NATIVE_HOST_API_V1 = 1;
  HOST_BASE_SIZE          = 32;    { offsetof(XenoPluginHostV1, configGetBool) }
  INFO_BASE_SIZE          = 520;   { offsetof(XenoPluginInfoV1, exclusiveCapabilities) }
  XENO_PLUGIN_CAP_GALAXY_GENERATOR = QWord(1);   { bit 0, defined by Xeno }
  XENO_PLUGIN_CAP_NEXT_DAY          = QWord(2);   { bit 1, shared arbitration for NextDay owners }

{$PUSH}
{$PACKRECORDS C}
type
  XenoHostLogFn = procedure(pluginId, msg: PWideChar); stdcall;

  PXenoPluginHostV1 = ^XenoPluginHostV1;
  XenoPluginHostV1 = record
    size: LongWord;
    apiVersion: LongWord;
    gameModule: HMODULE;
    gameRoot: PWideChar;
    executablePath: PWideChar;
    pluginRoot: PWideChar;
    configPath: PWideChar;
    log: XenoHostLogFn;
    configGetBool: Pointer;
    configGetInt: Pointer;
    configGetString: Pointer;
  end;

  PXenoPluginInfoV1 = ^XenoPluginInfoV1;
  XenoPluginInfoV1 = record
    size: LongWord;
    requiredHostApi: LongWord;
    id: array[0..63] of WideChar;
    version: array[0..31] of WideChar;
    description: array[0..159] of WideChar;
    exclusiveCapabilities: QWord;
  end;
{$POP}

{ fills id/version/description of an info struct (no managed allocations) }
procedure XenoFillInfo(info: PXenoPluginInfoV1; const id, version, description: UnicodeString;
  caps: QWord);

{ the host struct is valid for V1 use }
function XenoHostOk(host: PXenoPluginHostV1): Boolean;

implementation

procedure WCopy(dst: PWideChar; cap: Integer; const src: UnicodeString);
var i, n: Integer;
begin
  if cap <= 0 then Exit;
  n := Length(src);
  if n > cap - 1 then n := cap - 1;
  for i := 1 to n do dst[i - 1] := src[i];
  dst[n] := #0;
end;

procedure XenoFillInfo(info: PXenoPluginInfoV1; const id, version, description: UnicodeString;
  caps: QWord);
begin
  info^.requiredHostApi := XENO_NATIVE_HOST_API_V1;
  WCopy(@info^.id[0], 64, id);
  WCopy(@info^.version[0], 32, version);
  WCopy(@info^.description[0], 160, description);
  if info^.size >= SizeOf(XenoPluginInfoV1) then info^.exclusiveCapabilities := caps;
end;

function XenoHostOk(host: PXenoPluginHostV1): Boolean;
begin
  Result := (host <> nil) and (host^.apiVersion >= XENO_NATIVE_HOST_API_V1)
        and (host^.size >= HOST_BASE_SIZE) and (host^.gameModule <> 0);
end;

end.
