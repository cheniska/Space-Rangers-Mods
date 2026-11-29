unit temp_list_cleanup;
{ Recover the borrowed-pointer lists owned by three native routines when a
  Delphi exception skips their ordinary Free calls. No changes to list logic. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface
function TempListCleanup_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function TempListCleanup_SelfTest: LongInt;
{$ENDIF}
implementation
uses SysUtils, gh_types, gh_client, sol_engine, bugfix;

type
  TCall = procedure(Self: Pointer); register;
  TNew = function(vmt: Pointer; allocate: Byte): Pointer; register;
  TAward = function(Self: Pointer; owner, kinds: Byte; victims: LongWord): Byte; register;
  TRoute = function(Self, destination: Pointer; fuelMargin: Boolean): Pointer; register;
  PListScope = ^TListScope;
  TListScope = record
    Previous: PListScope;
    First, Second: Pointer;
  end;

threadvar gScope: PListScope;
var
  gCreate: TNew;
  gFree: TCall;
  gTech, gRoute, gFlagship: Pointer;
  gAward: Pointer;
  gReady, gAwardReady: Boolean;

procedure PushScope(var scope: TListScope);
begin
  scope.Previous := gScope;
  scope.First := nil;
  scope.Second := nil;
  gScope := @scope;
end;

procedure PopScope(var scope: TListScope);
begin
  gScope := scope.Previous;
  try
    if scope.Second <> nil then gFree(scope.Second);
  finally
    if scope.First <> nil then gFree(scope.First);
  end;
end;

function HkCreate(vmt: Pointer; allocate: Byte): Pointer; register;
begin
  Result := gCreate(vmt,allocate);
  if gScope = nil then Exit;
  if gScope^.First = nil then gScope^.First := Result
  else gScope^.Second := Result;
end;

procedure HkFree(list: Pointer); register;
begin
  if (gScope <> nil) and (list <> nil) then
  begin
    if gScope^.First = list then gScope^.First := nil;
    if gScope^.Second = list then gScope^.Second := nil;
  end;
  gFree(list);
end;

procedure Run(Self, original: Pointer);
var scope: TListScope;
begin
  PushScope(scope);
  try
    TCall(original)(Self);
  finally
    PopScope(scope);
  end;
end;

procedure HkTech(Self: Pointer); register;
begin
  if gReady and BugFixOn(bfTempLists) then Run(Self,gTech)
  else TCall(gTech)(Self);
end;

function HkRoute(Self, destination: Pointer; fuelMargin: Boolean): Pointer; register;
var scope: TListScope;
begin
  if not (gReady and BugFixOn(bfTempLists)) then
    Exit(TRoute(gRoute)(Self,destination,fuelMargin));
  PushScope(scope);
  try
    Result := TRoute(gRoute)(Self,destination,fuelMargin);
  finally
    PopScope(scope);
  end;
end;

procedure HkFlagship(Self: Pointer); register;
begin
  if gReady and BugFixOn(bfTempLists) then Run(Self,gFlagship)
  else TCall(gFlagship)(Self);
end;

function HkAward(Self: Pointer; owner, kinds: Byte; victims: LongWord): Byte; register;
var scope: TListScope;
begin
  if not (gAwardReady and BugFixOn(bfTempLists)) then
    Exit(TAward(gAward)(Self,owner,kinds,victims));
  PushScope(scope);
  try
    Result := TAward(gAward)(Self,owner,kinds,victims);
  finally
    PopScope(scope);
  end;
end;

function BindCall(const name: AnsiString; target: PtrUInt; replacement: Pointer): Boolean;
begin
  Result := SolHookCallSite(Api,name,GE_OWNER,GeSym(name),target,replacement,nil)=GH_OK;
end;

procedure InstallAward(createTarget, freeTarget: PtrUInt);
begin
  if not GeSymsOk(['ResLife.SelectAward','ResLife.AwardCreate','ResLife.AwardFree']) then Exit;
  if not BindCall('ResLife.AwardCreate',createTarget,@HkCreate) or
     not BindCall('ResLife.AwardFree',freeTarget,@HkFree) then Exit;
  gAwardReady := SolHookEntryAuto(Api,'TempLists.Award',GE_OWNER,
    GeSym('ResLife.SelectAward'),'',@HkAward,@gAward)=GH_OK;
end;

function TempListCleanup_Install: Boolean;
var createTarget, freeTarget: PtrUInt;
begin
  if gReady then Exit(True);
  Result := False;
  if not GeSymsOk(['F_TObjectCreate','F_TObjectFree','F_TShip_RefreshTechKnowledgeAtLocation',
    'TShip.FindNextStarTowardDestination','F_ManeuverFlagship',
    'TempLists.TechCreateUse','TempLists.TechCreateRepair','TempLists.TechFreeUse','TempLists.TechFreeRepair',
    'TempLists.RouteCreate','TempLists.RouteFreeFound','TempLists.RouteFreeNone',
    'TempLists.FlagshipCreateEnemies','TempLists.FlagshipCreateAllies',
    'TempLists.FlagshipFreeEnemiesEarly','TempLists.FlagshipFreeAlliesEarly',
    'TempLists.FlagshipFreeEnemiesEnd','TempLists.FlagshipFreeAlliesEnd']) then Exit;
  createTarget := GeSym('F_TObjectCreate');
  freeTarget := GeSym('F_TObjectFree');
  gCreate := TNew(Pointer(createTarget));
  gFree := TCall(Pointer(freeTarget));
  if not BindCall('TempLists.TechCreateUse',createTarget,@HkCreate) or
     not BindCall('TempLists.TechCreateRepair',createTarget,@HkCreate) or
     not BindCall('TempLists.TechFreeUse',freeTarget,@HkFree) or
     not BindCall('TempLists.TechFreeRepair',freeTarget,@HkFree) or
     not BindCall('TempLists.RouteCreate',createTarget,@HkCreate) or
     not BindCall('TempLists.RouteFreeFound',freeTarget,@HkFree) or
     not BindCall('TempLists.RouteFreeNone',freeTarget,@HkFree) or
     not BindCall('TempLists.FlagshipCreateEnemies',createTarget,@HkCreate) or
     not BindCall('TempLists.FlagshipCreateAllies',createTarget,@HkCreate) or
     not BindCall('TempLists.FlagshipFreeEnemiesEarly',freeTarget,@HkFree) or
     not BindCall('TempLists.FlagshipFreeAlliesEarly',freeTarget,@HkFree) or
     not BindCall('TempLists.FlagshipFreeEnemiesEnd',freeTarget,@HkFree) or
     not BindCall('TempLists.FlagshipFreeAlliesEnd',freeTarget,@HkFree) then Exit;
  if SolHookEntryAuto(Api,'TempLists.Tech',GE_OWNER,GeSym('F_TShip_RefreshTechKnowledgeAtLocation'),
      '',@HkTech,@gTech)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'TempLists.Route',GE_OWNER,GeSym('TShip.FindNextStarTowardDestination'),
      '',@HkRoute,@gRoute)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'TempLists.Flagship',GE_OWNER,GeSym('F_ManeuverFlagship'),
      '',@HkFlagship,@gFlagship)<>GH_OK then Exit;
  gReady := True;
  InstallAward(createTarget,freeTarget);
  Result := True;
end;

{$IFDEF GE_TESTHOOKS}
var allocated, released, failAt: LongInt;
    live: set of 1..4;

function TestCreate(vmt: Pointer; allocate: Byte): Pointer; register;
begin
  if allocated + 1 = failAt then raise EOutOfMemory.Create('fixture');
  Inc(allocated);
  Include(live,allocated);
  Result := Pointer(PtrUInt(allocated));
end;

procedure TestFree(list: Pointer); register;
var i: LongInt;
begin
  i := LongInt(PtrUInt(list));
  if not (i in live) then raise Exception.Create('unexpected duplicate free');
  Exclude(live,i);
  Inc(released);
end;

procedure TestInner(Self: Pointer); register;
begin
  HkFree(HkCreate(nil,1));
end;

procedure TestRoutine(Self: Pointer); register;
var a,b: Pointer;
begin
  a := HkCreate(nil,1);
  b := HkCreate(nil,1);
  HkFree(a);
  Run(nil,@TestInner);
  if failAt = 4 then raise Exception.Create('after ordinary Free');
  HkFree(b);
end;

function TempListCleanup_SelfTest: LongInt;
var oldCreate: TNew; oldFree: TCall; n: LongInt;
begin
  oldCreate := gCreate; oldFree := gFree;
  gCreate := @TestCreate; gFree := @TestFree;
  try
    for n := 0 to 4 do
    begin
      allocated := 0; released := 0; failAt := n; live := [];
      try
        Run(nil,@TestRoutine);
        if n <> 0 then Exit(10+n);
      except
        if n = 0 then Exit(20);
      end;
      if (allocated <> released) or (live <> []) or (gScope <> nil) then Exit(30+n);
    end;
    Result := 0;
  finally
    gCreate := oldCreate; gFree := oldFree;
  end;
end;
{$ENDIF}
end.
