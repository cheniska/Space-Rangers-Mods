unit ui_shopcompare;
{ ============================================================================
  ui_shopcompare -- equipment-shop hover card: a SECOND card, drawn by the VANILLA code, shows the item
  the player has INSTALLED in the same slot kind (or the player's hull, for a hull), and the shop card
  gets a "Comparison" block that rates the purchase against it.

  How the second card is drawn exactly like the vanilla one: the form's hover card is two windows
  (`PII` for equipment, `InfoHull` for hulls) whose children are found BY NAME
  (TObjectGI.FindByNameRecursive compares ControlName, first match in tree order). The mod
  Solar\SolShopCompare ships a full clone of both windows in its Main.txt with every Name prefixed `Cmp`.
  For the installed item we swap the ControlName pointers of every original/clone pair, point the form's
  ItemInfoWindow (+0xE8) at the clone, run the vanilla TfEquipmentShop.RefreshItemInfo for the installed
  item (icon, emblem, durability bar, size, price, layout, everything), then swap back and run it for
  the shop item. Afterwards the clone is moved next to the shop card.

  Hooks:
    * detour of TfEquipmentShop.RefreshItemInfo (entry);
    * call site SHOPCMP_SETTEXT_CALL: `TLabelGI.SetText(InfoText, text)` of the equipment path;
    * call site SHOPCMP_HULL_CALL: `RefreshHullInfo(..., text)` of the hull path (asm stub; replaces the
      text argument on the stack).
  In both text hooks: while the installed item is rendered (mode 1) the "Installed:" header is put in
  front of the text; while the shop item is rendered (mode 0) the Comparison block is appended.

  Rating (shop item minus installed; green = the purchase is better, red = worse):
    * equipment: the slot kind's numeric fields INCLUDING the item's own bonuses, other stat bonuses,
      size, price; hull: capacity, armour (+bonus), slot counts, condition, price;
    * relative verdict: Q = weighted geometric mean of shop/installed, C = price
      ratio, V = Q / C^costWeight ("worth it" from x1.10, "not worth it" up to x0.91).
      Every rating weight is read from ShopCompare.Weight; equipment size defaults to 25%.

  Off unless Lang `ShopCompare.Enable` = 1 (shipped by the mod). Without the mod's clone windows
  nothing is compared. Lang (section ShopCompare): Enable, Header, Delta, Quality, PriceRatio, Value,
  ValueGood/Bad/Even, Lbl.<Field>, Bon.<n>, Weight.<stat> (0..1000 percent).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$asmmode intel}
{$POINTERMATH ON}

interface

function UiShopCompare_Install: Boolean;

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, shopcompare_logic;

const
  { struct layout of this build (guarded by the symbol table's build gate) }
  OFF_ITEMTYPE   = $0C;     { TItem.ItemType (byte) }
  OFF_WEIGHT     = $18;     { TItem.Weight }
  OFF_EQUIPPED   = $49;     { TEquipment.EquippedFlag (byte) }
  OFF_INVENTORY  = $3B8;    { TShip.Inventory (TObjectList) }
  OFF_HULL       = $F8;     { TShip.Hull }
  OFF_LIST_ITEMS = $04;     { TList.FList (pointer array) }
  OFF_LIST_COUNT = $08;     { TList.FCount }
  OFF_HULLPOINTS = $60;     { THull.HullPoints }
  OFF_ARMOR      = $65;     { THull.Armor (shortint) }
  OFF_CONDITION  = $40;     { TEquipment.ConditionPercent (double) }
  VMT_SETPOSITION = $0C;    { TObjectGI virtual slots, offsets from the VMT pointer }
  VMT_SETACTIVE   = $28;
  ML_OFF_ROOT     = $1C;    { TMessageLoopGI root object }
  FORM_OFF_INFOWND = $E8;   { TfEquipmentShop.ItemInfoWindow }
  GI_FIRSTCHILD = $04; GI_NEXTSIB = $10; GI_PARENT = $14; GI_POS_X = $20; GI_SIZE_X = $28;
  GI_CONTROLNAME = $78;     { TObjectGI.ControlName (BSTR) }

  T_HULL = 42;
  T_FUELTANKS = 43; T_ENGINE = 44; T_RADAR = 45; T_SCANER = 46; T_REPAIRROBOT = 47;
  T_CARGOHOOK = 48; T_DEFGENERATOR = 49; T_WEAPON1 = 50; T_CUSTOMWEAPON = 68;

  { TEquipmentBonusKind values used here }
  BON_ARMOR = 0; BON_FUEL = 1; BON_SPEED = 2; BON_JUMP = 3; BON_RADAR = 4; BON_SCAN = 5; BON_DROID = 6;
  BON_HOOK = 7; BON_DEF = 8; BON_HOOKRADIUS = 21; BON_MASS = 28; BON_AKRIN_EFF = 29; BON_AKRIN_PEN = 30;
  BON_AIVALUE = 41; BON_LAST = 40;

  { colour tags used by the card itself }
  TAG_HIGHLIGHT = '<color=255,240,100>';
  TAG_END       = '</color>';
  TAG_GOOD      = '<color=90,255,90>';
  TAG_BAD       = '<color=255,90,90>';
  CRLF          = #13#10;
  CARD_GAP      = 6;
  MAX_PAIRS     = 160;

type
  TFnRefresh   = procedure(Self, Item: Pointer); register;
  TFnSetText   = procedure(lbl, text: Pointer); register;
  TFnPlayer    = function: Pointer; register;
  TFnCost      = function(Item: Pointer): LongInt; register;
  TFnBonus     = function(Item: Pointer; Kind: Byte): LongInt; register;
  TFnSlotCount = function(Hull: Pointer; Kind: Byte): LongInt; register;
  TFnFindObj   = function(obj, name: Pointer; flag: LongInt): Pointer; register;
  TFnSetPos    = procedure(obj: Pointer; pt: Pointer); register;
  TFnSetActive = procedure(obj: Pointer; on_: Byte); register;
  TPt = record x, y: LongInt; end;

var
  gOrigRefresh: Pointer = nil;     { TfEquipmentShop.RefreshItemInfo (trampoline) }
  gOrigSetText: Pointer = nil;     { TLabelGI.SetText }
  gOrigHull: Pointer = nil;        { TfEquipmentShop.RefreshHullInfo }
  gPlayer, gFindObj, gCost, gBonus, gSlotCount, gRepair: PtrUInt;

  { state of one RefreshItemInfo call }
  gMode: LongInt = 0;              { 0 = shop item (append comparison), 1 = installed item (prefix header) }
  gItem: Pointer = nil;            { the shop item being shown (mode 0) }
  gInst: Pointer = nil;            { the item to compare with }
  gRender: Pointer = nil;          { the item whose card text is being built (shop item or installed) }
  gHullTxt: array[0..1] of WideString;
  gHullTxtIdx: LongInt = 0;

  { clone windows and the original/clone object pairs of the current form }
  gForm: Pointer = nil;
  gCloneP, gCloneH, gOrigP, gOrigH: Pointer;
  gThird, gThirdName, gThirdText: Pointer;   { the third window: the Comparison block }
  gCmpText: WideString;                       { its text, built while the shop item is rendered }
  gShipScreenCell, gLayoutFn: PtrUInt;
  gPairO, gPairC: array[0..MAX_PAIRS - 1] of Pointer;
  gPairN: LongInt = 0;

function Enabled: Boolean;
begin
  Result := LangGetInt('ShopCompare.Enable', 0) > 0;
end;

function LangText(const path, def: WideString): WideString;
var p: Pointer;
begin
  p := LangGetStr(path);
  if p <> nil then Result := WideString(PWideChar(p)) else Result := def;
end;

function Signed(v: LongInt): WideString;
begin
  if v > 0 then Result := '+' + GeIntToWS(v)
  else if v < 0 then Result := '-' + GeIntToWS(-v)
  else Result := '0';
end;

function PlayerShip: Pointer;
begin
  Result := TFnPlayer(Pointer(gPlayer))();
end;

function VCall(item: Pointer; slot: LongWord): Pointer;
begin
  Result := PPointer(PtrUInt(PPointer(item)^) + slot)^;
end;

function CostOf(item: Pointer): LongInt;
begin
  Result := TFnCost(Pointer(gCost))(item);
end;

function RepairOf(item: Pointer): LongInt;
begin
  Result := TFnCost(Pointer(gRepair))(item);
end;

{ what the item really costs: the shown (condition-adjusted) price plus the repair it needs now }
function TotalCost(item: Pointer): LongInt;
begin
  Result := CostOf(item) + RepairOf(item);
end;

function BonusOf(item: Pointer; kind: LongInt): LongInt;
begin
  Result := TFnBonus(Pointer(gBonus))(item, Byte(kind));
end;

{ slot kind of an ItemType: 0 = not handled, T_HULL for hulls, otherwise a distinct id per kind }
function SlotKind(t: LongInt): LongInt;
begin
  if t = T_HULL then Result := T_HULL
  else if (t >= T_FUELTANKS) and (t <= T_DEFGENERATOR) then Result := t
  else if (t >= T_WEAPON1) and (t <= T_CUSTOMWEAPON) then Result := T_WEAPON1
  else Result := 0;
end;

{ the item to compare with: the player's hull for a hull; else the installed item of the same
  ItemType, else the first installed one of the same slot kind }
function FindInstalled(ship, shopItem: Pointer): Pointer;
var list, arr, it: Pointer; n, i, t, k: LongInt; first: Pointer;
begin
  Result := nil; first := nil;
  t := PByte(PtrUInt(shopItem) + OFF_ITEMTYPE)^;
  k := SlotKind(t);
  if (k = 0) or (ship = nil) then Exit;
  if k = T_HULL then
  begin
    it := PPointer(PtrUInt(ship) + OFF_HULL)^;
    if it <> shopItem then Result := it;
    Exit;
  end;
  list := PPointer(PtrUInt(ship) + OFF_INVENTORY)^;
  if list = nil then Exit;
  arr := PPointer(PtrUInt(list) + OFF_LIST_ITEMS)^;
  n := PLongInt(PtrUInt(list) + OFF_LIST_COUNT)^;
  if (arr = nil) or (n <= 0) then Exit;
  for i := 0 to n - 1 do
  begin
    it := PPointer(PtrUInt(arr) + PtrUInt(i) * 4)^;
    if (it = nil) or (it = shopItem) then Continue;
    if PByte(PtrUInt(it) + OFF_EQUIPPED)^ = 0 then Continue;
    if SlotKind(PByte(PtrUInt(it) + OFF_ITEMTYPE)^) <> k then Continue;
    if PByte(PtrUInt(it) + OFF_ITEMTYPE)^ = t then begin Result := it; Exit; end;
    if first = nil then first := it;
  end;
  Result := first;
end;

{ current durability in percent: a hull = hull points / weight, durable equipment = ConditionPercent;
  -1 = the item has no durability }
function CondPct(item: Pointer): LongInt;
var t, w: LongInt;
begin
  Result := -1;
  t := PByte(PtrUInt(item) + OFF_ITEMTYPE)^;
  if t = T_HULL then
  begin
    w := PLongInt(PtrUInt(item) + OFF_WEIGHT)^;
    if w > 0 then Result := Round(PLongInt(PtrUInt(item) + OFF_HULLPOINTS)^ * 100.0 / w);
  end
  else if SlotKind(t) <> 0 then
    Result := Round(PDouble(PtrUInt(item) + OFF_CONDITION)^);
end;

{ "Condition: 14%    Repair: 120    Cost: 690" -- the line put into each card. Repair and the total cost
  (price + repair) are only shown for a damaged item: an intact one costs exactly its price. }
function CondLine(item: Pointer): WideString;
var pct, rc: LongInt; tag: WideString;
begin
  Result := '';
  pct := CondPct(item);
  if pct < 0 then Exit;
  if pct < 50 then tag := TAG_BAD else tag := TAG_HIGHLIGHT;
  Result := LangText('ShopCompare.Lbl.Condition', 'Condition') + ': ' + tag + GeIntToWS(pct) + '%' + TAG_END;
  rc := RepairOf(item);
  if rc > 0 then
    Result := Result + '    ' + LangText('ShopCompare.Lbl.RepairNow', 'Repair') + ': ' + tag + GeIntToWS(rc) + TAG_END
              + '    ' + LangText('ShopCompare.Lbl.Cost', 'Cost') + ': ' + tag + GeIntToWS(CostOf(item) + rc) + TAG_END;
end;

{ ---- the rating ----------------------------------------------------------------------------- }
type
  TFldType = (ftS8, ftU8, ftInt, ftDefPct);   { ftDefPct: single DamageFactor shown as (1-f)*100 }
  TFld = record
    kind: LongInt;          { SlotKind it applies to }
    off: LongWord;
    typ: TFldType;
    key: AnsiString;        { Lang ShopCompare.Lbl.<key> }
    bon: LongInt;           { stat bonus folded into the value, -1 = none }
  end;

const
  FLD_COUNT = 11;
  Flds: array[0..FLD_COUNT - 1] of TFld = (
    (kind: T_FUELTANKS;    off: $68; typ: ftU8;     key: 'Capacity';  bon: BON_FUEL),
    (kind: T_ENGINE;       off: $64; typ: ftInt;    key: 'Speed';     bon: BON_SPEED),
    (kind: T_ENGINE;       off: $68; typ: ftS8;     key: 'Jump';      bon: BON_JUMP),
    (kind: T_RADAR;        off: $64; typ: ftInt;    key: 'Range';     bon: BON_RADAR),
    (kind: T_SCANER;       off: $61; typ: ftS8;     key: 'Scan';      bon: BON_SCAN),
    (kind: T_REPAIRROBOT;  off: $61; typ: ftU8;     key: 'Repair';    bon: BON_DROID),
    (kind: T_CARGOHOOK;    off: $64; typ: ftInt;    key: 'Pickup';    bon: BON_HOOK),
    (kind: T_CARGOHOOK;    off: $68; typ: ftInt;    key: 'Range';     bon: BON_HOOKRADIUS),
    (kind: T_DEFGENERATOR; off: $64; typ: ftDefPct; key: 'Defense';   bon: BON_DEF),
    (kind: T_WEAPON1;      off: $64; typ: ftInt;    key: 'Range';     bon: -1),
    (kind: T_WEAPON1;      off: $68; typ: ftInt;    key: 'Damage';    bon: -1)  { MinDamage; Max is added in code }
  );
  FldWeightKeys: array[0..FLD_COUNT - 1] of AnsiString = (
    'FuelTanks.Capacity', 'Engine.Speed', 'Engine.Jump', 'Radar.Range',
    'Scanner.Power', 'RepairRobot.Repair', 'CargoHook.Pickup', 'CargoHook.Range',
    'DefGenerator.Defense', 'Weapon.Range', 'Weapon.MinDamage');

function ReadFld(item: Pointer; const f: TFld): LongInt;
var a: PtrUInt;
begin
  a := PtrUInt(item) + f.off;
  case f.typ of
    ftS8:     Result := PShortInt(a)^;
    ftU8:     Result := PByte(a)^;
    ftInt:    Result := PLongInt(a)^;
    ftDefPct: Result := Round((1 - PSingle(a)^) * 100);
  else Result := 0;
  end;
  if f.bon >= 0 then Result := Result + BonusOf(item, f.bon);
end;

var
  gRows: WideString;
  gQuality: TCompareQuality;

function WeightOf(const key: WideString; defaultPercent: LongInt): Double;
begin
  { Read on every comparison, including after LangRoot changes/reloads. }
  Result := CompareWeight(LangGetInt('ShopCompare.Weight.' + key, defaultPercent));
end;

{ "x1.80" }
function Ratio(r: Double): WideString;
var n: LongInt;
begin
  if r > 1000000 then Exit('>x1000000');
  n := Round(r * 100);
  Result := 'x' + GeIntToWS(n div 100) + '.';
  if (n mod 100) < 10 then Result := Result + '0';
  Result := Result + GeIntToWS(n mod 100);
end;

{ One row; inQ selects the fallback weight (100/0). A nonempty weightKey allows
  Lang to override it. Equal nonzero rows contribute even though their delta is hidden. }
procedure AddRow(const lbl: WideString; a, b: LongInt; hiBetter, inQ: Boolean;
  const weightKey: WideString = '');
var d, defaultPercent: LongInt; tag, s: WideString;
begin
  if inQ then defaultPercent := 100 else defaultPercent := 0;
  if weightKey <> '' then
    CompareQualityAdd(gQuality, a, b, hiBetter, WeightOf(weightKey, defaultPercent));
  d := a - b;
  if d = 0 then Exit;
  case CompareTone(a, b, hiBetter) of
    ctGood: tag := TAG_GOOD;
    ctBad: tag := TAG_BAD;
  else tag := TAG_HIGHLIGHT;
  end;
  s := Signed(d);
  if b <> 0 then
    s := s + ' (' + Signed(ComparePercent(a, b)) + '%)';
  gRows := gRows + CRLF + lbl + ': ' + tag + s + TAG_END;
end;

{ true when `kind` is already folded into one of the slot kind's value rows }
function Folded(sk, kind: LongInt): Boolean;
var i: LongInt;
begin
  Result := False;
  if sk = T_HULL then begin Result := kind = BON_ARMOR; Exit; end;
  for i := 0 to FLD_COUNT - 1 do
    if (Flds[i].kind = sk) and (Flds[i].bon = kind) then begin Result := True; Exit; end;
end;

{ colour of a ratio where >1 is good (or bad when !hiBetter), +-3 % is "about equal" }
function RatioTag(r: Double; hiBetter: Boolean): WideString;
begin
  if r > 1.03 then begin if hiBetter then Result := TAG_GOOD else Result := TAG_BAD; end
  else if r < 0.97 then begin if hiBetter then Result := TAG_BAD else Result := TAG_GOOD; end
  else Result := TAG_HIGHLIGHT;
end;

{ THull.GetSlotCount kinds (TShipSlotKind) and the Lang label of each: the Bon.<n> label of the matching
  slot bonus, or Lbl.<key> where there is none }
const
  SLOT_KINDS = 8;
  SlotKindIdx: array[0..SLOT_KINDS - 1] of LongInt = (0, 1, 2, 3, 4, 5, 6, 7);
  SlotBon: array[0..SLOT_KINDS - 1] of LongInt = (-1, -1, 13, 14, 15, 16, 17, 18);
  SlotKey: array[0..SLOT_KINDS - 1] of AnsiString =
    ('SlotFuel', 'SlotEngine', '', '', '', '', '', '');
  SlotWeightKey: array[0..SLOT_KINDS - 1] of AnsiString =
    ('Hull.SlotFuel', 'Hull.SlotEngine', 'Hull.SlotRadar', 'Hull.SlotScanner',
     'Hull.SlotRepair', 'Hull.SlotHook', 'Hull.SlotDefense', 'Hull.SlotWeapon');

procedure SlotRow(shopItem, inst: Pointer; idx: LongInt);
var lbl: Pointer; txt: WideString;
begin
  if SlotBon[idx] >= 0 then
  begin
    lbl := LangGetStr('ShopCompare.Bon.' + GeIntToWS(SlotBon[idx]));
    if lbl = nil then Exit;
    txt := WideString(PWideChar(lbl));
  end
  else txt := LangText('ShopCompare.Lbl.' + WideString(SlotKey[idx]), WideString(SlotKey[idx]));
  AddRow(txt, TFnSlotCount(Pointer(gSlotCount))(shopItem, Byte(SlotKindIdx[idx])),
              TFnSlotCount(Pointer(gSlotCount))(inst, Byte(SlotKindIdx[idx])), True, False,
              WideString(SlotWeightKey[idx]));
end;

{ the "Comparison" block: shop item minus installed, plus the RELATIVE verdict:
    quality  Q = geometric mean of shop/installed over the characteristic rows
                (equipment size inverted, hull capacity not inverted),
    price    C = shop cost / installed cost,
    value    V = Q / C   (2x better for +10 % price is clearly "worth it", +5 % for +50 % is not). }
function BuildDeltas(shopItem, inst: Pointer): WideString;
var i, sk, k, a, b, cs, ci: LongInt; lbl: Pointer; vt, vtag: WideString; q, c, v: Double;
begin
  Result := '';
  gRows := ''; CompareQualityClear(gQuality);
  sk := SlotKind(PByte(PtrUInt(shopItem) + OFF_ITEMTYPE)^);
  if sk = T_HULL then
  begin
    { Hull capacity is Weight; damage is shown separately by CondPct/repair.
      Bonus 0 is armour (aConst), never additional hull points. }
    AddRow(LangText('ShopCompare.Lbl.Armor', 'Armor'),
           PShortInt(PtrUInt(shopItem) + OFF_ARMOR)^ + BonusOf(shopItem, BON_ARMOR),
           PShortInt(PtrUInt(inst) + OFF_ARMOR)^ + BonusOf(inst, BON_ARMOR), True, False, 'Hull.Armor');
    { Weapon and artefact slots default to 100; the other slots default to 0. }
    for i := 7 downto 0 do
    begin
      if i = 7 then
      begin
        { weapon slots count in the ratio }
        a := TFnSlotCount(Pointer(gSlotCount))(shopItem, 7);
        b := TFnSlotCount(Pointer(gSlotCount))(inst, 7);
        lbl := LangGetStr('ShopCompare.Bon.18');
        if lbl <> nil then AddRow(WideString(PWideChar(lbl)), a, b, True, True, 'Hull.SlotWeapon');
      end
      else SlotRow(shopItem, inst, i);
    end;
    a := TFnSlotCount(Pointer(gSlotCount))(shopItem, 8);
    b := TFnSlotCount(Pointer(gSlotCount))(inst, 8);
    lbl := LangGetStr('ShopCompare.Bon.19');
    if lbl <> nil then AddRow(WideString(PWideChar(lbl)), a, b, True, True, 'Hull.SlotArtefact');
    a := TFnSlotCount(Pointer(gSlotCount))(shopItem, 9);
    b := TFnSlotCount(Pointer(gSlotCount))(inst, 9);
    lbl := LangGetStr('ShopCompare.Bon.20');
    if lbl <> nil then AddRow(WideString(PWideChar(lbl)), a, b, True, False, 'Hull.SlotAfterburner');
  end
  else
  begin
    for i := 0 to FLD_COUNT - 1 do
    begin
      if Flds[i].kind <> sk then Continue;
      a := ReadFld(shopItem, Flds[i]);
      b := ReadFld(inst, Flds[i]);
      AddRow(LangText('ShopCompare.Lbl.' + WideString(Flds[i].key), WideString(Flds[i].key)),
             a, b, True, True, WideString(FldWeightKeys[i]));
    end;
    if sk = T_WEAPON1 then      { max damage as its own row }
      AddRow(LangText('ShopCompare.Lbl.MaxDamage', 'MaxDamage'),
             PLongInt(PtrUInt(shopItem) + $6C)^, PLongInt(PtrUInt(inst) + $6C)^, True, True, 'Weapon.MaxDamage');
  end;
  if sk = T_HULL then
    AddRow(LangText('ShopCompare.Lbl.Size', 'Size'),
           PLongInt(PtrUInt(shopItem) + OFF_WEIGHT)^, PLongInt(PtrUInt(inst) + OFF_WEIGHT)^,
           True, True, 'Hull.Capacity')
  else
  begin
    CompareQualityAdd(gQuality, PLongInt(PtrUInt(shopItem) + OFF_WEIGHT)^,
      PLongInt(PtrUInt(inst) + OFF_WEIGHT)^, False, WeightOf('EquipmentSize', 25));
    AddRow(LangText('ShopCompare.Lbl.Size', 'Size'),
           PLongInt(PtrUInt(shopItem) + OFF_WEIGHT)^, PLongInt(PtrUInt(inst) + OFF_WEIGHT)^, False, False);
  end;
  { Other bonuses default to display-only; Weight.Bonus.<n> can include them. }
  for k := 0 to BON_LAST do
  begin
    if (k = BON_AKRIN_EFF) or (k = BON_AKRIN_PEN) or (k = BON_AIVALUE) or Folded(sk, k) then Continue;
    if (sk = T_HULL) and (k >= 13) and (k <= 20) then Continue;     { slot bonuses: shown as slot counts }
    lbl := LangGetStr('ShopCompare.Bon.' + GeIntToWS(k));
    if lbl = nil then Continue;
    AddRow(WideString(PWideChar(lbl)), BonusOf(shopItem, k), BonusOf(inst, k), k <> BON_MASS, False,
           'Bonus.' + GeIntToWS(k));
  end;
  if (CondPct(shopItem) >= 0) and (CondPct(inst) >= 0) then
    AddRow(LangText('ShopCompare.Lbl.Condition', 'Condition'), CondPct(shopItem), CondPct(inst), True, False, 'Condition');
  { cost = price + the repair needed now; the ratio below uses it, so a worn item is not "cheaper" for free }
  cs := TotalCost(shopItem); ci := TotalCost(inst);
  if (RepairOf(shopItem) > 0) or (RepairOf(inst) > 0) then
  begin
    AddRow(LangText('ShopCompare.Lbl.Price', 'Price'), CostOf(shopItem), CostOf(inst), False, False);
    AddRow(LangText('ShopCompare.Lbl.RepairNow', 'Repair'), RepairOf(shopItem), RepairOf(inst), False, False);
  end;
  AddRow(LangText('ShopCompare.Lbl.Cost', 'Cost'), cs, ci, False, False);
  if gRows = '' then Exit;
  if gThird = nil then
    Result := CRLF + CRLF + TAG_HIGHLIGHT + LangText('ShopCompare.Delta', 'Comparison:') + TAG_END + gRows + CRLF
  else
    Result := CRLF + CRLF + Copy(gRows, 3, MaxInt) + CRLF;
  if (ci > 0) and (cs > 0) then
  begin
    q := CompareQualityResult(gQuality);
    c := cs / ci;
    v := CompareValue(q, c, WeightOf('Cost', 100));
    Result := Result + CRLF + LangText('ShopCompare.Quality', 'Characteristics') + ': ' + RatioTag(q, True)
              + Ratio(q) + TAG_END;
    Result := Result + CRLF + LangText('ShopCompare.PriceRatio', 'Cost') + ': ' + RatioTag(c, False)
              + Ratio(c) + TAG_END;
    if v >= 1.1 then begin vtag := TAG_GOOD; vt := LangText('ShopCompare.ValueGood', 'worth it'); end
    else if v <= 0.91 then begin vtag := TAG_BAD; vt := LangText('ShopCompare.ValueBad', 'not worth it'); end
    else begin vtag := TAG_HIGHLIGHT; vt := LangText('ShopCompare.ValueEven', 'about equal'); end;
    Result := Result + CRLF + TAG_HIGHLIGHT + LangText('ShopCompare.Value', 'Value for money') + ':' + TAG_END + ' '
              + vtag + Ratio(v) + ' - ' + vt + TAG_END;
  end;
end;

{ TfShip2.LayoutItemInfo(Self=EAX ship screen, Window=EDX, NameLabel=ECX, [stack] TextLabel, True, True, MinWidth) }
procedure CallLayout(ship2, wnd, nm, txt: Pointer; minW: LongInt); stdcall; assembler;
asm
  push txt
  push 1
  push 1
  push minW
  mov  ecx, nm
  mov  edx, wnd
  mov  eax, ship2
  call dword ptr [gLayoutFn]
end;

{ ---- name swap: draw the installed item with the vanilla code ---------------------------------- }

function FindObj(root: Pointer; const nm: WideString): Pointer;
begin
  Result := TFnFindObj(Pointer(gFindObj))(root, Pointer(nm), 0);
end;

procedure SetActive(obj: Pointer; on_: Boolean);
begin
  if obj = nil then Exit;
  if on_ then TFnSetActive(VCall(obj, VMT_SETACTIVE))(obj, 1)
  else TFnSetActive(VCall(obj, VMT_SETACTIVE))(obj, 0);
end;

procedure SetPos(obj: Pointer; x, y: LongInt);
var p: TPt;
begin
  p.x := x; p.y := y;
  TFnSetPos(VCall(obj, VMT_SETPOSITION))(obj, @p);
end;

function CtlName(obj: Pointer): PWideChar;
begin
  Result := PWideChar(PPointer(PtrUInt(obj) + GI_CONTROLNAME)^);
end;

{ clone object -> original object of the same name without the `Cmp` prefix, searched in the original window }
procedure CollectPairs(clone, origRoot: Pointer);
var nm: PWideChar; o, ch: Pointer; ws: WideString;
begin
  if clone = nil then Exit;
  nm := CtlName(clone);
  if (nm <> nil) and (nm[0] = 'C') and (nm[1] = 'm') and (nm[2] = 'p') and (nm[3] <> #0) then
  begin
    ws := WideString(PWideChar(@nm[3]));
    o := FindObj(origRoot, ws);
    if (o <> nil) and (o <> clone) and (gPairN < MAX_PAIRS) then
    begin
      gPairO[gPairN] := o; gPairC[gPairN] := clone; Inc(gPairN);
    end;
  end;
  ch := PPointer(PtrUInt(clone) + GI_FIRSTCHILD)^;
  while ch <> nil do
  begin
    CollectPairs(ch, origRoot);
    ch := PPointer(PtrUInt(ch) + GI_NEXTSIB)^;
  end;
end;

{ find the two clone windows and the original/clone pairs of this form; False = the mod's clone is absent }
function PreparePairs(form: Pointer): Boolean;
var root: Pointer;
begin
  Result := False;
  root := PPointer(PtrUInt(form) + ML_OFF_ROOT)^;
  if root = nil then Exit;
  gCloneP := FindObj(root, 'CmpPII');
  gCloneH := FindObj(root, 'CmpInfoHull');
  gOrigP := PPointer(PtrUInt(form) + FORM_OFF_INFOWND)^;
  gOrigH := FindObj(root, 'InfoHull');
  gThird := FindObj(root, 'ShopCmp3');
  gThirdName := FindObj(root, 'ShopCmp3Name');
  gThirdText := FindObj(root, 'ShopCmp3Text');
  if (gThirdName = nil) or (gThirdText = nil) or (gShipScreenCell = 0) or (gLayoutFn = 0) then gThird := nil;
  if (gCloneP = nil) or (gCloneH = nil) or (gOrigP = nil) or (gOrigH = nil) then Exit;
  gPairN := 0;
  CollectPairs(gCloneP, gOrigP);
  CollectPairs(gCloneH, gOrigH);
  gForm := form;
  Result := gPairN > 0;
end;

procedure SwapNames;
var i: LongInt; t: Pointer; po, pc: PPointer;
begin
  for i := 0 to gPairN - 1 do
  begin
    po := PPointer(PtrUInt(gPairO[i]) + GI_CONTROLNAME);
    pc := PPointer(PtrUInt(gPairC[i]) + GI_CONTROLNAME);
    t := po^; po^ := pc^; pc^ := t;
  end;
end;

{ hide both clone windows of THIS form (looked up fresh: a form is re-created, old pointers may dangle) }
procedure HideClones(form: Pointer);
var root: Pointer;
begin
  root := PPointer(PtrUInt(form) + ML_OFF_ROOT)^;
  if root = nil then Exit;
  SetActive(FindObj(root, 'CmpPII'), False);
  SetActive(FindObj(root, 'CmpInfoHull'), False);
  SetActive(FindObj(root, 'ShopCmp3'), False);
end;

{ put the finished clone next to the shop's own card, hide the other clone }
procedure PlaceClone(isHull: Boolean);
var shop, clone, other, panel, ship2: Pointer; x1, y1, w1, w2, w3, pw, x2, x3: LongInt; txt: WideString;
begin
  if isHull then begin shop := gOrigH; clone := gCloneH; other := gCloneP; end
  else begin shop := gOrigP; clone := gCloneP; other := gCloneH; end;
  SetActive(other, False);
  x1 := PLongInt(PtrUInt(shop) + GI_POS_X)^;
  y1 := PLongInt(PtrUInt(shop) + GI_POS_X + 4)^;
  w1 := PLongInt(PtrUInt(shop) + GI_SIZE_X)^;
  w2 := PLongInt(PtrUInt(clone) + GI_SIZE_X)^;
  panel := PPointer(PtrUInt(shop) + GI_PARENT)^;
  pw := 1024;
  if panel <> nil then pw := PLongInt(PtrUInt(panel) + GI_SIZE_X)^;
  x2 := x1 + w1 + CARD_GAP;
  if (x2 + w2 > pw) and (x1 - CARD_GAP - w2 >= 0) then x2 := x1 - CARD_GAP - w2;
  SetPos(clone, x2, y1);
  SetActive(clone, True);
  { the third window: the Comparison block, on the far side of the second card }
  if gThird = nil then Exit;
  txt := gCmpText;
  if Copy(txt, 1, 4) = CRLF + CRLF then Delete(txt, 1, 4);
  if txt = '' then begin SetActive(gThird, False); Exit; end;
  ship2 := PPointer(gShipScreenCell)^;
  if ship2 = nil then begin SetActive(gThird, False); Exit; end;
  TFnSetText(gOrigSetText)(gThirdName, Pointer(WideString(TAG_HIGHLIGHT + LangText('ShopCompare.Delta', 'Comparison') + TAG_END)));
  TFnSetText(gOrigSetText)(gThirdText, Pointer(txt));
  SetActive(gThird, True);
  CallLayout(ship2, gThird, gThirdName, gThirdText, 0);
  w3 := PLongInt(PtrUInt(gThird) + GI_SIZE_X)^;
  if x2 > x1 then
  begin
    x3 := x2 + w2 + CARD_GAP;
    if x3 + w3 > pw then x3 := x1 - CARD_GAP - w3;
  end
  else
  begin
    x3 := x2 - CARD_GAP - w3;
    if x3 < 0 then x3 := x1 + w1 + CARD_GAP;
  end;
  if x3 < 0 then x3 := 0;
  SetPos(gThird, x3, y1);
end;

{ ---- the hooks ------------------------------------------------------------------------------- }

function Decorate(text: Pointer): WideString;
var ws, cl: WideString;
begin
  if text <> nil then ws := WideString(PWideChar(text)) else ws := '';
  cl := '';
  if gRender <> nil then cl := CondLine(gRender);
  if cl <> '' then cl := cl + CRLF + CRLF;
  if gMode = 1 then
    Result := TAG_HIGHLIGHT + LangText('ShopCompare.Header', 'Installed:') + TAG_END + CRLF + cl + ws
  else if (gItem <> nil) and (gInst <> nil) then
  begin
    gCmpText := BuildDeltas(gItem, gInst);
    if gThird <> nil then Result := cl + ws else Result := cl + ws + gCmpText;
  end
  else
    Result := cl + ws;
end;

{ replaces the call `TLabelGI.SetText(InfoText, text)` inside RefreshItemInfo: EAX = label, EDX = BSTR }
procedure HkSetInfoText(lbl, text: Pointer); register;
var ws: WideString;
begin
  if gRender <> nil then
  begin
    ws := Decorate(text);
    TFnSetText(gOrigSetText)(lbl, Pointer(ws));
  end
  else TFnSetText(gOrigSetText)(lbl, text);
end;

{ the text of the hull card: stdcall helper of the asm stub below }
function HullTextFix(hull, text: Pointer): Pointer; stdcall;
begin
  Result := text;
  if gRender <> nil then
  begin
    gHullTxtIdx := 1 - gHullTxtIdx;
    gHullTxt[gHullTxtIdx] := Decorate(text);
    Result := Pointer(gHullTxt[gHullTxtIdx]);
  end;
end;

{ call-site target for `RefreshHullInfo(Self=EAX, Target=EDX, Hull=ECX, [stack] Text, SuppressImage)`:
  swaps the Text argument ([esp+8] at entry; callee pops 8 bytes), then continues into the original }
procedure HkHullCall; assembler; nostackframe;
asm
  push eax
  push ecx
  push edx
  push dword ptr [esp+20]     { Text }
  push ecx                    { Hull }
  call HullTextFix
  mov  [esp+20], eax
  pop  edx
  pop  ecx
  pop  eax
  jmp  dword ptr [gOrigHull]
end;

{ TfEquipmentShop.RefreshItemInfo(Self = EAX, Item = EDX; nil Item = hide the card) }
procedure HkRefresh(Self, Item: Pointer); register;
var inst: Pointer; saved: Pointer; ok: Boolean;
begin
  gItem := nil; gInst := nil; gMode := 0; gRender := nil;
  inst := nil; ok := False;
  if (Item <> nil) and Enabled then
  begin
    inst := FindInstalled(PlayerShip, Item);
    if inst <> nil then ok := PreparePairs(Self);
  end;
  if ok then
  begin
    { 1. the installed item, drawn by the vanilla code into the clone windows }
    saved := PPointer(PtrUInt(Self) + FORM_OFF_INFOWND)^;
    SwapNames;
    PPointer(PtrUInt(Self) + FORM_OFF_INFOWND)^ := gCloneP;
    gMode := 1; gRender := inst;
    try
      TFnRefresh(gOrigRefresh)(Self, inst);
    finally
      gMode := 0; gRender := nil;
      PPointer(PtrUInt(Self) + FORM_OFF_INFOWND)^ := saved;
      SwapNames;
    end;
  end;
  { 2. the shop item: vanilla card + the Comparison block }
  gItem := Item; gInst := inst; gCmpText := '';
  if Enabled then gRender := Item;
  try
    TFnRefresh(gOrigRefresh)(Self, Item);
  finally
    gItem := nil; gInst := nil; gRender := nil;
  end;
  if ok then PlaceClone(PByte(PtrUInt(Item) + OFF_ITEMTYPE)^ = T_HULL)
  else if Enabled then HideClones(Self);
end;

function UiShopCompare_Install: Boolean;
var r1, r2, r3: LongInt;
begin
  Result := False;
  if not GeSymsOk(['TfEquipmentShop.RefreshItemInfo', 'TfEquipmentShop.RefreshHullInfo',
                   'SHOPCMP_SETTEXT_CALL', 'SHOPCMP_HULL_CALL', 'TLabelGI.SetText',
                   'F_Player', 'TObjectGI.FindByNameRecursive', 'TItem.GetConditionAdjustedCost',
                   'TEquipment.GetStatBonus', 'THull.GetSlotCount', 'TEquipment.CalculateRepairCost', 'TfShip2.LayoutItemInfo', 'G_SHIPSCREEN']) then
  begin GeLog('ShopCompare: symbols missing -> vanilla shop card'); Exit; end;
  gPlayer := GeSym('F_Player');
  gFindObj := GeSym('TObjectGI.FindByNameRecursive');
  gCost := GeSym('TItem.GetConditionAdjustedCost');
  gBonus := GeSym('TEquipment.GetStatBonus');
  gSlotCount := GeSym('THull.GetSlotCount');
  gRepair := GeSym('TEquipment.CalculateRepairCost');
  gLayoutFn := GeSym('TfShip2.LayoutItemInfo');
  gShipScreenCell := GeSym('G_SHIPSCREEN');
  gOrigSetText := Pointer(GeSym('TLabelGI.SetText'));
  gOrigHull := Pointer(GeSym('TfEquipmentShop.RefreshHullInfo'));
  r1 := SolHookEntryAuto(Api, 'ShopCompare.RefreshItemInfo', GE_OWNER, GeSym('TfEquipmentShop.RefreshItemInfo'),
                         '', @HkRefresh, @gOrigRefresh);
  r2 := SolHookCallSite(Api, 'ShopCompare.InfoTextSet', GE_OWNER, GeSym('SHOPCMP_SETTEXT_CALL'),
                        GeSym('TLabelGI.SetText'), @HkSetInfoText, @gOrigSetText);
  r3 := SolHookCallSite(Api, 'ShopCompare.HullInfoCall', GE_OWNER, GeSym('SHOPCMP_HULL_CALL'),
                        GeSym('TfEquipmentShop.RefreshHullInfo'), @HkHullCall, @gOrigHull);
  Result := (r1 = GH_OK) and (r2 = GH_OK) and (r3 = GH_OK);
end;

end.
