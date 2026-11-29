unit resource_lifetime;
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface
function ResourceLifetime_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function ResourceLifetime_SelfTest: LongInt;
{$ENDIF}

implementation
uses Windows, SysUtils, gh_types, gh_client, sol_engine, bugfix;

type
  TVoid = procedure(Self: Pointer); register;
  TQuery = function(Self: Pointer): LongInt; register;
  TPackOpen = function(Self, path: Pointer; access: DWORD): LongInt; register;
  TCollectionOpen = function(Self, path: Pointer; access: DWORD; first: Boolean): LongInt; register;
  TCloseSlot = function(Self: Pointer; index: LongInt): Boolean; register;
  TReadEntry = procedure(Self, entry, dest: Pointer); register;
  TSeek = function(Self: Pointer; offset: Cardinal; origin: LongInt): Cardinal; register;
  TReadChunk = procedure(Self, source: Pointer; count: LongInt); register;
  TVerify = procedure(path: Pointer); register;
  POpenSlot = ^TOpenSlot;
  TOpenSlot = packed record
    Handle: THandle;
    Available: Boolean;
    StartOffset, CurrentOffset, DataSize: Cardinal;
    Compressed, Expanded: Pointer;
    Chained: Boolean;
    BlockIndex: LongInt;
  end;

var
  gPackOpen, gFileSize, gReadEntry, gCollectionOpen, gCacheRead: Pointer;
  gFindFree: TQuery;
  gCloseSlot: TCloseSlot;
  gEnter, gLeave, gAcquire, gRelease, gFree: TVoid;
  gSeek: TSeek;
  gReadChunk: TReadChunk;
  gVerify: TVerify;
  gPackageLock: PtrUInt;
  gReady: Boolean;

function Enabled: Boolean; inline;
begin
  Result := gReady and BugFixOn(bfResourceCleanup);
end;

procedure RollbackSlot(pack: Pointer; index: LongInt; slot: POpenSlot; const previous: TOpenSlot);
begin
  if not slot^.Available then
    gCloseSlot(pack,index)
  else if (slot^.Handle <> previous.Handle) and
          (slot^.Handle <> INVALID_HANDLE_VALUE) then
    CloseHandle(slot^.Handle); { Loose-file open can fail after CreateFile and before marking the slot busy. }
  slot^ := previous;
end;

function OpenPack(pack, path: Pointer; access: DWORD): LongInt;
var index: LongInt; slot: POpenSlot; previous: TOpenSlot;
begin
  index := gFindFree(pack);
  if index < 0 then Exit(TPackOpen(gPackOpen)(pack,path,access));
  { 6ADF851C: OpenSlots at +1C, 16 packed entries of 1E bytes. Both
    routines run under the caller's package lock. Only the first free slot can change. }
  slot := POpenSlot(PtrUInt(pack)+$1C+PtrUInt(index)*SizeOf(TOpenSlot));
  previous := slot^;
  try
    Result := TPackOpen(gPackOpen)(pack,path,access);
  except
    RollbackSlot(pack,index,slot,previous);
    raise;
  end;
end;

function HkPackOpen(Self, path: Pointer; access: DWORD): LongInt; register;
begin
  if Enabled then Exit(OpenPack(Self,path,access));
  Result := TPackOpen(gPackOpen)(Self,path,access);
end;

function HkCollectionOpen(Self, path: Pointer; access: DWORD; first: Boolean): LongInt; register;
begin
  try
    Result := TCollectionOpen(gCollectionOpen)(Self,path,access,first);
  except
    { These three sites run after Enter and before the caller's Leave. }
    if Enabled then gLeave(PPointer(PPointer(gPackageLock)^)^);
    raise;
  end;
end;

function HkFileSize(Self: Pointer): LongInt; register;
var depth: LongInt;
begin
  if not Enabled then Exit(TQuery(gFileSize)(Self));
  depth := PLongInt(PtrUInt(Self)+8)^;
  try
    Result := TQuery(gFileSize)(Self);
  except
    if PLongInt(PtrUInt(Self)+8)^ > depth then gRelease(Self);
    raise;
  end;
end;

procedure ReadEntry(Self, entry, dest: Pointer);
var lock, file_: Pointer; offset: Cardinal; size: LongInt;
begin
  file_ := PPointer(PtrUInt(PPointer(PtrUInt(entry)+$18)^)+$0C)^;
  gVerify(PPointer(PtrUInt(file_)+$0C)^);
  lock := PPointer(PtrUInt(Self)+4)^;
  gEnter(lock);
  try
    gAcquire(file_);
    try
      offset := PCardinal(PtrUInt(entry)+$1C)^;
      if offset <> 0 then gSeek(file_,offset,FILE_BEGIN);
      size := PLongInt(PtrUInt(entry)+$20)^;
      if size < 0 then size := HkFileSize(file_) - LongInt(offset);
      gReadChunk(dest,file_,size);
    finally
      gRelease(file_);
    end;
  finally
    gLeave(lock);
  end;
end;

procedure HkReadEntry(Self, entry, dest: Pointer); register;
begin
  if Enabled then ReadEntry(Self,entry,dest)
  else TReadEntry(gReadEntry)(Self,entry,dest);
end;

procedure HkCacheRead(Self, path, dest: Pointer); register;
begin
  try
    TReadEntry(gCacheRead)(Self,path,dest);
  except
    if Enabled then gFree(dest);
    raise;
  end;
end;

function InstallOpenCalls: Boolean;
begin
  Result := (SolHookCallSite(Api,'ResourceLifetime.OpenReadWrite',GE_OWNER,
    GeSym('ResLife.OpenReadWriteCall'),GeSym('ResLife.CollectionOpen'),@HkCollectionOpen,@gCollectionOpen)=GH_OK) and
    (SolHookCallSite(Api,'ResourceLifetime.OpenRead',GE_OWNER,
    GeSym('ResLife.OpenReadCall'),GeSym('ResLife.CollectionOpen'),@HkCollectionOpen,nil)=GH_OK) and
    (SolHookCallSite(Api,'ResourceLifetime.OpenTryRead',GE_OWNER,
    GeSym('ResLife.OpenTryReadCall'),GeSym('ResLife.CollectionOpen'),@HkCollectionOpen,nil)=GH_OK);
end;

function ResourceLifetime_Install: Boolean;
begin
  if gReady then Exit(True);
  Result := False;
  if not GeSymsOk(['ResLife.PackOpen','ResLife.PackFindSlot','ResLife.PackCloseSlot','ResLife.PackageLockCell',
    'ResLife.LockEnter','ResLife.LockLeave','ResLife.CollectionOpen','ResLife.OpenReadWriteCall',
    'ResLife.OpenReadCall','ResLife.OpenTryReadCall','ResLife.ReadEntry','ResLife.VerifyChecksum',
    'ResLife.FileSeek','ResLife.ReadChunk','ResLife.CacheReadCall','TDataEC.ReadBufferByPath','F_TObjectFree',
    'ScriptRuntime.TFileEC.GetSize','ScriptRuntime.TFileEC.AcquireReadWriteHandle',
    'ScriptRuntime.TFileEC.ReleaseHandle']) then Exit;
  gFindFree := TQuery(Pointer(GeSym('ResLife.PackFindSlot')));
  gCloseSlot := TCloseSlot(Pointer(GeSym('ResLife.PackCloseSlot')));
  gPackageLock := GeSym('ResLife.PackageLockCell');
  gEnter := TVoid(Pointer(GeSym('ResLife.LockEnter')));
  gLeave := TVoid(Pointer(GeSym('ResLife.LockLeave')));
  gVerify := TVerify(Pointer(GeSym('ResLife.VerifyChecksum')));
  gAcquire := TVoid(Pointer(GeSym('ScriptRuntime.TFileEC.AcquireReadWriteHandle')));
  gRelease := TVoid(Pointer(GeSym('ScriptRuntime.TFileEC.ReleaseHandle')));
  gSeek := TSeek(Pointer(GeSym('ResLife.FileSeek')));
  gReadChunk := TReadChunk(Pointer(GeSym('ResLife.ReadChunk')));
  gFree := TVoid(Pointer(GeSym('F_TObjectFree')));
  if not InstallOpenCalls then Exit;
  if SolHookEntryAuto(Api,'ResourceLifetime.PackOpen',GE_OWNER,GeSym('ResLife.PackOpen'),
    '',@HkPackOpen,@gPackOpen)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'ResourceLifetime.FileSize',GE_OWNER,GeSym('ScriptRuntime.TFileEC.GetSize'),
    '',@HkFileSize,@gFileSize)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'ResourceLifetime.ReadEntry',GE_OWNER,GeSym('ResLife.ReadEntry'),
    '',@HkReadEntry,@gReadEntry)<>GH_OK then Exit;
  if SolHookCallSite(Api,'ResourceLifetime.CacheRead',GE_OWNER,
    GeSym('ResLife.CacheReadCall'),GeSym('TDataEC.ReadBufferByPath'),@HkCacheRead,@gCacheRead)<>GH_OK then Exit;
  gReady := True;
  Result := True;
end;

{$IFDEF GE_TESTHOOKS}
var
  testCloses: LongInt;

function TestClose(pack: Pointer; index: LongInt): Boolean; register;
begin
  Inc(testCloses);
  Result := index=3;
end;

function ResourceLifetime_SelfTest: LongInt;
var previous, slot: TOpenSlot; savedClose: TCloseSlot;
begin
  if SizeOf(TOpenSlot)<>$1E then Exit(1);
  FillChar(previous,SizeOf(previous),0);
  previous.Available := True;
  previous.Handle := INVALID_HANDLE_VALUE;
  slot := previous;
  slot.Available := False;
  slot.Compressed := Pointer(99);
  savedClose := gCloseSlot;
  gCloseSlot := @TestClose;
  testCloses := 0;
  try
    RollbackSlot(nil,3,@slot,previous);
    if (testCloses<>1) or not slot.Available or (slot.Compressed<>nil) then Exit(2);
    RollbackSlot(nil,3,@slot,previous);
    if testCloses<>1 then Exit(3);
    Result := 0;
  finally
    gCloseSlot := savedClose;
  end;
end;
{$ENDIF}
end.
