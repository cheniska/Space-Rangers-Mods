unit texture_lock_guard;
{ A failed IDirect3DTexture9.LockRect must never publish its undefined output
  as TGraphBufGR.Pixels/PitchBytes.  DLLSettings.BugFix.TextureLock enables
  a checked replacement of TGraphBufGR.LockTexture.  On failure the buffer
  moves to process-heap storage, which the game's FreeEC can free normally. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function TextureLockGuard_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function TextureLockGuard_SelfTest: LongInt;
{$ENDIF}

implementation

uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang, lang_reload;

const
  { TGraphBufGR, source/graphics/GR_GraphBuf.pas; verified in the current build. }
  GB_WIDTH = $04;
  GB_HEIGHT = $08;
  GB_PITCH = $0C;
  GB_PIXELS = $10;
  GB_STORAGE = $14;
  GB_BYTES_PER_PIXEL = $1C;
  GB_TEXTURE_STORAGE = $21;
  GB_TEXTURE = $24;
  GB_LOCKED = $28;
  GB_LOCKED_READONLY = $29;
  D3DLOCK_READONLY = $10;
  MAX_BUFFER_BYTES = 256 * 1024 * 1024;

type
  TLockRect = record
    Pitch: LongInt;
    Bits: Pointer;
  end;
  TLockRectFn = function(tex: Pointer; level: Cardinal; out rect: TLockRect;
    area: Pointer; flags: Cardinal): LongInt; stdcall;
  TUnlockRectFn = function(tex: Pointer; level: Cardinal): LongInt; stdcall;
  TReleaseFn = function(tex: Pointer): Cardinal; stdcall;
  TOriginal = procedure(buf: Pointer; readOnly: Boolean); register;

var
  gOriginal: Pointer = nil;
  gConfigRoot: Pointer = nil;
  gEnabled: Boolean = False;
  gFailureLogs: LongInt = 0;

function FieldPtr(buf: Pointer; offset: PtrUInt): PPointer; inline;
begin Result := PPointer(PtrUInt(buf) + offset); end;
function FieldByte(buf: Pointer; offset: PtrUInt): PByte; inline;
begin Result := PByte(PtrUInt(buf) + offset); end;
function FieldLong(buf: Pointer; offset: PtrUInt): PLongInt; inline;
begin Result := PLongInt(PtrUInt(buf) + offset); end;

function MethodAt(tex: Pointer; offset: PtrUInt): Pointer; inline;
begin Result := PPointer(PtrUInt(PPointer(tex)^) + offset)^; end;

function Enabled: Boolean;
var root: Pointer;
begin
  root := LangRoot;
  if root <> gConfigRoot then
  begin
    gConfigRoot := root;
    gEnabled := (root <> nil) and (LangGetInt('DLLSettings.BugFix.TextureLock', 0) <> 0);
  end;
  Result := gEnabled;
end;

procedure RefreshConfig;
begin
  gConfigRoot := nil;
  gEnabled := False;
end;

procedure UnlockCurrent(buf: Pointer);
var tex: Pointer;
begin
  if FieldByte(buf, GB_LOCKED)^ = 0 then Exit;
  FieldByte(buf, GB_LOCKED)^ := 0;
  FieldByte(buf, GB_LOCKED_READONLY)^ := 0;
  if FieldByte(buf, GB_TEXTURE_STORAGE)^ = 0 then Exit;
  tex := FieldPtr(buf, GB_TEXTURE)^;
  if tex = nil then Exit;
  FieldPtr(buf, GB_PIXELS)^ := nil;
  TUnlockRectFn(MethodAt(tex, $50))(tex, 0);
end;

procedure SwitchToMemory(buf, tex: Pointer; hr: LongInt);
var width, height, bpp: LongInt; pitch, size: Int64; mem: Pointer;
begin
  width := FieldLong(buf, GB_WIDTH)^;
  height := FieldLong(buf, GB_HEIGHT)^;
  bpp := FieldLong(buf, GB_BYTES_PER_PIXEL)^;
  pitch := Int64(width) * bpp;
  size := pitch * height;
  if (width <= 0) or (height <= 0) or (width > 16384) or (height > 16384)
     or not (bpp in [2, 3, 4]) or (pitch <= 0) or (size <= 0)
     or (size > MAX_BUFFER_BYTES) then
    raise Exception.CreateFmt('TextureLockGuard: LockRect failed (%d); invalid buffer geometry', [hr]);
  mem := HeapAlloc(GetProcessHeap, HEAP_ZERO_MEMORY, SIZE_T(size));
  if mem = nil then
    raise Exception.CreateFmt('TextureLockGuard: LockRect failed (%d); software allocation failed', [hr]);
  { LockRect failed, so UnlockRect must not be called.  Release the owned COM
    reference and let TGraphBufGR.GetTexture recreate it on the next present. }
  TReleaseFn(MethodAt(tex, $08))(tex);
  FieldPtr(buf, GB_TEXTURE)^ := nil;
  FieldPtr(buf, GB_PIXELS)^ := mem;
  FieldLong(buf, GB_PITCH)^ := LongInt(pitch);
  FieldLong(buf, GB_STORAGE)^ := 0;
  FieldByte(buf, GB_TEXTURE_STORAGE)^ := 0;
  FieldByte(buf, GB_LOCKED)^ := 0;
  FieldByte(buf, GB_LOCKED_READONLY)^ := 0;
  if gFailureLogs < 16 then
  begin
    Inc(gFailureLogs);
    GeLogNum('TextureLockGuard', 'LOCK_FALLBACK', hr, LongInt(size));
  end;
end;

procedure CheckedLock(buf: Pointer; readOnly: Boolean);
var tex: Pointer; locked: TLockRect; hr, flags: LongInt; width, bpp: LongInt;
begin
  if (FieldByte(buf, GB_LOCKED_READONLY)^ <> 0) and not readOnly then
    UnlockCurrent(buf);
  if FieldByte(buf, GB_LOCKED)^ <> 0 then Exit;
  if FieldByte(buf, GB_TEXTURE_STORAGE)^ = 0 then Exit;
  tex := FieldPtr(buf, GB_TEXTURE)^;
  if tex = nil then Exit;
  locked.Pitch := 0;
  locked.Bits := nil;
  if readOnly then flags := D3DLOCK_READONLY else flags := 0;
  hr := TLockRectFn(MethodAt(tex, $4C))(tex, 0, locked, nil, flags);
  width := FieldLong(buf, GB_WIDTH)^;
  bpp := FieldLong(buf, GB_BYTES_PER_PIXEL)^;
  if (hr < 0) or (locked.Bits = nil) or (width <= 0) or (bpp <= 0)
     or (Int64(locked.Pitch) < Int64(width) * bpp) then
  begin
    if hr >= 0 then TUnlockRectFn(MethodAt(tex, $50))(tex, 0);
    SwitchToMemory(buf, tex, hr);
    Exit;
  end;
  FieldPtr(buf, GB_PIXELS)^ := locked.Bits;
  FieldLong(buf, GB_PITCH)^ := locked.Pitch;
  FieldByte(buf, GB_LOCKED_READONLY)^ := Ord(readOnly);
  FieldByte(buf, GB_LOCKED)^ := 1;
end;

procedure HkLockTexture(buf: Pointer; readOnly: Boolean); register;
begin
  if not Enabled then
  begin
    TOriginal(gOriginal)(buf, readOnly);
    Exit;
  end;
  CheckedLock(buf, readOnly);
end;

function TextureLockGuard_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['TGraphBufGR.LockTexture']) then Exit;
  if not LangReload_Subscribe(@RefreshConfig) then Exit;
  Result := SolHookEntryAuto(Api, 'TextureLockGuard.LockTexture', GE_OWNER,
    GeSym('TGraphBufGR.LockTexture'), '', @HkLockTexture, @gOriginal) = GH_OK;
end;

{$IFDEF GE_TESTHOOKS}
type
  TMockTexture = record VTable: Pointer; end;
var
  gMockReleaseCount: LongInt = 0;
  gMockPixels: array[0..31] of Byte;

function MockRelease(tex: Pointer): Cardinal; stdcall;
begin Inc(gMockReleaseCount); Result := 0; end;
function MockLockFail(tex: Pointer; level: Cardinal; out rect: TLockRect;
  area: Pointer; flags: Cardinal): LongInt; stdcall;
begin Result := LongInt($88760868); end;
function MockLockOk(tex: Pointer; level: Cardinal; out rect: TLockRect;
  area: Pointer; flags: Cardinal): LongInt; stdcall;
begin rect.Pitch := 8; rect.Bits := @gMockPixels[0]; Result := 0; end;

function TextureLockGuard_SelfTest: LongInt;
var buf: array[0..43] of Byte; vtable: array[0..20] of Pointer;
    tex: TMockTexture; mem: Pointer;
begin
  Result := 1;
  if gOriginal = nil then Exit;
  FillChar(vtable, SizeOf(vtable), 0);
  vtable[2] := @MockRelease;
  vtable[19] := @MockLockFail;
  tex.VTable := @vtable[0];
  FillChar(buf, SizeOf(buf), 0);
  PLongInt(@buf[GB_WIDTH])^ := 4;
  PLongInt(@buf[GB_HEIGHT])^ := 4;
  PLongInt(@buf[GB_BYTES_PER_PIXEL])^ := 2;
  PPointer(@buf[GB_TEXTURE])^ := @tex;
  buf[GB_TEXTURE_STORAGE] := 1;
  gMockReleaseCount := 0;
  CheckedLock(@buf[0], False);
  mem := PPointer(@buf[GB_PIXELS])^;
  if (mem = nil) or (gMockReleaseCount <> 1) or
     (PPointer(@buf[GB_TEXTURE])^ <> nil) or (buf[GB_TEXTURE_STORAGE] <> 0) or
     (buf[GB_LOCKED] <> 0) or (PLongInt(@buf[GB_PITCH])^ <> 8) then Exit;
  HeapFree(GetProcessHeap, 0, mem);

  vtable[19] := @MockLockOk;
  FillChar(buf, SizeOf(buf), 0);
  PLongInt(@buf[GB_WIDTH])^ := 4;
  PLongInt(@buf[GB_HEIGHT])^ := 4;
  PLongInt(@buf[GB_BYTES_PER_PIXEL])^ := 2;
  PPointer(@buf[GB_TEXTURE])^ := @tex;
  buf[GB_TEXTURE_STORAGE] := 1;
  CheckedLock(@buf[0], False);
  if (PPointer(@buf[GB_PIXELS])^ <> @gMockPixels[0]) or
     (PLongInt(@buf[GB_PITCH])^ <> 8) or (buf[GB_LOCKED] <> 1) or
     (gMockReleaseCount <> 1) then Exit;
  Result := 0;
end;
{$ENDIF}

end.
