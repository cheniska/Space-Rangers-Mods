unit save_crc;
{ ============================================================================
  save_crc -- the CRC32 of the save buffer. The game's CRC routine (F_Crc32: EAX=ptr, EDX=len -> EAX) ends its loop with a
  SIGNED compare of two addresses ("cmp ebx,ecx / jge"). Rangers.exe is large-address-aware, so the buffer can lie across
  0x80000000: the start looks positive, the end negative, the loop never runs and the CRC is 0. TSaver.Execute then writes
  a save with CRC 0 (data intact) and LoadGame answers "Integrity check fail"; the same happens to a good save when the
  buffer of the LOAD straddles the border. The table at 80A9C0 is the standard CRC32 one (checked), so this unit rebuilds
  the same function with the same result for every buffer that does not straddle, and with the real CRC for one that does.

  Bug fix: acts only when Lang DLLSettings.BugFix.SaveCrc is on (see bugfix.pas); off = the vanilla result (CRC 0 on a
  straddling buffer) through the hook.
  Diagnostics: Lang DLLSettings.Diag.SaveCrc = 1 logs to SolHook.log (game root, lines "[SolEngine] save_crc ...")
    save_crc BIG   ptr len straddle fix crc    every CRC of a buffer >= 256 KB (a save or a load)
    save_crc SPAN  ptr len straddle fix crc    a buffer across 0x80000000 (what the fix is about; also logged when the fix is on)
  Both lines also carry tid / main (thread ids) and mt (System.IsMultiThread): on which thread the CRC runs.
  The registers are kept as the original keeps them (all but EAX).

  Thread safety: the CRC is computed by the saver / loader THREADS of the game (not by the main thread), and this DLL's
  heap is not locked against threads FPC did not create. So the hook never allocates and never reads Lang there: the two
  flags are cached by the main thread (install, every Lang reload, any CRC call made on the main thread), a worker thread
  only reads the cache (no cache yet = the fix off, no log: the vanilla CRC result), and the
  log line is built in a stack buffer and handed over as a PAnsiChar (GeLogRaw -> the heap-free SolHook sink).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function SaveCrc_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, bugfix, lang_reload;

const
  BIG_LEN = 256 * 1024;

var
  gOrig: Pointer = nil;
  gTable: array[0..255] of LongWord;
  gMainTid: DWORD = 0;
  gCached: Boolean = False;
  gFixOn: Boolean = False;
  gDiagOn: Boolean = False;

procedure BuildTable;
var i, k: LongInt; c: LongWord;
begin
  for i := 0 to 255 do
  begin
    c := LongWord(i);
    for k := 1 to 8 do
      if (c and 1) <> 0 then c := (c shr 1) xor $EDB88320 else c := c shr 1;
    gTable[i] := c;
  end;
end;

{ main thread only (it reads Lang): fills the cache the worker threads use }
procedure Refresh;
begin
  gFixOn := BugFixOn(bfSaveCrc);
  if LangRoot <> nil then gDiagOn := LangGetInt('DLLSettings.Diag.SaveCrc', 0) <> 0
  else gDiagOn := False;
  gCached := LangRoot <> nil;
end;

{ a log line is built in a stack buffer: no heap }
type
  TLine = record
    b: array[0..383] of AnsiChar;
    n: LongInt;
  end;

procedure LPutS(var l: TLine; const s: ShortString);
var i: LongInt;
begin
  for i := 1 to Length(s) do
    if l.n < High(l.b) then begin l.b[l.n] := s[i]; Inc(l.n); end;
end;

procedure LPutNum(var l: TLine; const name: ShortString; v: LongInt);
var s: ShortString;
begin
  LPutS(l, ' '); LPutS(l, name); LPutS(l, '='); Str(v, s); LPutS(l, s);
end;

procedure LPutHex(var l: TLine; const name: ShortString; v: LongWord);
const D: array[0..15] of AnsiChar = '0123456789ABCDEF';
var i: LongInt; s: ShortString;
begin
  s := '';
  for i := 7 downto 0 do s := s + D[(v shr (i * 4)) and 15];
  LPutS(l, ' '); LPutS(l, name); LPutS(l, '=0x'); LPutS(l, s);
end;

procedure Emit(const tag: ShortString; p: PByte; len: LongInt; straddle, fix: Boolean; crc: LongWord);
var l: TLine;
begin
  l.n := 0;
  LPutS(l, 'save_crc '); LPutS(l, tag);
  LPutHex(l, 'ptr', LongWord(PtrUInt(p)));
  LPutNum(l, 'len', len); LPutNum(l, 'straddle', Ord(straddle)); LPutNum(l, 'fix', Ord(fix));
  LPutHex(l, 'crc', crc);
  LPutNum(l, 'tid', LongInt(GetCurrentThreadId)); LPutNum(l, 'main', LongInt(gMainTid)); LPutNum(l, 'mt', Ord(IsMultiThread));
  l.b[l.n] := #0;
  GeLogRaw(@l.b[0]);
end;

{ F_Crc32 as a Pascal function: same value as the game's, except for a straddling buffer when the fix is on }
function CrcImpl(p: PByte; len: LongInt): LongWord; register;
var c: LongWord; n: LongInt; fix, diag, straddle: Boolean;
begin
  if GetCurrentThreadId = gMainTid then Refresh;
  if gCached then begin fix := gFixOn; diag := gDiagOn; end
  else begin fix := False; diag := False; end;
  straddle := (len > 0) and (LongInt(PtrUInt(p)) >= 0) and (LongInt(PtrUInt(p) + PtrUInt(len)) < 0);
  c := $FFFFFFFF;
  if (len > 0) and (fix or (not straddle)) then
    for n := 0 to len - 1 do
      c := gTable[(c xor p[n]) and $FF] xor (c shr 8);
  Result := not c;
  if diag and ((len >= BIG_LEN) or straddle) then
  begin
    if len >= BIG_LEN then Emit('BIG', p, len, straddle, fix, Result);
    if straddle then Emit('SPAN', p, len, straddle, fix, Result);
  end;
end;

{ EAX=ptr EDX=len ->EAX; the original keeps every other register (pusha/popa) }
procedure HkCrc; assembler; nostackframe;
asm
  push ecx
  push edx
  call CrcImpl
  pop  edx
  pop  ecx
  ret
end;

function SaveCrc_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['F_Crc32']) then
  begin GeLog('save_crc: symbols missing -> no save CRC fix'); Exit; end;
  BuildTable;
  gMainTid := GetCurrentThreadId;       { Install runs on the game's main thread }
  Refresh;
  LangReload_Subscribe(@Refresh);
  Result := SolHookEntryAuto(Api, 'SaveCrc.Crc32', GE_OWNER, GeSym('F_Crc32'), '', @HkCrc, @gOrig) = GH_OK;
end;

end.
