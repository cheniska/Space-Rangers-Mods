unit portrait_filter;
{ SolChoosePortraits: catalogue from the LIVE merged CacheData, permissions
  persisted by stable resource name, NPC presentation after vanilla resolves it.
  Never edits Main, CacheData, PortraitFaceId, RNG, or simulation lists. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}
interface
function PortraitFilter_Install: Boolean;
function CpActive: Boolean;
function CpNormalize(form: Pointer; race, requested, previous: LongInt; out last: LongInt): LongInt;
{$IFDEF GE_TESTHOOKS}
function PortraitFilter_SelfTest: LongInt;
{$ENDIF}
implementation
uses Windows, Classes, SysUtils, gh_types, gh_client, sol_engine, sol_lang,
  script_fns, portrait_filter_logic, ui_templates;
const
  RACES: array[0..4] of WideString = ('Maloc','Peleng','People','Fei','Gaal');
  CATEGORY_OTHER = 'Other';
  CFG_NAME = 'sol_choose_portraits.cfg';
  CP_MOVE_WRITE_THROUGH = $00000008; { Win32 MOVEFILE_WRITE_THROUGH }
  { EC_Data.pas, TDataEC / TDataElEC. All access here is READ ONLY. }
  DATA_FIRST = $1C; EL_NEXT = $08; EL_NAME = $0C; EL_KIND = $10; EL_CHILD = $14;
  EL_FILE = $18; EL_OFFSET = $1C; EL_BYTES = $20; FILE_REF = $0C; FILE_NAME = $0C;
  DATA_SUBTREE = 2; MAX_RESOURCES = 65536;
  { aShip.pas; audited in the Oct26 GetCaptainPortraitResourceBase. }
  SHIP_FACE = $404; SHIP_RACE = $408; SHIP_TYPE = $10; TRANSPORT_TYPE = $510; { aTransport.pas, byte 0=T 1=L 2=D }
type
  TFnFindResource = function(root, path: Pointer): Pointer; register;
  TFnGraph = procedure(Self, outp: Pointer); register;
  TFnReadResource = procedure(root, path, buffer_: Pointer); register;
  TFnPlayer = function: Pointer; register;
var
  gReady: Boolean = False;
  gCacheCell, gFindResource, gPlayer: PtrUInt;
  gOrigShip, gOrigPlanet: Pointer;
  gOrigFind, gOrigRead: Pointer;
  gEntries: TPortraitEntries;
  gVisible: array of Boolean;
  gRepresentatives: array of LongInt;
  gCatalogueRevision: LongInt;
  gDisabled: TStringList;
  gRoot, gLang: Pointer;
  gPicker: Pointer;
  gSelected: WideString;
  gRace: LongInt = -1;
  gStatus: LongInt = 0; { 0 normal, 1 protected/last kept, 2 write error }
  gLock: TRTLCriticalSection;
  gBatch: Boolean;
  gBatchEnabled: TBytes;
  gBatchDisabled: string;
{$IFDEF GE_TESTHOOKS}
  gTestMode: Boolean = False;
{$ENDIF}

function CpActive: Boolean;
begin
{$IFDEF GE_TESTHOOKS}
  if gTestMode then Exit(True);
{$ENDIF}
  Result := gReady and (LangGetInt('DLLSettings.Portraits.Enable',0) <> 0);
end;
function CacheRoot: Pointer;
var cell: Pointer;
begin
  Result := nil;
  if gCacheCell = 0 then Exit;
  cell := PPointer(gCacheCell)^;
  if cell <> nil then Result := PPointer(cell)^;
end;
function CategoryName(index: LongInt): WideString;
begin
  if (index >= 0) and (index <= 4) then Result := RACES[index]
  else Result := CATEGORY_OTHER;
end;
function KeyCategory(const key: WideString): WideString;
begin
  Result := PortraitFamily(key);
end;
function FaceId(const key, race: WideString): LongInt;
var text: WideString; n, code: LongInt;
begin
  Result := -1;
  if Copy(key,1,Length(race)+1) <> '2'+race then Exit;
  text := Copy(key,Length(race)+2,Length(key));
  if text = '' then Exit;
  Val(text,n,code);
  if (code = 0) and (n >= 0) then Result := n;
end;
function PathName: WideString;
begin
{$IFDEF GE_TESTHOOKS}
  if gTestMode then Exit(GeGameRoot + 'sol_choose_portraits_test.cfg');
{$ENDIF}
  Result := GeGameRoot + CFG_NAME;
end;
procedure LoadDisabled;
var h: THandle; size_, nr: DWORD; bytes: AnsiString; text: string; i: LongInt;
begin
  gDisabled.Clear;
  h := CreateFileW(PWideChar(PathName),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
  if h = INVALID_HANDLE_VALUE then Exit;
  try
    size_ := GetFileSize(h,nil);
    if (size_ = $FFFFFFFF) or (size_ > 1048576) then Exit;
    SetLength(bytes,size_); nr := 0;
    if size_ > 0 then
      if not ReadFile(h,bytes[1],size_,nr,nil) then Exit;
    SetLength(bytes,nr); gDisabled.Text := bytes;
    for i := gDisabled.Count-1 downto 0 do
    begin
      text := Trim(gDisabled[i]);
      if (text = '') or (text[1] = '#') then gDisabled.Delete(i)
      else gDisabled[i] := text;
    end;
  finally CloseHandle(h); end;
end;
function SaveDisabled: Boolean;
var h: THandle; bytes: AnsiString; nw: DWORD; temp: WideString;
begin
  Result := False;
  temp := PathName + '.tmp'; bytes := gDisabled.Text;
  h := CreateFileW(PWideChar(temp),GENERIC_WRITE,0,nil,CREATE_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
  if h = INVALID_HANDLE_VALUE then Exit;
  try
    nw := 0;
    if Length(bytes) > 0 then
      if not WriteFile(h,bytes[1],Length(bytes),nw,nil) then Exit;
    if nw <> DWORD(Length(bytes)) then Exit;
    if not FlushFileBuffers(h) then Exit;
  finally CloseHandle(h); end;
  Result := MoveFileExW(PWideChar(temp),PWideChar(PathName),MOVEFILE_REPLACE_EXISTING or CP_MOVE_WRITE_THROUGH);
  if not Result then DeleteFileW(PWideChar(temp));
end;
procedure RememberEntries;
var i, saved: LongInt; key: string;
begin
  { Keep preferences for disconnected mods. Only current keys are replaced. }
  for i := 0 to High(gEntries) do
  begin
    key := UTF8Encode(gEntries[i].Key);
    saved := gDisabled.IndexOf(key);
    if gEntries[i].Enabled then
    begin if saved >= 0 then gDisabled.Delete(saved); end
    else if saved < 0 then gDisabled.Add(key);
  end;
end;
procedure ProtectSelections;
var i, id: LongInt; player_: Pointer; liveKey: WideString;
begin
  liveKey := '';
  player_ := TFnPlayer(Pointer(gPlayer))();
  if player_ <> nil then
  begin
    i := PByte(PtrUInt(player_)+SHIP_RACE)^;
    id := PLongInt(PtrUInt(player_)+SHIP_FACE)^;
    if (i >= 0) and (i <= 4) and (id >= 0) then liveKey := '2'+RACES[i]+GeIntToWS(id);
  end;
  for i := 0 to High(gEntries) do
  begin
    gEntries[i].Protected := (gEntries[i].Key = gSelected) or (gEntries[i].Key = liveKey);
    if gEntries[i].Protected then gEntries[i].Enabled := True;
  end;
  for i := 0 to High(gEntries) do
    if gEntries[i].Protected then PortraitSet(gEntries,i,True);
end;
function ResourceIdentity(root: Pointer; const path: WideString): WideString;
var entry, shared, file_: Pointer;
begin
  Result := '';
  entry := TFnFindResource(Pointer(gFindResource))(root,Pointer(path));
  if (entry=nil) or (PLongInt(PtrUInt(entry)+EL_KIND)^=DATA_SUBTREE) then Exit;
  shared := PPointer(PtrUInt(entry)+EL_FILE)^;
  if shared=nil then Exit;
  file_ := PPointer(PtrUInt(shared)+FILE_REF)^;
  if file_=nil then Exit;
  Result := PWideString(PtrUInt(file_)+FILE_NAME)^+'|'+
    GeIntToWS(PLongInt(PtrUInt(entry)+EL_OFFSET)^)+'|'+GeIntToWS(PLongInt(PtrUInt(entry)+EL_BYTES)^);
end;
procedure EnsureCatalogue;
var root, entry, captain: Pointer; path, key, category, roles, styleKey: WideString;
    n, limit, r, id: LongInt; names: TStringList; file_, shared: Pointer;
begin
  root := CacheRoot;
  if root = nil then Exit;
  if (gRoot = root) and (gLang = LangRoot) then begin ProtectSelections; Exit; end;
  gRoot := root; gLang := LangRoot;
  Inc(gCatalogueRevision);
  gBatch:=False; gBatchEnabled:=nil; gBatchDisabled:='';
  SetLength(gEntries,0); LoadDisabled;
  path := 'Bm.Captain';
  entry := TFnFindResource(Pointer(gFindResource))(root,Pointer(path));
  if entry = nil then Exit;
  if PLongInt(PtrUInt(entry)+EL_KIND)^ <> DATA_SUBTREE then Exit;
  captain := PPointer(PtrUInt(entry)+EL_CHILD)^;
  if captain = nil then Exit;
  names := TStringList.Create;
  try
    entry := PPointer(PtrUInt(captain)+DATA_FIRST)^; limit := 0;
    while (entry <> nil) and (limit < MAX_RESOURCES) do
    begin
      key := PWideString(PtrUInt(entry)+EL_NAME)^;
      { Only actual GI files; animation companion is optional. No loading of images here. }
      if (Length(key)>2) and (key[1]='2') and (key[Length(key)]='i') and
        (PLongInt(PtrUInt(entry)+EL_KIND)^ <> DATA_SUBTREE) then
        names.Add(UTF8Encode(Copy(key,1,Length(key)-1)));
      entry := PPointer(PtrUInt(entry)+EL_NEXT)^; Inc(limit);
    end;
    names.Sort;
      for n := 0 to names.Count-1 do
      begin
        key := UTF8Decode(names[n]); category := KeyCategory(key);
        limit := Length(gEntries); SetLength(gEntries,limit+1);
        gEntries[limit].Key := key; gEntries[limit].Category := category;
        gEntries[limit].ImageId := ResourceIdentity(root,'Bm.Captain.'+key+'i');
        if gEntries[limit].ImageId <> '' then
          gEntries[limit].ImageId := gEntries[limit].ImageId+'#'+ResourceIdentity(root,'Bm.Captain.'+key+'a');
        path := 'Bm.Captain.'+key+'i';
        entry := TFnFindResource(Pointer(gFindResource))(root,Pointer(path));
        gEntries[limit].Source := '';
        if entry <> nil then
        begin
          shared := PPointer(PtrUInt(entry)+EL_FILE)^;
          if shared <> nil then
          begin
            file_ := PPointer(PtrUInt(shared)+FILE_REF)^;
            if file_ <> nil then
              gEntries[limit].Source := PortraitSource(PWideString(PtrUInt(file_)+FILE_NAME)^);
          end;
        end;
        gEntries[limit].Enabled := gDisabled.IndexOf(names[n]) < 0;
        roles := ''; id := FaceId(key,category);
        if (category='Blazer') or (category='Keller') or (category='Terron') then
          roles := Copy(key,Length(key),1); { GAMESOURCE aShip: B=boss, N=ordinary }
        if id >= 0 then
        begin
          Str(id,styleKey); if id < 10 then styleKey := '0'+styleKey;
          path := 'Data.StyleFace'+category+'.'+styleKey;
          gEntries[limit].Playable := (category='Maloc') or (category='Peleng') or
            (category='People') or (category='Fei') or (category='Gaal');
          gEntries[limit].Playable := gEntries[limit].Playable and MainDataHasBlock(path);
          if MainDataGetStr(path) <> nil then roles := PWideChar(MainDataGetStr(path));
        end;
        gEntries[limit].Roles := roles;
      end;
  finally names.Free; end;
  ProtectSelections;
  PortraitRepair(gEntries);
  SetLength(gVisible,Length(gEntries));
  SetLength(gRepresentatives,Length(gEntries));
  for n:=0 to High(gEntries) do
  begin
    gVisible[n]:=PortraitVisibleInView(gEntries,n,True);
    gRepresentatives[n]:=PortraitRepresentative(gEntries,n);
  end;
end;
function CpNormalize(form: Pointer; race, requested, previous: LongInt; out last: LongInt): LongInt;
var i, id, first, best, dir: LongInt; key: WideString;
begin
  Result := requested; last := -1;
  if not CpActive then Exit;
  EnterCriticalSection(gLock);
  try
    EnsureCatalogue;
    if (race < 0) or (race > 4) then Exit;
    key := '2'+RACES[race]+GeIntToWS(requested);
    if (gPicker <> form) or (gRace <> race) then
    begin
      { An already-selected face is protected on opening/reopening the form. }
      gPicker := form; gRace := race;
      if PortraitFind(gEntries,key) >= 0 then gSelected := key;
      ProtectSelections;
    end;
    dir := 1;
    if ((requested < previous) and (requested <> 0)) or (requested < 0) then dir := -1;
    first := High(LongInt); best := -1;
    for i := 0 to High(gEntries) do
      if gEntries[i].Enabled and (gEntries[i].Category = RACES[race]) then
      begin
        id := FaceId(gEntries[i].Key,RACES[race]);
        { A cached picture not present in StyleFace is not selectable. }
        if (id < 0) or not gEntries[i].Playable then Continue;
        if id < first then first := id;
        if id > last then last := id;
        if dir > 0 then
        begin if (id >= requested) and ((best < 0) or (id < best)) then best := id; end
        else if (id <= requested) and ((best < 0) or (id > best)) then best := id;
      end;
    if last < 0 then Exit;
    if requested < 0 then best := last
    else if requested > last then best := first
    else if best < 0 then
    begin if dir > 0 then best := first else best := last; end;
    Result := best; gSelected := '2'+RACES[race]+GeIntToWS(best); ProtectSelections;
  finally LeaveCriticalSection(gLock); end;
end;
procedure FilterGraph(outp: Pointer; const role: WideString);
var value, key: WideString; index, replacement: LongInt;
begin
  if not CpActive then Exit;
  value := PWideString(outp)^;
  if Copy(value,1,11) <> 'Bm.Captain.' then Exit;
  key := Copy(value,12,Length(value));
  EnterCriticalSection(gLock);
  try
    EnsureCatalogue;
    index := PortraitFind(gEntries,key);
    replacement := PortraitReplacement(gEntries,index,role);
    if (replacement >= 0) and (replacement <> index) then
      PWideString(outp)^ := 'Bm.Captain.'+gEntries[replacement].Key;
  finally LeaveCriticalSection(gLock); end;
end;
procedure HkShip(Self, outp: Pointer); register;
var role: WideString;
begin
  TFnGraph(gOrigShip)(Self,outp);
  if Self = TFnPlayer(Pointer(gPlayer))() then Exit;
  role := '';
  case PByte(PtrUInt(Self)+SHIP_TYPE)^ of
    1: role := 'R';
    2: case PByte(PtrUInt(Self)+TRANSPORT_TYPE)^ of
         0: role := 'T'; 2: role := 'D'; else role := 'L'; end;
    3: role := 'P'; 4: role := 'W';
  end;
  FilterGraph(outp,role);
end;
procedure HkPlanet(Self, outp: Pointer); register;
begin
  TFnGraph(gOrigPlanet)(Self,outp);
  FilterGraph(outp,'L');
end;
function HkFindResource(root, path: Pointer): Pointer; register;
var text: WideString;
begin
  { The preview alias deliberately bypasses the presentation filter, so an
    excluded portrait remains visible in the catalogue. Ordinary existence
    checks retain their original result, including script/special portraits. }
  if path <> nil then
  begin
    text := PWideChar(path);
    if Copy(text,1,13) = 'SolCpPreview.' then
    begin
      text := Copy(text,14,Length(text));
      Exit(TFnFindResource(gOrigFind)(root,Pointer(text)));
    end;
  end;
  Result := TFnFindResource(gOrigFind)(root,path);
end;
procedure HkReadResource(root, path, buffer_: Pointer); register;
var text, base, key, suffix: WideString; index, replacement: LongInt;
begin
  text := '';
  if path <> nil then text := PWideChar(path);
  if Copy(text,1,13) = 'SolCpPreview.' then
  begin
    text := Copy(text,14,Length(text));
    TFnReadResource(gOrigRead)(root,Pointer(text),buffer_);
    Exit;
  end;
  if CpActive and (root = CacheRoot) and (Copy(text,1,11) = 'Bm.Captain.') and (Length(text)>12) then
  begin
    suffix := Copy(text,Length(text),1);
    if (suffix = 'i') or (suffix = 'a') then
    begin
      key := Copy(text,12,Length(text)-12);
      EnterCriticalSection(gLock);
      try
        EnsureCatalogue;
        index := PortraitFind(gEntries,key);
        replacement := PortraitReplacement(gEntries,index,'');
        if (replacement >= 0) and (replacement <> index) then
        begin
          base := 'Bm.Captain.'+gEntries[replacement].Key;
          { Some packs provide GI only. Preserve a genuine absent animation
            check rather than making the loader access a nonexistent file. }
          if TFnFindResource(gOrigFind)(root,Pointer(base+suffix)) <> nil then text := base+suffix;
        end;
      finally LeaveCriticalSection(gLock); end;
    end;
  end;
  if text <> '' then TFnReadResource(gOrigRead)(root,Pointer(text),buffer_)
  else TFnReadResource(gOrigRead)(root,path,buffer_);
end;
function HandlerGet(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var field,index: LongInt;
begin
  { The VM clears a host function result to value_empty before each call.
    Its FIRST setter fixes the kind: setting 0 before a string would coerce
    '2People10' to 210 (TVarEC.SetString / ScriptStringToInt). }
  field:=-1;
  if count>=1 then field:=SvGet(args[1]);
  if field in [1,2,7,8] then SvSetStr(args[0],'') else SvSet(args[0],0);
  EnterCriticalSection(gLock);
  try
    if CpActive and (count>=1) then
    begin
      if (field=0) or (gRoot<>CacheRoot) or (gLang<>LangRoot) then EnsureCatalogue;
      if field=9 then SvSet(args[0],gStatus)
      else if field=0 then SvSet(args[0],Length(gEntries))
      else if field=11 then SvSet(args[0],gCatalogueRevision)
      else if count>=2 then
      begin
        index:=SvGet(args[2]);
        if (index>=0) and (index<=High(gEntries)) then
          case field of
            1: SvSetStr(args[0],gEntries[index].Key);
            2: SvSetStr(args[0],gEntries[index].Source);
            3: SvSet(args[0],Ord(gEntries[index].Enabled));
            4: SvSet(args[0],Ord(gEntries[index].Playable));
            5: if index<=High(gVisible) then SvSet(args[0],Ord(gVisible[index]));
            6: SvSet(args[0],Ord(gEntries[index].Protected));
            7: SvSetStr(args[0],gEntries[index].Roles);
            8: SvSetStr(args[0],gEntries[index].Category);
            10: if index<=High(gRepresentatives) then SvSet(args[0],gRepresentatives[index])
                else SvSet(args[0],index);
          end;
      end;
    end;
  finally LeaveCriticalSection(gLock); end;
  Result := LongInt(args[0]);
end;
function CaptureEnabled: TBytes;
var i: LongInt;
begin
  Result := nil;
  SetLength(Result, Length(gEntries));
  for i := 0 to High(gEntries) do Result[i] := Ord(gEntries[i].Enabled);
end;

procedure RestoreEnabled(const flags: TBytes);
var i: LongInt;
begin
  for i := 0 to High(flags) do gEntries[i].Enabled := flags[i] <> 0;
end;

procedure CancelPreferencesEdit;
begin
  if not gBatch then Exit;
  RestoreEnabled(gBatchEnabled); gDisabled.Text:=gBatchDisabled;
  gBatch:=False; gBatchEnabled:=nil; gBatchDisabled:=''; gStatus:=0;
end;
procedure BeginPreferencesEdit;
begin
  CancelPreferencesEdit;
  gBatchEnabled:=CaptureEnabled; gBatchDisabled:=gDisabled.Text;
  gBatch:=True; gStatus:=0;
end;
procedure CommitPreferencesEdit;
begin
  if not gBatch then Exit;
  RememberEntries;
  if (gDisabled.Text<>gBatchDisabled) and not SaveDisabled then
  begin RestoreEnabled(gBatchEnabled); gDisabled.Text:=gBatchDisabled; gStatus:=2; end;
  gBatch:=False; gBatchEnabled:=nil; gBatchDisabled:='';
end;
procedure SetPreference(index: LongInt; enabled: Boolean);
var old: TBytes; saved: string;
begin
  if (index<0) or (index>High(gEntries)) then begin gStatus:=1; Exit; end;
  if not gBatch then begin old:=CaptureEnabled; saved:=gDisabled.Text; end;
  if not PortraitSet(gEntries,index,enabled) then gStatus:=1;
  if not gBatch then
  begin
    RememberEntries;
    if (gDisabled.Text<>saved) and not SaveDisabled then
    begin RestoreEnabled(old); gDisabled.Text:=saved; gStatus:=2; end;
  end;
end;
function HandlerAction(args: PPointer; count: LongInt; ctx: Pointer): LongInt; register;
var op, index: LongInt; enabled: Boolean;
begin
  EnterCriticalSection(gLock);
  try
    if CpActive and (count >= 2) then
    begin
      { A script batch runs synchronously; the selected face cannot change
        between its members. Recheck protection once, not once per portrait.
        A config reload still invalidates the batch immediately. }
      if not gBatch or (gRoot<>CacheRoot) or (gLang<>LangRoot) then EnsureCatalogue;
      op := SvGet(args[1]); index := SvGet(args[2]);
      if not gBatch then gStatus:=0;
      if (op=3) and (count<3) then begin op:=-1; gStatus:=1; end;
      case op of
        10: BeginPreferencesEdit;
        11: CommitPreferencesEdit;
        12: CancelPreferencesEdit;
        2,3: begin
          if (index >= 0) and (index <= High(gEntries)) then
          begin
            enabled:=not gEntries[index].Enabled;
            if op=3 then
            begin
              enabled:=SvGet(args[3])<>0;
            end;
            SetPreference(index,enabled);
          end else gStatus:=1;
        end;
      end;
    end;
    SvSet(args[0],gStatus);
  finally LeaveCriticalSection(gLock); end;
  Result := LongInt(args[0]);
end;
function Registrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry,'SolCpGet',@HandlerGet);
  RegisterScriptFn(registry,'SolCpAction',@HandlerAction);
  Result := 2+RegisterUiTemplateFunctions(registry);
end;
function PortraitFilter_Install: Boolean;
begin
  if gReady then Exit(True);
  Result := False;
  ScriptFns_AddRegistrar(@Registrar);
  if not GeSymsOk(['TShip.GetCaptainPortraitResourceBase','TPlanet.GetGovernmentPortraitGraph',
    'TDataEC.FindEntryByPath','TDataEC.ReadBufferByPath','Cfg.CacheDataRootCell','F_Player','F_VarSetStr',
    'Cfg.MainDataCell','TBlockParEC.FindBlockByPath']) then Exit;
  gCacheCell := GeSym('Cfg.CacheDataRootCell'); gFindResource := GeSym('TDataEC.FindEntryByPath');
  gPlayer := GeSym('F_Player');
  Result := SolHookEntryAuto(Api,'PortraitFilter.Ship',GE_OWNER,
    GeSym('TShip.GetCaptainPortraitResourceBase'),'',@HkShip,@gOrigShip) = GH_OK;
  Result := (SolHookEntryAuto(Api,'PortraitFilter.Planet',GE_OWNER,
    GeSym('TPlanet.GetGovernmentPortraitGraph'),'',@HkPlanet,@gOrigPlanet) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api,'PortraitFilter.Preview',GE_OWNER,
    GeSym('TDataEC.FindEntryByPath'),'',@HkFindResource,@gOrigFind) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api,'PortraitFilter.Resource',GE_OWNER,
    GeSym('TDataEC.ReadBufferByPath'),'',@HkReadResource,@gOrigRead) = GH_OK) and Result;
  gFindResource := PtrUInt(gOrigFind);
  gReady := Result;
end;
{$IFDEF GE_TESTHOOKS}
{$I portrait_filter_test.inc}
{$ENDIF}
initialization
  InitializeCriticalSection(gLock);
  gDisabled := TStringList.Create;
  gDisabled.CaseSensitive := True;
finalization
  gDisabled.Free;
  DeleteCriticalSection(gLock);
end.
