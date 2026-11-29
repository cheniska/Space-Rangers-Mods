unit nd_transit;
{ ============================================================================
  nd_transit -- TransitDiag (Lang TransitDiag=1): read-only diagnostics for the EInvalidCast in
  TGalaxy.TransferShipsInTransit (a ship in Galaxy.ShipsInTransit whose OrderTarget is neither TStar nor THole).
  Nothing is written to engine objects. Migrated from the legacy NextDayEngine.lpr.
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, nd_syms, nd_core, nd_log, nd_obs, nd_config, nd_dispatch;

{ ============================================================================
  TransitDiag (ini [Diagnostics] TransitDiag=1) -- read-only diagnostics for
  the EInvalidCast in TGalaxy.TransferShipsInTransit (aGalaxy.pas:3376): a ship
  in Galaxy.ShipsInTransit whose OrderTarget is neither TStar nor THole.
  * The TGalaxy.NextDay port reports after every TStar.NextDay and after every
    script's Turn code; each ship in transit is snapshotted (Order,
    OrderStateData, OrderTarget) and every later change is logged together with
    WHO ran in between (star / script file name).
  * Both engine call sites of TransferShipsInTransit are hooked: a bad target
    dumps the whole transit list, then the ORIGINAL runs unchanged.
  Nothing is written to engine objects.
  ============================================================================ }
type
  TTransitRec = record
    Ship, Target: Pointer;
    OSD: LongInt;
    Order: Byte;
  end;

var
  gTr: array[0..1023] of TTransitRec;
  gTrN: Integer = 0;
  gTransitFirst: LongInt = 0;
  OrigTransferShipsInTransit: TSelfProc;

function ObjVmt(p: Pointer): PtrUInt;
procedure LBPutClassName(p: Pointer);
procedure LBPutWideField(obj: Pointer; off: PtrUInt);
function TransitTargetOk(t: Pointer): Boolean;
procedure LBPutObj(p: Pointer);
procedure LBPutTransitShip(s: Pointer);
procedure LBPutTag(Kind: LongInt; Obj: Pointer);
function TransitList: Pointer;
function ListCount(L: Pointer): LongInt;
function ListItem(L: Pointer; i: LongInt): Pointer;
function TransitCheck(Kind: LongInt; Obj: Pointer): LongInt;
procedure TransitDiagImpl(Kind: LongInt; Obj: Pointer);
procedure TransitBeforeTransfer(Kind: LongInt);
procedure Hook_Transfer_Galaxy(Self: Pointer); register;
procedure Hook_Transfer_Player(Self: Pointer); register;

implementation


function ObjVmt(p: Pointer): PtrUInt;
begin
  if SafeReadable(p, 4) then Result := PPtrUInt(p)^ else Result := 0;
end;

procedure LBPutClassName(p: Pointer);
var vmt, nm: PtrUInt; ln, i: Integer;
begin
  vmt := ObjVmt(p);
  if (vmt = 0) or not SafeReadable(Pointer(vmt - 44), 4) then begin LBPutS('<unreadable>'); Exit; end;
  nm := PPtrUInt(vmt - 44)^;
  if not SafeReadable(Pointer(nm), 1) then begin LBPutS('<badvmt>'); Exit; end;
  ln := PByte(nm)^;
  if (ln = 0) or not SafeReadable(Pointer(nm), ln + 1) then begin LBPutS('<badvmt>'); Exit; end;
  for i := 1 to ln do LBPutC(AnsiChar(PByte(nm + PtrUInt(i))^));
end;

{ Delphi WideString field at obj+off -> cp1251 into LB (sanity-checked) }
procedure LBPutWideField(obj: Pointer; off: PtrUInt);
var w: PWideChar; bytes, n: LongInt; tmp: array[0..255] of AnsiChar;
begin
  if not SafeReadable(Pointer(PtrUInt(obj) + off), 4) then begin LBPutS('?'); Exit; end;
  w := PPointer(PtrUInt(obj) + off)^;
  if w = nil then Exit;
  if not SafeReadable(Pointer(PtrUInt(w) - 4), 4) then begin LBPutS('?'); Exit; end;
  bytes := PLongInt(PtrUInt(w) - 4)^;
  if (bytes <= 0) or (bytes > 400) or Odd(bytes) or not SafeReadable(w, bytes) then begin LBPutS('?'); Exit; end;
  n := WideCharToMultiByte(1251, 0, w, bytes div 2, @tmp[0], SizeOf(tmp) - 1, nil, nil);
  if n > 0 then begin tmp[n] := #0; LBPutS(@tmp[0]); end;
end;

function TransitTargetOk(t: Pointer): Boolean;
var v: PtrUInt;
begin
  if t = nil then Exit(True);           { skipped by the engine }
  v := ObjVmt(t);
  Result := (v = VMT_TStar) or (v = VMT_THole);
end;

{ "<Class> $ptr id=N name" -- name printed for stars (+10) and ships (+08) }
procedure LBPutObj(p: Pointer);
var v: PtrUInt;
begin
  if p = nil then begin LBPutS('nil'); Exit; end;
  LBPutClassName(p); LBPutS(' $'); LBPutHex(PtrUInt(p));
  if not SafeReadable(p, 16) then Exit;
  LBPutS(' id='); LBPutI(PLongInt(PtrUInt(p) + 4)^);
  v := ObjVmt(p);
  if v = VMT_TStar then begin LBPutS(' "'); LBPutWideField(p, $10); LBPutC('"'); end
  else if v <> VMT_THole then begin LBPutS(' w8="'); LBPutWideField(p, $08); LBPutC('"'); end;
end;

procedure LBPutTransitShip(s: Pointer);
begin
  LBPutS('ship='); LBPutObj(s);
  if not SafeReadable(s, $460) then Exit;
  LBPutS(' star=');
  if SafeReadable(PPointer(PtrUInt(s) + $24)^, $14) then
    LBPutWideField(PPointer(PtrUInt(s) + $24)^, $10);
  LBPutS(' order='); LBPutI(PByte(PtrUInt(s) + $428)^);
  LBPutS(' osd=$'); LBPutHex(PLongWord(PtrUInt(s) + $42C)^);
  LBPutS(' hyper='); LBPutI(PByte(PtrUInt(s) + $459)^);
  LBPutS(' target='); LBPutObj(PPointer(PtrUInt(s) + $430)^);
end;

procedure LBPutTag(Kind: LongInt; Obj: Pointer);
begin
  case Kind of
    0: LBPutS('day-start');
    1: begin LBPutS('star "'); LBPutWideField(Obj, $10); LBPutC('"'); end;
    2: begin LBPutS('script "'); LBPutWideField(Obj, $08); LBPutC('"'); end;
    3: LBPutS('galaxy-end');
    4: LBPutS('before transfer (galaxy job)');
    5: LBPutS('before transfer (player-star job)');
  else LBPutS('?');
  end;
end;

{ engine TList: FList@+4, FCount@+8 }
function TransitList: Pointer;
var g: Pointer;
begin
  Result := nil;
  g := PPointer(Pointer(G_Galaxy))^;
  if g <> nil then Result := PPointer(PtrUInt(g) + $15C)^;
  if not SafeReadable(Result, 12) then Result := nil;
end;

function ListCount(L: Pointer): LongInt;
begin Result := PLongInt(PtrUInt(L) + 8)^; end;

function ListItem(L: Pointer; i: LongInt): Pointer;
begin Result := PPointer(PtrUInt(PPointer(PtrUInt(L) + 4)^) + PtrUInt(i) * 4)^; end;

{ returns number of ships with a bad target }
function TransitCheck(Kind: LongInt; Obj: Pointer): LongInt;
var L: Pointer; i, j, n: Integer; s, t: Pointer; o: Byte; osd: LongInt;
begin
  Result := 0;
  if Kind = 0 then begin gTrN := 0; Exit; end;
  L := TransitList;
  if L = nil then Exit;
  n := ListCount(L);
  for i := 0 to n - 1 do
  begin
    s := ListItem(L, i);
    if not SafeReadable(s, $460) then Continue;
    t := PPointer(PtrUInt(s) + $430)^;
    o := PByte(PtrUInt(s) + $428)^;
    osd := PLongInt(PtrUInt(s) + $42C)^;
    if not TransitTargetOk(t) then Inc(Result);
    j := 0;
    while (j < gTrN) and (gTr[j].Ship <> s) do Inc(j);
    if j = gTrN then
    begin
      if gTrN <= High(gTr) then
      begin
        gTr[gTrN].Ship := s; gTr[gTrN].Target := t; gTr[gTrN].Order := o; gTr[gTrN].OSD := osd;
        Inc(gTrN);
      end;
      if not TransitTargetOk(t) then
      begin
        if gCSReady then EnterCriticalSection(gCS);
        LBReset; LBPutS('TRANSIT-ADD-BAD after '); LBPutTag(Kind, Obj); LBPutS(': ');
        LBPutTransitShip(s); LogLineEnd;
        if gCSReady then LeaveCriticalSection(gCS);
      end;
    end
    else if (gTr[j].Target <> t) or (gTr[j].Order <> o) then
    begin
      if gCSReady then EnterCriticalSection(gCS);
      LBReset; LBPutS('TRANSIT-CHANGE after '); LBPutTag(Kind, Obj);
      LBPutS(': was order='); LBPutI(gTr[j].Order); LBPutS(' osd=$'); LBPutHex(LongWord(gTr[j].OSD));
      LBPutS(' target='); LBPutObj(gTr[j].Target);
      LBPutS(' NOW '); LBPutTransitShip(s);
      if not TransitTargetOk(t) then LBPutS(' <<< BAD');
      LogLineEnd;
      if gCSReady then LeaveCriticalSection(gCS);
      gTr[j].Target := t; gTr[j].Order := o; gTr[j].OSD := osd;
    end;
  end;
end;

procedure TransitDiagImpl(Kind: LongInt; Obj: Pointer);
begin
  if gTransitDiag then TransitCheck(Kind, Obj);
end;

procedure TransitBeforeTransfer(Kind: LongInt);
var L: Pointer; bad, i: Integer;
begin
  bad := TransitCheck(Kind, nil);
  L := TransitList;
  if InterlockedExchange(gTransitFirst, 1) = 0 then
  begin
    if gCSReady then EnterCriticalSection(gCS);
    LBReset; LBPutS('TRANSIT-DIAG active, first transfer: n=');
    if L <> nil then LBPutI(ListCount(L)) else LBPutS('?');
    LogLineEnd;
    if gCSReady then LeaveCriticalSection(gCS);
  end;
  if (bad = 0) or (L = nil) then Exit;
  if gCSReady then EnterCriticalSection(gCS);
  LBReset; LBPutS('TRANSIT-DUMP '); LBPutTag(Kind, nil);
  LBPutS(': n='); LBPutI(ListCount(L)); LBPutS(' bad='); LBPutI(bad);
  if PPointer(Pointer(G_Galaxy))^ <> nil then
  begin
    LBPutS(' day='); LBPutI(PLongInt(PtrUInt(PPointer(Pointer(G_Galaxy))^) + $4C)^);
  end;
  LBPutS(' -> EInvalidCast expected'); LogLineEnd;
  for i := 0 to ListCount(L) - 1 do
  begin
    LBReset; LBPutS('  ['); LBPutI(i); LBPutS('] ');
    if SafeReadable(ListItem(L, i), $460)
        and not TransitTargetOk(PPointer(PtrUInt(ListItem(L, i)) + $430)^) then LBPutS('BAD ');
    LBPutTransitShip(ListItem(L, i)); LogLineEnd;
  end;
  if gCSReady then LeaveCriticalSection(gCS);
end;

procedure Hook_Transfer_Galaxy(Self: Pointer); register;
begin
  if gTransitDiag then TransitBeforeTransfer(4);
  OrigTransferShipsInTransit(Self);
  gTrN := 0;
end;

procedure Hook_Transfer_Player(Self: Pointer); register;
begin
  if gTransitDiag then TransitBeforeTransfer(5);
  OrigTransferShipsInTransit(Self);
  gTrN := 0;
end;

end.
