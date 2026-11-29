unit nd_log;
{ ============================================================================
  nd_log -- the NextDay ports' diagnostics log: an allocation-free line buffer that is sent to the ONE SolEngine log
  (<gameRoot>\SolHook.log, truncated at every start, through the SolHook API), OutputDebugString and (Lang
  NextDay.GameLog=1, off by default) the engine log through its SFT writer. It no longer owns a file (was nextday_engine.log).
  Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, gh_types, sol_engine, nd_syms;

const
  LOG_SFT_CAP = 480;   { max chars mirrored into the engine log per line }

type
  TSftProc = procedure(S: Pointer); register;

var
  gCS: CRITICAL_SECTION;
  gCSReady: Boolean = False;
  LB: array[0..2047] of AnsiChar;
  LBpos: Integer;
  gRootW: array[0..259] of WideChar;   { <gameRoot> (absolute anchor) }
  gGameLog: Boolean = False;
  { engine-log (SFT) plumbing: SFT is only safe once the game has opened its log, i.e. after the first hooked
    call; earlier lines wait in gPending. }
  gSftReady: Boolean = False;
  gPending: array[0..2047] of AnsiChar;
  gPendingLen: Integer = 0;


procedure BuildRootPathW(dst: PWideChar; cap: Integer; const suffix: UnicodeString);
procedure LBReset;
procedure LBPutC(c: AnsiChar);
procedure LBPutS(p: PAnsiChar);
procedure LBPutI64(v: Int64);
procedure LBPutI(v: LongInt);
procedure LBPutHex(v: PtrUInt);
procedure EngineLog(txt: PAnsiChar; len: Integer);
procedure GameLogLine(n: Integer);
procedure BecomeSftReady;
procedure LBFlush;
procedure LogLineEnd;

implementation

{ Build "<gameRoot>\<suffix>" into dst; falls back to a bare relative suffix if
  the root was never captured. Absolute paths remove all CWD dependence. }
procedure BuildRootPathW(dst: PWideChar; cap: Integer; const suffix: UnicodeString);
var i, n, s: Integer;
begin
  n := 0;
  while (gRootW[n] <> #0) and (n < cap - 1) do begin dst[n] := gRootW[n]; Inc(n); end;
  if (n > 0) and (dst[n - 1] <> '\') and (n < cap - 1) then begin dst[n] := '\'; Inc(n); end;
  s := Length(suffix);
  for i := 1 to s do
    if n < cap - 1 then begin dst[n] := suffix[i]; Inc(n); end;
  dst[n] := #0;
end;
{ ============================================================================
  allocation-free line buffer + loggers
  ============================================================================ }
procedure LBReset; begin LBpos := 0; end;

procedure LBPutC(c: AnsiChar);
begin
  if LBpos < High(LB) then begin LB[LBpos] := c; Inc(LBpos); end;
end;

procedure LBPutS(p: PAnsiChar);
begin
  while p^ <> #0 do begin LBPutC(p^); Inc(p); end;
end;

procedure LBPutI64(v: Int64);
var tmp: array[0..23] of AnsiChar; n: Integer; neg: Boolean; u: QWord;
begin
  n := 0; neg := v < 0;
  if neg then u := QWord(-v) else u := QWord(v);
  if u = 0 then begin LBPutC('0'); Exit; end;
  while u > 0 do begin tmp[n] := AnsiChar(Ord('0') + (u mod 10)); Inc(n); u := u div 10; end;
  if neg then LBPutC('-');
  while n > 0 do begin Dec(n); LBPutC(tmp[n]); end;
end;

procedure LBPutI(v: LongInt);
begin LBPutI64(v); end;

procedure LBPutHex(v: PtrUInt);
const hexd: array[0..15] of AnsiChar = '0123456789abcdef';
var i: Integer; nib: PtrUInt; started: Boolean;
begin
  started := False;
  for i := 7 downto 0 do
  begin
    nib := (v shr (i * 4)) and $F;
    if (nib <> 0) or started or (i = 0) then
    begin
      LBPutC(hexd[nib]); started := True;
    end;
  end;
end;

{ Engine SFT: the argument is a Delphi AnsiString. Build one on the stack in
  Delphi layout [refcnt=-1 (literal: never freed)][length][chars][#0] --
  allocation-free and thread-safe (SFT takes its own critical section). }
procedure EngineLog(txt: PAnsiChar; len: Integer);
var buf: array[0..LOG_SFT_CAP + 16] of Byte;
begin
  if len > LOG_SFT_CAP then len := LOG_SFT_CAP;
  PLongInt(@buf[0])^ := -1;
  PLongInt(@buf[4])^ := len;
  Move(txt^, buf[8], len);
  buf[8 + len] := 0;
  TSftProc(Pointer(ADDR_SFT))(@buf[8]);
end;

{ mirror one finished line (LB[0..n) without CRLF) into the engine log }
procedure GameLogLine(n: Integer);
var pre: PAnsiChar; i, k: Integer; tmp: array[0..LOG_SFT_CAP] of AnsiChar;
begin
  if not gGameLog then Exit;
  pre := '[NDPilot] ';
  k := 0;
  while (pre[k] <> #0) do begin tmp[k] := pre[k]; Inc(k); end;
  for i := 0 to n - 1 do
    if k < LOG_SFT_CAP then begin tmp[k] := LB[i]; Inc(k); end;
  if gSftReady then
    EngineLog(@tmp[0], k)
  else if gPendingLen + k + 1 < SizeOf(gPending) then
  begin
    Move(tmp[0], gPending[gPendingLen], k);
    Inc(gPendingLen, k);
    gPending[gPendingLen] := #10;
    Inc(gPendingLen);
  end;
end;

{ first hooked call: the engine has opened its log by now -> drain the backlog }
procedure BecomeSftReady;
var i, s: Integer;
begin
  if gSftReady then Exit;
  gSftReady := True;
  s := 0;
  for i := 0 to gPendingLen - 1 do
    if gPending[i] = #10 then
    begin
      EngineLog(@gPending[s], i - s);
      s := i + 1;
    end;
  gPendingLen := 0;
end;

procedure LBFlush;
var n: Integer;
begin
  n := LBpos;                                  // text without CRLF
  if (n >= 2) and (LB[n - 2] = #13) and (LB[n - 1] = #10) then Dec(n, 2);
  if LBpos <= High(LB) then LB[LBpos] := #0;   // NUL-terminate for OutputDebugString
  { the one SolEngine log: SolHook stamps the time and appends (text only, no CRLF) }
  if (Api <> nil) and Assigned(Api^.Log) then
  begin
    LB[n] := #0;
    Api^.Log(GE_OWNER, PAnsiChar(@LB[0]));
    if n < LBpos then LB[n] := #13;
  end;
  OutputDebugStringA(@LB[0]);
  GameLogLine(n);
end;

procedure LogLineEnd;
begin
  LBPutC(#13); LBPutC(#10);
  LBFlush;
end;

end.
