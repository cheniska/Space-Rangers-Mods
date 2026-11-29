unit ui_templates;
{ Native-only UI bridges. All templates, text, resources, geometry, iteration
  and click behaviour are owned by Main/Lang and script code, not this unit.
  No new hook: registered through the existing script function registry. }
{$mode objfpc}{$H+}{$A8}
interface
function UiTemplateSymbolsOk: Boolean;
function UiTemplate_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function UiTemplate_SelfTest: LongInt;
{$ENDIF}
function RegisterUiTemplateFunctions(registry: Pointer): LongInt;
implementation
uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang, script_fns, gi_tree, ui_template_logic;
const
  ML_ROOT = $18; VMT_LOAD = $C0; VMT_ACTIVE = $28;
  { GAMESOURCE resources/EC_BlockPar.pas: read-only source entries. }
  BLOCK_FIRST = $04; ENTRY_NEXT = $08; ENTRY_KIND = $10;
  ENTRY_NAME = $14; ENTRY_VALUE = $18; ENTRY_BLOCK = $20;
  FRAME_ALPHA = $12D; { GI_Frame.pas: missing from native LoadFrameProperties }
  MAX_ENTRIES = 65536; MAX_DEPTH = 64;
type
  TFnNew = function(vmt: Pointer; allocate: Byte): Pointer; register;
  TFnAdd = function(block, name, value: Pointer): Pointer; register;
  TFnBlock = function(block, path: Pointer): Pointer; register;
  TFnFind = function(Self, name: Pointer; required_: LongInt): Pointer; register;
  TFnForm = function(name: Pointer): Pointer; register;
  TFnControl = function(kind, owner: Pointer): Pointer; register;
  TFnSelf = procedure(Self: Pointer); register;
  TFnLoad = procedure(Self, block: Pointer); register;
  TFnActive = procedure(Self: Pointer; enabled: Boolean); register;
  TFnDestroy = procedure(Self: Pointer; release: Byte); register;
  TTemplateInstance = record Signature: WideString; Block: Pointer; end;
  TCodeSlots = array of PPointer;
  PTemplateControl = ^TTemplateControl;
  TTemplateControl = record
    Next: PTemplateControl;
    Control, Block: Pointer;
    CodeSlots: TCodeSlots;
    Loading, Destroying: Boolean;
  end;
var
  gOriginalDestroy: Pointer;
  gControls: PTemplateControl;
  gCodeBlocks: array of TTemplateInstance;
  gInstances: array of TTemplateInstance;
  gPanel,gCanvas: Pointer;
  gHidden: TGiMask;
  gOpen: Boolean;
function Method(obj: Pointer; slot: LongInt): Pointer;
begin Result := PPointer(PtrUInt(PPointer(obj)^)+PtrUInt(slot))^; end;
function TextAt(obj: Pointer; offset: LongInt): WideString;
var p: Pointer;
begin
  p := PPointer(PtrUInt(obj)+PtrUInt(offset))^;
  if p=nil then Result := '' else Result := WideString(PWideChar(p));
end;
function Find(obj: Pointer; const name: WideString): Pointer;
begin
  Result := nil;
  if GiValid(obj) then Result := TFnFind(Pointer(GeSym('TObjectGI.FindByNameRecursive')))(obj,Pointer(name),0);
end;
function FormRoot(const name: WideString): Pointer;
var form: Pointer;
begin
  Result := nil;
  form := TFnForm(Pointer(GeSym('F_FindMessageLoop')))(Pointer(name));
  if GiValid(form) then Result := PPointer(PtrUInt(form)+ML_ROOT)^;
end;
function UiTemplateSymbolsOk: Boolean;
begin
  Result := GeSymsOk(['TBlockParEC.Create','TBlockParEC.AddParam',
    'TBlockParEC.AddBlockByPath','TBlockParEC.FindBlockByPath',
    'TObjectGI.FreeOwnedChildren','F_FindMessageLoop',
    'TObjectGI.FindByNameRecursive','CreateControlByName',
    'TPanelScrollBarGI.UpdateScrollRanges','TPanelScrollBarGI.SetVerticalScrollbarEnabled',
    'TfGameSettings2.RefreshExtendedGroup']);
end;
procedure Fingerprint(var signature: WideString; const value: WideString);
var len: WideString;
begin Str(Length(value),len); signature := signature+len+':'+value; end;
procedure Clone(source,target: Pointer; const args: TUiTemplateArgs;
  var signature: WideString; depth: LongInt; var budget: LongInt; fingerprintTree: Boolean);
var entry,child: Pointer; kind: LongInt; name,value: WideString;
begin
  if depth>MAX_DEPTH then raise EConvertError.Create('UI template nesting limit');
  entry := PPointer(PtrUInt(source)+BLOCK_FIRST)^;
  while GiValid(entry) do
  begin
    Dec(budget); if budget<0 then raise EConvertError.Create('UI template entry limit');
    kind := PLongInt(PtrUInt(entry)+ENTRY_KIND)^;
    name := UiExpand(TextAt(entry,ENTRY_NAME),args);
    if kind=1 then
    begin
      value := UiExpand(TextAt(entry,ENTRY_VALUE),args);
      if fingerprintTree then
      begin Fingerprint(signature,'P'); Fingerprint(signature,name); Fingerprint(signature,value); end;
      TFnAdd(Pointer(GeSym('TBlockParEC.AddParam')))(target,Pointer(name),Pointer(value));
    end
    else if kind=2 then
    begin
      if fingerprintTree then begin Fingerprint(signature,'B'); Fingerprint(signature,name); end;
      child := TFnBlock(Pointer(GeSym('TBlockParEC.AddBlockByPath')))(target,Pointer(name));
      Clone(PPointer(PtrUInt(entry)+ENTRY_BLOCK)^,child,args,signature,depth+1,budget,fingerprintTree);
      if fingerprintTree then Fingerprint(signature,'E');
    end;
    entry := PPointer(PtrUInt(entry)+ENTRY_NEXT)^;
  end;
end;
{ Complete expanded trees remain immutable: TScriptGICache keys compiled code
  by BLOCK ADDRESS. Reusing an address for different code executes stale code.
  Deduplicate by expanded contents, not source pointers (which reload can reuse). }
function ExpandTemplate(source: Pointer; const args: TUiTemplateArgs; out signature: WideString): Pointer;
var block: Pointer; budget: LongInt;
begin
  block := TFnNew(Pointer(GeSym('TBlockParEC.Create')))(PPointer(LangRoot)^,1);
  try
    signature := ''; budget := MAX_ENTRIES;
    Clone(source,block,args,signature,0,budget,gOriginalDestroy=nil);
    Result := block;
  except
    TFnDestroy(Method(block,-4))(block,1);
    raise;
  end;
end;

function RetainTemplate(var candidate: Pointer; const signature: WideString): Pointer;
var i, n: LongInt;
begin
  for i := 0 to High(gInstances) do
    if gInstances[i].Signature = signature then Exit(gInstances[i].Block);
  n := Length(gInstances);
  SetLength(gInstances, n + 1);
  try
    gInstances[n].Signature := signature;
    gInstances[n].Block := candidate;
  except
    SetLength(gInstances, n);
    raise;
  end;
  Result := candidate;
  candidate := nil;
end;
function IsCodeBlock(const name: WideString): Boolean;
begin
  Result := (WideCompareText(name,'OnPressCode') = 0) or (WideCompareText(name,'OnKey') = 0) or
    (WideCompareText(name,'OnMouseEnterCode') = 0) or (WideCompareText(name,'OnMouseLeaveCode') = 0) or
    (WideCompareText(name,'OnMouseRightClick') = 0);
end;

procedure FingerprintBlock(block: Pointer; var signature: WideString);
var entry: Pointer; kind: LongInt;
begin
  entry := PPointer(PtrUInt(block)+BLOCK_FIRST)^;
  while GiValid(entry) do
  begin
    kind := PLongInt(PtrUInt(entry)+ENTRY_KIND)^;
    if kind = 1 then
    begin
      Fingerprint(signature,'P');
      Fingerprint(signature,TextAt(entry,ENTRY_NAME));
      Fingerprint(signature,TextAt(entry,ENTRY_VALUE));
    end
    else if kind = 2 then
    begin
      Fingerprint(signature,'B');
      Fingerprint(signature,TextAt(entry,ENTRY_NAME));
      FingerprintBlock(PPointer(PtrUInt(entry)+ENTRY_BLOCK)^,signature);
      Fingerprint(signature,'E');
    end;
    entry := PPointer(PtrUInt(entry)+ENTRY_NEXT)^;
  end;
end;

procedure PinCodeBlocks(block: Pointer; const scope: WideString; var slots: TCodeSlots);
var entry, original, shared: Pointer; slot: PPointer;
    name, id, signature, ordinal: WideString; index, i, n: LongInt;
begin
  index := 0;
  entry := PPointer(PtrUInt(block)+BLOCK_FIRST)^;
  while GiValid(entry) do
  begin
    if PLongInt(PtrUInt(entry)+ENTRY_KIND)^ = 2 then
    begin
      name := TextAt(entry,ENTRY_NAME);
      Str(index, ordinal);
      id := scope;
      Fingerprint(id,name);
      Fingerprint(id,ordinal);
      Inc(index);
      slot := PPointer(PtrUInt(entry)+ENTRY_BLOCK);
      if IsCodeBlock(name) then
      begin
        signature := id;
        FingerprintBlock(slot^,signature);
        shared := nil;
        for i := 0 to High(gCodeBlocks) do
          if gCodeBlocks[i].Signature = signature then
          begin
            shared := gCodeBlocks[i].Block;
            Break;
          end;
        n := Length(slots);
        SetLength(slots,n+1);
        if shared = nil then
        begin
          i := Length(gCodeBlocks);
          SetLength(gCodeBlocks,i+1);
          try
            gCodeBlocks[i].Signature := signature;
          except
            SetLength(gCodeBlocks,i);
            raise;
          end;
          shared := slot^;
          gCodeBlocks[i].Block := shared;
        end;
        original := slot^;
        slots[n] := slot;
        slot^ := shared;
        if original <> shared then TFnDestroy(Method(original,-4))(original,1);
      end
      else
        PinCodeBlocks(slot^,id,slots);
    end;
    entry := PPointer(PtrUInt(entry)+ENTRY_NEXT)^;
  end;
end;

procedure DetachCodeSlots(var slots: TCodeSlots);
var i: LongInt;
begin
  for i := 0 to High(slots) do
    if slots[i] <> nil then slots[i]^ := nil;
  slots := nil;
end;

procedure RollbackCodeBlocks(first: LongInt);
var i: LongInt;
    block: Pointer;
begin
  for i := High(gCodeBlocks) downto first do
  begin
    block := gCodeBlocks[i].Block;
    gCodeBlocks[i].Block := nil;
    try
      TFnDestroy(Method(block,-4))(block,1);
    except
      { Preserve the preparation error and continue releasing the remaining blocks. }
    end;
  end;
  SetLength(gCodeBlocks,first);
end;

procedure PrepareCodeBlocks(owner: PTemplateControl; const id: WideString);
var before: LongInt;
begin
  before := Length(gCodeBlocks);
  try
    PinCodeBlocks(owner^.Block,id,owner^.CodeSlots);
  except
    { No control has loaded this tree, so none of its new handlers can be queued. }
    DetachCodeSlots(owner^.CodeSlots);
    RollbackCodeBlocks(before);
    raise;
  end;
end;

procedure FreeControlTemplate(owner: PTemplateControl);
begin
  DetachCodeSlots(owner^.CodeSlots);
  try
    if owner^.Block <> nil then TFnDestroy(Method(owner^.Block,-4))(owner^.Block,1);
  finally
    Dispose(owner);
  end;
end;

procedure HkControlDestroy(Self: Pointer; release: Byte); register;
var node: PTemplateControl;
    link: ^PTemplateControl;
begin
  node := gControls;
  while (node <> nil) and (node^.Control <> Self) do node := node^.Next;
  if (node = nil) or node^.Destroying then
  begin
    TFnDestroy(gOriginalDestroy)(Self,release);
    Exit;
  end;
  { Child controls still borrow their SourceBlock while the destructor runs. }
  node^.Destroying := True;
  try
    TFnDestroy(gOriginalDestroy)(Self,release);
  finally
    node^.Destroying := False;
  end;
  { Child destruction can change the list, so locate the link after the call. }
  link := @gControls;
  while link^ <> node do link := @((link^)^.Next);
  link^ := node^.Next;
  node^.Control := nil;
  if not node^.Loading then FreeControlTemplate(node);
end;

function UiTemplate_Install: Boolean;
begin
  Result := gOriginalDestroy <> nil;
  if Result or not GeSymsOk(['TObjectGI.Destroy']) then Exit;
  Result := SolHookEntryAuto(Api,'UiTemplate.Destroy',GE_OWNER,
    GeSym('TObjectGI.Destroy'),'',@HkControlDestroy,@gOriginalDestroy)=GH_OK;
end;

procedure ExtraProperties(control,block: Pointer; const kind: WideString; depth: LongInt);
var i,alpha: LongInt; child,obj: Pointer; name: WideString;
begin
  if depth>MAX_DEPTH then Exit;
  if kind='Frame' then
  begin
    alpha := BlkGetInt(block,'FillAlpha',255);
    if (alpha>=0) and (alpha<=255) then PByte(PtrUInt(control)+FRAME_ALPHA)^ := alpha;
  end;
  for i:=0 to BlkCount(block)-1 do
  begin
    child := BlkChild(block,i); name := WideString(PWideChar(BlkGetStr(child,'Name')));
    if name='' then Continue;
    obj := Find(control,name);
    if GiValid(obj) then ExtraProperties(obj,child,BlkChildName(block,i),depth+1);
  end;
end;
function TemplateHandler(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var form,parent,path,name,kind,signature: WideString; source,block,owner,obj,candidate: Pointer;
    values: TUiTemplateArgs; i: LongInt; owned: PTemplateControl; id: WideString;
begin
  SvSet(args[0],0); Result := LongInt(args[0]);
  if (count<3) or (count>67) or (LangRoot=nil) or not UiTemplateSymbolsOk then Exit;
  try
    SvGetStr(args[1],@form); SvGetStr(args[2],@parent); SvGetStr(args[3],@path);
    owner := Find(FormRoot(form),parent); source := MainDataBlock(path);
    if not GiValid(owner) or not GiValid(source) then Exit;
    if BlkCount(source)<>1 then Exit;
    SetLength(values,count-3);
    for i:=0 to High(values) do SvGetStr(args[i+4],@values[i]);
    kind := BlkChildName(source,0);
    candidate := ExpandTemplate(BlkChild(source,0), values, signature);
    try
      name := WideString(PWideChar(BlkGetStr(candidate,'Name')));
      if name='' then Exit;
      owned := nil;
      if gOriginalDestroy <> nil then
      begin
        New(owned);
        owned^.Block := candidate;
        owned^.Control := nil;
        owned^.Loading := True;
        owned^.Destroying := False;
        candidate := nil;
      end;
      try
        obj := Find(owner,name);
        if GiValid(obj) then
        begin
          if PPointer(PtrUInt(obj)+GI_OFS_PARENT)^<>owner then Exit;
          TFnDestroy(Method(obj,-4))(obj,1);
        end;
        obj := TFnControl(Pointer(GeSym('CreateControlByName')))(Pointer(kind),owner);
        if not GiValid(obj) then Exit;
        if owned = nil then
          block := RetainTemplate(candidate, signature)
        else
        begin
          owned^.Control := obj;
          owned^.Next := gControls;
          gControls := owned;
          block := owned^.Block;
        end;
        try
          if owned <> nil then
          begin
            id := '';
            Fingerprint(id,form); Fingerprint(id,parent);
            Fingerprint(id,path); Fingerprint(id,name);
            PrepareCodeBlocks(owned,id);
          end;
          TFnLoad(Method(obj,VMT_LOAD))(obj,block);
          if (owned <> nil) and (owned^.Control = nil) then Exit;
          ExtraProperties(obj,block,kind,0);
          SvSet(args[0],1);
        except
          if (owned <> nil) and (owned^.Control <> nil) then
            TFnDestroy(Method(obj,-4))(obj,1);
          raise;
        end;
      finally
        if owned <> nil then
        begin
          owned^.Loading := False;
          if owned^.Control = nil then FreeControlTemplate(owned);
        end;
      end;
    finally
      if candidate <> nil then TFnDestroy(Method(candidate,-4))(candidate,1);
    end;
  except on E: Exception do GeLog('UI template: '+AnsiString(E.Message)); end;
end;
function OtherContent(child: Pointer; ctx: PtrInt): Boolean;
begin Result := (child<>gCanvas) and GiWorldAnchored(child); end;
function SettingsCanvasHandler(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var name: WideString; panel,canvas: Pointer; origin: TPoint; enabled: Boolean;
begin
  SvSet(args[0],0); Result := LongInt(args[0]);
  if (count<>2) or not UiTemplateSymbolsOk then Exit;
  SvGetStr(args[1],@name); enabled := SvGet(args[2])<>0;
  panel := Find(FormRoot('GameSettings'),'PanelSet'); canvas := Find(panel,name);
  if not GiValid(panel) or not GiValid(canvas) then Exit;
  if enabled then
  begin
    { A rebuilt canvas has a new pointer. Its native siblings and their saved
      mask are still owned by the same scroll panel. Never dereference an old
      panel's saved mask after the form was destroyed. }
    if gOpen and (gPanel<>panel) then begin gHidden.n:=0; gOpen:=False; end;
    gPanel := panel; gCanvas := canvas;
    if not gOpen then GiMaskIf(panel,@OtherContent,0,gHidden);
    gOpen := True; TFnActive(Method(canvas,VMT_ACTIVE))(canvas,True);
    origin.X:=0; origin.Y:=0;
    TFnLoad(Method(panel,$C8))(panel,@origin);
    TFnSelf(Pointer(GeSym('TPanelScrollBarGI.UpdateScrollRanges')))(panel);
    TFnActive(Pointer(GeSym('TPanelScrollBarGI.SetVerticalScrollbarEnabled')))(panel,GiHeight(canvas)>GiHeight(panel));
  end
  else if gOpen then
  begin
    if (gPanel=panel) and (gCanvas=canvas) then
    begin
      GiUnmask(gHidden); TFnActive(Method(canvas,VMT_ACTIVE))(canvas,False);
      TFnSelf(Pointer(GeSym('TfGameSettings2.RefreshExtendedGroup')))(GiMessageLoop(panel));
    end;
    gHidden.n:=0; gOpen:=False;
  end;
  SvSet(args[0],1);
end;
function RegisterUiTemplateFunctions(registry: Pointer): LongInt;
begin
  RegisterScriptFn(registry,'SolUiTemplate',@TemplateHandler);
  RegisterScriptFn(registry,'SolUiSettingsCanvas',@SettingsCanvasHandler);
  Result:=2;
end;
{$IFDEF GE_TESTHOOKS}
type
  ETestDestroy = class(Exception);
  TFakeBlock = record
    Vtable, First: Pointer;
  end;
var testDestroyed: LongInt;
    testOld: PPointer;
    testOldLive, testFailControl: Boolean;
    testFailBlock: Pointer;

procedure FakeBlockDestroy(Self: Pointer; release: Byte); register;
begin
  Inc(testDestroyed);
  if Self = testFailBlock then raise ETestDestroy.Create('block destroy fixture');
end;

procedure FakeControlDestroy(Self: Pointer; release: Byte); register;
begin
  testOldLive := testOld^ <> nil;
  if testFailControl then raise ETestDestroy.Create('control destroy fixture');
end;

function UiTemplate_SelfTest: LongInt;
var blocks: array[0..3] of TFakeBlock;
    entries: array[0..1,0..8] of PtrUInt;
    vtable: array[0..1] of Pointer;
    nodes: array[0..1] of PTemplateControl;
    prior: PTemplateControl;
    priorDestroy: Pointer;
    priorCount, i: LongInt;
    codeName: WideString;
begin
  prior := gControls;
  priorDestroy := gOriginalDestroy;
  priorCount := Length(gCodeBlocks);
  FillChar(blocks,SizeOf(blocks),0);
  FillChar(entries,SizeOf(entries),0);
  FillChar(nodes,SizeOf(nodes),0);
  codeName := 'OnPressCode';
  vtable[0] := @FakeBlockDestroy;
  testDestroyed := 0;
  testOldLive := False;
  testFailControl := False;
  testFailBlock := nil;
  gControls := nil;
  gOriginalDestroy := @FakeControlDestroy;
  try
    for i := 0 to 1 do
    begin
      blocks[i].Vtable := @vtable[1];
      blocks[i].First := @entries[i];
      blocks[i+2].Vtable := @vtable[1];
      entries[i,ENTRY_KIND div 4] := 2;
      entries[i,ENTRY_NAME div 4] := PtrUInt(Pointer(codeName));
      entries[i,ENTRY_BLOCK div 4] := PtrUInt(@blocks[i+2]);
      New(nodes[i]);
      nodes[i]^.Control := @entries[i];
      nodes[i]^.Block := @blocks[i];
      nodes[i]^.Next := gControls;
      nodes[i]^.Loading := False;
      nodes[i]^.Destroying := False;
      gControls := nodes[i];
      PinCodeBlocks(@blocks[i],'template-lifetime-fixture',nodes[i]^.CodeSlots);
    end;
    if (entries[0,8] <> PtrUInt(@blocks[2])) or
       (entries[1,8] <> PtrUInt(@blocks[2])) or
       (Length(gCodeBlocks) <> priorCount+1) or (testDestroyed <> 1) then Exit(1);
    testOld := PPointer(@entries[0,8]);
    testFailControl := True;
    for i := 1 to 100 do
    begin
      try
        HkControlDestroy(@entries[0],1);
        Exit(4);
      except
        on ETestDestroy do
          if (gControls <> nodes[1]) or (nodes[1]^.Next <> nodes[0]) or
             (nodes[0]^.Control <> @entries[0]) or (nodes[0]^.Block <> @blocks[0]) or
             nodes[0]^.Destroying or (testOld^ <> @blocks[2]) or
             (testDestroyed <> 1) then Exit(5);
      end;
    end;
    testFailControl := False;
    HkControlDestroy(@entries[0],1);
    nodes[0] := nil;
    if not testOldLive or (entries[0,8] <> 0) or
       (entries[1,8] <> PtrUInt(@blocks[2])) or (testDestroyed <> 2) then Exit(2);
    testOld := PPointer(@entries[1,8]);
    HkControlDestroy(@entries[1],1);
    nodes[1] := nil;
    if not testOldLive or (entries[1,8] <> 0) or (testDestroyed <> 3) or
       (gControls <> nil) then Exit(3);
    SetLength(gCodeBlocks,priorCount+3);
    gCodeBlocks[priorCount+1].Block := @blocks[0];
    gCodeBlocks[priorCount+2].Block := @blocks[1];
    testFailBlock := @blocks[1];
    RollbackCodeBlocks(priorCount+1);
    if (Length(gCodeBlocks) <> priorCount+1) or
       (gCodeBlocks[priorCount].Block <> @blocks[2]) or (testDestroyed <> 5) then Exit(6);
    Result := 0;
  finally
    testFailControl := False;
    testFailBlock := nil;
    for i := 0 to 1 do
      if nodes[i] <> nil then FreeControlTemplate(nodes[i]);
    gOriginalDestroy := priorDestroy;
    gControls := prior;
    SetLength(gCodeBlocks,priorCount);
  end;
end;
{$ENDIF}

end.
