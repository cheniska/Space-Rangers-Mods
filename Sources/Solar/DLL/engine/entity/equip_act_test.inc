{ Runs the real RunEntry with synthetic lists/cache unit and mocked VM calls.
  No instruction from the game image is executed. Test DLL only. }
type
  TFakeList=record
    Vmt,Items:Pointer;
    Count,Capacity:LongInt;
    Values:array[0..15]of Pointer;
  end;
  PFakeList=^TFakeList;
var
  testLists: array[0..6] of TFakeList;
  testPtrs: array[0..6] of Pointer;
  testExpectedItem, testExpectedShip: Pointer;
  testRunCount,testSnapCount,testUnSnapCount,testFailPush,testPushCount: LongInt;
  testThrow,testContextOK,testFailAfterPush: Boolean;
function TestAdd(list,item:Pointer):LongInt; register;
begin
  Inc(testPushCount);
  if (testPushCount = testFailPush) and not testFailAfterPush then
    raise EOutOfMemory.Create('intentional stack append failure');
  Result:=PFakeList(list)^.Count;
  PFakeList(list)^.Values[Result]:=item;
  Inc(PFakeList(list)^.Count);
  if (testPushCount = testFailPush) and testFailAfterPush then
    raise EOutOfMemory.Create('intentional stack notification failure');
end;
procedure TestDel(list:Pointer;index:LongInt); register;
begin Dec(PFakeList(list)^.Count); end;
function TestGet(list:Pointer;index:LongInt):Pointer; register;
begin Result:=PFakeList(list)^.Values[index]; end;
procedure TestSnap(p:Pointer); register;
begin Inc(testSnapCount); end;
procedure TestUnSnap(p:Pointer); register;
begin Inc(testUnSnapCount); end;
function TestPlayer:Pointer;register;
begin Result:=testExpectedShip;end;
var testDestroyed: LongInt;
    testDestroyFlag: ShortInt;

function TestPlayerFailure: Pointer; register;
begin
  raise EOutOfMemory.Create('injected destroy event failure');
end;

procedure TestDestroy(item: Pointer; flag: ShortInt); register;
begin
  if item = testExpectedItem then Inc(testDestroyed);
  testDestroyFlag := flag;
end;

function TestDestroyLifetime(galaxy: PPointer): Boolean;
var oldGalaxy: PtrUInt; oldDestroy: Pointer; oldPlayer: TPlayerFn; oldReady: Boolean;
begin
  oldGalaxy := gGalaxyCell; oldDestroy := gOrigDestroy;
  oldPlayer := gPlayerFn; oldReady := gReady;
  gGalaxyCell := PtrUInt(galaxy); gOrigDestroy := @TestDestroy;
  gPlayerFn := @TestPlayerFailure; gReady := True;
  testDestroyed := 0;
  try
    try
      HkDestroy(testExpectedItem,1);
      Exit(False);
    except
      on EOutOfMemory do
        Result := (testDestroyed = 1) and (testDestroyFlag = 1);
    end;
  finally
    gGalaxyCell := oldGalaxy; gOrigDestroy := oldDestroy;
    gPlayerFn := oldPlayer; gReady := oldReady;
  end;
end;

procedure TestRun(src,code,parent:Pointer); register;
var i:LongInt;
begin
  Inc(testRunCount);
  for i:=0 to 6 do testContextOK:=testContextOK and (testLists[i].Count=1);
  testContextOK:=testContextOK and (testLists[ST_ITEM].Values[0]=testExpectedItem)
    and (testLists[ST_SHIP].Values[0]=testExpectedShip);
  testLists[ST_PARAM].Values[0]:=Pointer(99);
  if testThrow then raise Exception.Create('intentional ActCode fixture failure');
end;
var testFreed: array[0..2] of Pointer;
    testFreeCount: LongInt;

procedure TestFreeCache(cache: Pointer); register;
begin
  if testFreeCount <= High(testFreed) then testFreed[testFreeCount] := cache;
  Inc(testFreeCount);
end;

function TestCacheLifetime: Boolean;
var oldFree: TItemFn; oldCache: Pointer; oldGen, oldSlotCount: LongInt;
begin
  oldFree := gFree; oldCache := gCache; oldGen := gCacheGen; oldSlotCount := gSlotCount;
  gFree := @TestFreeCache;
  testFreeCount := 0;
  try
    gCache := Pointer(1);
    OnLangReload;
    if (gCache <> nil) or (testFreeCount <> 1) or (testFreed[0] <> Pointer(1)) then Exit(False);

    gDepth := 2;
    gCache := Pointer(2);
    OnLangReload;
    if (gCache <> Pointer(2)) or (testFreeCount <> 1) then Exit(False);
    RetireCache; { a nested callback requests a new generation }
    gCache := Pointer(3);
    OnLangReload; { another reload, with no later callback }
    FinishCallback;
    if (gCache <> Pointer(3)) or (testFreeCount <> 1) then Exit(False);
    FinishCallback;
    Result := (gCache = nil) and (Length(gRetired) = 0) and (testFreeCount = 3) and
      (testFreed[1] = Pointer(3)) and (testFreed[2] = Pointer(2));
  finally
    gFree := oldFree; gCache := oldCache; gCacheGen := oldGen; gSlotCount := oldSlotCount;
    gDepth := 0;
    gRetired := nil;
  end;
end;

function EquipAct_SelfTest:LongInt;
var
  savedStacks:array[0..6]of PtrUInt;
  cells:array[0..6]of Pointer;
  entry,item:array[0..127]of Byte;
  oldAdd:TListAddFn;oldDel:TListDelFn;oldGet:TListGetFn;
  oldSnap,oldUnSnap:TSnapFn;oldRun:TRunFn;
  i,r:LongInt; caught:Boolean;oldOwner:Pointer;oldGalaxy:PtrUInt;oldPlayer:TPlayerFn;
  ship,galaxy:array[0..1023]of Byte;galaxyPtr:Pointer;inventory:TFakeList;def:TEqDef;
begin
  Result:=0;
  savedStacks:=gStack;
  oldAdd:=gListAdd;oldDel:=gListDel;oldGet:=gListGet;
  oldSnap:=gSnap;oldUnSnap:=gUnSnap;oldRun:=gRun;
  oldOwner:=gOwnerContext;oldGalaxy:=gGalaxyCell;
  oldPlayer:=gPlayerFn;
  FillChar(entry,SizeOf(entry),0);FillChar(item,SizeOf(item),0);
  testExpectedItem:=@item;testExpectedShip:=Pointer(123);
  testRunCount:=0;testSnapCount:=0;testUnSnapCount:=0;
  testContextOK:=True;testThrow:=False;
  for i:=0 to 6 do
  begin
    FillChar(testLists[i],SizeOf(TFakeList),0);
    testLists[i].Items:=@testLists[i].Values[0];
    testPtrs[i]:=@testLists[i];cells[i]:=@testPtrs[i];gStack[i]:=PtrUInt(@cells[i]);
  end;
  gListAdd:=@TestAdd;gListDel:=@TestDel;gListGet:=@TestGet;
  gSnap:=@TestSnap;gUnSnap:=@TestUnSnap;gRun:=@TestRun;
  try
    r:=RunEntry(@item,@entry,44,testExpectedShip,nil,nil,7);
    if (r<>7)or(testRunCount<>0) then Exit(1);
    entry[ENT_OFS_ACTMASK+44 div 8]:=1 shl (44 mod 8);
    r:=RunEntry(@item,@entry,44,testExpectedShip,nil,nil,7);
    if (r<>99)or(testRunCount<>1)or not testContextOK then Exit(2);
    for i:=0 to 6 do if testLists[i].Count<>0 then Exit(3);
    testThrow:=True;caught:=False;
    try RunEntry(@item,@entry,44,testExpectedShip,nil,nil,7);
    except on E:Exception do caught:=True;end;
    if not caught then Exit(4);
    for i:=0 to 6 do if testLists[i].Count<>0 then Exit(5);
    if (testSnapCount<>2)or(testUnSnapCount<>2) then Exit(6);
    entry[ENT_OFS_ACTMASK]:=1;
    RunEntry(@item,@entry,0,testExpectedShip,nil,nil,12);
    if testRunCount<>2 then Exit(7);
    testThrow:=False;
    { Poison the galaxy cell: rejected events and known contexts must not
      touch owner discovery at all. A regression faults the test. }
    gGalaxyCell:=1;gOwnerContext:=nil;
    r:=RunCustomEntry(@item,@entry,nil,45,nil,nil,nil,7);
    if (r<>7)or(testRunCount<>2) then Exit(8);
    r:=RunCustomEntry(@item,@entry,nil,0,nil,nil,nil,12);
    if (r<>12)or(testRunCount<>2) then Exit(9);
    entry[ENT_OFS_ACTMASK+40 div 8]:=entry[ENT_OFS_ACTMASK+40 div 8] or (1 shl (40 mod 8));
    testExpectedShip:=nil;
    r:=RunCustomEntry(@item,@entry,nil,40,nil,nil,nil,7);
    if (r<>99)or(testRunCount<>3)or not testContextOK then Exit(10);
    { Equip context remains valid even after removal from inventory/cache. }
    testExpectedShip:=Pointer(123);gOwnerContext:=testExpectedShip;
    r:=RunCustomEntry(@item,@entry,nil,44,nil,nil,nil,7);
    if (r<>99)or(testRunCount<>4)or not testContextOK then Exit(11);
    gOwnerContext:=nil;
    r:=RunCustomEntry(@item,@entry,nil,44,testExpectedShip,nil,nil,7);
    if (r<>99)or(testRunCount<>5)or not testContextOK then Exit(12);
    entry[ENT_OFS_ACTMASK+49 div 8]:=1 shl (49 mod 8);
    r:=RunCustomEntry(@item,@entry,nil,49,testExpectedShip,nil,nil,7);
    if (r<>99)or(testRunCount<>6)or not testContextOK then Exit(13);
    { The rare direct item.Equip path still discovers a real inventory owner. }
    FillChar(ship,SizeOf(ship),0);FillChar(galaxy,SizeOf(galaxy),0);
    FillChar(inventory,SizeOf(inventory),0);FillChar(def,SizeOf(def),0);
    inventory.Items:=@inventory.Values[0];inventory.Count:=1;inventory.Values[0]:=@item;
    PPointer(@ship[SHIP_OFS_INVENTORY])^:=@inventory;
    PPointer(@ship[$110])^:=@item;item[ITEM_OFS_EQUIPPED]:=1;
    def.SlotName:='CargoHook';def.Kind:=0;
    testExpectedShip:=@ship;galaxyPtr:=@galaxy;gGalaxyCell:=PtrUInt(@galaxyPtr);gPlayerFn:=@TestPlayer;
    r:=RunCustomEntry(@item,@entry,@def,44,nil,nil,nil,7);
    if (r<>99)or(testRunCount<>7)or not testContextOK then Exit(14);
    for testFailAfterPush := False to True do
    for testFailPush := 1 to 7 do
    begin
      testPushCount := 0;
      try
        RunEntry(@item,@entry,44,@ship,nil,nil,7);
        Exit(15);
      except
        on E: EOutOfMemory do
          for i := Low(testLists) to High(testLists) do
            if testLists[i].Count <> 0 then Exit(16);
      end;
    end;
    if not TestCacheLifetime then Exit(17);
    if not TestDestroyLifetime(@galaxyPtr) then Exit(18);
  finally
    testFailPush := 0;
    gStack:=savedStacks;
    gListAdd:=oldAdd;gListDel:=oldDel;gListGet:=oldGet;
    gSnap:=oldSnap;gUnSnap:=oldUnSnap;gRun:=oldRun;
    gOwnerContext:=oldOwner;gGalaxyCell:=oldGalaxy;
    gPlayerFn:=oldPlayer;
  end;
end;
