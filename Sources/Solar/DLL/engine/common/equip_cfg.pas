unit equip_cfg;
(* ============================================================================
  equip_cfg -- the registry of custom equipment, read from Lang (engine side; the rules are in equip_logic).

  Master switch: DLLSettings.Equipment.Enable (0 by default). With 0, or without any CustomEquipment block, the registry is empty and
  the game is vanilla.

  A definition is one block of Lang `CustomEquipment` (every mod adds its own, the merged Lang holds them all; the registry walks the
  children of the block with the engine's own block accessors, so there is no list to keep in step):

    CustomEquipment ^{
        <Name> ^{                    the block name is the identity of the definition (its hash is stored in the item)
            Slot=CargoHook|Engine|FuelTanks|Radar|Scaner|RepairRobot|DefGenerator   the class of the item = the slot it is made for
            Block=<Block>            the data block Items.<Block> (default: <Name>); it mirrors the vanilla block of the slot (AverageSize and the
                                     eight-value tables of the class, see equip_kinds: CargoHook mMass mRadius mSpeedFar mSpeedClose; Engine mSpeed
                                     mJump; FuelTanks mCapacity; Radar mRadius; Scaner mScan; RepairRobot mRepair; DefGenerator mDef) plus the texts:
                                     Name (<Type> template), KlingName, Type.1..8, Text, KlingText, Broken*, Detail
            Chance=<percent>         % of generated items of the slot that become this one (default 0); a context key overrides it:
            ChanceShop=              the shop of the player
            ChanceNpc=               a catalog or a new ship of an NPC
            MinGTL=, MaxGTL=         galactic technology level range in which it is offered (1..8; default 1..8)
            Owners=                  manufacturers that make it: Maloc, Peleng, People, Fei, Gaal, Kling, None, PirateClan (default Any)
            CostFactor=              % of the vanilla price (default 100)
            NoPickup=                1: a cargo hook unit does not take items into the hold
            Special=<MicroModuls block>   the unit is born with this special module (a hidden carrier of stat bonuses: bonWMissile ...,
                                     BlockMM, BlockImp); keep its Size/Cost at 100, the definition sets the weight and the price
            OnActCode ^{ ... }       the ActCode of the unit (as the OnActCode of an artefact), with OnActCodeTypes / OnActStepTypes
        }
    }

  A definition with a missing or malformed part is skipped with one line in SolHook.log (the first EQC_MAX_WARN lines). The registry is
  read again when the loaded Lang changes (the root pointer is the cache key).
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses equip_logic;

{ the registry of the loaded Lang (read on first use and again after a Lang change); Count = 0 when off / empty }
function EqCfg_Ensure: PEqRegistry;

{ nil when the hash is not (or no longer) a definition }
function EqCfg_Find(hash: LongWord): PEqDef;

{ the display name of an item of this definition: Items.<Block>.Name with <Type> from Items.<Block>.Type.<level>; the dominator version is
  Items.<Block>.KlingName. '' when the Lang block has no such text. }
function EqCfg_ItemName(d: PEqDef; level: LongInt; dominator: Boolean): WideString;

{ a number that changes whenever the registry is read again (callers cache things that depend on the Lang blocks by it) }
function EqCfg_Generation: LongInt;
procedure EqCfg_Invalidate;

implementation

uses sol_engine, sol_lang, lang_num, equip_kinds, equip_slots, Math;

const
  EQC_MAX_WARN = 24;
  TPL_STRIDE = 292;                { SizeOf(micromodule template) in G_ItemDB }
  TPL_OFS_CONFIGNAME = $104;       { template.ConfigName: WideString (the block name in MicroModuls) }

var
  gReg: TEqRegistry;
  gRoot: Pointer = nil;
  gLoaded: Boolean = False;
  gWarned: LongInt = 0;
  gGen: LongInt = 0;

procedure Warn(const text: AnsiString);
begin
  if gWarned >= EQC_MAX_WARN then Exit;
  Inc(gWarned);
  GeLog('equip_cfg: ' + text);
end;

function ReadStr(blk: Pointer; const key: WideString): WideString;
var p: Pointer;
begin
  p := BlkGetStr(blk, key);
  if p = nil then Result := '' else Result := WideString(PWideChar(p));
end;

{ a percent 0..100; `found` = the key was there and was a number }
function ReadPercent(blk: Pointer; const key: WideString; def: Double; out found: Boolean): Double;
var s: WideString; v: Double;
begin
  found := False;
  Result := def;
  s := ReadStr(blk, key);
  if s = '' then Exit;
  if LnPositive(s, v) then
  begin
    found := True;
    Result := v;
    if Result > 100 then Result := 100;
  end
  else Warn('"' + AnsiString(key) + '" is not a number');
end;

function ReadTable(data: Pointer; const key: WideString; var vals: array of Double): Boolean;
begin
  Result := EqParseNumbers(ReadStr(data, key), EQ_LEVELS, vals);
end;

{ index of the MicroModuls template whose block name is `name`, or -1 (the table of the game: G_ItemDB, 292 bytes a record) }
function FindTemplate(const name: WideString): LongInt;
var arr: Pointer; cnt, i: LongInt; p: Pointer; cellArr, cellCnt: PtrUInt;
begin
  Result := -1;
  cellArr := GeSym('G_ItemDB');
  cellCnt := GeSym('G_ItemDBCount');
  if (cellArr = 0) or (cellCnt = 0) then Exit;
  arr := PPointer(cellArr)^;
  cnt := PLongInt(cellCnt)^;
  if arr = nil then Exit;
  for i := 0 to cnt - 1 do
  begin
    p := PPointer(PtrUInt(arr) + PtrUInt(i) * TPL_STRIDE + TPL_OFS_CONFIGNAME)^;
    if (p <> nil) and (WideString(PWideChar(p)) = name) then Exit(i);
  end;
end;

{ one definition; False = skipped (the reason is logged) }
function LoadDef(const name: WideString; blk: Pointer; out d: TEqDef): Boolean;
var
  data: Pointer; vals: array[0..EQ_LEVELS - 1] of Double; i, s, lo, hi: LongInt; base, v: Double; f: Boolean;
  nm: AnsiString; slot, kindName: WideString; slotDef: TEqSlotDef;
begin
  Result := False;
  nm := AnsiString(name);
  FillChar(d, SizeOf(d), 0);
  d.Name := name;
  d.Hash := EqNameHash(name);
  d.SpecialIndex := -1;
  d.ConfigBlock := blk;
  slot := ReadStr(blk, 'Slot');
  kindName := ReadStr(blk, 'Kind');
  if kindName = '' then kindName := slot; { backwards-compatible definitions }
  d.Kind := KindBySlot(kindName);
  if d.Kind < 0 then begin Warn(nm + ': unknown Kind "' + AnsiString(kindName) + '"'); Exit; end;
  if not EqVanillaSlot(slot, slotDef) or not EqSlotAccepts(slotDef, d.Kind) then
  begin Warn(nm + ': unsupported or incompatible Slot "' + AnsiString(slot) + '"'); Exit; end;
  d.SlotName := slotDef.Name;
  d.Block := ReadStr(blk, 'Block');
  if d.Block = '' then d.Block := name;
  data := LangBlock('Items.' + d.Block);
  if data = nil then begin Warn(nm + ': no data block Items.' + AnsiString(d.Block)); Exit; end;
  d.AverageSize := BlkGetInt(data, 'AverageSize', 0);
  if d.AverageSize <= 0 then begin Warn(nm + ': Items.' + AnsiString(d.Block) + '.AverageSize is missing'); Exit; end;
  for s := 0 to KindTab[d.Kind].StatCount - 1 do
  begin
    if not ReadTable(data, KindTab[d.Kind].Stats[s].Key, vals) then
    begin Warn(nm + ': ' + AnsiString(KindTab[d.Kind].Stats[s].Key) + ' needs 8 numbers'); Exit; end;
    for i := 0 to EQ_LEVELS-1 do
    begin
      v := vals[i];
      f := not IsNan(v) and not IsInfinite(v);
      if KindTab[d.Kind].Stats[s].Invert then f := f and (v<=1);
      case KindTab[d.Kind].Stats[s].Typ of
        stByte: f := f and (v<=255) and (v=Int(v));
        stInt8: f := f and (v<=127) and (v=Int(v));
        stInt32: f := f and (v<=High(LongInt)) and (v=Int(v));
        stSingle: f := f and (v<=3.402823466E38);
      end;
      if not f then
      begin Warn(nm+': '+AnsiString(KindTab[d.Kind].Stats[s].Key)+' value outside field range'); Exit; end;
    end;
    for i := 1 to EQ_LEVELS do
      if KindTab[d.Kind].Stats[s].Invert then d.Stat[s][i] := 1 - vals[i - 1] else d.Stat[s][i] := vals[i - 1];
  end;
  d.CostPercent := BlkGetInt(blk, 'CostFactor', 100);
  if d.CostPercent < 10 then d.CostPercent := 10;
  if d.CostPercent > 1000 then d.CostPercent := 1000;
  lo := BlkGetInt(blk, 'MinGTL', 1);
  hi := BlkGetInt(blk, 'MaxGTL', EQ_LEVELS);
  if lo < 1 then lo := 1;
  if hi > EQ_LEVELS then hi := EQ_LEVELS;
  if lo > hi then begin Warn(nm + ': MinGTL is above MaxGTL'); Exit; end;
  d.MinGTL := lo;
  d.MaxGTL := hi;
  if not EqParseOwners(ReadStr(blk, 'Owners'), d.OwnerMask) then begin Warn(nm + ': Owners has an unknown name'); Exit; end;
  d.NoPickup := BlkGetInt(blk, 'NoPickup', 0) <> 0;
  d.Special := ReadStr(blk, 'Special');
  if d.Special <> '' then
  begin
    d.SpecialIndex := FindTemplate(d.Special);
    if d.SpecialIndex < 0 then begin Warn(nm + ': no MicroModuls block ' + AnsiString(d.Special)); Exit; end;
  end;
  d.HasAct := LangBlock('CustomEquipment.' + name + '.OnActCode') <> nil;
  base := ReadPercent(blk, 'Chance', 0, f);
  d.Chance[EQ_CTX_OTHER] := base;
  v := ReadPercent(blk, 'ChanceShop', base, f);
  d.Chance[EQ_CTX_SHOP] := v;
  v := ReadPercent(blk, 'ChanceNpc', base, f);
  d.Chance[EQ_CTX_NPC] := v;
  Result := True;
end;

procedure Load;
var root, blk: Pointer; i, j, n, skipped, k: LongInt; d: TEqDef; name: WideString; dup: Boolean;
begin
  gLoaded := True;
  gRoot := LangRoot;
  Inc(gGen);
  for i := 0 to gReg.Count - 1 do
    gReg.Defs[i] := Default(TEqDef);
  gReg.Count := 0;
  for k := 0 to EQ_KINDS - 1 do gReg.BaseSize[k] := 0;
  if gRoot = nil then Exit;
  if LangGetInt('DLLSettings.Equipment.Enable', 0) = 0 then Exit;
  for k := 0 to EQ_KINDS - 1 do gReg.BaseSize[k] := LangGetInt(KindTab[k].BaseKey, 0);
  root := LangBlock('CustomEquipment');
  n := BlkCount(root);
  skipped := 0;
  for i := 0 to n - 1 do
  begin
    blk := BlkChild(root, i);
    name := BlkChildName(root, i);
    if (blk = nil) or (name = '') then begin Inc(skipped); Continue; end;
    if gReg.Count >= EQ_MAX_DEFS then begin Warn('more than ' + AnsiString(GeIntToWS(EQ_MAX_DEFS)) + ' definitions: the rest are ignored'); Break; end;
    if not LoadDef(name, blk, d) then begin Inc(skipped); Continue; end;
    dup := False;
    for j := 0 to gReg.Count - 1 do
      if gReg.Defs[j].Hash = d.Hash then dup := True;
    if dup then begin Warn(AnsiString(name) + ': the hash of the name is already taken'); Inc(skipped); Continue; end;
    gReg.Defs[gReg.Count] := d;
    Inc(gReg.Count);
  end;
  EqSortByHash(gReg);
  GeLogNum('EquipCfg', 'EQC_LOADED', gReg.Count, skipped);
end;

procedure EqCfg_Invalidate;
begin
  gLoaded := False;
end;

function EqCfg_Ensure: PEqRegistry;
begin
  if (not gLoaded) or (gRoot <> LangRoot) then Load;
  Result := @gReg;
end;

function EqCfg_Generation: LongInt;
begin
  EqCfg_Ensure;
  Result := gGen;
end;

function EqCfg_Find(hash: LongWord): PEqDef;
var i: LongInt; r: PEqRegistry;
begin
  Result := nil;
  if hash = 0 then Exit;
  r := EqCfg_Ensure;
  for i := 0 to r^.Count - 1 do
    if r^.Defs[i].Hash = hash then Exit(@r^.Defs[i]);
end;

function EqCfg_ItemName(d: PEqDef; level: LongInt; dominator: Boolean): WideString;
var p: Pointer; tpl, typeName: WideString;
begin
  Result := '';
  if d = nil then Exit;
  if dominator then
  begin
    p := LangGetStr('Items.' + d^.Block + '.KlingName');
    if p <> nil then Exit(WideString(PWideChar(p)));
  end;
  p := LangGetStr('Items.' + d^.Block + '.Name');
  if p = nil then Exit;
  tpl := WideString(PWideChar(p));
  typeName := '';
  p := LangGetStr('Items.' + d^.Block + '.Type.' + GeIntToWS(EqLevel(level)));
  if p <> nil then typeName := WideString(PWideChar(p));
  Result := EqBuildName(tpl, typeName);
end;

end.
