{ Execute the production runner against synthetic VM stacks. Verify nested
  activations, parameter results and exception cleanup without game code. }
type
  TUseTestList=record
    Vmt,Items:Pointer;
    Count,Capacity:LongInt;
    Values:array[0..15]of Pointer;
  end;
  PUseTestList=^TUseTestList;
var
  useTestShips,useTestParams:TUseTestList;
  useTestItem:Pointer;
  useTestLevel,useTestCalls,useTestSnaps,useTestUnSnaps:LongInt;
  useTestThrow,useTestOK:Boolean;
function UseTestAdd(List,Item:Pointer):LongInt;register;
begin Result:=PUseTestList(List)^.Count;PUseTestList(List)^.Values[Result]:=Item;Inc(PUseTestList(List)^.Count);end;
procedure UseTestDel(List:Pointer;Index:LongInt);register;
begin Dec(PUseTestList(List)^.Count);end;
function UseTestGet(List:Pointer;Index:LongInt):Pointer;register;
begin Result:=PUseTestList(List)^.Values[Index];end;
procedure UseTestSnap(p:Pointer);register;
begin Inc(useTestSnaps);end;
procedure UseTestUnSnap(p:Pointer);register;
begin Inc(useTestUnSnaps);end;
procedure UseTestExecute(Source,Scope:Pointer);register;
var old:Pointer;r:LongInt;
begin
  Inc(useTestCalls);Inc(useTestLevel);
  useTestOK:=useTestOK and (useTestShips.Count=useTestLevel) and
    (useTestParams.Count=useTestLevel) and (Scope=nil);
  if useTestLevel=1 then
  begin
    useTestOK:=useTestOK and (useTestItem=Pointer(11)) and (useTestShips.Values[0]=Pointer(22));
    old:=useTestItem;
    r:=RunCode(Pointer(33),Pointer(44),'nested');
    useTestOK:=useTestOK and (r=72) and (useTestItem=old) and (useTestShips.Count=1);
  end
  else useTestOK:=useTestOK and (useTestItem=Pointer(33)) and (useTestShips.Values[1]=Pointer(44));
  useTestParams.Values[useTestLevel-1]:=Pointer(70+useTestLevel);
  Dec(useTestLevel);
  if useTestThrow then raise Exception.Create('intentional nested UseCode fixture failure');
end;
function EquipUse_SelfTest:LongInt;
var
  oldAdd:TListAddFn;oldDel:TListDelFn;oldGet:TListGetFn;
  oldSnap,oldUnSnap:TSnapFn;oldExecute:TExecuteFn;
  oldUse,oldShips,oldParams:PtrUInt;
  usePtr,shipsPtr,paramsPtr,shipsCell,paramsCell:Pointer;
  r:LongInt;caught:Boolean;
begin
  Result:=0;oldAdd:=gAdd;oldDel:=gDelete;oldGet:=gGet;
  oldSnap:=gSnap;oldUnSnap:=gUnSnap;oldExecute:=gExecute;
  oldUse:=gUseCell;oldShips:=gShipStackCell;oldParams:=gParamStackCell;
  FillChar(useTestShips,SizeOf(useTestShips),0);FillChar(useTestParams,SizeOf(useTestParams),0);
  shipsPtr:=@useTestShips;paramsPtr:=@useTestParams;
  shipsCell:=@shipsPtr;paramsCell:=@paramsPtr;
  useTestItem:=Pointer(99);usePtr:=@useTestItem;
  gShipStackCell:=PtrUInt(@shipsCell);gParamStackCell:=PtrUInt(@paramsCell);gUseCell:=PtrUInt(@usePtr);
  gAdd:=@UseTestAdd;gDelete:=@UseTestDel;gGet:=@UseTestGet;
  gSnap:=@UseTestSnap;gUnSnap:=@UseTestUnSnap;gExecute:=@UseTestExecute;
  useTestLevel:=0;useTestCalls:=0;useTestSnaps:=0;useTestUnSnaps:=0;
  useTestOK:=True;useTestThrow:=False;
  try
    r:=RunCode(Pointer(11),Pointer(22),'outer');
    if (r<>71) or not useTestOK or (useTestCalls<>2) then Exit(1);
    if (useTestShips.Count<>0) or (useTestParams.Count<>0) or (useTestItem<>Pointer(99)) then Exit(2);
    if (useTestSnaps<>2) or (useTestUnSnaps<>2) then Exit(3);
    useTestThrow:=True;caught:=False;
    try RunCode(Pointer(11),Pointer(22),'throw');except caught:=True;end;
    if not caught then Exit(4);
    if (useTestShips.Count<>0) or (useTestParams.Count<>0) or (useTestItem<>Pointer(99)) then Exit(5);
    if useTestSnaps<>useTestUnSnaps then Exit(6);
  finally
    gAdd:=oldAdd;gDelete:=oldDel;gGet:=oldGet;
    gSnap:=oldSnap;gUnSnap:=oldUnSnap;gExecute:=oldExecute;
    gUseCell:=oldUse;gShipStackCell:=oldShips;gParamStackCell:=oldParams;
  end;
end;
