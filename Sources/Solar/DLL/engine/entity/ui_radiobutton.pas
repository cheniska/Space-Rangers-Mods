unit ui_radiobutton;
{ ============================================================================
  ui_radiobutton -- script access to the RadioGroup control (TRadioGroupGI) of forms:

      sel = RadioButtonCheck(form, path)           -- name of the checked item ('' when none)
      sel = RadioButtonCheck(form, path, item)     -- checks the item named `item` first, then returns the checked one

  form  = form name as in UICheckElement ('' = the innermost open screen, i.e. the open custom form);
  path  = element path as in UICheckElement ('Panel:Group' or just 'Group').
  The control itself is stock: a form block `RadioGroup ^{ RadioButton ^{ item=x,y ... } Checked=item }` (images are
  taken from <ConfigPath>.IUnchecked / .IChecked); what the engine never gave a script is the state of it.
  Setting an item from the script does not fire the group's own selection callback (same as UICheckElement IsDown
  with a value, which does not run the button handler): the script that sets the value already knows it.

  An unknown form / element, a control that is not a RadioGroup, or missing symbols answer '' and write one line to
  the log (a native function must not raise a Delphi exception into the script VM). `item` that names nothing
  unchecks the whole group.
  Nothing is hooked: the function is only a registry entry, so a game without a script that calls it is vanilla.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function UiRadioButton_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_log, script_fns, gi_tree;

type
  TFnLoopByName = function(name: Pointer): Pointer; register;               { EAX=WideString -> loop or nil }
  TFnInnermost  = function: Pointer; register;                                { -> loop }
  TFnFindPath   = function(loop: Pointer; path: Pointer): Pointer; register; { EAX=loop EDX=WideString -> control or nil }
  TFnIsClass    = function(obj: Pointer; cls: Pointer): ByteBool; register;
  TFnSelect     = procedure(group: Pointer; name: Pointer); register;        { EAX=Self EDX=WideString }
  TFnVarSetStr  = procedure(dst: Pointer; s: Pointer); register;             { EAX=dst var EDX=WideString (copied) }
  TFnWStrClr    = procedure(p: Pointer); register;                            { EAX=@var }

var
  gLog: PLogChannel = nil;
  gLoopByName, gInnermost, gFindPath, gIsClass, gSelect, gVarSetStr, gWStrClr, gRadioVmt: PtrUInt;
  gReady: Boolean = False;

function WsLen(ws: Pointer): LongInt;
begin
  if ws = nil then Result := 0 else Result := PLongInt(PtrUInt(ws) - 4)^ div 2;
end;

{ release an engine-allocated WideString taken with SvGetStr }
procedure WsFree(var ws: Pointer);
begin
  if ws <> nil then TFnWStrClr(Pointer(gWStrClr))(@ws);
  ws := nil;
end;

{ the script return value: a copy of `ws` (nil = '') }
procedure ReturnStr(dst: Pointer; ws: Pointer);
begin
  TFnVarSetStr(Pointer(gVarSetStr))(dst, ws);
end;

function Handler_RadioButtonCheck(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var form, path, item, nameCopy, loop, ctl, chk: Pointer;
begin
  Result := LongInt(argArray[0]);
  form := nil; path := nil; item := nil; nameCopy := nil;
  try
    if (not gReady) or (argCount < 2) then
    begin
      LogProblem(gLog, 'RadioButtonCheck: unavailable or fewer than 2 arguments -> ''''');
      ReturnStr(argArray[0], nil);
      Exit;
    end;
    SvGetStr(argArray[1], @form);
    SvGetStr(argArray[2], @path);
    if WsLen(form) = 0 then loop := TFnInnermost(Pointer(gInnermost))()
    else loop := TFnLoopByName(Pointer(gLoopByName))(form);
    ctl := nil;
    if GiValid(loop) then ctl := TFnFindPath(Pointer(gFindPath))(loop, path);
    if (not GiValid(ctl)) or (not TFnIsClass(Pointer(gIsClass))(ctl, Pointer(gRadioVmt))) then
    begin
      LogProblem(gLog, 'RadioButtonCheck: no RadioGroup at that form/path -> ''''');
      ReturnStr(argArray[0], nil);
      Exit;
    end;
    if argCount >= 3 then
    begin
      SvGetStr(argArray[3], @item);
      TFnSelect(Pointer(gSelect))(ctl, item);
    end;
    chk := GiRadioChecked(ctl);
    if chk = nil then ReturnStr(argArray[0], nil)
    else
    begin
      nameCopy := GiName(chk);          { the checked image shares the item's name; the engine copies it }
      ReturnStr(argArray[0], nameCopy);
    end;
  finally
    WsFree(form); WsFree(path); WsFree(item);
  end;
end;

function RadioRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'RadioButtonCheck', @Handler_RadioButtonCheck);
  Result := 1;
end;

function UiRadioButton_Install: Boolean;
begin
  Result := False;
  gLog := LogChannel('RadioButton', 'UI');
  if not GeSymsOk(['TRadioGroupGI', 'TRadioGroupGI.SelectItem', 'F_FindMessageLoop', 'F_GetInnermostScreenLoop',
                   'TMessageLoopGI.FindControlByPath', 'F_IsClass', 'F_VarSetStr', 'F_WStrClr']) then
  begin LogProblem(gLog, 'symbols missing -> no RadioButtonCheck (a call answers an empty string)'); end
  else
  begin
    gRadioVmt := GeSym('TRadioGroupGI');
    gSelect := GeSym('TRadioGroupGI.SelectItem');
    gLoopByName := GeSym('F_FindMessageLoop');
    gInnermost := GeSym('F_GetInnermostScreenLoop');
    gFindPath := GeSym('TMessageLoopGI.FindControlByPath');
    gIsClass := GeSym('F_IsClass');
    gVarSetStr := GeSym('F_VarSetStr');
    gWStrClr := GeSym('F_WStrClr');
    gReady := True;
    Result := True;
  end;
  ScriptFns_AddRegistrar(@RadioRegistrar);   { the function exists either way: a script must not hit an unknown name }
end;

end.
