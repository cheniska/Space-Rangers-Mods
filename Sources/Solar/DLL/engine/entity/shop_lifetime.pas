unit shop_lifetime;
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface
function ShopLifetime_Install: Boolean;

implementation
uses gh_types, gh_client, sol_engine, bugfix;

type
  TBatch = function(location, ship: Pointer; force: Boolean): Pointer; register;
  TNew = function(vmt: Pointer; allocate: Byte): Pointer; register;
  TAdd = function(list, item: Pointer): LongInt; register;
  TGet = function(list: Pointer; index: LongInt): Pointer; register;
  TInsert = procedure(list: Pointer; index: LongInt; item: Pointer); register;
  TDelete = procedure(list: Pointer; index: LongInt); register;
  TFree = procedure(Self: Pointer); register;
  TBuy = procedure(Self: Pointer; force: Boolean); register;
  PBuyScope = ^TBuyScope;
  TBuyScope = record
    Batch, Source, Item: Pointer;
  end;

threadvar
  gBuilding: PPointer;
  gBuying: PBuyScope;
var
  gPlanet, gStation, gBuy: Pointer;
  gNew: TNew;
  gIndex, gAdd: TAdd;
  gGet: TGet;
  gFree: TFree;
  gDelete: TDelete;
  gInsert: TInsert;
  gReady: Boolean;

function Enabled: Boolean; inline;
begin
  Result := gReady and BugFixOn(bfResourceCleanup);
end;

function HkNew(vmt: Pointer; allocate: Byte): Pointer; register;
begin
  Result := gNew(vmt,allocate);
  if gBuilding <> nil then gBuilding^ := Result;
end;

function HkAdd(list, item: Pointer): LongInt; register;
begin
  try
    Result := gAdd(list,item);
  except
    if (gBuilding <> nil) and (list = gBuilding^) and (gIndex(list,item)<0) then gFree(item);
    raise;
  end;
end;

function BuildBatch(location, ship, original: Pointer; force: Boolean): Pointer;
var old: PPointer; pending: Pointer;
begin
  if not Enabled then Exit(TBatch(original)(location,ship,force));
  old := gBuilding;
  pending := nil;
  gBuilding := @pending;
  try
    Result := TBatch(original)(location,ship,force);
    pending := nil;
  finally
    gBuilding := old;
    if pending <> nil then gFree(pending);
  end;
end;

function HkPlanet(location, ship: Pointer; force: Boolean): Pointer; register;
begin
  Result := BuildBatch(location,ship,gPlanet,force);
end;

function HkStation(location, ship: Pointer; force: Boolean): Pointer; register;
begin
  Result := BuildBatch(location,ship,gStation,force);
end;

function BuyPlanet(location, ship: Pointer; force: Boolean): Pointer; register;
begin
  Result := HkPlanet(location,ship,force);
  if gBuying <> nil then gBuying^.Batch := Result;
end;

function BuyStation(location, ship: Pointer; force: Boolean): Pointer; register;
begin
  Result := HkStation(location,ship,force);
  if gBuying <> nil then gBuying^.Batch := Result;
end;

procedure BuyDetach(list: Pointer; index: LongInt); register;
begin
  if gBuying <> nil then
  begin
    gBuying^.Item := gGet(list,index);
    gBuying^.Source := list;
  end;
  gDelete(list,index);
end;

procedure Published(list,item: Pointer; completed: Boolean);
begin
  if (gBuying <> nil) and (gBuying^.Item = item) and
     (completed or (gIndex(list,item)>=0)) then
  begin
    gBuying^.Item := nil;
    gBuying^.Source := nil;
  end;
end;

function BuyAdd(list,item: Pointer): LongInt; register;
var completed: Boolean;
begin
  completed := False;
  try
    Result := gAdd(list,item);
    completed := True;
  finally
    Published(list,item,completed);
  end;
end;

procedure BuyInsert(list: Pointer; index: LongInt; item: Pointer); register;
var completed: Boolean;
begin
  completed := False;
  try
    gInsert(list,index,item);
    completed := True;
  finally
    Published(list,item,completed);
  end;
end;

procedure BuyFree(list: Pointer); register;
begin
  if (gBuying <> nil) and (gBuying^.Batch = list) then
  begin
    { The ordinary free runs only after ownership of the selected item was transferred. }
    gBuying^.Batch := nil;
    gBuying^.Item := nil;
    gBuying^.Source := nil;
  end;
  gFree(list);
end;

procedure ReclaimItem(const scope: TBuyScope; ship: Pointer);
var inventory: Pointer;
begin
  if scope.Item = nil then Exit;
  inventory := PPointer(PtrUInt(ship)+$3B8)^;
  if ((inventory <> nil) and (gIndex(inventory,scope.Item)>=0)) or
     (gIndex(scope.Source,scope.Item)>=0) then Exit;
  if scope.Source = scope.Batch then gFree(scope.Item)
  else
    try
      gAdd(scope.Source,scope.Item); { return a detached item to the real shop }
    except
      if gIndex(scope.Source,scope.Item)<0 then gFree(scope.Item);
    end;
end;

procedure HkBuy(Self: Pointer; force: Boolean); register;
var old: PBuyScope; scope: TBuyScope; completed: Boolean;
begin
  if not Enabled then
  begin TBuy(gBuy)(Self,force); Exit; end;
  old := gBuying;
  FillChar(scope,SizeOf(scope),0);
  completed := False;
  gBuying := @scope;
  try
    TBuy(gBuy)(Self,force);
    completed := True;
  finally
    gBuying := old;
    try
      if not completed then ReclaimItem(scope,Self);
    finally
      if scope.Batch <> nil then gFree(scope.Batch);
    end;
  end;
end;

function Bind(const name, target: AnsiString; dest: Pointer): Boolean;
begin
  Result := SolHookCallSite(Api,name,GE_OWNER,GeSym(name),GeSym(target),dest,nil)=GH_OK;
end;

function InstallHooks: Boolean;
begin
  Result := False;
  if SolHookEntryAuto(Api,'ShopLife.Planet',GE_OWNER,GeSym('ShopLife.PlanetBatch'),
    '',@HkPlanet,@gPlanet)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'ShopLife.Station',GE_OWNER,GeSym('ShopLife.StationBatch'),
    '',@HkStation,@gStation)<>GH_OK then Exit;
  Result := Bind('ShopLife.PlanetNew','F_TObjectCreate',@HkNew) and
    Bind('ShopLife.StationNew','F_TObjectCreate',@HkNew) and
    Bind('ShopLife.PlanetAddHull','F_TListAdd',@HkAdd) and
    Bind('ShopLife.PlanetAddUtility','F_TListAdd',@HkAdd) and
    Bind('ShopLife.PlanetAddWeapon','F_TListAdd',@HkAdd) and
    Bind('ShopLife.StationAddHull','F_TListAdd',@HkAdd) and
    Bind('ShopLife.StationAddUtility','F_TListAdd',@HkAdd) and
    Bind('ShopLife.StationAddWeapon','F_TListAdd',@HkAdd) and
    Bind('ShopLife.BuyPlanetBatch','ShopLife.PlanetBatch',@BuyPlanet) and
    Bind('ShopLife.BuyStationBatch','ShopLife.StationBatch',@BuyStation) and
    Bind('ShopLife.BuyDetach','F_TListDelete',@BuyDetach) and
    Bind('ShopLife.BuyAddInventory','F_TListAdd',@BuyAdd) and
    Bind('ShopLife.BuyInsertInventory','F_TEngineList_Insert',@BuyInsert) and
    Bind('ShopLife.BuyFreeBatch','F_TObjectFree',@BuyFree) and
    (SolHookEntryAuto(Api,'ShopLife.Buy',GE_OWNER,GeSym('F_TShip_BuyEquipmentAtLocation'),
      '',@HkBuy,@gBuy)=GH_OK);
end;

function ShopLifetime_Install: Boolean;
begin
  if gReady then Exit(True);
  Result := False;
  if not GeSymsOk(['ShopLife.PlanetBatch','ShopLife.StationBatch','F_TShip_BuyEquipmentAtLocation',
    'ShopLife.PlanetNew','ShopLife.StationNew','ShopLife.PlanetAddHull','ShopLife.PlanetAddUtility',
    'ShopLife.PlanetAddWeapon','ShopLife.StationAddHull','ShopLife.StationAddUtility','ShopLife.StationAddWeapon',
    'ShopLife.BuyPlanetBatch','ShopLife.BuyStationBatch','ShopLife.BuyDetach','ShopLife.BuyFreeBatch',
    'ShopLife.BuyAddInventory','ShopLife.BuyInsertInventory','F_TEngineList_Insert',
    'F_TObjectCreate','F_TObjectFree','F_TListAdd','F_TListGet','F_TListIndexOf','F_TListDelete']) then Exit;
  gNew := TNew(Pointer(GeSym('F_TObjectCreate')));
  gFree := TFree(Pointer(GeSym('F_TObjectFree')));
  gAdd := TAdd(Pointer(GeSym('F_TListAdd')));
  gGet := TGet(Pointer(GeSym('F_TListGet')));
  gIndex := TAdd(Pointer(GeSym('F_TListIndexOf')));
  gDelete := TDelete(Pointer(GeSym('F_TListDelete')));
  gInsert := TInsert(Pointer(GeSym('F_TEngineList_Insert')));
  if not InstallHooks then Exit;
  gReady := True;
  Result := True;
end;
end.
