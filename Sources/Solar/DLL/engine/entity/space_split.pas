unit space_split;

{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}{$POINTERMATH ON}

interface

function SpaceSplit_Install: Boolean;
function SpaceSplit_BeforeDraw(Form: Pointer): Boolean;
procedure SpaceSplit_AfterDraw;
procedure SpaceSplit_OnClose(Form: Pointer);

implementation

uses Windows, SysUtils, Math, sol_engine, sol_lang, script_fns, gg_types,
  space_split_logic;

const
  EnableKey = 'DLLSettings.SpaceSplit.Enable';
  MapMode = $D8;
  OrdersMode = 1;
  ShipPlanet = $1C;
  ShipHeading = $420;
  ShipGraphic = $450;
  ShipDestroyQueued = $460;
  ShipKind = $10;
  FirstStation = 6;
  ListCount = $08;
  SceneSpace = $14;
  ScenePosition = $24;
  Ship2ImageSize = $4C;
  Ship2AngleOverride = $1B4;
  Ship2Image = $E0;
  SlotAttach = $04;
  SlotDetach = $08;
  SlotPosition = $0C;
  SlotGetAlpha = $20;
  SlotSetAlpha = $24;
  SlotGetAngle = $28;
  SlotSetAngle = $2C;
  SlotSetSize = $44;
  IntegrityStatus = 20425;
  UnsignedScriptValue = 2;

type
  TFnPointer = function: Pointer; register;
  TFnRunning = function: Boolean; register;
  TFnArray = function(Value: Pointer): Pointer; register;
  TFnFloat = function(Value: Pointer): Double; register;
  TFnIndexOf = function(List, Item: Pointer): LongInt; register;
  TFnShipBool = function(Ship: Pointer): Boolean; register;
  TFnShipProc = procedure(Ship: Pointer); register;
  TFnIntegrity = procedure(Galaxy: Pointer; Status: LongInt); register;
  TFnPosition = procedure(Graphic: Pointer; Position: PSplitPoint); register;
  TFnGetByte = function(Graphic: Pointer): Byte; register;
  TFnSetByte = procedure(Graphic: Pointer; Value: Byte); register;
  TFnAttach = procedure(Graphic, Scene: Pointer); register;
  TFnCreateVar = function(Vmt: Pointer; Allocate, Kind: Byte): Pointer; register;
  TFnSetDword = procedure(Value: Pointer; Number: Cardinal); register;
  TFnTransfer = procedure(Args: PPointer; HighArg: LongInt; Context: Pointer); register;
  TFnFrame = procedure(Image: Pointer; Index: LongInt); register;
  TFnFrameCount = function(Image: Pointer): Cardinal; register;
  TFnCreateVisual = function(SceneClass, GraphKey: Pointer; Position: PPoint): Pointer; register;
  TFnSize = procedure(Graphic: Pointer; Size: PPoint); register;

  PScriptArray = ^TScriptArray;
  TScriptArray = record
    Vmt: Pointer;
    Count: LongInt;
    Data: PPointer;
  end;

  TPart = record
    Ship, Graphic, Planet: Pointer;
    ShipId: Cardinal;
    RelativeAngle: Double;
    Offset, StartOffset, ShipPosition, GraphicPosition, StartPosition: TSplitPoint;
    ShipAngle, StartHeading: Double;
    GraphicAngle, Alpha: Byte;
  end;

  TTransition = record
    Galaxy, Star, Form, Scene: Pointer;
    Id, GalaxyEpoch: LongInt;
    Duration: Cardinal;
    Started: QWord;
    Parts: array of TPart;
    Origin: TSplitPoint;
    Heading: Double;
    StartFromCurrent: Boolean;
    AnimationPath: WideString;
    Animation: Pointer;
    AnimationFrames: LongInt;
    LastFrameShown: Boolean;
  end;

var
  gPlayer, gCurrentLoop: TFnPointer;
  gTurnRunning: TFnRunning;
  gArray: TFnArray;
  gFloat: TFnFloat;
  gIndexOf: TFnIndexOf;
  gInSpace: TFnShipBool;
  gClearPath: TFnShipProc;
  gCheck, gPrime: TFnIntegrity;
  gTransfer: TFnTransfer;
  gCreateVar: TFnCreateVar;
  gSetDword: TFnSetDword;
  gFreeVar: TFnShipProc;
  gSetFrame: TFnFrame;
  gAnimationFrame: TFnFrame;
  gAnimationFrameCount: TFnFrameCount;
  gCreateAnimation: TFnCreateVisual;
  gFreeAnimation: TFnShipProc;
  gVarVmt: Pointer;
  gShip2SetAngle: Pointer;
  gGalaxyCell, gAnimQualityCell: PPointer;
  gLock: TRTLCriticalSection;
  gPending, gActive: TTransition;
  gBusy, gLastId, gLastStatus, gGalaxyEpoch, gUiThread: LongInt;
  gPreviewed: LongInt;
  gReady: Boolean;

function GraphicOf(Ship: Pointer): Pointer; inline;
begin
  Result := PPointer(PByte(Ship) + ShipGraphic)^;
end;

function Slot(Graphic: Pointer; Offset: LongInt): Pointer; inline;
begin
  Result := PPointer(PByte(PPointer(Graphic)^) + Offset)^;
end;

procedure Pose(Graphic: Pointer; const Position: TSplitPoint; Angle: Byte); inline;
begin
  TFnPosition(Slot(Graphic, SlotPosition))(Graphic, @Position);
  TFnSetByte(Slot(Graphic, SlotSetAngle))(Graphic, Angle);
end;

function PlayerStar: Pointer;
var Ship: Pointer;
begin
  Result := nil;
  Ship := gPlayer();
  if Ship <> nil then Result := ShipCurStarP(Ship)^;
end;

function LiveShip(Star, Ship: Pointer): Boolean;
begin
  Result := (Ship <> nil) and (Star <> nil) and (StarShips(Star) <> nil) and
    (gIndexOf(StarShips(Star), Ship) >= 0) and
    (ShipCurStarP(Ship)^ = Star) and (PByte(PByte(Ship) + ShipKind)^ < FirstStation) and
    (PByte(PByte(Ship) + ShipDestroyQueued)^ = 0);
end;

function LandedAt(Ship: Pointer): Pointer; inline;
begin
  Result := PPointer(PByte(Ship) + ShipPlanet)^;
end;

function SceneOf(Graphic: Pointer): Pointer; inline;
begin
  Result := PPointer(PByte(Graphic) + SceneSpace)^;
end;

procedure AttachParked(Graphic, Scene: Pointer);
var Image: Pointer;
begin
  TFnSetByte(Slot(Graphic, SlotSetAlpha))(Graphic, 255);
  TFnAttach(Slot(Graphic, SlotAttach))(Graphic, Scene);
  Image := PPointer(PByte(Graphic) + Ship2Image)^;
  if Image <> nil then gSetFrame(Image, 0);
end;

function AnimationsEnabled: Boolean;
begin
  Result := (gAnimQualityCell^ <> nil) and (PLongInt(gAnimQualityCell^)^ <> 0);
end;

procedure Finish(Status: LongInt);
begin
  if gActive.Animation <> nil then gFreeAnimation(gActive.Animation);
  EnterCriticalSection(gLock);
  try
    gLastStatus := Status;
    gActive := Default(TTransition);
    gPending := Default(TTransition);
    InterlockedExchange(gBusy, 0);
  finally
    LeaveCriticalSection(gLock);
  end;
end;

procedure SetAnimationAlpha(Graphic: Pointer; Alpha: Byte); inline;
begin
  TFnSetByte(Slot(Graphic, SlotSetAlpha))(Graphic, Alpha);
end;

function StartAnimation(var Job: TTransition): Boolean;
var Origin, Size: TPoint; Image: Pointer; VisualClass: WideString;
begin
  Result := False;
  Origin := Default(TPoint);
  VisualClass := 'Ship2';
  Job.Animation := gCreateAnimation(Pointer(VisualClass), Pointer(Job.AnimationPath), @Origin);
  if Job.Animation = nil then Exit;
  if Slot(Job.Animation, SlotSetAngle) <> gShip2SetAngle then Exit;
  if PLongInt(PByte(Job.Animation) + Ship2AngleOverride)^ >= 0 then Exit;
  Size := PPoint(PByte(Job.Animation) + Ship2ImageSize)^;
  if (Size.X <= 0) or (Size.X <> Size.Y) then Exit;
  TFnSize(Slot(Job.Animation, SlotSetSize))(Job.Animation, @Size);
  Pose(Job.Animation, Job.Origin, SplitAngleByte(SplitNormalize(Job.Heading)));
  SetAnimationAlpha(Job.Animation, 0);
  TFnAttach(Slot(Job.Animation, SlotAttach))(Job.Animation, Job.Scene);
  Image := PPointer(PByte(Job.Animation) + Ship2Image)^;
  if Image = nil then Exit;
  Job.AnimationFrames := gAnimationFrameCount(Image);
  Result := Job.AnimationFrames > 1;
end;

function CheckParts(var Job: TTransition; Prepare: Boolean): Boolean;
var I: LongInt; LiveGraphic, Scene: Pointer;
begin
  Result := False;
  if (Job.GalaxyEpoch <> InterlockedCompareExchange(gGalaxyEpoch, 0, 0)) or
    (Job.Galaxy <> gGalaxyCell^) or (Job.Star <> PlayerStar) then Exit;
  Scene := nil;
  for I := 0 to High(Job.Parts) do
    with Job.Parts[I] do
    begin
      if not LiveShip(Job.Star, Ship) or (Cardinal(ShipIdP(Ship)^) <> ShipId) then Exit;
      if Planet = nil then
      begin
        if not gInSpace(Ship) then Exit;
      end
      else if LandedAt(Ship) <> Planet then Exit;
      LiveGraphic := GraphicOf(Ship);
      if LiveGraphic = nil then Exit;
      if Slot(LiveGraphic, SlotSetAngle) <> gShip2SetAngle then Exit;
      if PLongInt(PByte(LiveGraphic) + Ship2AngleOverride)^ >= 0 then Exit;
      if I = 0 then
      begin
        Scene := SceneOf(LiveGraphic);
        if Scene = nil then Exit;
        Job.Scene := Scene;
      end;
      if Planet = nil then
      begin
        if SceneOf(LiveGraphic) <> Scene then Exit;
      end
      else if SceneOf(LiveGraphic) <> nil then Exit;
      if not Prepare and (LiveGraphic <> Graphic) then Exit;
      Graphic := LiveGraphic;
      ShipPosition := PSplitPoint(ShipPosP(Ship))^;
      ShipAngle := PDouble(PByte(Ship) + ShipHeading)^;
      if not SplitFinite(ShipAngle) or not SplitFinite(ShipPosition.X) or
        not SplitFinite(ShipPosition.Y) then Exit;
      GraphicPosition := PSplitPoint(PByte(Graphic) + ScenePosition)^;
      GraphicAngle := TFnGetByte(Slot(Graphic, SlotGetAngle))(Graphic);
      Alpha := TFnGetByte(Slot(Graphic, SlotGetAlpha))(Graphic);
      if Prepare then
      begin
        StartPosition := GraphicPosition;
        StartHeading := GraphicAngle * (360.0 / 256);
      end;
    end;
  Result := True;
end;

procedure Commit(var Job: TTransition);
var
  I, Changed: LongInt;
  Position: TSplitPoint;
  Angle: Double;
  Args: array[0..2] of Pointer;
  HasParked: Boolean;

  procedure Transfer(Ship, Destination: Pointer);
  begin
    gSetDword(Args[1], Cardinal(PtrUInt(Ship)));
    gSetDword(Args[2], Cardinal(PtrUInt(Destination)));
    gTransfer(@Args[0], High(Args), nil);
  end;

begin
  gCheck(Job.Galaxy, IntegrityStatus);
  HasParked := False;
  for I := 1 to High(Job.Parts) do
    if Job.Parts[I].Planet <> nil then HasParked := True;
  FillChar(Args, SizeOf(Args), 0);
  Changed := 0;
  try
    if HasParked then
      for I := 0 to High(Args) do
        Args[I] := gCreateVar(gVarVmt, 1, UnsignedScriptValue);
    try
      for I := 0 to High(Job.Parts) do
        with Job.Parts[I] do
        begin
          Position := SplitPosition(Job.Origin, Offset, Job.Heading, 1);
          Angle := SplitHeading(SplitNormalize(Job.Heading) + RelativeAngle);
          Inc(Changed);
          Pose(Graphic, Position, SplitAngleByte(Angle));
          if Planet <> nil then AttachParked(Graphic, Job.Scene);
          PSplitPoint(ShipPosP(Ship))^ := Position;
          PDouble(PByte(Ship) + ShipHeading)^ := Angle;
        end;
      for I := 1 to High(Job.Parts) do
        with Job.Parts[I] do
          if Planet <> nil then Transfer(Ship, Job.Star);
    except
      for I := Changed - 1 downto 0 do
        with Job.Parts[I] do
        begin
          if Planet <> nil then
          begin
            if LandedAt(Ship) <> Planet then Transfer(Ship, Planet);
            if SceneOf(Graphic) = Job.Scene then TFnShipProc(Slot(Graphic, SlotDetach))(Graphic);
            TFnSetByte(Slot(Graphic, SlotSetAlpha))(Graphic, Alpha);
          end;
          PSplitPoint(ShipPosP(Ship))^ := ShipPosition;
          PDouble(PByte(Ship) + ShipHeading)^ := ShipAngle;
          Pose(Graphic, GraphicPosition, GraphicAngle);
        end;
      raise;
    end;
  finally
    for I := High(Args) downto 0 do
      if Args[I] <> nil then gFreeVar(Args[I]);
  end;
  for I := 0 to High(Job.Parts) do gClearPath(Job.Parts[I].Ship);
  gPrime(Job.Galaxy, IntegrityStatus);
end;

procedure SpaceSplit_AfterDraw;
var I, Count: LongInt;
begin
  Count := gPreviewed;
  gPreviewed := 0;
  if (Count <> 0) and (gActive.Animation <> nil) then
  begin
    SetAnimationAlpha(gActive.Animation, 0);
    for I := Count - 1 downto 0 do
      with gActive.Parts[I] do
        if Planet = nil then TFnSetByte(Slot(Graphic, SlotSetAlpha))(Graphic, Alpha);
    Exit;
  end;
  for I := Count - 1 downto 0 do
    with gActive.Parts[I] do
    begin
      if (Planet <> nil) and (SceneOf(Graphic) = gActive.Scene) then
        TFnShipProc(Slot(Graphic, SlotDetach))(Graphic);
      Pose(Graphic, GraphicPosition, GraphicAngle);
      if I <> 0 then TFnSetByte(Slot(Graphic, SlotSetAlpha))(Graphic, Alpha);
    end;
end;

function SpaceSplit_BeforeDraw(Form: Pointer): Boolean;
var
  I, Frame: LongInt;
  Progress, DisplayAngle: Double;
  DisplayPosition: TSplitPoint;
  NowTick, Elapsed: QWord;
  First: Boolean;
begin
  Result := False;
  if not gReady then Exit;
  if DWORD(gUiThread) <> GetCurrentThreadId then
    InterlockedExchange(gUiThread, LongInt(GetCurrentThreadId));
  if (InterlockedCompareExchange(gBusy, 0, 0) = 0) or (gPreviewed <> 0) then Exit;
  if (PByte(PByte(Form) + MapMode)^ <> OrdersMode) then
  begin
    if gActive.Form = Form then Finish(-1);
    Exit;
  end;
  if (gCurrentLoop() <> Form) or gTurnRunning() then Exit;
  try
    First := gActive.Id = 0;
    if First then
    begin
      EnterCriticalSection(gLock);
      try
        gActive := gPending;
        gPending := Default(TTransition);
      finally
        LeaveCriticalSection(gLock);
      end;
      if gActive.Id = 0 then Exit;
      gActive.Form := Form;
    end;
    if (gActive.Form <> Form) or (LangGetInt(EnableKey, 0) = 0) or
      not CheckParts(gActive, First) then
    begin
      Finish(-1);
      Exit;
    end;
    NowTick := GetTickCount64;
    if First then gActive.Started := NowTick;
    gActive.Origin := gActive.Parts[0].ShipPosition;
    gActive.Heading := gActive.Parts[0].ShipAngle;
    Elapsed := NowTick - gActive.Started;
    if (gActive.AnimationPath <> '') and AnimationsEnabled and (gActive.Duration > 0) then
    begin
      if First and not StartAnimation(gActive) then
      begin
        Finish(-1);
        Exit;
      end;
      if (gActive.Animation = nil) or (SceneOf(gActive.Animation) <> gActive.Scene) then
      begin
        Finish(-1);
        Exit;
      end;
      if not gActive.LastFrameShown or (Elapsed < gActive.Duration) then
      begin
        if Elapsed >= gActive.Duration then Frame := gActive.AnimationFrames - 1
        else Frame := Elapsed * QWord(gActive.AnimationFrames) div gActive.Duration;
        gActive.LastFrameShown := Frame = gActive.AnimationFrames - 1;
        Pose(gActive.Animation, gActive.Origin, SplitAngleByte(SplitNormalize(gActive.Heading)));
        SetAnimationAlpha(gActive.Animation, 255);
        gAnimationFrame(PPointer(PByte(gActive.Animation) + Ship2Image)^, Frame);
        for I := 0 to High(gActive.Parts) do
          with gActive.Parts[I] do
          begin
            Inc(gPreviewed);
            if Planet = nil then TFnSetByte(Slot(Graphic, SlotSetAlpha))(Graphic, 0);
          end;
        Exit(True);
      end;
      Commit(gActive);
      Finish(2);
      Exit;
    end;
    Progress := SplitProgress(Elapsed, gActive.Duration);
    if (Progress >= 1) or not AnimationsEnabled then
    begin
      Commit(gActive);
      Finish(2);
      Exit;
    end;
    for I := 0 to High(gActive.Parts) do
      with gActive.Parts[I] do
      begin
        Inc(gPreviewed);
        if gActive.StartFromCurrent then
        begin
          DisplayPosition := SplitInterpolate(StartPosition,
            SplitPosition(gActive.Origin, Offset, gActive.Heading, 1), Progress);
          DisplayAngle := SplitInterpolateAngle(StartHeading, gActive.Heading + RelativeAngle, Progress);
        end
        else
        begin
          DisplayPosition := SplitPosition(gActive.Origin,
            SplitInterpolate(StartOffset, Offset, Progress), gActive.Heading, 1);
          DisplayAngle := SplitNormalize(gActive.Heading) + RelativeAngle * Progress;
        end;
        Pose(Graphic, DisplayPosition, SplitAngleByte(DisplayAngle));
        if Planet <> nil then AttachParked(Graphic, gActive.Scene)
        else if (I <> 0) and not gActive.StartFromCurrent then
          TFnSetByte(Slot(Graphic, SlotSetAlpha))(Graphic, Round(Alpha * Progress));
      end;
    Result := True;
  except
    try
      SpaceSplit_AfterDraw;
    finally
      Finish(-1);
    end;
    GeLog('SpaceSplit: transition failed');
  end;
end;

procedure SpaceSplit_OnClose(Form: Pointer);
begin
  if gReady and (gActive.Form = Form) and (gPreviewed = 0) then Finish(-1);
end;

function QueueSplit(Args: PPointer): LongInt;
var
  Job: TTransition;
  Ships, Angles: PScriptArray;
  I, J, Count, Radius, Duration: LongInt;
  Key, Path, PartPath: WideString;
  Direction: Double;
  ParkedParts: Boolean;
begin
  Result := 0;
  if (LangGetInt(EnableKey, 0) = 0) or
    (InterlockedCompareExchange(gBusy, 0, 0) <> 0) then Exit;
  { When called on the UI thread, the turn worker may own the ship list.
    A native script callback on the turn thread runs synchronously with simulation. }
  if (GetCurrentThreadId = DWORD(InterlockedCompareExchange(gUiThread, 0, 0))) and
    gTurnRunning() then Exit;
  Count := SvGet(Args[3]);
  if Count < 2 then Exit;
  SvGetStr(Args[2], @Key);
  if Key = '' then Exit;
  Path := 'SpaceSplit.' + Key;
  if LangBlock(Path) = nil then Exit;
  Duration := LangGetInt(Path + '.DurationMs', 600);
  Radius := LangGetInt(Path + '.Radius', 80);
  if (Duration < 0) or (Duration > 60000) or (Radius < 0) or (Radius > 100000) then Exit;
  Ships := gArray(Args[4]);
  Angles := gArray(Args[5]);
  if (Ships = nil) or (Angles = nil) or (Ships^.Count <> Count - 1) or
    (Angles^.Count <> Count) then Exit;
  Job.GalaxyEpoch := InterlockedCompareExchange(gGalaxyEpoch, 0, 0);
  Job.Star := PlayerStar;
  Job.Galaxy := gGalaxyCell^;
  if (Job.Star = nil) or (Job.Galaxy = nil) or (StarShips(Job.Star) = nil) then Exit;
  if Count > PLongInt(PByte(StarShips(Job.Star)) + ListCount)^ then Exit;
  Job.Duration := Duration;
  Job.AnimationPath := WideString(PWideChar(LangGetStr(Path + '.Animation')));
  if Job.AnimationPath <> '' then
    if not Assigned(gCreateAnimation) or
      not MainDataHasBlock('Data.SE.' + Job.AnimationPath) then Exit;
  Job.StartFromCurrent := LangGetInt(Path + '.StartFromCurrent', 0) <> 0;
  ParkedParts := (LangGetInt(Path + '.ParkedParts', 0) <> 0) and
    not Job.StartFromCurrent and Assigned(gTransfer);
  SetLength(Job.Parts, Count);
  for I := 0 to Count - 1 do
    with Job.Parts[I] do
    begin
      if I = 0 then Ship := Pointer(PtrUInt(Cardinal(SvGetFlt(Args[1]))))
      else Ship := Pointer(PtrUInt(Cardinal(SvGetFlt(Ships^.Data[I - 1]))));
      if not LiveShip(Job.Star, Ship) then Exit;
      if not gInSpace(Ship) then
      begin
        if (I = 0) or not ParkedParts or (Ship = gPlayer()) then Exit;
        Planet := LandedAt(Ship);
        if Planet = nil then Exit;
      end;
      ShipId := Cardinal(ShipIdP(Ship)^);
      for J := 0 to I - 1 do
        if Job.Parts[J].Ship = Ship then Exit;
      RelativeAngle := gFloat(Angles^.Data[I]);
      if not SplitFinite(RelativeAngle) or (Abs(RelativeAngle) > 1E9) then Exit;
      RelativeAngle := SplitNormalize(RelativeAngle);
      Direction := (I / Count) * (2 * Pi);
      PartPath := Path + '.Part.' + WideString(IntToStr(I + 1));
      Offset.X := LangGetInt(PartPath + '.X', Round(Sin(Direction) * Radius));
      Offset.Y := LangGetInt(PartPath + '.Y', -Round(Cos(Direction) * Radius));
      StartOffset.X := LangGetInt(PartPath + '.StartX', 0);
      StartOffset.Y := LangGetInt(PartPath + '.StartY', 0);
    end;
  EnterCriticalSection(gLock);
  try
    if gBusy <> 0 then Exit;
    if gLastId = High(LongInt) then gLastId := 0;
    Inc(gLastId);
    Job.Id := gLastId;
    gPending := Job;
    gLastStatus := 1;
    InterlockedExchange(gBusy, Job.Id);
    Result := Job.Id;
  finally
    LeaveCriticalSection(gLock);
  end;
end;

function HandleSplit(Args: PPointer; Count: LongInt; Context: Pointer): LongInt; register;
var Id: LongInt;
begin
  Id := 0;
  if gReady and (Count = 5) then Id := QueueSplit(Args);
  SvSet(Args[0], Id);
  Result := LongInt(Args[0]);
end;

function HandleStatus(Args: PPointer; Count: LongInt; Context: Pointer): LongInt; register;
var Id, Status: LongInt;
begin
  Status := 0;
  if Count = 1 then
  begin
    Id := SvGet(Args[1]);
    EnterCriticalSection(gLock);
    try
      if (Id <> 0) and (Id = gLastId) then Status := gLastStatus;
    finally
      LeaveCriticalSection(gLock);
    end;
  end;
  SvSet(Args[0], Status);
  Result := LongInt(Args[0]);
end;

function Registrar(Registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(Registry, 'SpaceSplit', @HandleSplit);
  RegisterScriptFn(Registry, 'SpaceSplitStatus', @HandleStatus);
  Result := 2;
end;

procedure OnGalaxyChange(Arg1, Arg2: PtrUInt); cdecl;
begin
  InterlockedIncrement(gGalaxyEpoch);
end;

function SpaceSplit_Install: Boolean;
begin
  if gReady then Exit(True);
  Result := GeSymsOk(['F_Player', 'P_Galaxy', 'F_GetInnermostScreenLoop',
    'IsTurnCalculationRunningUI', 'SE50.TVarEC_GetArray', 'SE50.TVarEC_GetFloat',
    'F_TListIndexOf', 'F_TShip_InNormalSpace', 'F_TShip_ClearMovementPath',
    'TGalaxy.CheckIntegrityChecksum', 'TGalaxy.PrimeIntegrityChecksum', 'Cfg.AnimQuality',
    'TShip2SE.SetAngle']);
  if not Result then Exit;
  gPlayer := TFnPointer(Pointer(GeSym('F_Player')));
  gGalaxyCell := Pointer(GeSym('P_Galaxy'));
  gCurrentLoop := TFnPointer(Pointer(GeSym('F_GetInnermostScreenLoop')));
  gUiThread := LongInt(GetCurrentThreadId);
  gTurnRunning := TFnRunning(Pointer(GeSym('IsTurnCalculationRunningUI')));
  gArray := TFnArray(Pointer(GeSym('SE50.TVarEC_GetArray')));
  gFloat := TFnFloat(Pointer(GeSym('SE50.TVarEC_GetFloat')));
  gIndexOf := TFnIndexOf(Pointer(GeSym('F_TListIndexOf')));
  gInSpace := TFnShipBool(Pointer(GeSym('F_TShip_InNormalSpace')));
  gClearPath := TFnShipProc(Pointer(GeSym('F_TShip_ClearMovementPath')));
  gCheck := TFnIntegrity(Pointer(GeSym('TGalaxy.CheckIntegrityChecksum')));
  gPrime := TFnIntegrity(Pointer(GeSym('TGalaxy.PrimeIntegrityChecksum')));
  gShip2SetAngle := Pointer(GeSym('TShip2SE.SetAngle'));
  if GeSymsOk(['CreateSpaceObjectByName', 'TRotateImage5GI.GetFrameCount',
    'ADDR_Sprite_SetFrame', 'F_TObjectFree']) then
  begin
    gCreateAnimation := TFnCreateVisual(Pointer(GeSym('CreateSpaceObjectByName')));
    gAnimationFrameCount := TFnFrameCount(Pointer(GeSym('TRotateImage5GI.GetFrameCount')));
    gAnimationFrame := TFnFrame(Pointer(GeSym('ADDR_Sprite_SetFrame')));
    gFreeAnimation := TFnShipProc(Pointer(GeSym('F_TObjectFree')));
  end;
  if GeSymsOk(['SF_TransferShip', 'ScriptRuntime.TVarEC.Create', 'ScriptRuntime.TVarECVMT',
    'SE50.TVarEC_SetDword', 'F_TObjectFree', 'ADDR_Sprite_SetFrame']) then
  begin
    gTransfer := TFnTransfer(Pointer(GeSym('SF_TransferShip')));
    gCreateVar := TFnCreateVar(Pointer(GeSym('ScriptRuntime.TVarEC.Create')));
    gVarVmt := Pointer(GeSym('ScriptRuntime.TVarECVMT'));
    gSetDword := TFnSetDword(Pointer(GeSym('SE50.TVarEC_SetDword')));
    gFreeVar := TFnShipProc(Pointer(GeSym('F_TObjectFree')));
    gSetFrame := TFnFrame(Pointer(GeSym('ADDR_Sprite_SetFrame')));
  end;
  { Cfg.AnimQuality is an import cell pointing at the actual integer. }
  gAnimQualityCell := Pointer(GeSym('Cfg.AnimQuality'));
  Result := GeOn(EV_GALAXY_LOADED, @OnGalaxyChange) and
    GeOn(EV_NEWGAME_THREAD, @OnGalaxyChange);
  if not Result then Exit;
  ScriptFns_AddRegistrar(@Registrar);
  gReady := True;
end;

initialization
  InitCriticalSection(gLock);
finalization
  DoneCriticalSection(gLock);
end.
