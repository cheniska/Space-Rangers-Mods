unit ui_popup;
{ Enqueue a notification in the game's own sliding popup controller.
  SolUiNotify(text, imagePath) returns 1 when queued, 0 otherwise.
  Enabled only by DLLSettings.UiNotify.Enable=1; no UI hook. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function UiPopup_Install: Boolean;

implementation

uses SysUtils, sol_engine, sol_lang, sol_log, script_fns;

const
  KEY_ENABLE = 'DLLSettings.UiNotify.Enable';

type
  TFnQueue = procedure(Self, Text, ImagePath: Pointer); register;
  TFnWStrClr = procedure(P: Pointer); register;

var
  gLog: PLogChannel = nil;
  gControllerRef, gQueueFn, gWStrClr: PtrUInt;
  gReady: Boolean = False;

procedure FreeArg(var value: Pointer);
begin
  if (value <> nil) and (gWStrClr <> 0) then
    TFnWStrClr(Pointer(gWStrClr))(@value);
  value := nil;
end;

function HandleNotify(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var
  textValue, imageValue, controllerCell, controller: Pointer;
begin
  Result := LongInt(args[0]);
  SvSet(args[0], 0);
  if (not gReady) or (count <> 2) or (LangGetInt(KEY_ENABLE, 0) = 0) then Exit;
  textValue := nil;
  imageValue := nil;
  try
    try
      SvGetStr(args[1], @textValue);
      SvGetStr(args[2], @imageValue);
      if (textValue = nil) or (imageValue = nil) then Exit;
      if (Length(WideString(PWideChar(textValue))) > 512) or
         (Length(WideString(PWideChar(imageValue))) > 512) then Exit;
      if (PWideChar(textValue)^ = #0) or (PWideChar(imageValue)^ = #0) then Exit;
      controllerCell := PPointer(gControllerRef)^;
      if controllerCell = nil then Exit;
      controller := PPointer(controllerCell)^;
      if controller = nil then Exit;
      TFnQueue(Pointer(gQueueFn))(controller, textValue, imageValue);
      SvSet(args[0], 1);
    except
      on E: Exception do LogProblem(gLog, 'SolUiNotify: queue rejected after exception');
    end;
  finally
    FreeArg(textValue);
    FreeArg(imageValue);
  end;
end;

function PopupRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolUiNotify', @HandleNotify);
  Result := 1;
end;

function UiPopup_Install: Boolean;
begin
  gLog := LogChannel('UiNotify', 'UI');
  gReady := GeSymsOk(['G_PopupControllerRef',
    'TfPopUpController.QueueNotification', 'F_WStrClr']);
  if gReady then
  begin
    gControllerRef := GeSym('G_PopupControllerRef');
    gQueueFn := GeSym('TfPopUpController.QueueNotification');
    gWStrClr := GeSym('F_WStrClr');
  end
  else LogProblem(gLog, 'symbols missing -> SolUiNotify unavailable');
  ScriptFns_AddRegistrar(@PopupRegistrar);
  Result := gReady;
end;

end.
