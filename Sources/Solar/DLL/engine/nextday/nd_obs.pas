unit nd_obs;
{ ============================================================================
  nd_obs -- the pass-through SEH frame ("exception trace") around a port call. It never swallows anything (a
  Delphi exception cannot be safely caught by FPC); it only logs "EXC in <function> id=.. stage=..: <Class> <Message>"
  plus a register/stack dump, and lets the exception continue to the engine's own handlers.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, nd_log;

const
  DELPHI_EXCEPTION_CODE = $0EEDFADE;

{ ============================================================================
  pass-through SEH frame ("exception trace")
  ============================================================================ }
type
  PObsCtx = ^TObsCtx;
  TObsCtx = record
    What: PAnsiChar;      // function name
    Stage: PLongInt;      // source "Stage" checkpoint variable, or nil
    Obj: Pointer;         // Self
    HasId: Boolean;       // Self.Id is at +4 (ship/star/planet)
  end;

var
  gObsHandlerPtr: Pointer = nil;

function SafeReadable(p: Pointer; n: PtrUInt): Boolean;
procedure PutDelphiException(obj: Pointer);
procedure ObsLog(rec: PEXCEPTION_RECORD; c: PObsCtx; ctx: PContext);
function ObsHandler(rec: PEXCEPTION_RECORD; frame, context, disp: Pointer): LongInt; cdecl;
procedure RunObserved(proc: Pointer; a1, a2: LongInt; ctx: Pointer); cdecl;

implementation


function SafeReadable(p: Pointer; n: PtrUInt): Boolean;
begin
  Result := (p <> nil) and (PtrUInt(p) >= $10000) and not IsBadReadPtr(p, n);
end;

{ Delphi: exception object -> "<ClassName> <Message>" (vmtClassName = -44,
  Exception.Message = AnsiString @+4). }
procedure PutDelphiException(obj: Pointer);
var vmt, nm, msg: PtrUInt; ln, i: Integer; c: AnsiChar;
begin
  if not SafeReadable(obj, 8) then begin LBPutS('<bad exception object>'); Exit; end;
  vmt := PPtrUInt(obj)^;
  if SafeReadable(Pointer(vmt - 44), 4) then
  begin
    nm := PPtrUInt(vmt - 44)^;
    if SafeReadable(Pointer(nm), 1) then
    begin
      ln := PByte(nm)^;
      if SafeReadable(Pointer(nm), ln + 1) then
        for i := 1 to ln do LBPutC(AnsiChar(PByte(nm + PtrUInt(i))^));
    end;
  end;
  LBPutC(' ');
  msg := PPtrUInt(PtrUInt(obj) + 4)^;
  if SafeReadable(Pointer(msg - 4), 4) then
  begin
    ln := PLongInt(msg - 4)^;
    if (ln > 0) and (ln < 400) and SafeReadable(Pointer(msg), ln) then
      for i := 0 to ln - 1 do
      begin
        c := AnsiChar(PByte(msg + PtrUInt(i))^);
        if c < ' ' then c := ' ';
        LBPutC(c);
      end;
  end;
end;

procedure ObsLog(rec: PEXCEPTION_RECORD; c: PObsCtx; ctx: PContext);
var i: LongInt; b, nb, w: PtrUInt;
begin
  if gCSReady then EnterCriticalSection(gCS);
  LBReset;
  LBPutS('EXC in '); LBPutS(c^.What);
  if c^.HasId and SafeReadable(Pointer(PtrUInt(c^.Obj) + 4), 4) then
  begin LBPutS(' id='); LBPutI(PLongInt(PtrUInt(c^.Obj) + 4)^); end;
  if c^.Stage <> nil then begin LBPutS(' stage='); LBPutI(c^.Stage^); end;
  LBPutS(': ');
  if (rec^.ExceptionCode = DELPHI_EXCEPTION_CODE) and (rec^.NumberParameters >= 2) then
    PutDelphiException(Pointer(rec^.ExceptionInformation[1]))
  else
  begin
    LBPutS('SEH code=$'); LBPutHex(PtrUInt(rec^.ExceptionCode));
    LBPutS(' addr=$'); LBPutHex(PtrUInt(rec^.ExceptionAddress));
  end;
  LogLineEnd;
  { register + stack + EBP-chain dump: identifies the CALLER of a bad call
    (return addresses in Rangers.exe 0x40xxxx-0x8xxxxx or in this DLL at
    dll=$.. + RVA), which is what an AV at a garbage EIP otherwise hides. }
  if ctx <> nil then
  begin
    LBReset;
    LBPutS('  CTX dll=$'); LBPutHex(PtrUInt(HInstance));
    LBPutS(' eip=$'); LBPutHex(ctx^.Eip);
    LBPutS(' esp=$'); LBPutHex(ctx^.Esp);
    LBPutS(' ebp=$'); LBPutHex(ctx^.Ebp);
    LBPutS(' eax=$'); LBPutHex(ctx^.Eax);
    LBPutS(' ebx=$'); LBPutHex(ctx^.Ebx);
    LBPutS(' ecx=$'); LBPutHex(ctx^.Ecx);
    LBPutS(' edx=$'); LBPutHex(ctx^.Edx);
    LBPutS(' esi=$'); LBPutHex(ctx^.Esi);
    LBPutS(' edi=$'); LBPutHex(ctx^.Edi);
    LogLineEnd;
    LBReset;
    LBPutS('  STK');
    b := ctx^.Esp;
    for i := 0 to 23 do
    begin
      if not SafeReadable(Pointer(b + PtrUInt(i) * 4), 4) then Break;
      w := PPtrUInt(b + PtrUInt(i) * 4)^;
      LBPutS(' $'); LBPutHex(w);
    end;
    LogLineEnd;
    LBReset;
    LBPutS('  EBPCHAIN');
    b := ctx^.Ebp;
    for i := 0 to 11 do
    begin
      if not SafeReadable(Pointer(b), 8) then Break;
      w := PPtrUInt(b + 4)^;
      LBPutS(' $'); LBPutHex(w);
      nb := PPtrUInt(b)^;
      if nb <= b then Break;
      b := nb;
    end;
    LogLineEnd;
  end;
  if gCSReady then LeaveCriticalSection(gCS);
end;

{ SEH handler: first-pass only, always ExceptionContinueSearch. The observed
  frame layout is [prev][handler][ctx]; `frame` points at [prev]. }
function ObsHandler(rec: PEXCEPTION_RECORD; frame, context, disp: Pointer): LongInt; cdecl;
begin
  Result := 1;                                  // ExceptionContinueSearch
  if (rec^.ExceptionFlags and 6) <> 0 then Exit; // EH_UNWINDING / EH_EXIT_UNWIND
  ObsLog(rec, PObsCtx(PPtrUInt(PtrUInt(frame) + 8)^), PContext(context));
end;

{ call proc(EAX=a1, EDX=a2) inside the observer frame }
procedure RunObserved(proc: Pointer; a1, a2: LongInt; ctx: Pointer); cdecl; assembler;
asm
  push  ebx
  push  ctx
  push  gObsHandlerPtr
  push  dword ptr fs:[0]
  mov   dword ptr fs:[0], esp
  mov   eax, a1
  mov   edx, a2
  mov   ebx, proc
  call  ebx
  pop   dword ptr fs:[0]
  add   esp, 8
  pop   ebx
end;

end.
