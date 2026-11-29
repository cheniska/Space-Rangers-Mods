unit equip_use;
{ Native OnUseCode for registry-backed equipment of every supported kind.
  CustomEquipment.<definition>.OnUseCode is a normal BlockPar code block.
  UseRequiresEquipped=1 admits only installed items; UseInSpace=1 defers the
  activation until the ship screen has closed and StarMap draws its first frame.
  No ScriptItem binding, item-field borrowing or persistent script variables.
  Uses the original Use side panel, integrity checks and inventory restoration.
  Without a definition/OnUseCode the original runner and mouse handler are used.
  All Lang lookups are live; deferred work is discarded after a root/game change. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
interface
function EquipUse_Install: Boolean;
{$ifdef GE_TESTHOOKS}
function EquipUse_SelfTest: LongInt;
{$endif}
implementation
uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang,
     equip_logic, equip_ext, equip_owner, equip_slots, gi_tree;
const
  ITEM_ID=$08; ITEM_BINDING=$2C; BINDING_ONUSE=$48;
  FORM_EXIT=$60; FORM_PLAYSOUNDS=$A4; FORM_REOPEN=$D4;
  FORM_SELECTED_KIND=$34C; FORM_SELECTED_ITEM=$35C;
  FORM_SELECTED_ORIGIN=$360; FORM_SELECTED_SLOT=$364;
  FORM_CHANGED=$3BC; FORM_PRESERVE_MUSIC=$3BD; FORM_USE_TIMER=$3F4;
  LIST_COUNT=$08;
type
  TSelfFn=procedure(Self:Pointer);register;
  TSelfArgFn=procedure(Self,Arg:Pointer);register;
  TSelfIntFn=procedure(Self:Pointer;Value:LongInt);register;
  TBoolFn=function:Boolean;register;
  TPlayerFn=function:Pointer;register;
  TShipBoolFn=function(Ship:Pointer):Boolean;register;
  TUseFn=function(Item,Ship:Pointer):LongInt;register;
  { ABI checked on current build: fourth argument is a pointer to a TPoint
    passed on the stack (the original immediately copies its eight bytes). }
  TMouseFn=procedure(Self,Sender:Pointer;Keys:LongWord;Point:Pointer);register;
  TConcatFn=procedure(Block,OutString:Pointer);register;
  TExecuteFn=procedure(Source,Scope:Pointer);register;
  TSnapFn=procedure(Snapshot:Pointer);register;
  TListAddFn=function(List,Item:Pointer):LongInt;register;
  TListDelFn=procedure(List:Pointer;Index:LongInt);register;
  TListGetFn=function(List:Pointer;Index:LongInt):Pointer;register;
  TNameFn=function(Self,Name:Pointer):Pointer;register;
  TPending=record
    Item,Ship,Galaxy,Root:Pointer;
    Id,Hash:LongWord;
  end;
var
  gReady:Boolean=False;
  gOrigUse,gOrigMouse:Pointer;
  gPlayer,gCurrentLoop:TPlayerFn; gNormal:TShipBoolFn; gPendingFn:TBoolFn;
  gOpen,gReturn,gRefresh:TSelfFn;
  gClose,gCursor:TSelfArgFn; gGetByName:TNameFn;
  gCheck1,gCheck2,gPrime1,gPrime2:TSelfIntFn;
  gConcat:TConcatFn; gExecute:TExecuteFn;
  gSnap,gUnSnap:TSnapFn;
  gAdd:TListAddFn;gDelete:TListDelFn;gGet:TListGetFn;
  gGalaxyCell,gHoldCell,gUseCell,gShipStackCell,gParamStackCell:PtrUInt;
  gPending:TPending;

function Galaxy:Pointer;inline;
begin Result:=PPointer(gGalaxyCell)^;end;
function Stack(Cell:PtrUInt):Pointer;
var p:Pointer;
begin Result:=nil;p:=PPointer(Cell)^;if p<>nil then Result:=PPointer(p)^;end;
function Count(List:Pointer):LongInt;inline;
begin Result:=PLongInt(PtrUInt(List)+LIST_COUNT)^;end;
function ItemBindingHasUse(Item:Pointer):Boolean;
var p,s:Pointer;
begin
  Result:=False;if Item=nil then Exit;
  p:=PPointer(PtrUInt(Item)+ITEM_BINDING)^;if p=nil then Exit;
  s:=PPointer(PtrUInt(p)+BINDING_ONUSE)^;
  Result:=(s<>nil) and (PWideChar(s)^<>#0);
end;
function UseSource(d:PEqDef):WideString;
var b:Pointer;
begin
  Result:='';if d=nil then Exit;
  b:=LangBlock('CustomEquipment.'+d^.Name+'.OnUseCode');
  if b<>nil then gConcat(b,@Result);
end;
function Flag(d:PEqDef;const Name:WideString):Boolean;
begin Result:=LangGetInt('CustomEquipment.'+d^.Name+'.'+Name,0)<>0;end;
function Installed(Item,Ship:Pointer;d:PEqDef):Boolean;
var p:TEqPlacement;
begin
  Result:=EquipPlacementOf(Item,d,Ship,Galaxy,gPlayer(),p) and
          p.Installed and (p.Ship=Ship);
end;

{ The same CurItem and ship/parameter context as vanilla RunItemUseCode, with
  exception-safe restoration including a nested activation of another item. }
function RunCode(Item,Ship:Pointer;const Source:WideString):LongInt;
var saved:Pointer;snap:array[0..2]of LongWord;ships,params:Pointer;
begin
  Result:=0;if Source='' then Exit;
  ships:=Stack(gShipStackCell);params:=Stack(gParamStackCell);
  if (ships=nil) or (params=nil) then Exit;
  saved:=PPointer(PPointer(gUseCell)^)^;
  PPointer(PPointer(gUseCell)^)^:=Item;
  gAdd(ships,Ship);gAdd(params,nil);
  try
    gSnap(@snap[0]);
    try gExecute(Pointer(Source),nil);
    finally gUnSnap(@snap[0]);end;
    Result:=LongInt(PtrUInt(gGet(params,Count(params)-1)));
  finally
    gDelete(params,Count(params)-1);gDelete(ships,Count(ships)-1);
    PPointer(PPointer(gUseCell)^)^:=saved;
  end;
end;

function HkUse(Item,Ship:Pointer):LongInt;register;
var d:PEqDef;source:WideString;
begin
  if not gReady or ItemBindingHasUse(Item) then Exit(TUseFn(gOrigUse)(Item,Ship));
  d:=EquipDefOf(Item);source:=UseSource(d);
  if source='' then Exit(TUseFn(gOrigUse)(Item,Ship));
  Result:=0;
  if Flag(d,'UseRequiresEquipped') and not Installed(Item,Ship,d) then Exit;
  if Flag(d,'UseInSpace') then
  begin
    if (Ship<>gPlayer()) or not gNormal(Ship) then Exit;
    gPending.Item:=Item;gPending.Ship:=Ship;gPending.Galaxy:=Galaxy;
    gPending.Root:=LangRoot;gPending.Id:=PLongWord(PtrUInt(Item)+ITEM_ID)^;
    gPending.Hash:=d^.Hash;
    Exit(1);
  end;
  Result:=RunCode(Item,Ship,source);
end;

procedure OnSpaceFrame(Form,Unused:PtrUInt);cdecl;
var p:TPending;d:PEqDef;source:WideString;
begin
  if not gReady or (gPending.Item=nil) then Exit;
  if gCurrentLoop()<>Pointer(Form) then Exit;
  p:=gPending;FillChar(gPending,SizeOf(gPending),0);
  if (p.Galaxy<>Galaxy) or (p.Root<>LangRoot) or (p.Ship<>gPlayer()) then Exit;
  if not gNormal(p.Ship) then Exit;
  { Compare the borrowed pointer with live inventory entries BEFORE reading it. }
  if EquipOwnerOf(p.Item,p.Ship,Galaxy,gPlayer())<>p.Ship then Exit;
  if PLongWord(PtrUInt(p.Item)+ITEM_ID)^<>p.Id then Exit;
  d:=EquipDefOf(p.Item);if (d=nil) or (d^.Hash<>p.Hash) then Exit;
  if Flag(d,'UseRequiresEquipped') and not Installed(p.Item,p.Ship,d) then Exit;
  source:=UseSource(d);RunCode(p.Item,p.Ship,source);
end;

procedure OnShowInfo(Form,HoveredItem:PtrUInt);cdecl;
var item,ship:Pointer;d:PEqDef;source:WideString;heldInstalled:Boolean;
begin
  if not gReady then Exit;
  if PByte(Form+FORM_PRESERVE_MUSIC)^<>0 then Exit;
  ship:=PPointer(gHoldCell)^;if (ship=nil) or (ship<>gPlayer()) then Exit;
  item:=PPointer(Form+FORM_SELECTED_ITEM)^;
  if item=nil then item:=Pointer(HoveredItem);
  if (item=nil) or ItemBindingHasUse(item) then Exit;
  d:=EquipDefOf(item);source:=UseSource(d);if source='' then Exit;
  if Flag(d,'UseInSpace') and not gNormal(ship) then Exit;
  heldInstalled:=(item=PPointer(Form+FORM_SELECTED_ITEM)^) and
    (PLongInt(Form+FORM_SELECTED_KIND)^=2) and
    (PLongInt(Form+FORM_SELECTED_ORIGIN)^=0) and
    (PLongInt(Form+FORM_SELECTED_SLOT)^<0);
  if Flag(d,'UseRequiresEquipped') and not heldInstalled then
    if not Installed(item,ship,d) then Exit;
  gOpen(Pointer(Form));
end;

procedure HkMouse(Self,Sender:Pointer;Keys:LongWord;Point:Pointer);register;
var item,ship,film:Pointer;d:PEqDef;source,name:WideString;ret:LongInt;
begin
  if not gReady then begin TMouseFn(gOrigMouse)(Self,Sender,Keys,Point);Exit;end;
  item:=PPointer(PtrUInt(Self)+FORM_SELECTED_ITEM)^;
  ship:=PPointer(gHoldCell)^;
  d:=nil;if item<>nil then d:=EquipDefOf(item);
  source:=UseSource(d);
  if (source='') or ItemBindingHasUse(item) or (ship<>gPlayer()) or
     (PLongInt(PtrUInt(Self)+FORM_SELECTED_KIND)^<>2) or
     (PByte(PtrUInt(Self)+FORM_PRESERVE_MUSIC)^<>0) then
  begin TMouseFn(gOrigMouse)(Self,Sender,Keys,Point);Exit;end;
  if PLongWord(PtrUInt(Self)+FORM_USE_TIMER)^<>0 then Exit;
  { Exact inventory/integrity/close ordering of vanilla scripted equipment. }
  gCheck1(Galaxy,521);gCheck2(Galaxy,522);
  gReturn(Self);
  ret:=HkUse(item,ship);
  if gPendingFn() or (PLongInt(PtrUInt(Self)+FORM_EXIT)^<>0) then Exit;
  gPrime1(Galaxy,523);gPrime2(Galaxy,524);
  name:='Main';gCursor(Self,Pointer(name));
  name:='Film';film:=gGetByName(Self,Pointer(name));
  if not GiActive(film) then
  begin
    gRefresh(Self);
    if ret<>1 then
    begin
      PByte(PtrUInt(Self)+FORM_CHANGED)^:=1;
      PByte(PtrUInt(Self)+FORM_REOPEN)^:=1;
      PByte(PtrUInt(Self)+FORM_PLAYSOUNDS)^:=0;
    end;
    gClose(Self,nil);
  end;
end;

function EquipUse_Install:Boolean;
var ok:Boolean;
begin
  Result:=False;
  if not GeSymsOk([
    {$I equip_use_syms.inc}
    'F_Player','F_GetInnermostScreenLoop','P_Galaxy','G_UseCodeItemCell','F_ScriptSnap','F_ScriptUnSnap',
    'F_TListAdd','F_TListDelete','F_TListGet','TMessageLoopGI.GetByName',
    'G_ScriptActionShipStackCell','G_ScriptActionParamStackCell']) then Exit;
  gPlayer:=TPlayerFn(Pointer(GeSym('F_Player')));
  gCurrentLoop:=TPlayerFn(Pointer(GeSym('F_GetInnermostScreenLoop')));
  gNormal:=TShipBoolFn(Pointer(GeSym('TShip.InNormalSpace')));
  gPendingFn:=TBoolFn(Pointer(GeSym('F_HasPendingScriptRequests')));
  gGalaxyCell:=GeSym('P_Galaxy');gHoldCell:=GeSym('G_PlayerHoldShip');gUseCell:=GeSym('G_UseCodeItemCell');
  gShipStackCell:=GeSym('G_ScriptActionShipStackCell');gParamStackCell:=GeSym('G_ScriptActionParamStackCell');
  gOpen:=TSelfFn(Pointer(GeSym('TfShip2.OpenUseSidePanel')));
  gReturn:=TSelfFn(Pointer(GeSym('TfShip2.ReturnSelectedHoldEntry')));
  gRefresh:=TSelfFn(Pointer(GeSym('TfShip2.RefreshShipView')));
  gClose:=TSelfArgFn(Pointer(GeSym('TfShip2.CloseClicked')));
  gCursor:=TSelfArgFn(Pointer(GeSym('TMessageLoopGI.SetCursorByName')));
  gGetByName:=TNameFn(Pointer(GeSym('TMessageLoopGI.GetByName')));
  gConcat:=TConcatFn(Pointer(GeSym('TBlockParEC.ConcatenateValues')));
  gExecute:=TExecuteFn(Pointer(GeSym('F_ExecuteScriptText')));
  gCheck1:=TSelfIntFn(Pointer(GeSym('TGalaxy.CheckIntegrityChecksum1')));
  gCheck2:=TSelfIntFn(Pointer(GeSym('TGalaxy.CheckIntegrityChecksum2')));
  gPrime1:=TSelfIntFn(Pointer(GeSym('TGalaxy.PrimeIntegrityChecksum1')));
  gPrime2:=TSelfIntFn(Pointer(GeSym('TGalaxy.PrimeIntegrityChecksum2')));
  gSnap:=TSnapFn(Pointer(GeSym('F_ScriptSnap')));gUnSnap:=TSnapFn(Pointer(GeSym('F_ScriptUnSnap')));
  gAdd:=TListAddFn(Pointer(GeSym('F_TListAdd')));gDelete:=TListDelFn(Pointer(GeSym('F_TListDelete')));gGet:=TListGetFn(Pointer(GeSym('F_TListGet')));
  ok:=GeOn('Ship.ItemInfo',@OnShowInfo) and GeOn('Space.Frame',@OnSpaceFrame);
  ok:=(SolHookEntryAuto(Api,'EquipUse.Run',GE_OWNER,GeSym('F_RunItemUseCode'),'',@HkUse,@gOrigUse)=GH_OK) and ok;
  ok:=(SolHookEntryAuto(Api,'EquipUse.Mouse',GE_OWNER,GeSym('TfShip2.UseMouseUp'),'',@HkMouse,@gOrigMouse)=GH_OK) and ok;
  gReady:=ok;Result:=ok;
end;
{$ifdef GE_TESTHOOKS}
{$I equip_use_test.inc}
{$endif}
end.
