unit sol_lang;
{ ============================================================================
  Lang / Main config reader of the engine layer. Uses the VANILLA chain (ParCheck + ParGet + the engine's
  own WideString->int converter), found through the symbol table -- no hard-coded address.

  Path strings are genuine Pascal WideString locals: FPC's WideString IS a BSTR (length-prefixed,
  null-terminated UTF-16), so passing one directly as the untyped path Pointer produces exactly the
  format the engine's own compiled-Delphi callers pass.

  The configs are NOT loaded yet while plugins initialize (they are read later, after the mods are
  applied), so call this from a runtime hook, never from Initialize. Absent key / no config -> `def`.
  Two roots: Lang (Constellations.*, DLLSettings.*, ...) and Main (the mod-level Main config).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function LangGetInt(const path: WideString; def: LongInt): LongInt;
{ Persistent user preferences in the engine's existing UserSettingsConfig.
  Written before TfCfgSettings.ApplyClicked saves the ordinary settings file. }
function UserGetInt(const path: WideString; def: LongInt): LongInt;
procedure UserSetInt(const path: WideString; value: LongInt);

{ raw WideString pointer of the key, or nil when absent (the engine owns the string; do not free) }
function LangGetStr(const path: WideString): Pointer;

function MainGetInt(const path: WideString; def: LongInt): LongInt;
function MainGetStr(const path: WideString): Pointer;

{ the merged Main config exactly as the script builtin GetMainData reads it (mod Main files included); a path is
  written from the Main root: 'GovRulers.101.Type', 'Data.Race...'. nil / def when absent }
function MainDataGetStr(const path: WideString): Pointer;
function MainDataGetInt(const path: WideString; def: LongInt): LongInt;

{ the merged Main config has an element (a block, or a param) at `path`; the vanilla non-throwing GetEl, so a missing path is False }
function MainDataHasBlock(const path: WideString): Boolean;

{ the loaded Lang config root (changes when the config is reloaded; nil before it is loaded): callers use
  it as a cache key }
function LangRoot: Pointer;
function MainDataRoot: Pointer;
function MainRoot: Pointer; { GameDataConfig in native aScript; distinct from merged MainDataConfig }

{ the one case with no vanilla decomposer: a "R,G,B" comma triplet in the Main config }
function MainGetRgb(const path: WideString; out r, g, b: LongInt): Boolean;

{ BLOCKS of the loaded Lang (the engine's own TBlockParEC accessors, the ones the vanilla MicroModuls loader uses to walk its children).
  LangBlock = the block at `path` (nil when absent / Lang not loaded); BlkCount = its number of child blocks; BlkChild / BlkChildName =
  the child (or its name) by index; BlkGetStr / BlkGetInt read a parameter of THAT block (path relative to it). A nil block reads as
  absent. The string pointer belongs to the engine (do not free). }
function LangBlock(const path: WideString): Pointer;
function MainDataBlock(const path: WideString): Pointer;
function BlkCount(blk: Pointer): LongInt;
function BlkChild(blk: Pointer; i: LongInt): Pointer;
function BlkChildName(blk: Pointer; i: LongInt): WideString;
function BlkGetStr(blk: Pointer; const path: WideString): Pointer;
function BlkGetInt(blk: Pointer; const path: WideString; def: LongInt): LongInt;
function BlkTryGetInt(blk: Pointer; const path: WideString; out value: LongInt): Boolean;
{$IFDEF GE_TESTHOOKS}
function SolLang_TestBorrowedParam: LongInt;
{$ENDIF}

implementation

uses sol_engine;

const
  PAR_ENTRY_KIND_OFS = $10; { TBlockParElEC.ItemType }
  PAR_ENTRY_TEXT_OFS = $18; { TBlockParElEC.StringValue }
  PAR_ENTRY_PARAMETER = 1;

type
  TFnParCheck = function(blk, path: Pointer): LongInt; register;
  TFnParGet   = procedure(blk, path, outp: Pointer); register;
  TFnParToInt = function(ws: Pointer): LongInt; register;
  TFnGetEl    = function(blk, path: Pointer; raise_: Byte): Pointer; register;

var
  gTried: Boolean = False;
  gUserTried: Boolean = False;
  gUserCell, gSetParam: PtrUInt;
  gFnCheck, gFnGet, gFnToInt, gFnGetEl, gLangCell, gMainCell, gMainDataCell: PtrUInt;

procedure EnsureSyms;
begin
  if gTried then Exit;
  gTried := True;
  gFnCheck := GeSym('Par.Check');
  gFnGet := GeSym('Par.Get');
  gFnToInt := GeSym('Par.ToInt');
  gFnGetEl := GeSym('F_GetEl');                { 0 = MainDataHasBlock reads False }
  gLangCell := GeSym('Cfg.LangRootCell');
  gMainCell := GeSym('BLK_MAIN');
  gMainDataCell := GeSym('Cfg.MainDataCell');
  if (gFnCheck = 0) or (gFnGet = 0) or (gFnToInt = 0) then
  begin
    GeLog('sol_lang: config symbols missing -> every config key reads as its default');
    gFnCheck := 0;
  end;
end;

{ [*]->[*]-> loaded config root; nil while the config is not loaded }
function RootOf(cell: PtrUInt): Pointer;
var p: Pointer;
begin
  Result := nil;
  if cell = 0 then Exit;
  p := PPointer(cell)^;
  if p <> nil then Result := PPointer(p)^;
end;

function LangRoot: Pointer;
begin
  EnsureSyms;
  Result := RootOf(gLangCell);
end;

procedure EnsureUser;
begin
  EnsureSyms;
  if gUserTried then Exit;
  gUserTried := True;
  gUserCell := GeSym('Cfg.UserSettingsRootCell');
  gSetParam := GeSym('Par.SetOrAdd');
end;

function UserGetInt(const path: WideString; def: LongInt): LongInt;
var root: Pointer; ws: WideString;
begin
  Result := def; EnsureUser;
  root := RootOf(gUserCell);
  if (root = nil) or (gFnCheck = 0) or (gFnGet = 0) or (gFnToInt = 0) then Exit;
  if TFnParCheck(Pointer(gFnCheck))(root, Pointer(path)) <= 0 then Exit;
  ws := '';
  TFnParGet(Pointer(gFnGet))(root, Pointer(path), @ws);
  if ws <> '' then Result := TFnParToInt(Pointer(gFnToInt))(Pointer(ws));
end;

procedure UserSetInt(const path: WideString; value: LongInt);
type TFnSetParam = procedure(root, name, text: Pointer); register;
var root: Pointer; ws: WideString;
begin
  EnsureUser; root := RootOf(gUserCell);
  if (root = nil) or (gSetParam = 0) then Exit;
  Str(value, ws);
  TFnSetParam(Pointer(gSetParam))(root, Pointer(path), Pointer(ws));
end;

{ Par.Get calls Delphi's WideString assignment and returns an owned copy.
  Use the same entry lookup to honor this API's borrowed-pointer contract. }
function BorrowedParam(root: Pointer; const path: WideString): Pointer;
var entry: Pointer; value: PWideString;
begin
  Result := nil;
  if (root = nil) or (gFnCheck = 0) or (gFnGetEl = 0) then Exit;
  if TFnParCheck(Pointer(gFnCheck))(root, Pointer(path)) <= 0 then Exit;
  entry := TFnGetEl(Pointer(gFnGetEl))(root, Pointer(path), 0);
  if (entry = nil) or (PLongInt(PtrUInt(entry) + PAR_ENTRY_KIND_OFS)^ <> PAR_ENTRY_PARAMETER) then Exit;
  value := PWideString(PtrUInt(entry) + PAR_ENTRY_TEXT_OFS);
  if Length(value^) <> 0 then Result := Pointer(value^);
end;

function GetStrFrom(cell: PtrUInt; const path: WideString): Pointer;
begin
  Result := BorrowedParam(RootOf(cell), path);
end;

function MainDataGetStr(const path: WideString): Pointer;
begin
  EnsureSyms;
  Result := GetStrFrom(gMainDataCell, path);
end;

function MainDataGetInt(const path: WideString; def: LongInt): LongInt;
var outp: Pointer;
begin
  Result := def;
  outp := MainDataGetStr(path);
  if outp = nil then Exit;
  Result := TFnParToInt(Pointer(gFnToInt))(outp);
end;

function MainDataHasBlock(const path: WideString): Boolean;
var root: Pointer;
begin
  Result := False;
  EnsureSyms;
  if (gFnGetEl = 0) or (gMainDataCell = 0) then Exit;
  root := RootOf(gMainDataCell);
  if root = nil then Exit;
  Result := TFnGetEl(Pointer(gFnGetEl))(root, Pointer(path), 0) <> nil;
end;

function LangGetStr(const path: WideString): Pointer;
begin
  EnsureSyms;
  Result := GetStrFrom(gLangCell, path);
end;

function MainGetStr(const path: WideString): Pointer;
begin
  EnsureSyms;
  Result := GetStrFrom(gMainCell, path);
end;

function LangGetInt(const path: WideString; def: LongInt): LongInt;
var outp: Pointer;
begin
  Result := def;
  outp := LangGetStr(path);
  if outp = nil then Exit;
  Result := TFnParToInt(Pointer(gFnToInt))(outp);
end;

function MainGetInt(const path: WideString; def: LongInt): LongInt;
var outp: Pointer;
begin
  Result := def;
  outp := MainGetStr(path);
  if outp = nil then Exit;
  Result := TFnParToInt(Pointer(gFnToInt))(outp);
end;

function ParseRgbTriplet(ws: PWideChar; out r, g, b: LongInt): Boolean;
var vals: array[0..2] of LongInt; k, cur: LongInt; have: Boolean;
begin
  vals[0] := 0; vals[1] := 0; vals[2] := 0; k := 0; cur := 0; have := False;
  Result := False;
  if ws = nil then Exit;
  while ws^ <> #0 do
  begin
    if (ws^ >= '0') and (ws^ <= '9') then begin cur := cur * 10 + (Ord(ws^) - Ord('0')); have := True; end
    else if ws^ = ',' then
    begin
      if k < 3 then begin vals[k] := cur; Inc(k); end;
      cur := 0; have := False;
    end;
    Inc(ws);
  end;
  if have and (k < 3) then begin vals[k] := cur; Inc(k); end;
  if k < 3 then Exit;
  r := vals[0]; g := vals[1]; b := vals[2];
  Result := True;
end;

function MainGetRgb(const path: WideString; out r, g, b: LongInt): Boolean;
begin
  Result := ParseRgbTriplet(PWideChar(MainGetStr(path)), r, g, b);
end;

type
  TFnBlkFind  = function(blk, path: Pointer): Pointer; register;
  TFnBlkCount = function(blk: Pointer): LongInt; register;
  TFnBlkChild = function(blk: Pointer; i: LongInt): Pointer; register;
  TFnBlkName  = procedure(blk: Pointer; i: LongInt; outp: Pointer); register;

var
  gBlkTried: Boolean = False;
  gFnBlkFind, gFnBlkCount, gFnBlkChild, gFnBlkName: PtrUInt;

procedure EnsureBlockSyms;
begin
  if gBlkTried then Exit;
  gBlkTried := True;
  gFnBlkFind := GeSym('TBlockParEC.FindBlockByPath');
  gFnBlkCount := GeSym('TBlockParEC.GetBlockCount');
  gFnBlkChild := GeSym('TBlockParEC.GetBlockByIndex');
  gFnBlkName := GeSym('TBlockParEC.GetBlockNameByIndex');
  if (gFnBlkFind = 0) or (gFnBlkCount = 0) or (gFnBlkChild = 0) or (gFnBlkName = 0) then
  begin
    GeLog('sol_lang: block symbols missing -> Lang blocks read as absent');
    gFnBlkFind := 0;
  end;
end;

function LangBlock(const path: WideString): Pointer;
var root: Pointer;
begin
  Result := nil;
  EnsureBlockSyms;
  if gFnBlkFind = 0 then Exit;
  root := LangRoot;
  if root = nil then Exit;
  Result := TFnBlkFind(Pointer(gFnBlkFind))(root, Pointer(path));
end;

function MainDataBlock(const path: WideString): Pointer;
var root: Pointer;
begin
  Result := nil;
  EnsureSyms;
  EnsureBlockSyms;
  if gFnBlkFind = 0 then Exit;
  root := RootOf(gMainDataCell);
  if root <> nil then Result := TFnBlkFind(Pointer(gFnBlkFind))(root,Pointer(path));
end;

function MainDataRoot: Pointer;
begin
  EnsureSyms;
  Result := RootOf(gMainDataCell);
end;
function MainRoot: Pointer;
begin
  EnsureSyms;
  Result := RootOf(gMainCell);
end;

function BlkCount(blk: Pointer): LongInt;
begin
  Result := 0;
  EnsureBlockSyms;
  if (blk = nil) or (gFnBlkFind = 0) then Exit;
  Result := TFnBlkCount(Pointer(gFnBlkCount))(blk);
  if Result < 0 then Result := 0;
end;

function BlkChild(blk: Pointer; i: LongInt): Pointer;
begin
  Result := nil;
  EnsureBlockSyms;
  if (blk = nil) or (gFnBlkFind = 0) or (i < 0) or (i >= BlkCount(blk)) then Exit;
  Result := TFnBlkChild(Pointer(gFnBlkChild))(blk, i);
end;

function BlkChildName(blk: Pointer; i: LongInt): WideString;
var ws: WideString;
begin
  Result := '';
  EnsureBlockSyms;
  if (blk = nil) or (gFnBlkFind = 0) or (i < 0) or (i >= BlkCount(blk)) then Exit;
  ws := '';
  TFnBlkName(Pointer(gFnBlkName))(blk, i, @ws);
  Result := ws;
end;

function BlkGetStr(blk: Pointer; const path: WideString): Pointer;
begin
  EnsureSyms;
  Result := BorrowedParam(blk, path);
end;

function BlkGetInt(blk: Pointer; const path: WideString; def: LongInt): LongInt;
begin
  if not BlkTryGetInt(blk, path, Result) then Result := def;
end;

function BlkTryGetInt(blk: Pointer; const path: WideString; out value: LongInt): Boolean;
var outp: Pointer;
begin
  outp := BlkGetStr(blk, path);
  Result := outp <> nil;
  if Result then value := TFnParToInt(Pointer(gFnToInt))(outp);
end;

{$IFDEF GE_TESTHOOKS}
function TestParCheck(blk, path: Pointer): LongInt; register;
begin
  Result := Ord(PWideChar(path)^ = 'x');
end;

function TestGetEl(blk, path: Pointer; raise_: Byte): Pointer; register;
begin
  Result := blk;
end;

function TestParToInt(ws: Pointer): LongInt; register;
begin
  Result := Ord(PWideChar(ws)^) - Ord('0');
end;

function SolLang_TestBorrowedParam: LongInt;
var entry: array[0..PAR_ENTRY_TEXT_OFS + SizeOf(Pointer) - 1] of Byte;
    text: WideString;
    check, getEl, toInt: PtrUInt;
    value: LongInt;
begin
  EnsureSyms;
  check := gFnCheck;
  getEl := gFnGetEl;
  toInt := gFnToInt;
  gFnCheck := PtrUInt(@TestParCheck);
  gFnGetEl := PtrUInt(@TestGetEl);
  gFnToInt := PtrUInt(@TestParToInt);
  try
    FillChar(entry, SizeOf(entry), 0);
    text := '7';
    PPointer(@entry[PAR_ENTRY_TEXT_OFS])^ := Pointer(text);
    PLongInt(@entry[PAR_ENTRY_KIND_OFS])^ := PAR_ENTRY_PARAMETER;
    Result := 1;
    if BlkGetStr(@entry, 'x') <> Pointer(text) then Exit;
    Result := 2;
    if not BlkTryGetInt(@entry, 'x', value) or (value <> 7) then Exit;
    Result := 3;
    if BlkGetInt(@entry, 'missing', -1) <> -1 then Exit;
    Result := 4;
    PLongInt(@entry[PAR_ENTRY_KIND_OFS])^ := 2;
    if BlkGetStr(@entry, 'x') <> nil then Exit;
    Result := 5;
    PLongInt(@entry[PAR_ENTRY_KIND_OFS])^ := PAR_ENTRY_PARAMETER;
    PPointer(@entry[PAR_ENTRY_TEXT_OFS])^ := nil;
    if BlkGetStr(@entry, 'x') <> nil then Exit;
    Result := 0;
  finally
    gFnCheck := check;
    gFnGetEl := getEl;
    gFnToInt := toInt;
  end;
end;
{$ENDIF}

end.
