unit ui_slide;
{ SolUiSlide(form, path, dx, dy, speed): toggle a Main control between its
  initial position and an offset, with speed in pixels per second. No UI hooks. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function UiSlide_Install: Boolean;

implementation

uses Windows, SysUtils, sol_engine, sol_lang, sol_log, script_fns, gi_tree, ui_slide_logic;

const
  MAX_SLIDES = 32;
  MAX_OFFSET = 4096;
  MAX_SPEED = 4096;
  VMT_SETPOS = $0C; { TObjectGI.SetPosition; EAX=Self, EDX=@TPoint }
  IMG_LO = $400000;
  IMG_HI = $900000;
  KEY_ENABLE = 'DLLSettings.UiSlide.Enable';

type
  TFnLoopByName = function(name: Pointer): Pointer; register;
  TFnInnermost = function: Pointer; register;
  TFnFindPath = function(loop, path: Pointer): Pointer; register;
  TFnSetPos = procedure(Self: Pointer; P: PPoint); register;
  TFnWStrClr = procedure(p: Pointer); register;
  TSlide = record
    Loop, Control: Pointer;
    Path: WideString;
    BaseX, BaseY, OffsetX, OffsetY: LongInt;
    StartX, StartY, TargetX, TargetY: LongInt;
    StartTick, Duration: LongWord;
    Extended, Moving: Boolean;
  end;

var
  gLog: PLogChannel = nil;
  gLoopByName, gInnermost, gFindPath, gWStrClr: PtrUInt;
  gReady: Boolean = False;
  gTimer: UINT_PTR = 0;
  gSlides: array[0..MAX_SLIDES - 1] of TSlide;

procedure WsFree(var ws: Pointer);
begin
  if ws <> nil then TFnWStrClr(Pointer(gWStrClr))(@ws);
  ws := nil;
end;

function LiveControl(control, loop: Pointer): Boolean;
var vmt: PtrUInt;
begin
  Result := False;
  if not GiValid(control) then Exit;
  vmt := PtrUInt(PPointer(control)^);
  if (vmt < IMG_LO) or (vmt >= IMG_HI) then Exit;
  Result := GiMessageLoop(control) = loop;
end;

procedure SetControlPosition(control: Pointer; x, y: LongInt);
var point: TPoint; vmt: PPointer;
begin
  if (GiLocalPos(control)^.X = x) and (GiLocalPos(control)^.Y = y) then Exit;
  point.X := x; point.Y := y;
  vmt := PPointer(control)^;
  TFnSetPos(vmt[VMT_SETPOS div 4])(control, @point);
end;

function AnyMoving: Boolean;
var i: LongInt;
begin
  for i := 0 to MAX_SLIDES - 1 do
    if gSlides[i].Moving then Exit(True);
  Result := False;
end;

procedure SlideTick(hwnd: HWND; msg: UINT; timerId: UINT_PTR; tick: DWORD); stdcall;
var i, x, y: LongInt; nowTick, elapsed: LongWord; s: ^TSlide; found, top: Pointer;
begin
  try
    top := TFnInnermost(Pointer(gInnermost))();
    nowTick := LongWord(GetTickCount64);
    for i := 0 to MAX_SLIDES - 1 do
    begin
      s := @gSlides[i];
      if not s^.Moving then Continue;
      if (LangGetInt(KEY_ENABLE, 0) = 0) or (s^.Loop <> top) then
      begin
        s^.Moving := False;
        Continue;
      end;
      found := TFnFindPath(Pointer(gFindPath))(s^.Loop, Pointer(s^.Path));
      if (found <> s^.Control) or not LiveControl(found, s^.Loop) then
      begin
        s^.Moving := False;
        s^.Control := nil;
        Continue;
      end;
      elapsed := nowTick - s^.StartTick;
      x := SlideCoordinate(s^.StartX, s^.TargetX, elapsed, s^.Duration);
      y := SlideCoordinate(s^.StartY, s^.TargetY, elapsed, s^.Duration);
      SetControlPosition(found, x, y);
      if elapsed >= s^.Duration then s^.Moving := False;
    end;
  except
    on E: Exception do
    begin
      for i := 0 to MAX_SLIDES - 1 do gSlides[i].Moving := False;
      LogProblem(gLog, 'SolUiSlide: animation stopped after exception');
    end;
  end;
  if (gTimer <> 0) and not AnyMoving then
  begin
    KillTimer(0, gTimer);
    gTimer := 0;
  end;
end;

function HandleSlide(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var formArg, pathArg, loop, control: Pointer; path: WideString;
    dx, dy, speed, i, slot, x, y, tx, ty: LongInt; s: ^TSlide;
begin
  Result := LongInt(argArray[0]);
  formArg := nil; pathArg := nil;
  SvSet(argArray[0], -1);
  if (not gReady) or (argCount <> 5) then Exit;
  if LangGetInt(KEY_ENABLE, 0) = 0 then Exit;
  try
   try
    SvGetStr(argArray[1], @formArg);
    SvGetStr(argArray[2], @pathArg);
    if (pathArg = nil) or (PWideChar(pathArg)^ = #0) then Exit;
    dx := SvGet(argArray[3]); dy := SvGet(argArray[4]); speed := SvGet(argArray[5]);
    if (Abs(Int64(dx)) > MAX_OFFSET) or (Abs(Int64(dy)) > MAX_OFFSET) or
       ((dx = 0) and (dy = 0)) or (speed < 1) or (speed > MAX_SPEED) then Exit;
    if (formArg = nil) or (PWideChar(formArg)^ = #0) then
      loop := TFnInnermost(Pointer(gInnermost))()
    else loop := TFnLoopByName(Pointer(gLoopByName))(formArg);
    if not GiValid(loop) or (loop <> TFnInnermost(Pointer(gInnermost))()) then Exit;
    control := TFnFindPath(Pointer(gFindPath))(loop, pathArg);
    if not LiveControl(control, loop) then Exit;
    path := WideString(PWideChar(pathArg));
    slot := -1;
    for i := 0 to MAX_SLIDES - 1 do
      if (gSlides[i].Loop = loop) and (gSlides[i].Path = path) then
      begin slot := i; Break; end;
    if slot < 0 then
      for i := 0 to MAX_SLIDES - 1 do
        if gSlides[i].Control = nil then begin slot := i; Break; end;
    if slot < 0 then
      for i := 0 to MAX_SLIDES - 1 do
        if not gSlides[i].Moving and (gSlides[i].Loop <> loop) then begin slot := i; Break; end;
    if slot < 0 then
      for i := 0 to MAX_SLIDES - 1 do
        if not gSlides[i].Moving then begin slot := i; Break; end;
    if slot < 0 then Exit;
    s := @gSlides[slot];
    if (s^.Control <> control) or (s^.OffsetX <> dx) or (s^.OffsetY <> dy) then
    begin
      s^.Loop := loop; s^.Control := control; s^.Path := path;
      s^.BaseX := GiLocalPos(control)^.X; s^.BaseY := GiLocalPos(control)^.Y;
      s^.OffsetX := dx; s^.OffsetY := dy;
      s^.Extended := False; s^.Moving := False;
    end;
    x := GiLocalPos(control)^.X; y := GiLocalPos(control)^.Y;
    if s^.Extended then begin tx := s^.BaseX; ty := s^.BaseY; end
    else begin tx := s^.BaseX + dx; ty := s^.BaseY + dy; end;
    if (gTimer = 0) then
    begin
      gTimer := SetTimer(0, 0, 16, @SlideTick);
      if gTimer = 0 then Exit;
    end;
    s^.StartX := x; s^.StartY := y;
    s^.TargetX := tx; s^.TargetY := ty;
    s^.Duration := SlideDuration(tx - x, ty - y, speed);
    s^.StartTick := LongWord(GetTickCount64);
    s^.Extended := not s^.Extended;
    s^.Moving := s^.Duration <> 0;
    if not s^.Moving then SetControlPosition(control, tx, ty);
    SvSet(argArray[0], Ord(s^.Extended));
   except
     on E: Exception do LogProblem(gLog, 'SolUiSlide: request rejected after exception');
   end;
  finally
    WsFree(formArg); WsFree(pathArg);
  end;
end;

function SlideRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolUiSlide', @HandleSlide);
  Result := 1;
end;

function UiSlide_Install: Boolean;
begin
  gLog := LogChannel('UiSlide', 'UI');
  gReady := GeSymsOk(['F_FindMessageLoop', 'F_GetInnermostScreenLoop',
    'TMessageLoopGI.FindControlByPath', 'F_WStrClr']);
  if gReady then
  begin
    gLoopByName := GeSym('F_FindMessageLoop');
    gInnermost := GeSym('F_GetInnermostScreenLoop');
    gFindPath := GeSym('TMessageLoopGI.FindControlByPath');
    gWStrClr := GeSym('F_WStrClr');
  end
  else LogProblem(gLog, 'symbols missing -> SolUiSlide unavailable');
  ScriptFns_AddRegistrar(@SlideRegistrar);
  Result := gReady;
end;

end.
