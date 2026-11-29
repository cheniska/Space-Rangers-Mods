unit addr_squeeze;
{ ============================================================================
  addr_squeeze -- TEST TOOL, not a game feature: puts the next save buffer across the 2 GB border (0x80000000) so that the
  "CRC = 0 / Integrity check fail" bug (signed address compare in the game's CRC routine) can be reproduced on demand, and a
  fix of it (ours or the developer's) can be checked.

  Why this works. TSaver allocates the compressed-save block with the SIZE OF THE UNCOMPRESSED SAVE (~14 MB, HeapAlloc ->
  VirtualAlloc, first fit from the bottom). Windows keeps 0x7FFE0000..0x7FFE1FFF (shared user data) busy, so below 2 GB the
  last place a 64 KB-aligned block can start is 0x7FFF0000, and the free region that begins there runs on past 0x80000000.
  The first fit puts the block there only when no free hole below 0x7FFE0000 is big enough for it. A game whose low 2 GB are
  fragmented does that on its own; here we make it happen: every free hole >= MIN_HOLE below 0x7FFE0000 is RESERVED (address
  space only, no memory is used), the smaller holes stay for the game's own small allocations.

  Nothing happens by default. It is driven by files in the game root (no Lang, no symbols: it works on any Rangers.exe build,
  also on one that SolHook has no table for -- it is started before SolHook is asked for anything):
    SolStraddleTest.on        must exist when the game starts: only then the watcher thread is created
    SolStraddleTest.squeeze   create it while the game runs: the holes are reserved (renamed to SolStraddleTest.squeezed_<holes>_<MB>MB)
                              -- then save: the save buffer lies at 0x7FFF0000 and straddles the border
    SolStraddleTest.release   create it: the reserved holes are given back (renamed to SolStraddleTest.released)
  The thread uses no heap and no RTL services (fixed buffers, Win32 calls only). The DLL is pinned in memory so the thread
  can never outlive its code.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

procedure AddrSqueeze_Start(root: PWideChar);

implementation

uses Windows;

const
  LOW_LIMIT = $7FFE0000;           { Windows' own shared-data pages start here: nothing below is touched past it }
  MIN_HOLE  = 6 * 1024 * 1024;     { holes smaller than this stay free (the save block is ~14 MB, other big blocks are rarer) }
  MAX_REGS  = 4096;
  POLL_MS   = 250;

function GetModuleHandleExW(dwFlags: DWORD; lpModuleName: PWideChar; var phModule: HMODULE): BOOL; stdcall;
  external 'kernel32' name 'GetModuleHandleExW';
function MoveFileExW(lpExistingFileName, lpNewFileName: PWideChar; dwFlags: DWORD): BOOL; stdcall;
  external 'kernel32' name 'MoveFileExW';

var
  gSqz: array[0..519] of WideChar;      { <root>\SolStraddleTest.squeeze }
  gRel: array[0..519] of WideChar;      { <root>\SolStraddleTest.release }
  gDonePrefix: array[0..519] of WideChar;
  gDonePrefixLen: LongInt = 0;
  gRegs: array[0..MAX_REGS - 1] of Pointer;
  gRegN: LongInt = 0;

procedure PutW(var dst: array of WideChar; var n: LongInt; const s: WideString);
var i: LongInt;
begin
  for i := 1 to Length(s) do
    if n < High(dst) then begin dst[n] := s[i]; Inc(n); end;
  dst[n] := #0;
end;

{ the three paths are built once, on the starting thread (the watcher thread only reads them) }
procedure BuildPaths(root: PWideChar);
var base: WideString; n: LongInt;
begin
  base := WideString(root);
  if (Length(base) > 0) and (base[Length(base)] <> '\') then base := base + '\';
  n := 0; PutW(gSqz, n, base + 'SolStraddleTest.squeeze');
  n := 0; PutW(gRel, n, base + 'SolStraddleTest.release');
  n := 0; PutW(gDonePrefix, n, base + 'SolStraddleTest.');
  gDonePrefixLen := n;
end;

{ done marker = rename of the trigger file: <prefix><tag> ; no heap }
procedure Rename(from: PWideChar; const tag: array of WideChar; tagLen: LongInt);
var dst: array[0..639] of WideChar; i, n: LongInt;
begin
  n := 0;
  for i := 0 to gDonePrefixLen - 1 do begin dst[n] := gDonePrefix[i]; Inc(n); end;
  for i := 0 to tagLen - 1 do begin dst[n] := tag[i]; Inc(n); end;
  dst[n] := #0;
  MoveFileExW(from, @dst[0], 1);       { MOVEFILE_REPLACE_EXISTING }
end;

procedure PutNum(var buf: array of WideChar; var n: LongInt; v: LongWord);
var t: array[0..11] of WideChar; k: LongInt;
begin
  k := 0;
  repeat t[k] := WideChar(Ord('0') + v mod 10); v := v div 10; Inc(k); until v = 0;
  while k > 0 do begin Dec(k); buf[n] := t[k]; Inc(n); end;
end;

procedure PutTxt(var buf: array of WideChar; var n: LongInt; const s: PAnsiChar);
var i: LongInt;
begin
  i := 0;
  while s[i] <> #0 do begin buf[n] := WideChar(s[i]); Inc(n); Inc(i); end;
end;

procedure DoSqueeze;
var a, b, e, sz: PtrUInt; mbi: TMemoryBasicInformation; p: Pointer; mb: LongWord; tag: array[0..63] of WideChar; n: LongInt;
begin
  a := $10000;
  mb := 0;
  while (a < LOW_LIMIT) and (gRegN < MAX_REGS) do
  begin
    if VirtualQuery(Pointer(a), @mbi, SizeOf(mbi)) = 0 then Break;
    if mbi.State = MEM_FREE then
    begin
      b := (PtrUInt(mbi.BaseAddress) + $FFFF) and not PtrUInt($FFFF);        { allocation granularity }
      e := PtrUInt(mbi.BaseAddress) + mbi.RegionSize;
      if e > LOW_LIMIT then e := LOW_LIMIT;
      if (e > b) and (e - b >= MIN_HOLE) then
      begin
        sz := e - b;
        p := VirtualAlloc(Pointer(b), sz, MEM_RESERVE, PAGE_NOACCESS);
        if p <> nil then
        begin
          gRegs[gRegN] := p; Inc(gRegN);
          Inc(mb, LongWord(sz shr 20));
        end;
      end;
    end;
    a := PtrUInt(mbi.BaseAddress) + mbi.RegionSize;
  end;
  n := 0;
  PutTxt(tag, n, 'squeezed_'); PutNum(tag, n, LongWord(gRegN)); PutTxt(tag, n, '_'); PutNum(tag, n, mb); PutTxt(tag, n, 'MB');
  Rename(@gSqz[0], tag, n);
end;

procedure DoRelease;
var i, n: LongInt; tag: array[0..15] of WideChar;
begin
  for i := 0 to gRegN - 1 do VirtualFree(gRegs[i], 0, MEM_RELEASE);
  gRegN := 0;
  n := 0; PutTxt(tag, n, 'released');
  Rename(@gRel[0], tag, n);
end;

function Worker(param: Pointer): DWORD; stdcall;
begin
  try
    while True do
    begin
      Sleep(POLL_MS);
      if GetFileAttributesW(@gSqz[0]) <> DWORD($FFFFFFFF) then DoSqueeze;
      if GetFileAttributesW(@gRel[0]) <> DWORD($FFFFFFFF) then DoRelease;
    end;
  finally
    CloseHandle(THandle(PtrUInt(param)));
  end;
  Result := 0;
end;

procedure AddrSqueeze_Start(root: PWideChar);
var enable: WideString; h: HMODULE; tid, mutexError: DWORD; mtx, th: THandle;
begin
  if root = nil then Exit;
  enable := WideString(root);
  if (Length(enable) > 0) and (enable[Length(enable)] <> '\') then enable := enable + '\';
  enable := enable + 'SolStraddleTest.on';
  if GetFileAttributesW(PWideChar(enable)) = DWORD($FFFFFFFF) then Exit;       { not in test mode: nothing is created }
  mtx := CreateMutexW(nil, False, 'SolStraddleTest_Watcher');
  if mtx = 0 then Exit;
  mutexError := GetLastError;
  try
    if mutexError = ERROR_ALREADY_EXISTS then Exit;
    BuildPaths(root);
    if not GetModuleHandleExW(1 or 4, PWideChar(@AddrSqueeze_Start), h) then Exit;
    th := CreateThread(nil, 0, @Worker, Pointer(PtrUInt(mtx)), 0, tid);
    if th = 0 then Exit;
    mtx := 0; { the worker keeps the singleton alive }
    CloseHandle(th);
  finally
    if mtx <> 0 then CloseHandle(mtx);
  end;
end;

end.
