unit ui_keybindings;
{ User key bindings for SolUtilities.  Layout and localized strings live in
  SolUtilities Main/Lang.  This unit bridges the native keyboard dispatch and
  the existing UserSettingsConfig used by CfgSettings.ApplyClicked. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface
function UiKeyBindings_Install: Boolean;
function UiKeyBindings_TranslateUp(form: Pointer; key: LongWord): LongWord;
procedure UiKeyBindings_Save;
{$IFDEF GE_TESTHOOKS}
function UiKeyBindings_SelfTest: LongInt;
{$ENDIF}
implementation
uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang, script_fns,
  gi_tree, panel_tree;
const
  MAX_BINDINGS = 192;
  ML_ROOT = $18;
  ML_NAME = $04;
  CAT_SPACE = 0; CAT_SHIP = 1; CAT_PLANET = 2; CAT_ARCADE = 3;
  CAT_MENU = 4; CAT_UI = 5;
type
  TBinding = record
    Id, Caption: WideString;
    Category, DefaultKey, AssignedKey, Modifiers: LongInt;
  end;
  TFnBroadcast = procedure(Self: Pointer; key: LongWord); register;
  TFnClose = procedure(Self: Pointer); register;
  TFnForm = function(name: Pointer): Pointer; register;
  TFnFind = function(Self, name: Pointer; required_: LongInt): Pointer; register;
  TFnText = procedure(Self, text: Pointer); register;
  TFnSetDown = procedure(Self: Pointer; down: Byte); register;
  TFnUpdateRanges = procedure(Self: Pointer); register;
  TFnFlag = procedure(Self: Pointer; enabled: Byte); register;
  TFnPoint = procedure(Self: Pointer; point: PPoint); register;
var
  gItems: array[0..MAX_BINDINGS-1] of TBinding;
  gCount: LongInt = 0;
  gLangRoot: Pointer = nil;
  gOrigDown, gOrigClose, gOrigModeUi, gOrigEditKey, gOrigGridKey: Pointer;
  gCanvasPanel: Pointer = nil;
  gCanvasOpen: Boolean = False;
  gHidden: TGiMask;
  gDisplayedCategory: LongInt = -1;
  gMissingContentLogged: Boolean = False;
  gReady: Boolean = False;
  gViewCategory: LongInt = CAT_SPACE;
  gCapture: LongInt = -1;
  gResult: LongInt = -1;
  gHeld: array[0..255] of Boolean;
  gHeldKey: array[0..255] of LongWord;

function TextAt(p: Pointer): WideString;
begin
  if p = nil then Result := '' else Result := WideString(PWideChar(p));
end;
function IsEnabled: Boolean;
begin Result := gReady and (LangGetInt('DLLSettings.KeyBindings.Enable',0)<>0); end;
function ClampKey(key: LongInt): LongInt;
begin if (key>=1) and (key<=255) then Result:=key else Result:=0; end;
procedure LoadBindings;
var root, block, child: Pointer; i,j,key: LongInt; item: TBinding;
begin
  root := LangRoot;
  if root = gLangRoot then Exit;
  gLangRoot := root; gCount := 0; gCapture := -1;
  if root = nil then Exit;
  block := LangBlock('SolKeys.Bindings');
  if block = nil then Exit;
  for i:=0 to BlkCount(block)-1 do
  begin
    if gCount>=MAX_BINDINGS then Break;
    child := BlkChild(block,i);
    item.Id := BlkChildName(block,i);
    item.Category := BlkGetInt(child,'Category',-1);
    item.DefaultKey := ClampKey(BlkGetInt(child,'Key',0));
    item.Modifiers := BlkGetInt(child,'Modifiers',0);
    item.Caption := TextAt(BlkGetStr(child,'Caption'));
    if (item.Id='') or (item.Category<CAT_SPACE) or (item.Category>CAT_UI) or
       (item.DefaultKey=0) or (item.Modifiers<0) or (item.Modifiers>7) then Continue;
    { UserSetInt writes a literal parameter name.  A dot here would be read
      by UserGetInt as a path separator on the next Lang/game load. }
    key := ClampKey(UserGetInt('SolKeys_'+item.Id,item.DefaultKey));
    if key=0 then key:=item.DefaultKey;
    { A malformed/stale config cannot create two active actions on one chord. }
    for j:=0 to gCount-1 do
      if (gItems[j].Category=item.Category) and
         (gItems[j].Modifiers=item.Modifiers) and
         (gItems[j].AssignedKey=key) then
      begin key:=item.DefaultKey; Break; end;
    item.AssignedKey := key;
    gItems[gCount] := item; Inc(gCount);
  end;
end;
function FormName(form: Pointer): WideString;
begin
  Result := '';
  if GiValid(form) then Result := TextAt(PPointer(PtrUInt(form)+ML_NAME)^);
end;
function FormCategory(form: Pointer): LongInt;
var name: WideString;
begin
  name:=FormName(form); Result:=CAT_UI;
  if name='StarMap' then Result:=CAT_SPACE
  else if name='Ship' then Result:=CAT_SHIP
  else if (name='Planet') or (name='PlanetNO') or (name='Hangar') or
          (name='EquipmentShop') or (name='GoodsShop2') or (name='Gov') or
          (name='RuinsTalk') then Result:=CAT_PLANET
  else if name='AB' then Result:=CAT_ARCADE
  else if (name='MainForm') or (name='GameMenu') then Result:=CAT_MENU;
end;
function Modifiers(key: LongWord): LongInt;
begin
  Result:=0;
  if (key<>VK_SHIFT) and (GetKeyState(VK_SHIFT)<0) then Result:=Result or 1;
  if (key<>VK_CONTROL) and (GetKeyState(VK_CONTROL)<0) then Result:=Result or 2;
  if (key<>VK_MENU) and (GetKeyState(VK_MENU)<0) then Result:=Result or 4;
end;
function MapKey(category,key,mods: LongInt): LongWord;
var i: LongInt; suppressed: Boolean;
begin
  Result:=key; suppressed:=False;
  for i:=0 to gCount-1 do
    if (gItems[i].Category=category) and (gItems[i].Modifiers=mods) then
    begin
      if gItems[i].AssignedKey=key then Exit(gItems[i].DefaultKey);
      if (gItems[i].DefaultKey=key) and (gItems[i].AssignedKey<>key) then
        suppressed:=True;
    end;
  if suppressed then Result:=0;
end;
function MapDialogJournalKey(const name: WideString; key, mods: LongInt;
  journalEnabled: Boolean): LongWord;
var i: LongInt; bindingId: WideString;
begin
  Result:=key;
  if (mods<>0) or not journalEnabled then Exit;
  if name='Talk' then bindingId:='Space_Journal'
  else if name='PlanetQuest' then bindingId:='Planet_Journal'
  else Exit;
  for i:=0 to gCount-1 do if gItems[i].Id=bindingId then
  begin
    if key=gItems[i].AssignedKey then Result:=gItems[i].DefaultKey
    else if (key=gItems[i].DefaultKey) and
            (gItems[i].AssignedKey<>gItems[i].DefaultKey) then Result:=0;
    Exit;
  end;
end;
function FormRoot: Pointer;
var form: Pointer; name: WideString;
begin
  Result:=nil; name:='CfgSettings';
  if GeSym('F_FindMessageLoop')=0 then Exit;
  form:=TFnForm(Pointer(GeSym('F_FindMessageLoop')))(Pointer(name));
  if GiValid(form) then Result:=PPointer(PtrUInt(form)+ML_ROOT)^;
end;
function Find(root: Pointer; const name: WideString): Pointer;
begin
  Result:=nil;
  if GiValid(root) and (GeSym('TObjectGI.FindByNameRecursive')<>0) then
    Result:=TFnFind(Pointer(GeSym('TObjectGI.FindByNameRecursive')))(root,Pointer(name),0);
end;
procedure SetText(root: Pointer; const name,value: WideString);
var o: Pointer;
begin
  o:=Find(root,name);
  if GiValid(o) and (GeSym('TLabelGI.SetText')<>0) then
    TFnText(Pointer(GeSym('TLabelGI.SetText')))(o,Pointer(value));
end;
function OtherSettingsContent(child: Pointer; ctx: PtrInt): Boolean;
begin
  Result:=GiWorldAnchored(child) and
    not GiNameStarts(GiName(child),'SolKeyContent');
end;
procedure OpenCanvas;
var panel: Pointer;
begin
  panel:=Find(FormRoot,'PanelSet');
  if not GiValid(panel) then Exit;
  if gCanvasOpen and (gCanvasPanel<>panel) then
  begin gHidden.n:=0; gCanvasOpen:=False; end;
  if not gCanvasOpen then
  begin
    GiMaskIf(panel,@OtherSettingsContent,0,gHidden);
    gCanvasPanel:=panel; gCanvasOpen:=True; gDisplayedCategory:=-1;
    gMissingContentLogged:=False;
  end;
end;
procedure CloseCanvas;
var panel,root,content: Pointer; c: LongInt;
begin
  if not gCanvasOpen then Exit;
  root:=FormRoot; panel:=Find(root,'PanelSet');
  if GiValid(panel) and (panel=gCanvasPanel) then
  begin
    for c:=CAT_SPACE to CAT_UI do
    begin
      content:=Find(panel,'SolKeyContent'+GeIntToWS(c));
      if GiValid(content) then ObjSetActive(content,False);
    end;
    GiUnmask(gHidden);
    if GeSym('TfCfgSettings.RefreshVisibleGroup')<>0 then
      TFnClose(Pointer(GeSym('TfCfgSettings.RefreshVisibleGroup')))(GiMessageLoop(panel));
  end;
  gHidden.n:=0; gCanvasPanel:=nil; gCanvasOpen:=False;
  gDisplayedCategory:=-1;
end;
procedure ResetSettingsUi;
var root, keys, stock, warning, warningMod, tab: Pointer;
begin
  root:=FormRoot;
  if not GiValid(root) then Exit;
  keys:=Find(root,'SolKeysPanel');
  if not GiValid(keys) or not GiActive(keys) then Exit;
  ObjSetActive(keys,False);
  stock:=Find(root,'PanelSet');
  if GiValid(stock) then ObjSetActive(stock,True);
  warning:=Find(root,'Warning');
  if GiValid(warning) then ObjSetActive(warning,True);
  warningMod:=Find(root,'WarningMod');
  if GiValid(warningMod) then ObjSetActive(warningMod,True);
  tab:=Find(root,'ButSolKeys');
  if GeSym('TGraphButtonGI.SetDown')<>0 then
    if GiValid(tab) then TFnSetDown(Pointer(GeSym('TGraphButtonGI.SetDown')))(tab,0);
end;
function RowIndex(row: LongInt): LongInt;
var i,n: LongInt;
begin
  if row<0 then Exit(-1);
  Result:=-1; n:=0;
  for i:=0 to gCount-1 do if gItems[i].Category=gViewCategory then
  begin
    if n=row then Exit(i);
    Inc(n);
  end;
end;
function CategoryCount: LongInt;
var i: LongInt;
begin
  Result:=0;
  for i:=0 to gCount-1 do if gItems[i].Category=gViewCategory then Inc(Result);
end;
function SpecialKeyText(key: LongInt): WideString;
begin
  case key of
    VK_PAUSE: Result:='Pause';
    VK_CANCEL: Result:='Break';
    VK_SNAPSHOT: Result:='Print Screen';
    VK_NUMLOCK: Result:='Num Lock';
    VK_SCROLL: Result:='Scroll Lock';
    VK_LWIN: Result:='Left Win';
    VK_RWIN: Result:='Right Win';
    VK_APPS: Result:='Menu';
    VK_BROWSER_BACK: Result:='Browser Back';
    VK_BROWSER_FORWARD: Result:='Browser Forward';
    VK_MEDIA_NEXT_TRACK: Result:='Next Track';
    VK_MEDIA_PREV_TRACK: Result:='Previous Track';
    VK_MEDIA_STOP: Result:='Media Stop';
    VK_MEDIA_PLAY_PAUSE: Result:='Play/Pause';
    VK_VOLUME_MUTE: Result:='Mute';
    VK_VOLUME_DOWN: Result:='Volume Down';
    VK_VOLUME_UP: Result:='Volume Up';
  else Result:='';
  end;
end;
function KeyText(key,mods: LongInt): WideString;
var scan: LongInt; buf: array[0..63] of WideChar; n: LongInt;
    name: WideString;
begin
  Result:='';
  if (mods and 2)<>0 then Result:=Result+'Ctrl+';
  if (mods and 1)<>0 then Result:=Result+'Shift+';
  if (mods and 4)<>0 then Result:=Result+'Alt+';
  name:=SpecialKeyText(key);
  if name<>'' then Exit(Result+name);
  scan:=MapVirtualKeyW(key,0) shl 16;
  if (key=VK_LEFT) or (key=VK_RIGHT) or (key=VK_UP) or (key=VK_DOWN) or
     (key=VK_INSERT) or (key=VK_DELETE) or (key=VK_HOME) or (key=VK_END) or
     (key=VK_PRIOR) or (key=VK_NEXT) then scan:=scan or $1000000;
  n:=GetKeyNameTextW(scan,@buf[0],Length(buf));
  if n>0 then Result:=Result+WideString(PWideChar(@buf[0]))
  else Result:=Result+GeIntToWS(key);
end;
procedure RefreshUi;
var root, panel, list: Pointer; i,k,c: LongInt; origin: TPoint;
    nm,cat,status: WideString;
begin
  LoadBindings;
  root:=FormRoot;
  if not GiValid(root) then Exit;
  cat:='SolKeys.Category.'+GeIntToWS(gViewCategory);
  SetText(root,'SolKeyCategory',TextAt(LangGetStr(cat)));
  panel:=Find(root,'PanelSet');
  for c:=CAT_SPACE to CAT_UI do
  begin
    list:=Find(panel,'SolKeyContent'+GeIntToWS(c));
    if GiValid(list) then ObjSetActive(list,gCanvasOpen and (c=gViewCategory));
  end;
  list:=Find(panel,'SolKeyContent'+GeIntToWS(gViewCategory));
  if gCanvasOpen and not GiValid(list) and not gMissingContentLogged then
  begin
    GeLog('KeyBindings: selected content was not created by SolUiTemplate');
    gMissingContentLogged:=True;
  end;
  if gCanvasOpen and GiValid(panel) and GiValid(list) then
  begin
    TFnUpdateRanges(Pointer(GeSym('TPanelScrollBarGI.UpdateScrollRanges')))(panel);
    TFnFlag(Pointer(GeSym('TPanelScrollBarGI.SetVerticalScrollbarEnabled')))
      (panel,Ord(GiHeight(list)>GiHeight(panel)));
    if gDisplayedCategory<>gViewCategory then
    begin
      origin.X:=0; origin.Y:=0;
      TFnPoint(Pointer(GeSym('TPanelScrollBarGI.SetScrollOffset')))(panel,@origin);
      gDisplayedCategory:=gViewCategory;
    end;
  end;
  for i:=0 to CategoryCount-1 do
  begin
    k:=RowIndex(i); nm:=GeIntToWS(gViewCategory)+'_'+GeIntToWS(i);
    if k<0 then Continue;
    SetText(root,'SolKeyName'+nm,gItems[k].Caption);
    SetText(root,'SolKeyValue'+nm,KeyText(gItems[k].AssignedKey,gItems[k].Modifiers));
  end;
  status:='';
  if gCapture>=0 then status:=TextAt(LangGetStr('SolKeys.PressKey'));
  SetText(root,'SolKeyStatus',status);
end;
procedure CaptureKey(key: LongWord);
var i,mods: LongInt;
begin
  gResult:=-3;
  if (gCapture<0) or (gCapture>=gCount) then Exit;
  i:=gCapture; gCapture:=-1;
  mods:=Modifiers(key);
  if (key=VK_ESCAPE) then begin gResult:=-4; RefreshUi; Exit; end;
  if (key=0) or (key>255) or (mods<>gItems[i].Modifiers) or
     (key=VK_F9) then begin RefreshUi; Exit; end;
  for mods:=0 to gCount-1 do
    if (mods<>i) and (gItems[mods].Category=gItems[i].Category) and
       (gItems[mods].Modifiers=gItems[i].Modifiers) and
       (gItems[mods].AssignedKey=LongInt(key)) then
    begin gResult:=mods; RefreshUi; Exit; end;
  gItems[i].AssignedKey:=key; gResult:=-2; RefreshUi;
end;
procedure HkDown(Self: Pointer; key: LongWord); register;
var form: Pointer; mapped: LongWord;
begin
  form:=GiMessageLoop(Self);
  if GiValid(form) and (PPointer(PtrUInt(form)+ML_ROOT)^=Self) then
  begin
    LoadBindings;
    if (FormName(form)='CfgSettings') and (gCapture>=0) then
    begin
      CaptureKey(key);
      TFnBroadcast(gOrigDown)(Self,0);
      Exit;
    end;
    if FormName(form)='CfgSettings' then
    begin TFnBroadcast(gOrigDown)(Self,key); Exit; end;
    if IsEnabled and (key<256) then
    begin
      if gHeld[key] then mapped:=gHeldKey[key]
      else
      begin
        mapped:=MapDialogJournalKey(FormName(form),key,Modifiers(key),
          LangGetInt('DLLSettings.Dialog.Journal',0)<>0);
        if (mapped=key) and (FormName(form)<>'Talk') and
           (FormName(form)<>'PlanetQuest') then
          mapped:=MapKey(FormCategory(form),key,Modifiers(key));
        gHeld[key]:=True; gHeldKey[key]:=mapped;
      end;
      { Zero suppresses the old binding.  ExecuteUiCode does not bind KEYMOD
        for key zero, so forwarding it crashes mods that read KEYMOD. }
      if mapped=0 then Exit;
      TFnBroadcast(gOrigDown)(Self,mapped); Exit;
    end;
  end;
  TFnBroadcast(gOrigDown)(Self,key);
end;
procedure HkEditKey(Self: Pointer; key: LongWord); register;
begin
  if (key<=High(gHeld)) and gHeld[key] then key:=gHeldKey[key];
  if key=0 then Exit;
  TFnBroadcast(gOrigEditKey)(Self,key);
end;
procedure HkGridKey(Self: Pointer; key: LongWord); register;
begin
  if (key<=High(gHeld)) and gHeld[key] then key:=gHeldKey[key];
  if key=0 then Exit;
  TFnBroadcast(gOrigGridKey)(Self,key);
end;
function UiKeyBindings_TranslateUp(form: Pointer; key: LongWord): LongWord;
begin
  Result:=key;
  if (key<=High(gHeld)) and gHeld[key] then
  begin Result:=gHeldKey[key]; gHeld[key]:=False; end;
end;
procedure HkClose(Self: Pointer); register;
begin
  gCapture:=-1; gResult:=-1;
  CloseCanvas;
  ResetSettingsUi;
  TFnClose(gOrigClose)(Self);
  gLangRoot:=nil; { discard un-applied changes; Apply stores them first }
end;
procedure HkModeUi(Self: Pointer); register;
var root, previous, tab: Pointer; pos: TPoint;
begin
  TFnClose(gOrigModeUi)(Self);
  if gCanvasOpen then
  begin CloseCanvas; ResetSettingsUi; end;
  root:=FormRoot;
  previous:=Find(root,'ButGroup2'); tab:=Find(root,'ButSolKeys');
  if not GiValid(previous) or not GiValid(tab) then Exit;
  pos:=GiLocalPos(tab)^; pos.Y:=GiLocalPos(previous)^.Y+40;
  if pos.Y<>GiLocalPos(tab)^.Y then
    TFnPoint(Pointer(GeSym('TObjectGI.SetPosition')))(tab,@pos);
end;
procedure UiKeyBindings_Save;
var i: LongInt;
begin
  LoadBindings;
  for i:=0 to gCount-1 do UserSetInt('SolKeys_'+gItems[i].Id,gItems[i].AssignedKey);
end;
function FnView(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var mode,step: LongInt;
begin
  mode:=0; step:=0;
  if count>=2 then begin mode:=SvGet(args[1]); step:=SvGet(args[2]); end;
  LoadBindings;
  if mode=2 then
  begin
    CloseCanvas; gCapture:=-1;
    SvSet(args[0],gViewCategory); Exit(LongInt(args[0]));
  end;
  case mode of
    0: gViewCategory:=(gViewCategory+step+6) mod 6;
  end;
  gCapture:=-1; RefreshUi;
  SvSet(args[0],gViewCategory); Result:=LongInt(args[0]);
end;
function FnSelect(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
begin
  LoadBindings; gCapture:=-1;
  if count>=1 then gCapture:=RowIndex(SvGet(args[1]));
  RefreshUi;
  SvSet(args[0],Ord(gCapture>=0)); Result:=LongInt(args[0]);
end;
function FnRefresh(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
begin OpenCanvas; RefreshUi; SvSet(args[0],1); Result:=LongInt(args[0]); end;
function FnResult(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
begin SvSet(args[0],gResult); Result:=LongInt(args[0]); gResult:=-1; end;
function FnName(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var i: LongInt; value: WideString;
begin
  i:=-1; if count>=1 then i:=SvGet(args[1]);
  value:=''; if (i>=0) and (i<gCount) then value:=gItems[i].Caption;
  SvSetStr(args[0],value); Result:=LongInt(args[0]);
end;
function FnReset(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var i: LongInt;
begin
  LoadBindings;
  for i:=0 to gCount-1 do if gItems[i].Category=gViewCategory then
    gItems[i].AssignedKey:=gItems[i].DefaultKey;
  gCapture:=-1; RefreshUi;
  SvSet(args[0],1); Result:=LongInt(args[0]);
end;
function RegisterFns(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry,'SolKeysView',@FnView);
  RegisterScriptFn(registry,'SolKeysSelect',@FnSelect);
  RegisterScriptFn(registry,'SolKeysRefresh',@FnRefresh);
  RegisterScriptFn(registry,'SolKeysResult',@FnResult);
  RegisterScriptFn(registry,'SolKeysName',@FnName);
  RegisterScriptFn(registry,'SolKeysReset',@FnReset);
  Result:=6;
end;
function UiKeyBindings_Install: Boolean;
begin
  Result:=False;
  if not GeSymsOk(['TObjectGI.BroadcastKeyDown','TfCfgSettings.OnClose',
    'TEditGI.ProcessKeyDown','TGridGI.ProcessKeyDown',
    'TGraphButtonGI.SetDown','TPanelScrollBarGI.UpdateScrollRanges',
    'TPanelScrollBarGI.SetVerticalScrollbarEnabled',
    'TPanelScrollBarGI.SetScrollOffset',
    'TfCfgSettings.RefreshVisibleGroup','TfCfgSettings.RefreshModeUi',
    'TObjectGI.SetPosition',
    'F_FindMessageLoop',
    'TObjectGI.FindByNameRecursive','TLabelGI.SetText',
    'Cfg.UserSettingsRootCell','Par.SetOrAdd']) then
  begin GeLog('KeyBindings: symbols missing -> vanilla keyboard'); Exit; end;
  ScriptFns_AddRegistrar(@RegisterFns);
  Result:=SolHookEntryAuto(Api,'KeyBindings.Down','SolEngine',
    GeSym('TObjectGI.BroadcastKeyDown'),'',@HkDown,@gOrigDown)=GH_OK;
  Result:=(SolHookEntryAuto(Api,'KeyBindings.Close','SolEngine',
    GeSym('TfCfgSettings.OnClose'),'',@HkClose,@gOrigClose)=GH_OK) and Result;
  Result:=(SolHookEntryAuto(Api,'KeyBindings.ModeUi','SolEngine',
    GeSym('TfCfgSettings.RefreshModeUi'),'',@HkModeUi,@gOrigModeUi)=GH_OK) and Result;
  Result:=(SolHookEntryAuto(Api,'KeyBindings.EditKey','SolEngine',
    GeSym('TEditGI.ProcessKeyDown'),'',@HkEditKey,@gOrigEditKey)=GH_OK) and Result;
  Result:=(SolHookEntryAuto(Api,'KeyBindings.GridKey','SolEngine',
    GeSym('TGridGI.ProcessKeyDown'),'',@HkGridKey,@gOrigGridKey)=GH_OK) and Result;
  gReady:=Result;
end;
{$IFDEF GE_TESTHOOKS}
function UiKeyBindings_SelfTest: LongInt;
var oldCount: LongInt; oldSpace,oldPlanet: TBinding;
begin
  Result:=0; oldCount:=gCount; oldSpace:=gItems[0]; oldPlanet:=gItems[1];
  try
    gCount:=2;
    gItems[0].Id:='Space_Journal'; gItems[0].DefaultKey:=VK_F1; gItems[0].AssignedKey:=Ord('J');
    gItems[1].Id:='Planet_Journal'; gItems[1].DefaultKey:=VK_F1; gItems[1].AssignedKey:=Ord('P');
    if MapDialogJournalKey('Talk',Ord('J'),0,True)<>VK_F1 then Exit(1);
    if MapDialogJournalKey('Talk',VK_F1,0,True)<>0 then Exit(2);
    if MapDialogJournalKey('PlanetQuest',Ord('P'),0,True)<>VK_F1 then Exit(3);
    if MapDialogJournalKey('PlanetQuest',VK_F1,0,True)<>0 then Exit(4);
    if MapDialogJournalKey('Talk',Ord('J'),0,False)<>Ord('J') then Exit(5);
    if MapDialogJournalKey('Talk',Ord('J'),1,True)<>Ord('J') then Exit(6);
    if MapDialogJournalKey('Gov',Ord('J'),0,True)<>Ord('J') then Exit(7);
    if KeyText(VK_PAUSE,0)<>'Pause' then Exit(8);
    if KeyText(VK_PAUSE,2)<>'Ctrl+Pause' then Exit(9);
  finally
    gCount:=oldCount; gItems[0]:=oldSpace; gItems[1]:=oldPlanet;
  end;
end;
{$ENDIF}
end.
