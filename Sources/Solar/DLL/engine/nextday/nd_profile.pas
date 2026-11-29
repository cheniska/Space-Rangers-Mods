unit nd_profile;
{ ============================================================================
  nd_profile -- per-game-day cost profile (Lang DayProfile=1 / StatBonusFast=2: RDTSC cycles of the optimisation hooks
  inside one TGalaxy.NextDay, converted with a TSC frequency calibrated against QPC) and the stack sampler
  (Lang Sampler=1: a thread samples the game thread's stack; top stacks go to nextday_sampler.log). Both are
  diagnostics, off by default. Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, nd_syms, nd_core, nd_log, nd_config, nd_statbonus;

var
  gTsc0, gQpc0: Int64;            { RDTSC <-> QPC calibration anchors }
  gQpcFreq: Int64 = 0;


{ ---- [Sampler] Enabled=1: sampling profiler of the turn-calculation thread ----
  A helper thread suspends the thread that runs TGalaxy.NextDay every
  IntervalMs, reads EIP + a frame-pointer walk (return addresses) and counts
  identical stacks. Every ReportDays game days the top stacks are written
  (cumulative) to nextday_sampler.log as hex "count eip ret1 .. ret5"; the
  addresses are resolved to functions offline. Read-only, no allocation while
  the sampled thread is suspended; off by default. }
const
  TH32CS_SNAPMODULE = 8;
type
  TModuleEntry32 = record
    dwSize, th32ModuleID, th32ProcessID, GlblcntUsage, ProccntUsage: DWORD;
    modBaseAddr: Pointer;
    modBaseSize: DWORD;
    hModule: HMODULE;
    szModule: array[0..255] of AnsiChar;
    szExePath: array[0..259] of AnsiChar;
  end;
const
  SAMP_TAB   = 65536;
  SAMP_DEPTH = 14;
  SAMP_TOP   = 30000;
type
  TSampEntry = record Pc: array[0..SAMP_DEPTH - 1] of LongWord; Cnt: LongWord; end;
  TSampTable = array[0..SAMP_TAB - 1] of TSampEntry;
  PSampTable = ^TSampTable;
var
  gSampTid: DWORD = 0;
  gSampDumpReq: LongInt = 0;       { >0: dump request, value = game day }
  gSampWinTick: DWORD = 0;
  gSampWinDay: LongInt = 0;
  gSampTotal, gSampUsed, gSampDropped: LongWord;
  gSampTab: PSampTable = nil;

function TscPerUs: Double;
procedure LBPutMs(cycles: Int64; tscPerUs: Double);
procedure ProfileReset;
procedure ProfileReport(turnCyc: Int64);
function CreateToolhelp32Snapshot(dwFlags, th32ProcessID: DWORD): THandle; stdcall; external 'kernel32.dll' name 'CreateToolhelp32Snapshot';
function Module32First(hSnapshot: THandle; var lpme: TModuleEntry32): LongBool; stdcall; external 'kernel32.dll' name 'Module32First';
function Module32Next(hSnapshot: THandle; var lpme: TModuleEntry32): LongBool; stdcall; external 'kernel32.dll' name 'Module32Next';
procedure SampRecord(const stk: array of LongWord);
procedure SampDump(day: LongInt);
function SamplerThread(p: Pointer): DWORD; stdcall;
procedure SamplerStart;
{$IFDEF GE_TESTHOOKS}
function Sampler_TestClosedTarget: LongInt;
{$ENDIF}

implementation

{ ---- [Timing] DayProfile=1 / StatBonusFast=2: per-game-day cost profile ---
  The window is exactly one TGalaxy.NextDay (accumulators reset before it,
  read after it), so every number is "inside this turn". RDTSC cycles are
  converted with a TSC frequency calibrated against QPC since plugin init. }
function TscPerUs: Double;
var q: Int64;
begin
  QueryPerformanceCounter(q);
  if (q <= gQpc0) or (gQpcFreq <= 0) then Exit(0);
  Result := (RdTsc - gTsc0) / ((q - gQpc0) * 1000000.0 / gQpcFreq);
end;

procedure LBPutMs(cycles: Int64; tscPerUs: Double);
var us: Int64;
begin
  if tscPerUs <= 0 then begin LBPutS('?'); Exit; end;
  us := Round(cycles / tscPerUs);
  LBPutI64(us div 1000); LBPutC('.');
  LBPutC(AnsiChar(Ord('0') + (us mod 1000) div 100));
  LBPutC(AnsiChar(Ord('0') + (us mod 100) div 10));
  LBPutS(' ms');
end;

procedure ProfileReset;
begin
  EnterCriticalSection(gProfCS);
  gProfStatCalls := 0; gProfRepelCalls := 0;
  gProfStatCyc := 0; gProfStatOrigCyc := 0; gProfStatFastCyc := 0; gProfRepelCyc := 0;
  gProfRepelPairs := 0; gProfRepelFollowers := 0; gProfRepelHits := 0;
  gProfRepelCullReject := 0; gProfRepelCullMiss := 0;
  gProfRepelRndDeferred := 0; gProfRepelRndVerified := 0; gProfRepelRndMiss := 0; gProfRepelRndChaos := 0;
  gProfRepelSelfCyc := 0; gProfRepelHitCyc := 0;
  LeaveCriticalSection(gProfCS);
end;

procedure ProfileReport(turnCyc: Int64);
var f: Double; sc, rc, mi, rp, rf, rh, cullReject, cullMiss, rndDeferred, rndVerified, rndMiss, rndChaos: LongInt; stc, soc, sfc, rpc, rsc, rhc: Int64;
begin
  EnterCriticalSection(gProfCS);
  sc := gProfStatCalls; rc := gProfRepelCalls;
  stc := gProfStatCyc; soc := gProfStatOrigCyc; sfc := gProfStatFastCyc; rpc := gProfRepelCyc;
  rp := gProfRepelPairs; rf := gProfRepelFollowers; rh := gProfRepelHits;
  cullReject := gProfRepelCullReject; cullMiss := gProfRepelCullMiss;
  rndDeferred := gProfRepelRndDeferred; rndVerified := gProfRepelRndVerified;
  rndMiss := gProfRepelRndMiss; rndChaos := gProfRepelRndChaos;
  rsc := gProfRepelSelfCyc; rhc := gProfRepelHitCyc;
  gProfStatCalls := 0; gProfRepelCalls := 0;
  gProfStatCyc := 0; gProfStatOrigCyc := 0; gProfStatFastCyc := 0; gProfRepelCyc := 0;
  gProfRepelPairs := 0; gProfRepelFollowers := 0; gProfRepelHits := 0;
  gProfRepelCullReject := 0; gProfRepelCullMiss := 0;
  gProfRepelRndDeferred := 0; gProfRepelRndVerified := 0; gProfRepelRndMiss := 0; gProfRepelRndChaos := 0;
  gProfRepelSelfCyc := 0; gProfRepelHitCyc := 0;
  LeaveCriticalSection(gProfCS);
  f := TscPerUs;
  if gCSReady then EnterCriticalSection(gCS);
  LBReset;
  LBPutS('PROFILE day=');
  if PPointer(Pointer(G_Galaxy))^ <> nil then
    LBPutI(PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^);   { Galaxy.CurrentTurn }
  LBPutS(' turn='); LBPutMs(turnCyc, f);
  if gStatOn then
  begin
    LBPutS(' | statbonus mode='); LBPutI(gStatBonusMode);
    LBPutS(' calls='); LBPutI(sc);
    if gStatBonusMode = 2 then
    begin
      LBPutS(' orig='); LBPutMs(soc, f);
      LBPutS(' fast='); LBPutMs(sfc, f);
      if sfc > 0 then
      begin
        LBPutS(' speedup=x'); LBPutI(soc div sfc); LBPutC('.');
        LBPutI(((soc * 10) div sfc) mod 10);
      end;
      if turnCyc - sfc > 0 then
      begin
        { a vanilla turn = this turn minus the extra fast run; the saving is orig - fast }
        LBPutS(' saving_of_turn=');
        LBPutI(((soc - sfc) * 1000) div (turnCyc - sfc) div 10); LBPutC('.');
        LBPutI(((soc - sfc) * 1000) div (turnCyc - sfc) mod 10); LBPutS('%');
      end;
      LBPutS(' mismatches_total='); LBPutI(gStatBonusVerifyMismatches);
    end
    else
    begin
      LBPutS(' time='); LBPutMs(stc, f);
    end;
  end;
  if gOn[hkRepel] then
  begin
    LBPutS(' | repel mode='); LBPutI(gRepelMode);
    LBPutS(' calls='); LBPutI(rc);
    LBPutS(' time='); LBPutMs(rpc, f);
    if gRepelMode <> 3 then
    begin
      LBPutS(' pairs='); LBPutI(rp);
      LBPutS(' followers='); LBPutI(rf);
      LBPutS(' hits='); LBPutI(rh);
      if gRepelCullMode <> 0 then
      begin
        LBPutS(' cull_mode='); LBPutI(gRepelCullMode);
        LBPutS(' cull_reject='); LBPutI(cullReject);
        LBPutS(' cull_miss='); LBPutI(cullMiss);
      end;
      if gRepelRandomMode <> 0 then
      begin
        LBPutS(' rnd_mode='); LBPutI(gRepelRandomMode);
        LBPutS(' rnd_deferred='); LBPutI(rndDeferred);
        LBPutS(' rnd_verified='); LBPutI(rndVerified);
        LBPutS(' rnd_miss='); LBPutI(rndMiss);
        LBPutS(' rnd_chaos_calls='); LBPutI(rndChaos);
      end;
      LBPutS(' self_weight='); LBPutMs(rsc, f);
      LBPutS(' hit_work='); LBPutMs(rhc, f);
    end;
  end;
  if gAttackMode <> 0 then
  begin
    LBPutS(' | attackstr mode='); LBPutI(gAttackMode);
    LBPutS(' verified='); LBPutI(gAttackVerifyCalls);
    LBPutS(' mismatches='); LBPutI(gAttackVerifyMismatches);
  end;
  if gSelectMode <> 0 then
  begin
    LBPutS(' | selectbest mode='); LBPutI(gSelectMode);
    LBPutS(' verified='); LBPutI(gSelectVerifyCalls);
    LBPutS(' mismatches='); LBPutI(gSelectVerifyMismatches);
  end;
  if gPirNameMode <> 0 then
  begin
    LBPutS(' | pirname mode='); LBPutI(gPirNameMode);
    LBPutS(' verified='); LBPutI(gPirNameVerified);
    LBPutS(' mismatches='); LBPutI(gPirNameMismatches);
  end;
  if gAstMode <> 0 then
  begin
    LBPutS(' | astscan mode='); LBPutI(gAstMode);
    LBPutS(' verified='); LBPutI(gAstVerified);
    LBPutS(' mismatches='); LBPutI(gAstMismatches);
  end;
  if gPosMode <> 0 then
  begin
    LBPutS(' | planetpos mode='); LBPutI(gPosMode);
    LBPutS(' hits='); LBPutI(gPosHits);
    LBPutS(' misses='); LBPutI(gPosMisses);
    LBPutS(' verified='); LBPutI(gPosVerified);
    LBPutS(' mismatches='); LBPutI(gPosMismatches);
  end;
  if gEffMode <> 0 then
  begin
    LBPutS(' | evaleff mode='); LBPutI(gEffMode);
    LBPutS(' verified='); LBPutI(gEffVerified);
    LBPutS(' mismatches='); LBPutI(gEffMismatches);
  end;
  if gSklMode <> 0 then
  begin
    LBPutS(' | skill mode='); LBPutI(gSklMode);
    LBPutS(' verified='); LBPutI(gSklVerified);
    LBPutS(' mismatches='); LBPutI(gSklMismatches);
  end;
  if gTrwMode <> 0 then
  begin
    LBPutS(' | recruit mode='); LBPutI(gTrwMode);
    LBPutS(' calls='); LBPutI(gTrwCalls);
    LBPutS(' skipped='); LBPutI(gTrwSkipped);
    LBPutS(' mismatches='); LBPutI(gTrwMismatches);
  end;
  if gEvsMode <> 0 then
  begin
    LBPutS(' | evalskip mode='); LBPutI(gEvsMode);
    LBPutS(' hits='); LBPutI(gEvsHits);
    LBPutS(' chaotic='); LBPutI(gEvsChaotic);
    LBPutS(' big='); LBPutI(gEvsBig);
    LBPutS(' mismatches='); LBPutI(gEvsMismatches);
  end;
  if gFrdMode <> 0 then
  begin
    LBPutS(' | followrad mode='); LBPutI(gFrdMode);
    LBPutS(' hits='); LBPutI(gFrdHits);
    LBPutS(' verified='); LBPutI(gFrdVerified);
    LBPutS(' mismatches='); LBPutI(gFrdMismatches);
  end;
  if gMemoDiag <> 0 then
  begin
    LBPutS(' | memo miss='); LBPutI(gMemoMiss);
    for mi := 0 to 5 do
    begin
      LBPutS(' g'); LBPutI(mi); LBPutS('='); LBPutI(gMemoSame[mi]); LBPutC('/'); LBPutI(gMemoDiff[mi]);
    end;
  end;
  LogLineEnd;
  if (gMemoDiag <> 0) and (PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^ mod 25 = 0) then
  begin
    LBReset; LBPutS('MEMODIAG masks(own=1 inv=2 art=4 mag=8) [gap0|gap1|gap2+]:');
    for mi := 1 to 15 do
      if (gMemoMask[0, mi] or gMemoMask[1, mi] or gMemoMask[2, mi]) <> 0 then
      begin
        LBPutS(' m'); LBPutI(mi); LBPutC('='); LBPutI(gMemoMask[0, mi]); LBPutC('|');
        LBPutI(gMemoMask[1, mi]); LBPutC('|'); LBPutI(gMemoMask[2, mi]);
      end;
    LBPutS(' callers:');
    for mi := 0 to 63 do
      if gMemoCaller[mi].Cnt <> 0 then
      begin LBPutS(' $'); LBPutHex(gMemoCaller[mi].Addr); LBPutC('='); LBPutI(gMemoCaller[mi].Cnt); end;
    LogLineEnd;
  end;
  if (gAeqMode <> 0) and (PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^ mod 25 = 0) then
  begin
    LBReset; LBPutS('AEQDIAG calls='); LBPutI(gAeqCalls); LBPutS(' noop='); LBPutI(gAeqNoop);
    LBPutS(' entrysame='); LBPutI(gAeqSame); LBPutS(' (noop='); LBPutI(gAeqSameNoop);
    LBPutS(' changed='); LBPutI(gAeqSameChg); LBPutS(') time='); LBPutMs(gAeqCyc, f);
    LBPutS(' callers addr=calls/noop/same/samenoop/ms:');
    for mi := 0 to 31 do
      if (gAeqCallers[mi].Calls <> 0) and (Int64(gAeqCallers[mi].Calls) * 100 >= gAeqCalls) then
      begin LBPutS(' $'); LBPutHex(gAeqCallers[mi].Addr); LBPutC('='); LBPutI(gAeqCallers[mi].Calls); LBPutC('/'); LBPutI(gAeqCallers[mi].Noop); LBPutC('/'); LBPutI(gAeqCallers[mi].Same); LBPutC('/'); LBPutI(gAeqCallers[mi].SameNoop); LBPutC('/'); LBPutMs(gAeqCallers[mi].Cyc, f); end;
    LogLineEnd;
  end;
  if (gEvcMode <> 0) and (PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^ mod 25 = 0) then
  begin
    LBReset; LBPutS('EVCLS calls/ms (window since last report):');
    for mi := 0 to 7 do
    begin
      case mi of
        0: LBPutS(' A1(single,kind<=Engine)=');
        1: LBPutS(' A2(single,NoDrop/Script)=');
        2: LBPutS(' B(single,needs score)=');
        3: LBPutS(' C(multi,kind<=Engine)=');
        4: LBPutS(' D(multi,other)=');
        5: LBPutS(' site2(price0)=');
        6: LBPutS(' other-callers=');
        7: LBPutS(' unusedslot=');
      end;
      LBPutI64(gEvcCnt[mi]); LBPutC('/'); LBPutMs(gEvcCyc[mi], f);
      gEvcCnt[mi] := 0; gEvcCyc[mi] := 0;
    end;
    LBPutS(' | other callers ret=calls/ms:');
    for mi := 0 to 15 do
    begin
      if gEvcCallers[mi].Cnt <> 0 then
      begin LBPutS(' $'); LBPutHex(gEvcCallers[mi].Addr); LBPutC('='); LBPutI64(gEvcCallers[mi].Cnt); LBPutC('/'); LBPutMs(gEvcCallers[mi].Cyc, f); end;
      gEvcCallers[mi].Addr := 0; gEvcCallers[mi].Cnt := 0; gEvcCallers[mi].Cyc := 0;
    end;
    LogLineEnd;
  end;
  if gCSReady then LeaveCriticalSection(gCS);
end;

procedure SampRecord(const stk: array of LongWord);
var h: LongWord; i, k, n: Integer; e: ^TSampEntry; hit: Boolean;
begin
  if gAeqMode = 2 then       { AutoEquipDiag=2: keep only stacks that pass through AutoEquipInventory }
  begin
    hit := False;
    for i := 0 to SAMP_DEPTH - 1 do
      if (stk[i] >= $76616C) and (stk[i] < $76654C) then begin hit := True; Break; end;
    if not hit then begin Inc(gSampTotal); Exit; end;
  end;
  h := 2166136261;
  for i := 0 to SAMP_DEPTH - 1 do h := (h xor stk[i]) * 16777619;
  k := Integer(h mod SAMP_TAB);
  for n := 0 to 63 do
  begin
    e := @gSampTab^[k];
    if e^.Cnt = 0 then
    begin
      for i := 0 to SAMP_DEPTH - 1 do e^.Pc[i] := stk[i];
      e^.Cnt := 1; Inc(gSampUsed); Inc(gSampTotal); Exit;
    end;
    i := 0;
    while (i < SAMP_DEPTH) and (e^.Pc[i] = stk[i]) do Inc(i);
    if i = SAMP_DEPTH then begin Inc(e^.Cnt); Inc(gSampTotal); Exit; end;
    k := (k + 1) mod SAMP_TAB;
  end;
  Inc(gSampDropped);
end;

procedure SampDump(day: LongInt);
var
  nowTick: DWORD; dayTxt: array[0..11] of AnsiChar; dn: Integer; dv: LongWord;
  hf: THandle; pathW: array[0..259] of WideChar;
  buf: array[0..255] of AnsiChar; bp: Integer;
  picked: array of Boolean;
  r, i, k, best: Integer; bc: LongWord;
  snap: THandle; me: TModuleEntry32; nameS: AnsiString;
  procedure Flush; var nw: DWORD; begin if bp > 0 then WriteFile(hf, buf, bp, nw, nil); bp := 0; end;
  procedure PutC(c: AnsiChar); begin if bp >= 250 then Flush; buf[bp] := c; Inc(bp); end;
  procedure PutS(const s: AnsiString); var j: Integer; begin for j := 1 to Length(s) do PutC(s[j]); end;
  procedure PutDec(v: LongWord);
  var t: array[0..11] of AnsiChar; n: Integer;
  begin
    n := 0; repeat t[n] := AnsiChar(Ord('0') + v mod 10); v := v div 10; Inc(n); until v = 0;
    while n > 0 do begin Dec(n); PutC(t[n]); end;
  end;
  procedure PutHex(v: LongWord);
  var n: Integer;
  begin for n := 7 downto 0 do PutC('0123456789ABCDEF'[((v shr (n * 4)) and 15) + 1]); end;
begin
  { one file per window: nextday_sampler_day<N>.log, the table restarts after the dump }
  dn := 0; dv := LongWord(day);
  repeat dayTxt[dn] := AnsiChar(Ord('0') + dv mod 10); dv := dv div 10; Inc(dn); until dv = 0;
  if gSampTarget = 1 then nameS := 'render_sampler_day'
  else nameS := 'nextday_sampler_day';
  while dn > 0 do begin Dec(dn); nameS := nameS + dayTxt[dn]; end;
  nameS := nameS + '.log';
  BuildRootPathW(@pathW[0], Length(pathW), UnicodeString(nameS));
  hf := CreateFileW(@pathW[0], GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE, nil,
                    CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  if hf = INVALID_HANDLE_VALUE then Exit;
  try
    SetLength(picked, SAMP_TAB);
    bp := 0;
    PutS('SAMPLER total='); PutDec(gSampTotal); PutS(' stacks='); PutDec(gSampUsed);
    PutS(' dropped='); PutDec(gSampDropped); PutS(' intervalms='); PutDec(gSampMs);
    PutS(' tid='); PutDec(gSampTid); PutS(' day='); PutDec(LongWord(day));
    if gSampTarget = 1 then PutS(' target=render') else PutS(' target=turn');
    PutS(' prevday='); PutDec(LongWord(gSampWinDay)); PutS(' ms='); PutDec(GetTickCount - gSampWinTick);
    PutC(#13); PutC(#10);
    { loaded modules: "MOD <base> <size> <name>" so addresses can be attributed offline }
    snap := CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, 0);
    if snap <> INVALID_HANDLE_VALUE then
    try
      me.dwSize := SizeOf(me);
      if Module32First(snap, me) then
        repeat
          PutS('MOD '); PutHex(LongWord(PtrUInt(me.modBaseAddr))); PutC(' ');
          PutHex(me.modBaseSize); PutC(' '); PutS(AnsiString(me.szModule));
          PutC(#13); PutC(#10);
        until not Module32Next(snap, me);
    finally
      CloseHandle(snap);
    end;
    for r := 1 to SAMP_TOP do
    begin
      best := -1; bc := 0;
      for i := 0 to SAMP_TAB - 1 do
        if (not picked[i]) and (gSampTab^[i].Cnt > bc) then begin bc := gSampTab^[i].Cnt; best := i; end;
      if best < 0 then Break;
      picked[best] := True;
      PutDec(bc);
      for k := 0 to SAMP_DEPTH - 1 do begin PutC(' '); PutHex(gSampTab^[best].Pc[k]); end;
      PutC(#13); PutC(#10);
    end;
    Flush;
  finally
    CloseHandle(hf);
  end;
  FillChar(gSampTab^, SizeOf(TSampTable), 0);
  gSampTotal := 0; gSampUsed := 0; gSampDropped := 0;
  gSampWinTick := GetTickCount; gSampWinDay := day;
end;

function SamplerThread(p: Pointer): DWORD; stdcall;
var
  h: THandle; ctx: TContext; pc: array[0..SAMP_DEPTH - 1] of LongWord;
  fp, nxt: LongWord; n: Integer; ok: Boolean; nowDay: LongInt;
begin
  Result := 0;
  gSampWinTick := GetTickCount;
  h := THandle(PtrUInt(p));
  try
    if not gSampOn then Exit;
    gSampTab := HeapAlloc(GetProcessHeap, HEAP_ZERO_MEMORY, SizeOf(TSampTable));
    if gSampTab = nil then Exit;
    gSampTotal := 0; gSampUsed := 0; gSampDropped := 0; gSampWinDay := 0;
    while gSampOn and (WaitForSingleObject(h, gSampMs) = WAIT_TIMEOUT) do
    begin
      nowDay := InterlockedExchange(gSampDumpReq, 0);
      if nowDay <> 0 then SampDump(nowDay);
      if SuspendThread(h) = DWORD(-1) then Continue;
      ok := False;
      try
        FillChar(ctx, SizeOf(ctx), 0);
        ctx.ContextFlags := CONTEXT_CONTROL;
        if GetThreadContext(h, ctx) then
        begin
          FillChar(pc, SizeOf(pc), 0);
          pc[0] := ctx.Eip; fp := ctx.Ebp; n := 1;
          while n < SAMP_DEPTH do
          begin
            if (fp < $10000) or ((fp and 3) <> 0) or IsBadReadPtr(Pointer(fp), 8) then Break;
            pc[n] := PLongWord(fp + 4)^; nxt := PLongWord(fp)^;
            if nxt <= fp then Break;
            fp := nxt; Inc(n);
          end;
          ok := True;
        end;
      finally
        ResumeThread(h);
      end;
      if ok then SampRecord(pc);
    end;
  finally
    if gSampTab <> nil then
    begin
      HeapFree(GetProcessHeap, 0, gSampTab);
      gSampTab := nil;
    end;
    CloseHandle(h);
    InterlockedExchange(gSampDumpReq, 0);
    InterlockedExchange(PLongInt(@gSampTid)^, 0);
  end;
end;

procedure SamplerStart;
var th, target: THandle; tid, targetTid: DWORD;
begin
  targetTid := GetCurrentThreadId;
  if InterlockedCompareExchange(PLongInt(@gSampTid)^, LongInt(targetTid), 0) <> 0 then Exit;
  target := OpenThread(SYNCHRONIZE or THREAD_SUSPEND_RESUME or THREAD_GET_CONTEXT or THREAD_QUERY_INFORMATION,
                       False, targetTid);
  if target <> 0 then
  begin
    th := CreateThread(nil, 0, @SamplerThread, Pointer(PtrUInt(target)), 0, tid);
    if th <> 0 then
    begin
      SetThreadPriority(th, THREAD_PRIORITY_ABOVE_NORMAL);
      CloseHandle(th);
      Exit;
    end;
    CloseHandle(target);
  end;
  InterlockedExchange(PLongInt(@gSampTid)^, 0);
end;

{$IFDEF GE_TESTHOOKS}
function Sampler_TestClosedTarget: LongInt;
var target: THandle; flags, savedTick, savedTid: DWORD; savedRequest: LongInt; savedOn: Boolean;
begin
  target := CreateEventW(nil, True, True, nil);
  if target = 0 then Exit(1);
  savedOn := gSampOn;
  savedTick := gSampWinTick; savedTid := gSampTid; savedRequest := gSampDumpReq;
  try
    gSampOn := True;
    gSampTid := GetCurrentThreadId;
    SamplerThread(Pointer(PtrUInt(target)));
    if GetHandleInformation(target, flags) then
    begin
      CloseHandle(target);
      Exit(2);
    end;
    if gSampTid <> 0 then Exit(3);
    if gSampTab <> nil then Exit(4);
    Result := 0;
  finally
    gSampOn := savedOn;
    gSampWinTick := savedTick; gSampTid := savedTid; gSampDumpReq := savedRequest;
  end;
end;
{$ENDIF}

end.
