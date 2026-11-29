unit panel_tree;
{ ============================================================================
  panel_tree -- the ruler PORTRAIT PANELS of a form, read from the live control tree. Shared by the planet screen (gov_rulers:
  form 'Gov', panels Gov<Name>) and the station screen (station_rulers: form 'RuinsTalk', panels Panel<Name>).

  A portrait panel is a vanilla-style panel: a child of some node named <prefix>..., that holds one of the idle animation
  elements below it (Gov_Anim0 / GovHD_Anim0, Panel_Anim0 / PanelHD_Anim0). The tree is walked once per hook call into a list
  (names + objects); lookups read the list (faction_logic.PoolPick works on the names).

  Struct offsets of the TObjectGI tree of this build (the symbol table's build gate vouches for them).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses faction_logic, gi_tree;

const
  { the TObjectGI tree layout lives in gi_tree; these keep the names this unit's users already use }
  OBJ_OFS_W     = GI_OFS_W;       { TObjectGI.ClientSize.X }
  OBJ_OFS_CHILD = GI_OFS_CHILD;   { first child }
  OBJ_OFS_NEXT  = GI_OFS_NEXT;    { next sibling }
  OBJ_OFS_NAME  = GI_OFS_NAME;    { Name (WideString) }
  FORM_OFS_ROOT = $1C;    { the form's root object }

type
  TPanelEntry = record
    Name: WideString;
    Obj: Pointer;
    Vanilla: Boolean;       { a panel the vanilla routines know by name }
  end;
  TPanelEntries = array of TPanelEntry;
  TIsVanillaName = function(const name: WideString): Boolean;

{ the name of a control ('' for nil) }
function ObjName(obj: Pointer): WideString;
{ the name for log lines ('?' for nil) }
function ObjLogName(obj: Pointer): AnsiString;
{ TObjectGI.SetActive through the VMT }
procedure ObjSetActive(obj: Pointer; v: Boolean);
{ TObjectGI.FindByNameRecursive(obj, name) }
function ObjFind(obj: Pointer; const name: WideString): Pointer;
{ every portrait panel below `root`: a node whose name starts with `prefix` (and is longer), holding `anim0` or `anim1` below
  it. The panels are not entered. `isVanilla` (may be nil) sets the Vanilla flag }
procedure CollectPortraitPanels(root: Pointer; const prefix, anim0, anim1: WideString; isVanilla: TIsVanillaName;
                                var list: TPanelEntries);
{ the names of the entries, for PoolPick }
function EntryNames(const list: TPanelEntries): TWideList;

implementation

uses gh_types, sol_engine;

const
  VSLOT_SETACTIVE = $28;    { TObjectGI VMT: SetActive(EAX=Self, DL=Boolean) }

type
  TFnActive = procedure(obj: Pointer; b: Byte); register;
  TFnFind   = function(obj, name: Pointer; flag: LongInt): Pointer; register;

var
  gFind: PtrUInt = 0;

function ObjName(obj: Pointer): WideString;
var q: PWideChar;
begin
  Result := '';
  if obj = nil then Exit;
  q := PWideChar(PPointer(PtrUInt(obj) + OBJ_OFS_NAME)^);
  if q <> nil then Result := WideString(q);
end;

function ObjLogName(obj: Pointer): AnsiString;
begin
  if obj = nil then Result := '?' else Result := AnsiString(ObjName(obj));
end;

procedure ObjSetActive(obj: Pointer; v: Boolean);
begin
  TFnActive(PPointer(PPointer(obj)^ + VSLOT_SETACTIVE)^)(obj, Ord(v));
end;

function ObjFind(obj: Pointer; const name: WideString): Pointer;
begin
  if gFind = 0 then gFind := GeSym('TObjectGI.FindByNameRecursive');
  Result := nil;
  if gFind <> 0 then Result := TFnFind(Pointer(gFind))(obj, Pointer(name), 0);
end;

function IsPortraitPanel(obj: Pointer; const prefix, anim0, anim1: WideString): Boolean;
var p: PWideChar; c: Pointer; i: LongInt;
begin
  Result := False;
  p := PWideChar(PPointer(PtrUInt(obj) + OBJ_OFS_NAME)^);
  if p = nil then Exit;
  for i := 1 to Length(prefix) do
    if p[i - 1] <> prefix[i] then Exit;
  if p[Length(prefix)] = #0 then Exit;
  c := PPointer(PtrUInt(obj) + OBJ_OFS_CHILD)^;
  while c <> nil do
  begin
    if (ObjFind(c, anim0) <> nil) or (ObjFind(c, anim1) <> nil) then begin Result := True; Exit; end;
    c := PPointer(PtrUInt(c) + OBJ_OFS_NEXT)^;
  end;
end;

procedure CollectPortraitPanels(root: Pointer; const prefix, anim0, anim1: WideString; isVanilla: TIsVanillaName;
                                var list: TPanelEntries);
var c: Pointer; n: LongInt;
begin
  c := PPointer(PtrUInt(root) + OBJ_OFS_CHILD)^;
  while c <> nil do
  begin
    if IsPortraitPanel(c, prefix, anim0, anim1) then
    begin
      n := Length(list);
      SetLength(list, n + 1);
      list[n].Name := ObjName(c);
      list[n].Obj := c;
      list[n].Vanilla := Assigned(isVanilla) and isVanilla(list[n].Name);
    end
    else CollectPortraitPanels(c, prefix, anim0, anim1, isVanilla, list);
    c := PPointer(PtrUInt(c) + OBJ_OFS_NEXT)^;
  end;
end;

function EntryNames(const list: TPanelEntries): TWideList;
var i: LongInt;
begin
  SetLength(Result, Length(list));
  for i := 0 to High(list) do Result[i] := list[i].Name;
end;

end.
