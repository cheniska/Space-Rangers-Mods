{ Exercises the actual production wrappers with mock original functions. }
type
  PCpTestValue=^TCpTestValue;
  TCpTestValue=record Kind,Number: LongInt; Text: WideString; end;
var
  cpTestReadPath, cpTestFindPath: WideString;
function CpTestDigits(const value: WideString): LongInt;
var i: LongInt;
begin
  Result:=0;
  for i:=1 to Length(value) do
    if value[i] in ['0'..'9'] then Result:=Result*10+Ord(value[i])-Ord('0');
  if (Length(value)>0) and (value[1]='-') then Result:=-Result;
end;
function CpTestGetInt(v: Pointer): LongInt; register;
begin
  if PCpTestValue(v)^.Kind=2 then Result:=CpTestDigits(PCpTestValue(v)^.Text)
  else Result:=PCpTestValue(v)^.Number;
end;
procedure CpTestSetInt(v: Pointer; value: LongInt); register;
begin
  if PCpTestValue(v)^.Kind=2 then Str(value,PCpTestValue(v)^.Text)
  else begin PCpTestValue(v)^.Kind:=1; PCpTestValue(v)^.Number:=value; end;
end;
procedure CpTestGetStr(v,outp: Pointer); register;
begin
  if PCpTestValue(v)^.Kind=2 then PWideString(outp)^:=PCpTestValue(v)^.Text
  else Str(PCpTestValue(v)^.Number,PWideString(outp)^);
end;
procedure CpTestSetStr(v,value: Pointer); register;
var text: WideString;
begin
  if value=nil then text:='' else text:=PWideChar(value);
  { EC_Expression.TVarEC.SetString preserves the existing destination kind. }
  if PCpTestValue(v)^.Kind=1 then PCpTestValue(v)^.Number:=CpTestDigits(text)
  else begin PCpTestValue(v)^.Kind:=2; PCpTestValue(v)^.Text:=text; end;
end;
function CpTestPlayer: Pointer; register;
begin Result := nil; end;
function CpTestFind(root, path: Pointer): Pointer; register;
begin cpTestFindPath := PWideChar(path); Result := Pointer(1); end;
procedure CpTestRead(root, path, buffer_: Pointer); register;
begin cpTestReadPath := PWideChar(path); end;
function PortraitFilter_SelfTest: LongInt;
var
  oldEntries: TPortraitEntries; oldDisabled: string;
  oldPlayer, oldCell, oldFind: PtrUInt; oldOrigFind, oldOrigRead: Pointer;
  oldRoot, oldLang, oldPicker, root_, cell_: Pointer;
  oldSelected, oldGameRoot, text: WideString; oldRace, last, n, i: LongInt;
  cells: array[0..2] of TCpTestValue;
  args: array[0..2] of Pointer;
  field_: LongInt;
  valueState: TScriptValueTestState;
begin
  Result := 0;
  oldEntries := gEntries; oldDisabled := gDisabled.Text;
  oldPlayer := gPlayer; oldCell := gCacheCell; oldFind := gFindResource;
  oldOrigFind := gOrigFind; oldOrigRead := gOrigRead;
  oldRoot := gRoot; oldLang := gLang; oldPicker := gPicker;
  oldSelected := gSelected; oldRace := gRace; oldGameRoot := GeGameRoot;
  gTestMode := True;
  try
    gPlayer := PtrUInt(@CpTestPlayer); gOrigFind := @CpTestFind; gOrigRead := @CpTestRead;
    gFindResource := PtrUInt(@CpTestFind);
    root_ := Pointer(12345); cell_ := @root_; gCacheCell := PtrUInt(@cell_);
    gRoot := root_; gLang := LangRoot; gPicker := nil; gSelected := ''; gRace := -1;
    SetLength(gEntries,4);
    for i := 0 to 3 do
    begin
      gEntries[i].Key := '2People'+GeIntToWS(i); gEntries[i].Category := 'People';
      gEntries[i].Enabled := True; gEntries[i].Protected := False;
      gEntries[i].Playable := True; gEntries[i].Roles := 'RWPTLD';
      gEntries[i].Source := 'PortraitPack42';
    end;
    { Exercise the ACTUAL handler with type-preserving accessors matching
      EC_Expression.pas. The mapped integration EXE has no game RTS. }
    SvTestAccessors(valueState,@CpTestGetInt,@CpTestSetInt,@CpTestGetStr,@CpTestSetStr);
    try
    FillChar(cells,SizeOf(cells),0);
    for i:=0 to 2 do args[i]:=@cells[i];
    SvSet(args[2],0);
    for field_ in [1,2,7,8] do
    begin
      SvSet(args[1],field_); HandlerGet(@args[0],2,nil); text:='';
      SvGetStr(args[0],@text);
      case field_ of
        1: if text<>'2People0' then Inc(Result);
        2: if text<>'PortraitPack42' then Inc(Result);
        7: if text<>'RWPTLD' then Inc(Result);
        8: if text<>'People' then Inc(Result);
      end;
      SvSetStr(args[0],''); FillChar(cells[0],SizeOf(cells[0]),0);
    end;
    SvSet(args[1],1); SvSet(args[2],-1); HandlerGet(@args[0],2,nil);
    text:=''; SvGetStr(args[0],@text);
    if text<>'' then Inc(Result);
    SvSetStr(args[0],''); FillChar(cells[0],SizeOf(cells[0]),0);
    SvSet(args[1],0); SvSet(args[2],0); HandlerGet(@args[0],2,nil);
    if SvGet(args[0])<>4 then Inc(Result);
    FillChar(cells[0],SizeOf(cells[0]),0);
    SvSet(args[1],3); HandlerGet(@args[0],2,nil);
    if SvGet(args[0])<>1 then Inc(Result);
    finally SvTestRestore(valueState); end;
    n := CpNormalize(Pointer(444),2,0,0,last);
    if (n<>0) or (last<>3) or not gEntries[0].Protected then Inc(Result);
    if PortraitSet(gEntries,0,False) then Inc(Result);
    n := CpNormalize(Pointer(444),2,1,0,last);
    if (n<>1) or not gEntries[1].Protected or gEntries[0].Protected then Inc(Result);
    PortraitSet(gEntries,2,False);
    n := CpNormalize(Pointer(444),2,2,1,last);
    if n<>3 then Inc(Result);
    text := 'Bm.Captain.2People2'; FilterGraph(@text,'R');
    if text = 'Bm.Captain.2People2' then Inc(Result);
    text := 'Bm.Captain.2People2i';
    HkReadResource(root_,Pointer(text),nil);
    if cpTestReadPath = text then Inc(Result);
    text := 'SolCpPreview.Bm.Captain.2People2i';
    HkReadResource(root_,Pointer(text),nil);
    if cpTestReadPath <> 'Bm.Captain.2People2i' then Inc(Result);
    HkFindResource(root_,Pointer(text));
    if cpTestFindPath <> 'Bm.Captain.2People2i' then Inc(Result);
    text := 'Bm.Items.Unrelated'; HkReadResource(root_,Pointer(text),nil);
    if cpTestReadPath <> text then Inc(Result);
    gDisabled.Clear; gDisabled.Add('2DisconnectedPack700'); RememberEntries;
    if gDisabled.IndexOf('2DisconnectedPack700') < 0 then Inc(Result);
    if not SaveDisabled then Inc(Result);
    gDisabled.Clear; LoadDisabled;
    if (gDisabled.IndexOf('2DisconnectedPack700')<0) or (gDisabled.IndexOf('2People2')<0) then Inc(Result);
    { Actual production batch persistence, including cancellation and rollback. }
    BeginPreferencesEdit; SetPreference(2,True);
    if not gEntries[2].Enabled or (gDisabled.IndexOf('2People2')<0) then Inc(Result);
    CancelPreferencesEdit;
    if gEntries[2].Enabled or gBatch then Inc(Result);
    BeginPreferencesEdit; SetPreference(2,True); BeginPreferencesEdit;
    if gEntries[2].Enabled then Inc(Result);
    CancelPreferencesEdit;
    BeginPreferencesEdit; SetPreference(2,True); CommitPreferencesEdit;
    if not gEntries[2].Enabled or (gDisabled.IndexOf('2People2')>=0) or gBatch then Inc(Result);
    DeleteFileW(PWideChar(PathName));
    GeGameRoot := oldGameRoot+'sol_cp_nonexistent_directory\';
    if SaveDisabled then Inc(Result);
    BeginPreferencesEdit; SetPreference(2,False); CommitPreferencesEdit;
    if not gEntries[2].Enabled or (gStatus<>2) or gBatch then Inc(Result);
    { A refused or unchanged choice must not flush/rewrite the preferences.
      The deliberately missing directory makes any attempted write fail. }
    gStatus:=0; SetPreference(3,False);
    if gStatus<>1 then Inc(Result);
    gStatus:=0; SetPreference(2,False);
    if (gStatus<>2) or not gEntries[2].Enabled then Inc(Result);
    gStatus:=0; SetPreference(2,True);
    if gStatus<>0 then Inc(Result);
    BeginPreferencesEdit; SetPreference(2,True); CommitPreferencesEdit;
    if gStatus<>0 then Inc(Result);
  finally
    GeGameRoot := oldGameRoot;
    gTestMode := False;
    gEntries := oldEntries; gDisabled.Text := oldDisabled;
    gPlayer := oldPlayer; gCacheCell := oldCell; gFindResource := oldFind;
    gOrigFind := oldOrigFind; gOrigRead := oldOrigRead;
    gRoot := oldRoot; gLang := oldLang; gPicker := oldPicker;
    gSelected := oldSelected; gRace := oldRace;
    gBatch:=False; gBatchEnabled:=nil; gBatchDisabled:='';
  end;
end;
