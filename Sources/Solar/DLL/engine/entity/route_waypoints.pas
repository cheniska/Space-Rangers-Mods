unit route_waypoints;
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface
function RouteWaypoints_Install: Boolean;
procedure RouteWaypoints_Clear;
procedure RouteWaypoints_OnFrame(Form: Pointer);
function RouteWaypoints_TestInternalMove: Boolean;

implementation
uses Windows, gh_types, gh_client, sol_engine, sol_lang, nd_core, gi_tree;

const
  MAX_WAYPOINTS = 32;
  FULL_PATH_NODE_LIMIT = 999999; { aGalaxyStruct.FullPathNodeLimit }
  MAP_CURSOR_OBJECT = $114;     { TfStarMap.CursorObject }
  MAP_CONTROLS = $1F4;          { TfStarMap.MapControls }
  MAP_MODE = $D8;               { TfStarMap.Mode: 1 = orders, 2 = turn playback }
  SHIP_JUMP_PATH_COMMITTED = $444; { TShip.JumpDeparturePathCommitted }
  GAI_CYCLE_CALLBACK = $158;    { TgaiGI.CycleCompleteCallback, method pair }
  ROUTE_MARKER_TAG = $534F4C52;
  MAP_ANIMATION_TAG = 102;      { TfStarMap.AddMapAnimation sets TObjectGI.UserValue }
  PLAYER_PATH_DEPTH = 12.0;     { UnitPathEndDepth, GlobalsV.pas; checked by ClearPathOverlay }

type
  TPointF = packed record X, Y: Single; end;
  PPointF = ^TPointF;
  TFnPlayer = function: Pointer; register;
  TFnBuildPath = procedure(Self: Pointer; MaxNodes: LongInt); register;
  TFnMapClick = procedure(Self, Sender: Pointer; KeyState: Cardinal; Point: Pointer); register;
  TFnMove = procedure(Self, Destination: Pointer; Absolute: Boolean); register;
  TFnNone = procedure(Self: Pointer; OverrideScriptOrder: Boolean); register;
  TFnClearOverlay = procedure(Self: Pointer; PlayerPath: Boolean); register;
  TFnBuildOverlay = procedure(Self, Ship: Pointer; DelayEndImage: Boolean; ImagePath: Pointer); register;
  TFnMapAnim = procedure(Self, Position, ImagePath: Pointer; DelayMs: LongInt); register;
  TFnFree = procedure(Self: Pointer); register;
  TFnActive = procedure(Self: Pointer; Value: Byte); register;
  TFnAppendNode = procedure(Path: Pointer); register;
  TFnPathCreate = function(ClassRef: Pointer; NewInstance: Byte): Pointer; register;

var
  gOrigClick, gOrigMove, gOrigNone, gOrigBuildOverlay: Pointer;
  gClearOverlay: PtrUInt;
  gMapAnim: PtrUInt;
  gPlayerFn, gBuildPath, gAppendNode, gPathCreate, gPathClassRef: PtrUInt;
  gFree: PtrUInt;
  gInstalled: Boolean;
  gQueue: array[0..MAX_WAYPOINTS - 1] of TPointF;
  gCount: LongInt;
  gPlayer: TShip;
  gStar: TStar;
  gDirty: Boolean;
  gMarkersVisible: Boolean;
threadvar
  gInShiftClick, gCapturing: Boolean;
  gPoint: TPointF;

function RoutesOn: Boolean; forward;

procedure ClearQueue;
begin
  gCount := 0;
  gPlayer := nil;
  gStar := nil;
  gDirty := True;
end;

function MapPanel(Form: Pointer): Pointer;
begin
  Result := PPointer(PtrUInt(Form) + MAP_CONTROLS)^;
end;

procedure RemoveMarkers(Form: Pointer);
var Panel, Child, NextChild: Pointer; N: LongInt;
begin
  Panel := MapPanel(Form);
  if not GiValid(Panel) then Exit;
  Child := GiFirstChild(Panel);
  N := 0;
  while GiValid(Child) and (N < GI_MAX_SIBLINGS) do
  begin
    NextChild := GiNextSibling(Child);
    if GiUserValue(Child) = ROUTE_MARKER_TAG then
    begin
      TFnActive(PPointer(PPointer(Child)^ + $28)^)(Child, 0);
      TFnFree(Pointer(gFree))(Child);
    end;
    Child := NextChild;
    Inc(N);
  end;
  gMarkersVisible := False;
end;

procedure DrawMarkers(Form, CurrentTarget: Pointer);
var Panel, Child, Marker: Pointer; I, N, X, Y: LongInt;
    ImagePath: WideString; Target: Pointer;
begin
  RemoveMarkers(Form);
  if (gCount <= 0) or not RoutesOn then Exit;
  Panel := MapPanel(Form);
  if not GiValid(Panel) then Exit;
  ImagePath := 'Bm.PI.PathEndMove';
  { The final point already has the vanilla PathEndMove image. }
  for I := -1 to gCount - 2 do
  begin
    if I < 0 then Target := CurrentTarget else Target := @gQueue[I];
    X := Trunc(PPointF(Target)^.X);
    Y := Trunc(PPointF(Target)^.Y);
    TFnMapAnim(Pointer(gMapAnim))(Form, Target, Pointer(ImagePath), 0);
    Marker := nil;
    Child := GiFirstChild(Panel);
    N := 0;
    while GiValid(Child) and (N < GI_MAX_SIBLINGS) do
    begin
      if (GiUserValue(Child) = MAP_ANIMATION_TAG) and
         (GiLocalPos(Child)^.X = X) and (GiLocalPos(Child)^.Y = Y) then
      begin Marker := Child; Break; end;
      Child := GiNextSibling(Child);
      Inc(N);
    end;
    if not GiValid(Marker) then
    begin
      GeLogNum('Routes', 'MARKER_NOT_FOUND', X, Y);
      Exit;
    end;
    { The vanilla animation frees itself after a cycle. Keep the game's own
      marker image alive and let ClearPathOverlay remove it with player path. }
    PPointer(PtrUInt(Marker) + GAI_CYCLE_CALLBACK)^ := nil;
    PPointer(PtrUInt(Marker) + GAI_CYCLE_CALLBACK + SizeOf(Pointer))^ := nil;
    PLongInt(PtrUInt(Marker) + GI_OFS_USERV)^ := ROUTE_MARKER_TAG;
    { ClearPathOverlay compares this Double directly with UnitPathEndDepth.
      Keep the IAnim sibling order; changing the field is enough for cleanup. }
    PDouble(PtrUInt(Marker) + $38)^ := PLAYER_PATH_DEPTH;
    gMarkersVisible := True;
  end;
end;

procedure RouteWaypoints_Clear;
begin ClearQueue; end;

function RoutesOn: Boolean;
begin Result := gInstalled and (LangGetInt('DLLSettings.Routes.Enable', 0) <> 0); end;

function PlayerShip: Pointer;
begin Result := TFnPlayer(Pointer(gPlayerFn))(); end;

procedure HkBuildOverlay(Self, Ship: Pointer; DelayEndImage: Boolean; ImagePath: Pointer); register;
var S: TShip; OldPath, PreviewPath, LegPath: Pointer; OldDestination: TPointF;
    OldPosition: TPointF; OldDirection, OldSpeed: Double; OldJumpCommitted: Byte;
    SourceNode, PreviewNode: nd_core.PSPathNode; I, N: LongInt;
begin
  if Ship <> PlayerShip then
  begin
    TFnBuildOverlay(gOrigBuildOverlay)(Self, Ship, DelayEndImage, ImagePath);
    Exit;
  end;
  RemoveMarkers(Self);
  if (gCount <= 0) or (Ship <> Pointer(gPlayer)) or not RoutesOn or
     (PByte(PtrUInt(Self) + MAP_MODE)^ <> 1) then
  begin
    TFnBuildOverlay(gOrigBuildOverlay)(Self, Ship, DelayEndImage, ImagePath);
    if PByte(PtrUInt(Self) + MAP_MODE)^ = 1 then gDirty := False;
    Exit;
  end;
  S := TShip(Ship);
  OldPath := S.MovementPath;
  if (OldPath = nil) or (TSPath(OldPath).ActiveHead = nil) then
  begin
    TFnBuildOverlay(gOrigBuildOverlay)(Self, Ship, DelayEndImage, ImagePath);
    Exit;
  end;
  PreviewPath := TFnPathCreate(Pointer(gPathCreate))(PPointer(gPathClassRef)^, 1);
  if PreviewPath = nil then
  begin
    TFnBuildOverlay(gOrigBuildOverlay)(Self, Ship, DelayEndImage, ImagePath);
    Exit;
  end;
  OldDestination.X := S.OrderDestinationX;
  OldDestination.Y := S.OrderDestinationY;
  OldPosition.X := S.PositionX;
  OldPosition.Y := S.PositionY;
  OldDirection := S.MovementDirection;
  OldSpeed := S.MovementSpeed;
  OldJumpCommitted := PByte(PtrUInt(S) + SHIP_JUMP_PATH_COMMITTED)^;
  try
    SourceNode := TSPath(OldPath).ActiveHead;
    N := 0;
    while (SourceNode <> nil) and (N < FULL_PATH_NODE_LIMIT) do
    begin
      TFnAppendNode(Pointer(gAppendNode))(PreviewPath);
      PreviewNode := TSPath(PreviewPath).ActiveTail;
      PreviewNode^.PositionX := SourceNode^.PositionX;
      PreviewNode^.PositionY := SourceNode^.PositionY;
      PreviewNode^.Heading := SourceNode^.Heading;
      SourceNode := SourceNode^.Next;
      Inc(N);
    end;
    { A new OrderMove starts with an empty path. Recalculate each queued leg
      separately, so the vanilla turn padding and steering apply at every
      waypoint; then concatenate the resulting native nodes for display. }
    for I := 0 to gCount - 1 do
    begin
      if (TSPath(PreviewPath).ActiveTail = nil) or
         (TSPath(PreviewPath).NodeCount >= FULL_PATH_NODE_LIMIT) then Break;
      LegPath := TFnPathCreate(Pointer(gPathCreate))(PPointer(gPathClassRef)^, 1);
      if LegPath = nil then Break;
      try
        S.PositionX := TSPath(PreviewPath).ActiveTail^.PositionX;
        S.PositionY := TSPath(PreviewPath).ActiveTail^.PositionY;
        S.MovementDirection := TSPath(PreviewPath).ActiveTail^.Heading;
        S.OrderDestinationX := gQueue[I].X;
        S.OrderDestinationY := gQueue[I].Y;
        S.MovementPath := LegPath;
        TFnBuildPath(Pointer(gBuildPath))(S, FULL_PATH_NODE_LIMIT);
        SourceNode := TSPath(LegPath).ActiveHead;
        while (SourceNode <> nil) and
              (TSPath(PreviewPath).NodeCount < FULL_PATH_NODE_LIMIT) do
        begin
          TFnAppendNode(Pointer(gAppendNode))(PreviewPath);
          PreviewNode := TSPath(PreviewPath).ActiveTail;
          PreviewNode^.PositionX := SourceNode^.PositionX;
          PreviewNode^.PositionY := SourceNode^.PositionY;
          PreviewNode^.Heading := SourceNode^.Heading;
          SourceNode := SourceNode^.Next;
        end;
      finally
        S.MovementPath := PreviewPath;
        TFnFree(Pointer(gFree))(LegPath);
      end;
    end;
    S.PositionX := OldPosition.X;
    S.PositionY := OldPosition.Y;
    S.MovementDirection := OldDirection;
    S.MovementSpeed := OldSpeed;
    PByte(PtrUInt(S) + SHIP_JUMP_PATH_COMMITTED)^ := OldJumpCommitted;
    S.OrderDestinationX := gQueue[gCount - 1].X;
    S.OrderDestinationY := gQueue[gCount - 1].Y;
    TFnBuildOverlay(gOrigBuildOverlay)(Self, Ship, DelayEndImage, ImagePath);
  finally
    S.MovementPath := OldPath;
    S.PositionX := OldPosition.X;
    S.PositionY := OldPosition.Y;
    S.MovementDirection := OldDirection;
    S.MovementSpeed := OldSpeed;
    PByte(PtrUInt(S) + SHIP_JUMP_PATH_COMMITTED)^ := OldJumpCommitted;
    S.OrderDestinationX := OldDestination.X;
    S.OrderDestinationY := OldDestination.Y;
    TFnFree(Pointer(gFree))(PreviewPath);
  end;
  DrawMarkers(Self, @OldDestination);
  gDirty := False;
end;

procedure RouteWaypoints_OnFrame(Form: Pointer);
var Ship: Pointer; EmptyPath: WideString;
begin
  if not gInstalled then Exit;
  if PByte(PtrUInt(Form) + MAP_MODE)^ <> 1 then
  begin
    { Playback can start without changing the queue. Remove every queued
      endpoint once, then rebuild the preview when orders mode returns. }
    if gMarkersVisible then
    begin
      RemoveMarkers(Form);
      gDirty := True;
    end;
    Exit;
  end;
  if not gDirty then Exit;
  gDirty := False;
  RemoveMarkers(Form);
  Ship := PlayerShip;
  if Ship = nil then Exit;
  TFnClearOverlay(Pointer(gClearOverlay))(Form, True);
  EmptyPath := '';
  HkBuildOverlay(Form, Ship, False, Pointer(EmptyPath));
end;

procedure HkMove(Self, Destination: Pointer; Absolute: Boolean); register;
begin
  if (gCount > 0) or gCapturing then
  begin
    if Self = PlayerShip then
    begin
      if not gInShiftClick then ClearQueue;
      if gCapturing and (Destination <> nil) and not Absolute then
      begin
        gPoint := PPointF(Destination)^;
        gCapturing := False;
      end;
    end;
  end;
  TFnMove(gOrigMove)(Self, Destination, Absolute);
end;

var gTestPlayer: Pointer;
function TestPlayer: Pointer; register;
begin Result := gTestPlayer; end;
procedure TestMove(Self, Destination: Pointer; Absolute: Boolean); register;
begin end;

function RouteWaypoints_TestInternalMove: Boolean;
var SavePlayerFn: PtrUInt; SaveOrigMove: Pointer; SaveCount: LongInt;
    SavePlayer: TShip; SaveStar: TStar; SaveInClick: Boolean;
begin
  SavePlayerFn := gPlayerFn;
  SaveOrigMove := gOrigMove;
  SaveCount := gCount;
  SavePlayer := gPlayer;
  SaveStar := gStar;
  SaveInClick := gInShiftClick;
  try
    gTestPlayer := Pointer(PtrUInt($12345678));
    gPlayerFn := PtrUInt(@TestPlayer);
    gOrigMove := @TestMove;
    gCount := 2;
    gInShiftClick := True;
    HkMove(gTestPlayer, nil, False);
    Result := gCount = 2;
    gInShiftClick := False;
    HkMove(gTestPlayer, nil, False);
    Result := Result and (gCount = 0);
  finally
    gPlayerFn := SavePlayerFn;
    gOrigMove := SaveOrigMove;
    gCount := SaveCount;
    gPlayer := SavePlayer;
    gStar := SaveStar;
    gInShiftClick := SaveInClick;
    gTestPlayer := nil;
  end;
end;

procedure HkNone(Self: Pointer; OverrideScriptOrder: Boolean); register;
var S: TShip; Reached: Boolean; P: TPointF; I: LongInt;
begin
  S := TShip(Self);
  Reached := (gCount > 0) and (S = gPlayer) and not gInShiftClick and
    RoutesOn and (Self = PlayerShip) and (S.CurrentStar = gStar) and
    (S.Order = 1) and (S.PositionX = S.OrderDestinationX) and
    (S.PositionY = S.OrderDestinationY);
  TFnNone(gOrigNone)(Self, OverrideScriptOrder);
  if not Reached then
  begin
    if not gInShiftClick and (S = gPlayer) and (gCount > 0) then ClearQueue;
    Exit;
  end;
  if S.Order <> 0 then begin ClearQueue; Exit; end;
  P := gQueue[0];
  GeLogNum('Routes', 'NEXT_WAYPOINT', gCount, Round(P.X));
  for I := 1 to gCount - 1 do gQueue[I - 1] := gQueue[I];
  Dec(gCount);
  gDirty := True;
  TFnMove(gOrigMove)(Self, @P, False);
  if S.Order <> 1 then begin ClearQueue; Exit; end;
  TFnBuildPath(Pointer(gBuildPath))(Self, FULL_PATH_NODE_LIMIT);
  if (S.Order <> 1) or (S.MovementPath = nil) or
     (TSPath(S.MovementPath).ActiveHead = nil) then ClearQueue;
end;

procedure HkMapClick(Self, Sender: Pointer; KeyState: Cardinal; Point: Pointer); register;
var S: TShip; OldTarget: TPointF; Captured: Boolean; NewPoint: TPointF;
    OldOrder: Byte; Enabled: Boolean; PathReady: Boolean;
begin
  Enabled := RoutesOn;
  GeLogNum('Routes', 'MAP_CLICK_KEY_ENABLE', LongInt(KeyState), Ord(Enabled));
  if not Enabled or ((KeyState and MK_SHIFT) = 0) then
  begin
    if not Enabled then ClearQueue;
    S := TShip(PlayerShip);
    if S <> nil then OldOrder := S.Order else OldOrder := 0;
    TFnMapClick(gOrigClick)(Self, Sender, KeyState, Point);
    if (S = gPlayer) and (gCount > 0) and
       ((S.Order <> OldOrder) or (S.CurrentStar <> gStar)) then ClearQueue;
    Exit;
  end;
  S := TShip(PlayerShip);
  PathReady := (S <> nil) and (S.MovementPath <> nil) and
    (TSPath(S.MovementPath).ActiveHead <> nil);
  if S <> nil then GeLogNum('Routes', 'SHIFT_ORDER_PATH', S.Order, Ord(PathReady));
  if (S = nil) or (S.CurrentStar = nil) or (S.Order <> 1) then
  begin
    ClearQueue;
    TFnMapClick(gOrigClick)(Self, Sender, KeyState, Point);
    Exit;
  end;
  if (gCount > 0) and ((gPlayer <> S) or (gStar <> S.CurrentStar)) then ClearQueue;
  OldTarget.X := S.OrderDestinationX;
  OldTarget.Y := S.OrderDestinationY;
  gCapturing := True;
  gInShiftClick := True;
  try
    TFnMapClick(gOrigClick)(Self, Sender, KeyState, Point);
  finally
    Captured := not gCapturing;
    NewPoint := gPoint;
    gCapturing := False;
    gInShiftClick := False;
  end;
  { An object click keeps its vanilla order and cancels the route. A blocked
    click has no OrderMove call and leaves the current route alone. }
  if (not Captured) or (S.Order <> 1) or
     (PPointer(PtrUInt(Self) + MAP_CURSOR_OBJECT)^ <> nil) then
  begin
    if S.Order <> 1 then ClearQueue;
    Exit;
  end;
  GeLogNum('Routes', 'SHIFT_RESULT_CAPTURE_ORDER', Ord(Captured), S.Order);
  GeLogNum('Routes', 'SHIFT_CURSOR_QUEUE', Ord(PPointer(PtrUInt(Self) + MAP_CURSOR_OBJECT)^ <> nil), gCount);
  gInShiftClick := True;
  try
    TFnMove(gOrigMove)(S, @OldTarget, False);
    TFnBuildPath(Pointer(gBuildPath))(S, FULL_PATH_NODE_LIMIT);
    TFnClearOverlay(Pointer(gClearOverlay))(Self, True);
    HkBuildOverlay(Self, S, False, PWideChar(WideString('')));
    if (S.Order <> 1) or (S.MovementPath = nil) or
       (TSPath(S.MovementPath).ActiveHead = nil) then begin ClearQueue; Exit; end;
    if gCount >= MAX_WAYPOINTS then Exit;
    gQueue[gCount] := NewPoint;
    Inc(gCount);
    gPlayer := S;
    gStar := S.CurrentStar;
    GeLogNum('Routes', 'WAYPOINT_ADDED', gCount, Round(NewPoint.X));
    TFnClearOverlay(Pointer(gClearOverlay))(Self, True);
    HkBuildOverlay(Self, S, False, PWideChar(WideString('')));
  finally
    gInShiftClick := False;
  end;
end;

function RouteWaypoints_Install: Boolean;
begin
  if gInstalled then Exit(True);
  Result := GeSymsOk(['TfStarMap.MapLeftButtonDown',
    'TfStarMap.ClearPathOverlay', 'TfStarMap.BuildShipPathOverlay',
    'TfStarMap.AddMapAnimation',
    'F_TShip_OrderMove', 'F_ShipChangeState', 'F_TShip_BuildOrderMovementPath',
    'F_TObjectFree',
    'TSPath.AppendNode', 'F_TSPathCreate', 'CR_TSPath',
    'F_Player']);
  if not Result then Exit;
  gClearOverlay := GeSym('TfStarMap.ClearPathOverlay');
  gMapAnim := GeSym('TfStarMap.AddMapAnimation');
  gPlayerFn := GeSym('F_Player');
  gBuildPath := GeSym('F_TShip_BuildOrderMovementPath');
  gAppendNode := GeSym('TSPath.AppendNode');
  gPathCreate := GeSym('F_TSPathCreate');
  gPathClassRef := GeSym('CR_TSPath');
  gFree := GeSym('F_TObjectFree');
  Result := SolHookEntryAuto(Api, 'Routes.BuildOverlay', GE_OWNER,
    GeSym('TfStarMap.BuildShipPathOverlay'), '', @HkBuildOverlay, @gOrigBuildOverlay) = GH_OK;
  if not Result then Exit;
  Result := (SolHookEntryAuto(Api, 'Routes.MapClick', GE_OWNER,
    GeSym('TfStarMap.MapLeftButtonDown'), '', @HkMapClick, @gOrigClick) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'Routes.OrderMove', GE_OWNER,
    GeSym('F_TShip_OrderMove'), '', @HkMove, @gOrigMove) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'Routes.OrderNone', GE_OWNER,
    GeSym('F_ShipChangeState'), '', @HkNone, @gOrigNone) = GH_OK) and Result;
  gInstalled := Result;
end;
end.
