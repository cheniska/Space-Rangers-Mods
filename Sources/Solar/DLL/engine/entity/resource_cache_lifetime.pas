unit resource_cache_lifetime;
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface
function ResourceCacheLifetime_Install: Boolean;

implementation
uses Windows, SysUtils, gh_types, gh_client, sol_engine, bugfix;

type
  TLock = procedure(Self: Pointer); register;
  TGet = function(Self, arg: Pointer): Pointer; register;
  TGetByKey = function(Self, key, dataClass: Pointer): Pointer; register;
  TOne = function(Self: Pointer): Pointer; register;
  TTwo = procedure(Self, arg: Pointer); register;
  TLoad = procedure(Self, buffer, option: Pointer); register;
  TEvict = procedure(force: Boolean); register;

  PCacheControl = ^TCacheControl;
  PCacheData = ^TCacheData;
  PGameCache = ^TGameCache;
  TCacheControl = packed record
    Vmt, Prev, Next: Pointer;
    Data: PCacheData;
    Key: Pointer;
    Retains: LongInt;
  end;
  TCacheData = packed record
    Vmt, Prev, Next, FirstControl, LastControl, Key: Pointer;
    Bytes: LongInt;
    Ready: THandle;
  end;
  TGameCache = packed record
    Vmt, Lock, MostRecent, LeastRecent, Root: Pointer;
    Bytes, Limit: LongInt;
  end;

var
  gOriginal: Pointer;
  gCacheCell, gHardwareCell, gTextureDisabledCell: PtrUInt;
  gEnter, gLeave, gFree: TLock;
  gFind: TGetByKey;
  gOpen: TGet;
  gAppend, gAdd, gRemove, gTouch, gAssign: TTwo;
  gEvict: TEvict;

function Method(Self: Pointer; slot: PtrUInt): Pointer; inline;
begin
  Result := PPointer(PtrUInt(PPointer(Self)^)+slot)^;
end;

procedure LoadOwned(cache: PGameCache; const key: WideString; data: PCacheData);
var sourcePath, loadOption: WideString; delimiter: LongInt; buffer: Pointer;
begin
  delimiter := Pos('?', key);
  if delimiter = 0 then sourcePath := key
  else
  begin
    sourcePath := Copy(key,1,delimiter-1);
    loadOption := Copy(key,delimiter+1,Length(key)-delimiter);
  end;
  buffer := gOpen(cache,Pointer(sourcePath));
  try
    TLoad(Method(data,0))(data,buffer,Pointer(loadOption));
  finally
    gFree(buffer);
  end;
end;

procedure CompleteLoad(cache: PGameCache; control: PCacheControl; data: PCacheData; success: Boolean);
var ready: THandle;
begin
  gEnter(cache^.Lock);
  try
    ready := data^.Ready;
    data^.Ready := 0;
    try
      if success then
      begin
        Inc(cache^.Bytes,data^.Bytes);
        gTouch(cache,data);
      end
      else
      begin
        control^.Retains := 0;
        gRemove(cache,data);
      end;
    finally
      { Waiting controls own duplicate handles. They look up the key again
        after waking and never dereference an entry removed on failure. }
      SetEvent(ready);
      CloseHandle(ready);
    end;
  finally
    gLeave(cache^.Lock);
  end;
end;

function AcquireCacheData(cache: PGameCache; control: PCacheControl; dataClass: Pointer): PCacheData;
var data: PCacheData; pending: THandle; ownLoad, loaded: Boolean;
    key: WideString;
begin
  repeat
    ownLoad := False;
    pending := 0;
    gEnter(cache^.Lock);
    try
      if control^.Retains > 0 then
      begin
        Inc(control^.Retains);
        Exit(control^.Data);
      end;
      data := control^.Data;
      if data <> nil then
      begin
        control^.Retains := 1;
        gTouch(cache,data);
        Exit(data);
      end;
      data := PCacheData(gFind(cache,control^.Key,dataClass));
      if data = nil then
      begin
        key := PWideString(@control^.Key)^;
        data := PCacheData(TOne(Method(control,$0C))(control));
        if data = nil then raise Exception.Create('Cannot create resource cache entry');
        try
          gAssign(@data^.Key,Pointer(key));
          data^.Ready := CreateEventW(nil,True,False,nil);
          if data^.Ready = 0 then RaiseLastOSError;
          gAppend(data,control);
          control^.Data := data;
          control^.Retains := 1;
          gAdd(cache,data);
          ownLoad := True;
        except
          if data^.Ready <> 0 then CloseHandle(data^.Ready);
          control^.Retains := 0;
          gFree(data);
          raise;
        end;
      end
      else if data^.Ready <> 0 then
      begin
        if not DuplicateHandle(GetCurrentProcess,data^.Ready,GetCurrentProcess,@pending,0,False,DUPLICATE_SAME_ACCESS) then
          RaiseLastOSError;
      end
      else
      begin
        gAppend(data,control);
        control^.Data := data;
        control^.Retains := 1;
        gTouch(cache,data);
        Exit(data);
      end;
    finally
      gLeave(cache^.Lock);
    end;
    if ownLoad then
    begin
      loaded := False;
      try
        LoadOwned(cache,key,data);
        loaded := True;
      finally
        CompleteLoad(cache,control,data,loaded);
      end;
      Exit(data);
    end;
    try
      if WaitForSingleObject(pending,INFINITE) <> WAIT_OBJECT_0 then RaiseLastOSError;
    finally
      CloseHandle(pending);
    end;
  until False;
end;

procedure TrimCache(cache: PGameCache);
var data, removed: PCacheData; control: PCacheControl; remaining: LongInt;
begin
  gEnter(cache^.Lock);
  try
    remaining := cache^.Bytes;
    if remaining < cache^.Limit then Exit;
    gEvict(True);
    data := PCacheData(cache^.LeastRecent);
    while (data <> nil) and (remaining >= cache^.Limit) do
    begin
      removed := data;
      data := PCacheData(removed^.Prev);
      control := PCacheControl(removed^.FirstControl);
      while (control <> nil) and (control^.Retains <= 0) do
        control := PCacheControl(control^.Next);
      if (control <> nil) or (removed^.Ready <> 0) then Continue;
      Dec(remaining,removed^.Bytes);
      Dec(cache^.Bytes,removed^.Bytes);
      gRemove(cache,removed);
    end;
  finally
    gLeave(cache^.Lock);
  end;
end;

procedure TrimAfterAcquire(cache: PGameCache; control: PCacheControl; data: PCacheData);
begin
  try
    TrimCache(cache);
  except
    gEnter(cache^.Lock);
    try
      if (control^.Data = data) and (control^.Retains > 0) then Dec(control^.Retains);
    finally
      gLeave(cache^.Lock);
    end;
    raise;
  end;
end;

function HkCacheAcquire(Self, dataClass: Pointer): Pointer; register;
var cache: PGameCache;
begin
  if not BugFixOn(bfResourceCleanup) then Exit(TGet(gOriginal)(Self,dataClass));
  cache := PGameCache(PPointer(PPointer(gCacheCell)^)^);
  if (PByte(PPointer(gHardwareCell)^)^ <> 0) and
     (PByte(PPointer(gTextureDisabledCell)^)^ = 0) then gEvict(False);
  Result := AcquireCacheData(cache,PCacheControl(Self),dataClass);
  TrimAfterAcquire(cache,PCacheControl(Self),PCacheData(Result));
end;

function ResourceCacheLifetime_Install: Boolean;
begin
  if gOriginal <> nil then Exit(True);
  Result := False;
  if not GeSymsOk(['ResLife.CacheAcquireConfig','ResLife.LockEnter','ResLife.LockLeave',
    'ResLife.CacheFind','ResLife.CacheOpenBuffer','ResLife.CacheAppendControl',
    'ResLife.CacheAdd','ResLife.CacheRemove','ResLife.CacheTouch',
    'ResLife.EvictTextures','ResLife.TextureManagerDisabledCell','ScriptRuntime.CacheRootCell',
    'Gfx.HardwareRenderingEnabledCell','F_TObjectFree','F_WStrAsg']) then Exit;
  gCacheCell := GeSym('ScriptRuntime.CacheRootCell');
  gHardwareCell := GeSym('Gfx.HardwareRenderingEnabledCell');
  gTextureDisabledCell := GeSym('ResLife.TextureManagerDisabledCell');
  gEnter := TLock(Pointer(GeSym('ResLife.LockEnter')));
  gLeave := TLock(Pointer(GeSym('ResLife.LockLeave')));
  gFree := TLock(Pointer(GeSym('F_TObjectFree')));
  gFind := TGetByKey(Pointer(GeSym('ResLife.CacheFind')));
  gOpen := TGet(Pointer(GeSym('ResLife.CacheOpenBuffer')));
  gAppend := TTwo(Pointer(GeSym('ResLife.CacheAppendControl')));
  gAdd := TTwo(Pointer(GeSym('ResLife.CacheAdd')));
  gRemove := TTwo(Pointer(GeSym('ResLife.CacheRemove')));
  gTouch := TTwo(Pointer(GeSym('ResLife.CacheTouch')));
  gAssign := TTwo(Pointer(GeSym('F_WStrAsg')));
  gEvict := TEvict(Pointer(GeSym('ResLife.EvictTextures')));
  Result := SolHookEntryAuto(Api,'ResourceLifetime.CacheAcquire',GE_OWNER,
    GeSym('ResLife.CacheAcquireConfig'),'',@HkCacheAcquire,@gOriginal)=GH_OK;
end;
end.
