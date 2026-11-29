unit economy;
(* ============================================================================
  economy -- the planet economies from Lang: the factors of the goods, the invention speed, the equipment shop, the economic events, the map icon,
  the share of the generated planets, up to FIVE NEW economies (slots 3..7) beside the three of the engine (0 agricultural, 1 mixed, 2 industrial).

  What the engine reads where (build 2026-10-06, facts.src Eco-facts):
    * goods factors     TPlanet.UpdateMarketState: movzx eax,[edi+6Ch] ; mov eax,[esi+eax*4+20h]   -- a gate (SITE_ECOFACTOR) answers for the new slots
    * names, invention  PlanetEconomyInfo (0x10 bytes per economy) through the cell G_EconomyInfoCell: the cell is re-aimed at OUR table of eight
                        (SolHookDataPtr); the readers (info panels, shop, talk, save, load, research) work unchanged
    * save              the byte is saved raw; the text block names the economy and its loader loop is widened (SITE_ECOLOADLOOP)
    * dialog rules      the four masks CurPlanetEconomy / ToPlanetEconomy / LastPlanetEconomy / ToPlanetEconomy are one byte, `bt` with 0..7: a bit per slot,
                        only the parsers learn the tags (the call sites of Pos(Industrial), SITE_ECORULE_1..4)
    * generation        TStar_GeneratePlanets draws the economy of a new planet; a hook after it may draw by Lang shares (SITE_ECOGEN)
    * events, shop      TryTriggerEconomicEvent and CalcShopCapacity branch on the byte: wrapped, the planet shows another economy for the call
    * icons             the map / star info draw an icon for economy 0 and 2 only: six reads are mapped (SITE_ECOICON_1..6)
    * script            SE_PlanetEco writes any number: guarded (SITE_ECOSCRIPT)
  The pure rules and the Lang keys: common\economy_logic. This unit installs the hooks, writes the engine tables after every Lang reload (lang_reload).
  Nothing changes without  Economy.Enable=1  /  PirateEconomy.Enable=1.  A save with a planet of a new economy cannot be loaded without this mod.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}
{$ASMMODE INTEL}

interface

function Economy_Install: Boolean;

{ the new-game economy sliders (unit eco_sliders): the slider k = the economy k (0 agricultural, 1 mixed, 2 industrial, 3..7 the new ones of the Lang block) }
{ the planet whose TryTriggerEconomicEvent is running now (nil outside the call): the news text lookup (unit news_filter) picks the regime variant of its text }
function Economy_EventPlanet: Pointer;
function Economy_SliderOn(k: LongInt): Boolean;
function Economy_SliderGet(k: LongInt): LongInt;
procedure Economy_SliderCommit(const pos: array of LongInt);

{$IFDEF GE_TESTHOOKS}
{ test builds only: drives the installed entity on the memory copy of the game image with a fake Lang. 0 = all checks passed, else the number of the first failed check. }
function Economy_SelfTest: LongInt;
{$ENDIF}

implementation

uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, lang_reload, economy_logic, market_logic;

const
  KEY_ENABLE   = 'Economy.Enable';
  KEY_PIRATE   = 'PirateEconomy.Enable';
  KEY_MARKET   = 'SolPlanets.Market.Enable';
  GOODS_STRIDE = $30;      { TGoodsInfo }
  OFS_FACTOR   = $20;      { EconomyFactors: array[3] of Single }
  OFS_PIRATE   = $2C;      { PirateEconomyFactor: Single }
  ECON_STRIDE  = $10;      { TEconomyInfo (aConst.pas): InternalName, DisplayName, ShortDisplayName, InventionProgressScale }
  OFS_NAME     = $00;
  OFS_DISP     = $04;
  OFS_SHORT    = $08;
  OFS_INVENT   = $0C;
  PLANET_ECON  = $6C;      { TPlanet.Economy }
  PLANET_RACE  = $76;      { TPlanet.RaceId }
  PLANET_SEED  = $0C;      { TPlanet.RandomState }
  UNUSED_NAME  = '~unused~';
  MIX_CFG      = 'economy_custom.cfg';

type
  TFnSelf = procedure(Self: Pointer); register;
  TFnShop = function(Self: Pointer): LongInt; register;

var
  gLog: PLogChannel = nil;
  gGoodsCell: PtrUInt = 0;
  gInfoCell: PtrUInt = 0;
  gStatic: PByte = nil;                       { the engine's static economy table (never written) }
  gInstalled: Boolean = False;
  gExtrasOk: Boolean = False;                 { the table is ours and the factor gate stands: new economies may be declared }
  gTab: TEcTable;                             { the configuration the hooks read }
  gGen: TEcGen;
  gMul: TEcMul;                               { the setting of the player (the new-game panel): percent of the Lang share of every economy }
  gMulLoaded: Boolean = False;
  gRollOn: Boolean = False;
  gMarketOn: Boolean = False;
  gMarketHooksOk: Boolean = False;
  gMarket: TMarketConfig;
  gActiveMask: LongWord = 7;                  { bit e = the economy e exists }
  gIconMap: array[0..255] of Byte;
  gEco: array[0..EC_SLOTS * ECON_STRIDE - 1] of Byte;     { OUR economy info table }
  gTags: array[0..EC_SLOTS - 1] of WideString;
  gDisp: array[0..EC_SLOTS - 1] of WideString;
  gShort: array[0..EC_SLOTS - 1] of WideString;
  gOrigFactor: Pointer = nil;
  gOrigMarketShortage: Pointer = nil;
  gOrigMarketStock: Pointer = nil;
  gFactorCont: PtrUInt = 0;
  gOrigGen: Pointer = nil;
  gOrigPos: Pointer = nil;
  gOrigEvents: Pointer = nil;
  gEventPlanet: Pointer = nil;      { the planet of the running TryTriggerEconomicEvent }
  gOrigShop: Pointer = nil;
  gOrigScript: Pointer = nil;
  gIcCont1, gIcCont2, gIcCont3, gIcCont4, gIcCont5, gIcCont6: PtrUInt;
  gIcOrig1, gIcOrig2, gIcOrig3, gIcOrig4, gIcOrig5, gIcOrig6: Pointer;
  gTagAnsi: array[0..EC_SLOTS - 1] of AnsiString;
  {$IFDEF GE_TESTHOOKS}
  gTestOn: Boolean = False;
  gTestLang: array of WideString;
  {$ENDIF}

function Rd(const path: WideString; out value: WideString): Boolean;
var p: Pointer;
    {$IFDEF GE_TESTHOOKS}i, k: LongInt;{$ENDIF}
begin
  {$IFDEF GE_TESTHOOKS}
  if gTestOn then
  begin
    Result := False; value := '';
    for i := 0 to High(gTestLang) do
    begin
      k := Pos('=', gTestLang[i]);
      if Copy(gTestLang[i], 1, k - 1) = path then begin value := Copy(gTestLang[i], k + 1, Length(gTestLang[i])); Exit(True); end;
    end;
    Exit;
  end;
  {$ENDIF}
  p := LangGetStr(path);
  Result := p <> nil;
  if Result then value := WideString(PWideChar(p)) else value := '';
end;

function Enabled(const key: WideString): Boolean;
var dummy: WideString;
begin
  {$IFDEF GE_TESTHOOKS}
  if gTestOn then begin Result := Rd(key, dummy) and (dummy = '1'); Exit; end;
  {$ENDIF}
  Result := LangGetInt(key, 0) <> 0;
end;

{ ---- the engine's goods table ---------------------------------------------------------------------------------- }

function GoodsTable: PByte;
begin
  Result := nil;
  if gGoodsCell <> 0 then Result := PByte(PPointer(gGoodsCell)^);
end;

procedure ReadGoods(var t: TEcTable);
var g, e: LongInt; b: PByte;
begin
  b := GoodsTable;
  for g := 0 to EC_GOODS - 1 do
  begin
    for e := 0 to EC_VANILLA - 1 do t.Factor[g, e] := PSingle(b + g * GOODS_STRIDE + OFS_FACTOR + e * 4)^;
    t.Pirate[g] := PSingle(b + g * GOODS_STRIDE + OFS_PIRATE)^;
  end;
  for e := 0 to EC_VANILLA - 1 do t.Invention[e] := PSingle(gStatic + e * ECON_STRIDE + OFS_INVENT)^;
end;

procedure WriteGoods(const t: TEcTable);
var g, e: LongInt; b: PByte;
begin
  b := GoodsTable;
  for g := 0 to EC_GOODS - 1 do
  begin
    for e := 0 to EC_VANILLA - 1 do PSingle(b + g * GOODS_STRIDE + OFS_FACTOR + e * 4)^ := t.Factor[g, e];
    PSingle(b + g * GOODS_STRIDE + OFS_PIRATE)^ := t.Pirate[g];
  end;
end;

{ ---- OUR economy info table ---------------------------------------------------------------------------------- }

procedure PutString(slot: LongInt; ofs: LongInt; const s: WideString; var holder: WideString);
begin
  holder := s;                                  { a WideString IS a BSTR: the engine reads it as its own }
  PPointer(@gEco[slot * ECON_STRIDE + ofs])^ := Pointer(holder);
end;

{ the engine's three entries as they are NOW (its init has just named them), then the declared ones }
procedure BuildInfoTable(const t: TEcTable);
var e: LongInt; nm, sn: WideString;
begin
  Move(gStatic^, gEco[0], EC_VANILLA * ECON_STRIDE);
  for e := 0 to EC_VANILLA - 1 do PSingle(@gEco[e * ECON_STRIDE + OFS_INVENT])^ := t.Invention[e];
  for e := EC_VANILLA to EC_SLOTS - 1 do
  begin
    FillChar(gEco[e * ECON_STRIDE], ECON_STRIDE, 0);
    if t.Active[e] then
    begin
      PutString(e, OFS_NAME, t.Tag[e], gTags[e]);
      nm := ''; sn := '';
      Rd('Economy.Name.' + IntToStr(e), nm);            { the names stay where Lang keeps all names }
      Rd('Economy.ShortName.' + IntToStr(e), sn);
      if nm = '' then nm := t.Tag[e];
      if sn = '' then sn := nm;
      PutString(e, OFS_DISP, nm, gDisp[e]);
      PutString(e, OFS_SHORT, sn, gShort[e]);
      PSingle(@gEco[e * ECON_STRIDE + OFS_INVENT])^ := t.Invention[e];
    end
    else
    begin
      PutString(e, OFS_NAME, UNUSED_NAME, gTags[e]);    { the text loader walks all the names: an undeclared slot must match nothing }
      PSingle(@gEco[e * ECON_STRIDE + OFS_INVENT])^ := 1.0;
    end;
  end;
end;

{ ---- the configuration after every Lang reload ---------------------------------------------------------------- }

procedure Apply;
var
  t: TEcTable;
  n, m, d, e: LongInt;
  problems, more, dummy, marketProblem: WideString;
  marketCfg: TMarketConfig;
  eco, pir, marketRequested, marketValid: Boolean;
begin
  try
    EcVanilla(t);
    problems := ''; n := 0; m := 0; d := 0;
    eco := Enabled(KEY_ENABLE);
    pir := Enabled(KEY_PIRATE);
    gMarketOn := False;
    marketRequested := eco and Enabled(KEY_MARKET);
    MarketDefaults(marketCfg);
    marketValid := True;
    if marketRequested then
      marketValid := MarketLoadConfig(@Rd, marketCfg, marketProblem);
    gMarket := marketCfg;
    gMarketOn := marketRequested and marketValid and gMarketHooksOk;
    if marketRequested and (not marketValid) then
      LogProblem(gLog, 'Lang: ' + UTF8Encode(marketProblem) + ' -> vanilla market update');
    FillChar(gGen, SizeOf(gGen), 0);
    if eco then
    begin
      if gExtrasOk then d := EcApplyTypes(t, @Rd, more)
      else
      begin
        more := '';
        if Rd('Economy.Type.3.Tag', dummy) or Rd('Economy.Type.4.Tag', dummy) or Rd('Economy.Type.5.Tag', dummy) or Rd('Economy.Type.6.Tag', dummy) or
           Rd('Economy.Type.7.Tag', dummy) then more := 'the new economies need the table and the factor gate of this build -> not declared';
      end;
      if more <> '' then begin if problems <> '' then problems := problems + #10; problems := problems + more; end;
      n := EcApplyFactors(t, @Rd, more);
      if more <> '' then begin if problems <> '' then problems := problems + #10; problems := problems + more; end;
      if gExtrasOk then
      begin
        EcApplyRoll(gGen, t, @Rd, more);
        if more <> '' then begin if problems <> '' then problems := problems + #10; problems := problems + more; end;
      end;
    end;
    if pir then
    begin
      m := EcApplyPirate(t, @Rd, more);
      if more <> '' then begin if problems <> '' then problems := problems + #10; problems := problems + more; end;
    end;
    WriteGoods(t);                                      { disabled: this puts the engine's numbers back }
    BuildInfoTable(t);
    gTab := t;
    gRollOn := False;
    for e := 0 to EC_RACES - 1 do if gGen.Has[e] then gRollOn := True;
    gActiveMask := 0;
    for e := 0 to EC_SLOTS - 1 do
      if t.Active[e] then gActiveMask := gActiveMask or (1 shl e);
    for e := 0 to 255 do gIconMap[e] := Byte(e);
    for e := 0 to EC_SLOTS - 1 do gIconMap[e] := Byte(t.Icon[e]);
    for e := 0 to EC_SLOTS - 1 do
      if t.Active[e] and (e >= EC_VANILLA) then gTagAnsi[e] := AnsiString(UTF8Encode(t.Tag[e])) else gTagAnsi[e] := '';
    if problems <> '' then LogProblem(gLog, 'Lang: ' + StringReplace(UTF8Encode(problems), #10, ' | ', [rfReplaceAll]));
    if eco or pir then
      LogAt(gLog, LV_INFO, 'economies written: ' + IntToStr(n) + ' number(s), ' + IntToStr(d) + ' new economy(ies), ' + IntToStr(m) +
        ' pirate number(s)' + ' (roll ' + BoolToStr(gRollOn, 'on', 'off') + ')');
  except
    LogProblem(gLog, 'exception while writing the economies -> the engine numbers');
    try
      EcVanilla(t);
      WriteGoods(t);
      BuildInfoTable(t);
      gTab := t;
      gActiveMask := 7;
      gRollOn := False;
      gMarketOn := False;
    except
    end;
  end;
end;

{ ---- the hooks ---------------------------------------------------------------------------------------------- }

{ the factor of the goods for an economy the engine's table has no column for. Called with the engine's row (ESI) and the planet (EDI). }
function FactorCb(row, planet: PtrUInt): LongWord; cdecl;
var tbl: PtrUInt; g, e: LongInt; s: Single;
begin
  s := 1.0;
  try
    tbl := PtrUInt(GoodsTable);
    e := PByte(planet + PLANET_ECON)^;
    g := -1;
    if (tbl <> 0) and (row >= tbl) then g := LongInt((row - tbl) div GOODS_STRIDE);
    if (g >= 0) and (g < EC_GOODS) and (e < EC_SLOTS) and gTab.Active[e] then s := gTab.Factor[g, e];
  except
    s := 1.0;
  end;
  Result := PLongWord(@s)^;
end;

{ `movzx eax,[edi+6Ch] ; mov eax,[esi+eax*4+20h]` -- an economy above 2 takes its factor from OUR table, the rest is the engine's own }
procedure FactorStub; assembler; nostackframe;
asm
  pushfd
  cmp  byte ptr [edi+06Ch], 2
  jbe  @van
  push ecx
  push edx
  push edi
  push esi
  call FactorCb
  add  esp, 8
  pop  edx
  pop  ecx
  popfd
  jmp  dword ptr [gFactorCont]
@van:
  popfd
  jmp  dword ptr [gOrigFactor]
end;

{ BUILD-SPECIFIC FACT (2026-10-26 and 2026-10-06): the shortage branch has
  ST0=the vanilla divisor, [ESP]=the target price before division, ESI=the
  GoodsMarket row. The displaced instructions divide [ESP] by ST0 and store
  the result. Their bytes are checked by the site hook. }
function MarketShortageCb(vanillaDivisor: Double; basePrice: Single;
  averagePrice: LongInt): Double; cdecl;
begin
  Result := MarketShortageDivisor(gMarket, vanillaDivisor, basePrice, averagePrice);
end;

procedure MarketShortageStub; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [gMarketOn], 0
  je @vanilla
  popfd
  mov eax, [esp]
  pushfd
  pushad
  push dword ptr [esi+14h]
  push eax
  sub esp, 8
  fstp qword ptr [esp]
  call MarketShortageCb
  add esp, 16
  popad
  popfd
  jmp dword ptr [gOrigMarketShortage]
@vanilla:
  popfd
  jmp dword ptr [gOrigMarketShortage]
end;

{ BUILD-SPECIFIC FACT (2026-10-26 and 2026-10-06): after the stock-change
  random roll EAX=1..100; [ESP+08h] is the effective economy factor and
  [ESP+10h] is StockStep. Rolls 1..20 subtract StockStep. Only a negative
  step on that path restores stock, so the other 80% and every stock removal
  retain the game's exact values and random stream. }
procedure MarketStockCb(step: PLongInt; factor: Single); cdecl;
begin
  step^ := MarketRestorationStep(gMarket, step^, factor);
end;

procedure MarketStockStub; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [gMarketOn], 0
  je @vanilla
  cmp eax, 20
  ja @vanilla
  popfd
  pushfd
  pushad
  lea eax, [esp+36+10h]
  push dword ptr [esp+36+08h]
  push eax
  call MarketStockCb
  add esp, 8
  popad
  popfd
  jmp dword ptr [gOrigMarketStock]
@vanilla:
  popfd
  jmp dword ptr [gOrigMarketStock]
end;

{ the loop over the economy names of the text loader: `cmp esi,3 ; jnz loop` }
function LoadLoopGate(i, a1, a2: PtrUInt): LongInt; cdecl;
begin
  if not gExtrasOk then Exit(GH_GATE_VANILLA);
  if i < EC_SLOTS then Result := GH_GATE_TAKEN else Result := GH_GATE_FALL;
end;

{ ---- the names in the dialog rules ---- }

function LStrContains(hay: PAnsiChar; const needle: AnsiString): Boolean;
var n, m, i, j: LongInt;
begin
  Result := False;
  if (hay = nil) or (needle = '') then Exit;
  n := PLongInt(hay - 4)^;
  m := Length(needle);
  if (n < m) or (n > 1000000) then Exit;
  for i := 0 to n - m do
  begin
    j := 0;
    while (j < m) and (hay[i + j] = needle[j + 1]) do Inc(j);
    if j = m then Exit(True);
  end;
end;

{ after the engine's Pos('Industrial', text) of a rule parser: the tags of the declared economies set their bits (3..7) of the mask byte at `ofs` of the rule }
procedure EcoRuleCb(rule, hay: PtrUInt; ofs: LongInt); cdecl;
var i: LongInt;
begin
  if (rule < $10000) or (hay < $10000) then Exit;
  try
    for i := EC_VANILLA to EC_SLOTS - 1 do
      if (gTagAnsi[i] <> '') and LStrContains(PAnsiChar(hay), gTagAnsi[i]) then
        PByte(rule + PtrUInt(ofs))^ := PByte(rule + PtrUInt(ofs))^ or Byte(1 shl i);
  except
    LogProblem(gLog, 'exception while reading an economy name of a dialog rule');
  end;
end;

procedure EcoShim14; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $14
  push edx
  push ecx
  call EcoRuleCb
  add  esp, 12
  pop  eax
end;

procedure EcoShim29; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $29
  push edx
  push ecx
  call EcoRuleCb
  add  esp, 12
  pop  eax
end;

procedure EcoShim46; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $46
  push edx
  push ecx
  call EcoRuleCb
  add  esp, 12
  pop  eax
end;

procedure EcoShim5D; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $5D
  push edx
  push ecx
  call EcoRuleCb
  add  esp, 12
  pop  eax
end;

{ ---- generation ---- }

{ the roll 0..100 of a new planet: a hash of its random state (the stream is not advanced, so the rest of the galaxy stays as it would be) }
procedure MixLoad; forward;

function EcoRollOf(seed: LongWord): LongInt;
var h: LongWord;
begin
  h := seed * 2654435761;
  h := h xor (h shr 15);
  h := h * 2246822519;
  h := h xor (h shr 13);
  Result := LongInt(h mod EC_ROLLS);
end;

procedure EcoGenCb(planet: PtrUInt); cdecl;
var pick: LongInt;
begin
  if (not gRollOn) or (planet < $10000) then Exit;
  try
    MixLoad;
    pick := EcPick(gGen, PByte(planet + PLANET_RACE)^, EcoRollOf(PLongWord(planet + PLANET_SEED)^), gMul);
    if (pick >= 0) and (pick < EC_SLOTS) and gTab.Active[pick] then PByte(planet + PLANET_ECON)^ := Byte(pick);
  except
    LogProblem(gLog, 'exception while rolling the economy of a new planet -> the engine''s result');
  end;
end;

procedure EcoGenHook; assembler; nostackframe;
asm
  pushad
  pushfd
  push esi
  call EcoGenCb
  add  esp, 4
  popfd
  popad
  jmp  dword ptr [gOrigGen]
end;

{ ---- economic events and the equipment shop: the planet shows another economy for the call ---- }

function Economy_EventPlanet: Pointer;
begin
  Result := gEventPlanet;
end;

procedure EventsHookBody(Self: Pointer);
var e: Byte;
begin
  e := PByte(PtrUInt(Self) + PLANET_ECON)^;
  if (e < EC_SLOTS) and gTab.Active[e] and (gTab.Events[e] <> e) then
  begin
    PByte(PtrUInt(Self) + PLANET_ECON)^ := Byte(gTab.Events[e]);
    try
      TFnSelf(gOrigEvents)(Self);
    finally
      PByte(PtrUInt(Self) + PLANET_ECON)^ := e;
    end;
  end
  else TFnSelf(gOrigEvents)(Self);
end;

procedure EventsHook(Self: Pointer); register;
var outer: Pointer;
begin
  outer := gEventPlanet;
  gEventPlanet := Self;
  try
    EventsHookBody(Self);
  finally
    gEventPlanet := outer;
  end;
end;

function ShopHook(Self: Pointer): LongInt; register;
var e: Byte; delta, sub, r: LongInt;
begin
  e := PByte(PtrUInt(Self) + PLANET_ECON)^;
  if (e >= EC_SLOTS) or (not gTab.Active[e]) or ((e < EC_VANILLA) and (gTab.Shop[e] = EcEngineShop(e))) then
  begin
    Result := TFnShop(gOrigShop)(Self);
    Exit;
  end;
  delta := gTab.Shop[e];
  { the engine adds -2 / 0 / +2 by the economy and clamps to 10..20: when the wanted change is one of those, the engine does it all }
  if delta = -2 then sub := 0 else if delta = 2 then sub := 2 else sub := 1;
  PByte(PtrUInt(Self) + PLANET_ECON)^ := Byte(sub);
  try
    r := TFnShop(gOrigShop)(Self);
  finally
    PByte(PtrUInt(Self) + PLANET_ECON)^ := e;
  end;
  if (delta <> -2) and (delta <> 0) and (delta <> 2) then
  begin
    r := r + delta;
    if r >= 20 then r := 20;
    if r < 10 then r := 10;
  end;
  Result := r;
end;

{ ---- icons: the economy byte a screen reads is mapped (0 agricultural icon, 1 none, 2 industrial icon); the displaced pair is replayed here ---- }

procedure IconStub1; assembler; nostackframe;
asm
  push ecx
  movzx eax, byte ptr [eax+06Ch]
  lea  ecx, [gIconMap]
  movzx eax, byte ptr [ecx+eax]
  pop  ecx
  test al, al
  jmp  dword ptr [gIcCont1]
end;

procedure IconStub2; assembler; nostackframe;
asm
  push ecx
  movzx eax, byte ptr [eax+06Ch]
  lea  ecx, [gIconMap]
  movzx eax, byte ptr [ecx+eax]
  pop  ecx
  sub  al, 1
  jmp  dword ptr [gIcCont2]
end;

procedure IconStub3; assembler; nostackframe;
asm
  push ecx
  movzx eax, byte ptr [eax+06Ch]
  lea  ecx, [gIconMap]
  movzx eax, byte ptr [ecx+eax]
  pop  ecx
  test al, al
  jmp  dword ptr [gIcCont3]
end;

procedure IconStub4; assembler; nostackframe;
asm
  push ecx
  movzx eax, byte ptr [eax+06Ch]
  lea  ecx, [gIconMap]
  movzx eax, byte ptr [ecx+eax]
  pop  ecx
  sub  al, 1
  jmp  dword ptr [gIcCont4]
end;

procedure IconStub5; assembler; nostackframe;
asm
  push ecx
  movzx eax, byte ptr [eax+010h]
  lea  ecx, [gIconMap]
  movzx eax, byte ptr [ecx+eax]
  pop  ecx
  test al, al
  jmp  dword ptr [gIcCont5]
end;

procedure IconStub6; assembler; nostackframe;
asm
  push ecx
  movzx eax, byte ptr [eax+010h]
  lea  ecx, [gIconMap]
  movzx eax, byte ptr [ecx+eax]
  pop  ecx
  sub  al, 1
  jmp  dword ptr [gIcCont6]
end;

{ ---- the script ---- }

{ SE_PlanetEco reads the script's number with `call ScriptVM_VarGet_Str` and stores it: `mov [ebx+6Ch], al` (AL = the value, EBX = the planet). A number that is
  not an existing economy is refused. The hook is on the CALL, not on the store: the read-only path (`PlanetEco(planet)`, no second argument) jumps to the
  instruction after the store, so a patch over the store would be entered in the middle by every plain read. }
procedure EcoGuard; assembler; nostackframe;
asm
  call dword ptr [gOrigScript]
  pushfd
  push ecx
  movzx ecx, al
  cmp  ecx, 8
  jae  @bad
  bt   dword ptr [gActiveMask], ecx
  jc   @ok
@bad:
  mov  al, byte ptr [ebx+06Ch]
@ok:
  pop  ecx
  popfd
  ret
end;

{ ---- the player's setting (the economy sliders of the "Galaxy" group of the new-game fine settings, unit eco_sliders) ----
  Eight numbers, the percent of the Lang share of every economy (0..200, a step of 20 like the vanilla sliders 0..10), kept in <game root>\economy_custom.cfg like
  galaxy_custom.cfg. A save does not carry them: they are only read when a galaxy is generated (the economy of a planet is saved in the planet). They are the vanilla
  sliders (agricultural / mixed / industrial planets), which the engine computes wrongly (its roll adds the agricultural weight twice, so the mixed slider only changes
  the total) and which do not know the new economies: with a Roll block that has no Fallback the engine's roll is never used, this setting is. }

function MixPath: WideString;
var n: Integer;
begin
  Result := GeGameRoot;
  n := Length(Result);
  if (n > 0) and (Result[n] <> '\') then Result := Result + '\';
  Result := Result + MIX_CFG;
end;

procedure MixLoad;
var h: THandle; buf: array[0..127] of AnsiChar; nr: DWORD; i, k, cur: LongInt; have: Boolean; vals: array[0..EC_SLOTS - 1] of LongInt;
begin
  if gMulLoaded then Exit;
  gMulLoaded := True;
  EcMulDefault(gMul);
  h := CreateFileW(PWideChar(MixPath), GENERIC_READ, FILE_SHARE_READ, nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if h = INVALID_HANDLE_VALUE then Exit;
  FillChar(buf, SizeOf(buf), 0);
  nr := 0;
  ReadFile(h, buf, SizeOf(buf) - 1, nr, nil);
  CloseHandle(h);
  k := 0; cur := 0; have := False;
  for i := 0 to LongInt(nr) do
    if (buf[i] >= '0') and (buf[i] <= '9') then
    begin cur := cur * 10 + (Ord(buf[i]) - Ord('0')); have := True; if cur > 100000 then cur := 100000; end
    else
    begin
      if have and (k < EC_SLOTS) then begin vals[k] := cur; Inc(k); end;
      cur := 0; have := False;
    end;
  if k >= EC_SLOTS then
    for i := 0 to EC_SLOTS - 1 do
      gMul[i] := EcSliderToPct(EcPctToSlider(vals[i]));     { a value of an older file goes to the nearest step of the sliders, 0..200 }
end;

procedure MixSave;
var h: THandle; ws: WideString; buf: array[0..127] of AnsiChar; i, n: Integer; nw: DWORD;
begin
  ws := '';
  for i := 0 to EC_SLOTS - 1 do
  begin
    if i > 0 then ws := ws + ' ';
    ws := ws + GeIntToWS(gMul[i]);
  end;
  n := Length(ws);
  if n > High(buf) then n := High(buf);
  for i := 1 to n do buf[i - 1] := AnsiChar(Ord(ws[i]) and $7F);
  h := CreateFileW(PWideChar(MixPath), GENERIC_WRITE, 0, nil, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  if h <> INVALID_HANDLE_VALUE then
  begin
    WriteFile(h, buf, DWORD(n), nw, nil);
    CloseHandle(h);
  end;
end;

{ the slider of the economy k exists: the block is on and the slot is an engine economy or has a Tag }
function Economy_SliderOn(k: LongInt): Boolean;
var p: Pointer;
begin
  Result := False;
  if (k < 0) or (k >= EC_SLOTS) then Exit;
  if LangGetInt(KEY_ENABLE, 0) = 0 then Exit;
  if k < EC_VANILLA then Exit(True);
  if not gExtrasOk then Exit;
  p := LangGetStr('Economy.Type.' + GeIntToWS(k) + '.Tag');
  Result := (p <> nil) and (PWideChar(p)^ <> #0);
end;

{ the slider position (0..10) of the economy k from the setting; 5 for a slot out of range }
function Economy_SliderGet(k: LongInt): LongInt;
begin
  Result := EC_SLIDER_DEFAULT;
  if (k < 0) or (k >= EC_SLOTS) then Exit;
  MixLoad;
  Result := EcPctToSlider(gMul[k]);
end;

{ the player pressed Apply: the slider positions become the setting and are kept in the file }
procedure Economy_SliderCommit(const pos: array of LongInt);
var k: LongInt;
begin
  MixLoad;
  for k := 0 to High(pos) do
    if (k < EC_SLOTS) and (pos[k] >= 0) then gMul[k] := EcSliderToPct(pos[k]);     { a negative position = the slider is not on the screen: unchanged }
  MixSave;
end;

{ ---- installation ---------------------------------------------------------------------------------------------- }

function InstallHooks: Boolean;
var ok, factor: Boolean;
begin
  Result := True;
  factor := False;
  if GeSymsOk(['SITE_ECOFACTOR']) then
  begin
    gFactorCont := GeSym('SITE_ECOFACTOR') + 8;
    factor := SolHookSiteAuto(Api, 'Economy.Factor', GE_OWNER, GeSym('SITE_ECOFACTOR'), '0F B6 47 6C 8B 44 86 20', @FactorStub, @gOrigFactor) = GH_OK;
  end;
  if not factor then begin LogProblem(gLog, 'the factor gate is not installed -> no new economies'); Result := False; end;
  gExtrasOk := factor;
  if not factor then Exit;

  { Both market hooks are one optional feature. If either site is unavailable
    or owned by another hook, any installed stub passes through untouched. }
  gMarketHooksOk := False;
  if GeSymsOk(['SITE_ECOMARKET_SHORTAGE', 'SITE_ECOMARKET_STOCK']) then
  begin
    ok := SolHookSiteAuto(Api, 'Economy.MarketShortage', GE_OWNER,
      GeSym('SITE_ECOMARKET_SHORTAGE'), 'D8 3C 24 D9 1C 24 9B',
      @MarketShortageStub, @gOrigMarketShortage) = GH_OK;
    if ok then
      gMarketHooksOk := SolHookSiteAuto(Api, 'Economy.MarketStock', GE_OWNER,
        GeSym('SITE_ECOMARKET_STOCK'), '48 83 E8 14 72 ?? 83 E8 4B',
        @MarketStockStub, @gOrigMarketStock) = GH_OK;
  end;
  if not gMarketHooksOk then
    LogProblem(gLog, 'optional market sites unavailable -> vanilla market update');

  if GeSymsOk(['SITE_ECOLOADLOOP']) then
    ok := SolHookGate(Api, 'Economy.LoadLoop', GE_OWNER, GeSym('SITE_ECOLOADLOOP'), '83 FE 03 75 ??', @LoadLoopGate, 'esi', 0) = GH_OK
  else ok := False;
  if not ok then begin LogProblem(gLog, 'the text loader loop is not widened -> a new economy is not read from a text planet block'); Result := False; end;

  if GeSymsOk(['F_MB_LStrPos', 'SITE_ECORULE_1', 'SITE_ECORULE_2', 'SITE_ECORULE_3', 'SITE_ECORULE_4']) then
  begin
    ok := SolHookCallSite(Api, 'Economy.Rule1', GE_OWNER, GeSym('SITE_ECORULE_1'), GeSym('F_MB_LStrPos'), @EcoShim14, @gOrigPos) = GH_OK;
    ok := (SolHookCallSite(Api, 'Economy.Rule2', GE_OWNER, GeSym('SITE_ECORULE_2'), GeSym('F_MB_LStrPos'), @EcoShim29, @gOrigPos) = GH_OK) and ok;
    ok := (SolHookCallSite(Api, 'Economy.Rule3', GE_OWNER, GeSym('SITE_ECORULE_3'), GeSym('F_MB_LStrPos'), @EcoShim46, @gOrigPos) = GH_OK) and ok;
    ok := (SolHookCallSite(Api, 'Economy.Rule4', GE_OWNER, GeSym('SITE_ECORULE_4'), GeSym('F_MB_LStrPos'), @EcoShim5D, @gOrigPos) = GH_OK) and ok;
  end
  else ok := False;
  if not ok then begin LogProblem(gLog, 'the dialog rule parsers do not know the new economies'); Result := False; end;

  if GeSymsOk(['SITE_ECOGEN']) then
    ok := SolHookSiteAuto(Api, 'Economy.GenPost', GE_OWNER, GeSym('SITE_ECOGEN'), '8B C6 E8 ?? ?? ?? ??', @EcoGenHook, @gOrigGen) = GH_OK
  else ok := False;
  if not ok then begin LogProblem(gLog, 'the generation hook is not installed -> Economy.Roll has no effect'); Result := False; end;

  if GeSymsOk(['F_TPlanet_TryTriggerEconomicEvent']) then
    ok := SolHookEntryAuto(Api, 'Economy.Events', GE_OWNER, GeSym('F_TPlanet_TryTriggerEconomicEvent'), '', @EventsHook, @gOrigEvents) = GH_OK
  else ok := False;
  if not ok then begin LogProblem(gLog, 'the economic events are not wrapped -> a new economy has none'); Result := False; end;

  if GeSymsOk(['F_TPlanet_CalcShopCapacity']) then
    ok := SolHookEntryAuto(Api, 'Economy.Shop', GE_OWNER, GeSym('F_TPlanet_CalcShopCapacity'), '', @ShopHook, @gOrigShop) = GH_OK
  else ok := False;
  if not ok then begin LogProblem(gLog, 'the equipment shop size is not wrapped -> Economy.Shop has no effect'); Result := False; end;

  if GeSymsOk(['SITE_ECOICON_1', 'SITE_ECOICON_2', 'SITE_ECOICON_3', 'SITE_ECOICON_4', 'SITE_ECOICON_5', 'SITE_ECOICON_6']) then
  begin
    gIcCont1 := GeSym('SITE_ECOICON_1') + 6; gIcCont2 := GeSym('SITE_ECOICON_2') + 6; gIcCont3 := GeSym('SITE_ECOICON_3') + 6;
    gIcCont4 := GeSym('SITE_ECOICON_4') + 6; gIcCont5 := GeSym('SITE_ECOICON_5') + 6; gIcCont6 := GeSym('SITE_ECOICON_6') + 6;
    ok := SolHookSiteAuto(Api, 'Economy.Icon1', GE_OWNER, GeSym('SITE_ECOICON_1'), '0F B6 40 6C 84 C0', @IconStub1, @gIcOrig1) = GH_OK;
    ok := (SolHookSiteAuto(Api, 'Economy.Icon2', GE_OWNER, GeSym('SITE_ECOICON_2'), '0F B6 40 6C 2C 01', @IconStub2, @gIcOrig2) = GH_OK) and ok;
    ok := (SolHookSiteAuto(Api, 'Economy.Icon3', GE_OWNER, GeSym('SITE_ECOICON_3'), '0F B6 40 6C 84 C0', @IconStub3, @gIcOrig3) = GH_OK) and ok;
    ok := (SolHookSiteAuto(Api, 'Economy.Icon4', GE_OWNER, GeSym('SITE_ECOICON_4'), '0F B6 40 6C 2C 01', @IconStub4, @gIcOrig4) = GH_OK) and ok;
    ok := (SolHookSiteAuto(Api, 'Economy.Icon5', GE_OWNER, GeSym('SITE_ECOICON_5'), '0F B6 40 10 84 C0', @IconStub5, @gIcOrig5) = GH_OK) and ok;
    ok := (SolHookSiteAuto(Api, 'Economy.Icon6', GE_OWNER, GeSym('SITE_ECOICON_6'), '0F B6 40 10 2C 01', @IconStub6, @gIcOrig6) = GH_OK) and ok;
  end
  else ok := False;
  if not ok then begin LogProblem(gLog, 'the map icons are not mapped -> a new economy is drawn without an icon, Icon keys have no effect'); Result := False; end;

  if GeSymsOk(['SITE_ECOSCRIPT', 'F_VarGetStr']) then
    ok := SolHookCallSite(Api, 'Economy.Script', GE_OWNER, GeSym('SITE_ECOSCRIPT'), GeSym('F_VarGetStr'), @EcoGuard, @gOrigScript) = GH_OK
  else ok := False;
  if not ok then begin LogProblem(gLog, 'the script economy store is not guarded'); Result := False; end;
end;

function Economy_Install: Boolean;
var t: TEcTable; e: LongInt;
begin
  Result := False;
  if gInstalled then begin Result := True; Exit; end;
  gLog := LogChannel('Economy');
  if not GeSymsOk(['G_GoodsParamsCell', 'G_EconomyInfoCell']) then
  begin LogProblem(gLog, 'symbols missing -> the engine economies'); Exit; end;
  gGoodsCell := GeSym('G_GoodsParamsCell');
  gInfoCell := GeSym('G_EconomyInfoCell');
  if GoodsTable = nil then begin LogProblem(gLog, 'the goods table pointer is empty -> the engine economies'); Exit; end;
  gStatic := PByte(PPointer(gInfoCell)^);
  if gStatic = nil then begin LogProblem(gLog, 'the economy table pointer is empty -> the engine economies'); Exit; end;
  EcVanilla(t);
  ReadGoods(t);
  if not EcLooksVanilla(t) then
  begin LogProblem(gLog, 'the tables do not hold the numbers the rules were written for -> the engine economies'); Exit; end;
  EcVanilla(gTab);
  FillChar(gGen, SizeOf(gGen), 0);
  EcMulDefault(gMul);
  for e := 0 to 255 do gIconMap[e] := Byte(e);
  BuildInfoTable(gTab);
  if not SolHookHasData(Api) then
  begin LogProblem(gLog, 'SolHook is older than API v7 (data cells) -> the engine economies'); Exit; end;
  if SolHookDataPtr(Api, 'Economy.Table', GE_OWNER, gInfoCell, PtrUInt(gStatic), @gEco[0]) <> GH_OK then
  begin LogProblem(gLog, 'the economy table cell could not be re-aimed -> the engine economies'); Exit; end;
  InstallHooks;                                            { logs what is missing; gExtrasOk says whether the new economies may be declared }
  Result := LangReload_Subscribe(@Apply);
  gInstalled := Result;
end;

{$IFDEF GE_TESTHOOKS}
var
  gTestSeenEcon: LongInt;
  gTestCalls: LongInt;

procedure TestLangSet(const lines: array of WideString);
var i: LongInt;
begin
  SetLength(gTestLang, Length(lines));
  for i := 0 to High(lines) do gTestLang[i] := lines[i];
end;

function Near(a, b: Single): Boolean;
begin
  Result := Abs(a - b) < 0.0001;
end;

procedure TestEventsRecorder(Self: Pointer); register;
begin
  Inc(gTestCalls);
  gTestSeenEcon := PByte(PtrUInt(Self) + PLANET_ECON)^;
end;

function TestShopRecorder(Self: Pointer): LongInt; register;
begin
  Inc(gTestCalls);
  gTestSeenEcon := PByte(PtrUInt(Self) + PLANET_ECON)^;
  Result := 14;
end;

function Economy_SelfTest: LongInt;
var
  planet, rule, row: PByte;
  hay: AnsiString;
  b: PByte;
  s: Single;
  saveEv, saveShop: Pointer;
  seed: LongWord;
  k: LongInt;
begin
  Result := 1;
  if gInfoCell = 0 then Exit;                                        { not installed }
  GetMem(planet, 512); FillChar(planet^, 512, 0);
  GetMem(rule, 256);   FillChar(rule^, 256, 0);
  saveEv := gOrigEvents; saveShop := gOrigShop;
  gTestOn := True;
  try
    b := GoodsTable;
    Inc(Result);                                                     { 2 }
    if PPointer(gInfoCell)^ <> Pointer(@gEco[0]) then Exit;          { the cell is re-aimed at our table }

    { ---- no config: the engine's numbers ---- }
    TestLangSet([]);
    Apply;
    if gMarketOn then Exit;                                          { absent key: exact vanilla market path }
    TestLangSet(['SolPlanets.Market.Enable=1']);
    Apply;
    if gMarketOn then Exit;                                          { SolPlanets economy block must also be enabled }
    TestLangSet(['Economy.Enable=1', 'SolPlanets.Market.Enable=1']);
    Apply;
    if gMarketHooksOk and (not gMarketOn) then Exit;
    TestLangSet(['Economy.Enable=1', 'SolPlanets.Market.Enable=1',
      'SolPlanets.Market.ShortagePrice.Stock70=1.3',
      'SolPlanets.Market.AverageFloor.Stock10=1.4',
      'SolPlanets.Market.RestockBonusMax=0.1']);
    Apply;
    if not Near(gMarket.Price70, 1.3) or not Near(gMarket.Floor10, 1.4) or
       not Near(gMarket.RestockBonusMax, 0.1) then Exit;
    TestLangSet(['Economy.Enable=1', 'SolPlanets.Market.Enable=1',
      'SolPlanets.Market.ShortagePrice.Stock70=2']);
    Apply;
    if gMarketOn then Exit;                                          { malformed curve disables both adjustments }
    TestLangSet([]);
    Apply;
    if gMarketOn then Exit;                                          { Lang reload restores vanilla behavior }
    Inc(Result);                                                     { 3 }
    if not Near(PSingle(b + 0 * GOODS_STRIDE + OFS_FACTOR)^, 1.15) then Exit;
    Inc(Result);                                                     { 4 }
    if not Near(PSingle(@gEco[1 * ECON_STRIDE + OFS_INVENT])^, 1.0) then Exit;
    Inc(Result);                                                     { 5 }
    if gActiveMask <> 7 then Exit;

    { ---- an edit, refused values, the pirate block alone ---- }
    TestLangSet(['Economy.Enable=1', 'Economy.Factor.0.0=1.5', 'Economy.Factor.2.2=1,3', 'Economy.Factor.1.1=0.05', 'Economy.Factor.3.0=x',
      'Economy.Invention.2=1.8', 'Economy.Invention.0=0.01', 'PirateEconomy.Enable=1', 'PirateEconomy.Factor.6=2.25']);
    Apply;
    Inc(Result);                                                     { 6 }
    if not Near(PSingle(b + 0 * GOODS_STRIDE + OFS_FACTOR)^, 1.5) then Exit;
    Inc(Result);                                                     { 7 }
    if not Near(PSingle(b + 2 * GOODS_STRIDE + OFS_FACTOR + 8)^, 1.3) then Exit;
    Inc(Result);                                                     { 8 }
    if not Near(PSingle(b + 1 * GOODS_STRIDE + OFS_FACTOR + 4)^, 1.0) or not Near(PSingle(b + 3 * GOODS_STRIDE + OFS_FACTOR)^, 1.0) then Exit;
    Inc(Result);                                                     { 9 }
    if not Near(PSingle(b + 6 * GOODS_STRIDE + OFS_PIRATE)^, 2.25) then Exit;
    Inc(Result);                                                     { 10 }
    if not Near(PSingle(@gEco[2 * ECON_STRIDE + OFS_INVENT])^, 1.8) or not Near(PSingle(@gEco[0 * ECON_STRIDE + OFS_INVENT])^, 0.7) then Exit;
    Inc(Result);                                                     { 11 }
    if not Near(PSingle(gStatic + 2 * ECON_STRIDE + OFS_INVENT)^, 1.4) then Exit;          { the engine's own table is never written }
    TestLangSet(['PirateEconomy.Enable=1', 'PirateEconomy.Factor.0=1.2', 'Economy.Factor.0.0=1.5']);
    Apply;
    Inc(Result);                                                     { 12 }
    if not Near(PSingle(b + 0 * GOODS_STRIDE + OFS_PIRATE)^, 1.2) or not Near(PSingle(b + 0 * GOODS_STRIDE + OFS_FACTOR)^, 1.15) then Exit;
    TestLangSet(['Economy.Enable=0', 'Economy.Factor.0.0=1.5', 'PirateEconomy.Enable=0', 'PirateEconomy.Factor.6=2.25']);
    Apply;
    Inc(Result);                                                     { 13 }
    if not Near(PSingle(b + 0 * GOODS_STRIDE + OFS_FACTOR)^, 1.15) or not Near(PSingle(b + 6 * GOODS_STRIDE + OFS_PIRATE)^, 1.5) then Exit;

    { ---- a new economy ---- }
    TestLangSet(['Economy.Enable=1', 'Economy.Type.3.Tag=Research', 'Economy.Type.3.Base=2', 'Economy.Name.3=Science world',
      'Economy.Factor.2.3=1.9', 'Economy.Invention.3=2.5', 'Economy.Shop.3=4', 'Economy.Icon.3=2', 'Economy.Events.3=1',
      'Economy.Type.5.Tag=Mixedish', 'Economy.Type.4.Tag=Free',
      'Economy.Roll.0.Agriculture=20', 'Economy.Roll.0.Mixed=30', 'Economy.Roll.0.Industrial=10', 'Economy.Roll.0.Research=40']);
    Apply;
    Inc(Result);                                                     { 14 }
    if not (gExtrasOk and gTab.Active[3] and gTab.Active[4] and (not gTab.Active[5])) then Exit;     { "Mixedish" contains Mixed: refused }
    Inc(Result);                                                     { 15 }
    if (gActiveMask <> ($1F)) or (gTab.Base[3] <> 2) then Exit;
    Inc(Result);                                                     { 16 }
    if not Near(gTab.Factor[0, 3], gTab.Factor[0, 2]) or not Near(gTab.Factor[2, 3], 1.9) then Exit;     { starts from the industrial economy }
    Inc(Result);                                                     { 17 }
    if (gTab.Shop[3] <> 4) or (gTab.Events[3] <> 1) or (gTab.Icon[3] <> 2) or (gTab.Events[4] <> 1) then Exit;
    Inc(Result);                                                     { 18 }
    if not Near(PSingle(@gEco[3 * ECON_STRIDE + OFS_INVENT])^, 2.5) then Exit;
    Inc(Result);                                                     { 19 }
    if WideString(PWideChar(PPointer(@gEco[3 * ECON_STRIDE + OFS_NAME])^)) <> 'Research' then Exit;
    Inc(Result);                                                     { 20 }
    if WideString(PWideChar(PPointer(@gEco[3 * ECON_STRIDE + OFS_DISP])^)) <> 'Science world' then Exit;
    Inc(Result);                                                     { 21 }
    if WideString(PWideChar(PPointer(@gEco[4 * ECON_STRIDE + OFS_DISP])^)) <> 'Free' then Exit;           { no Lang name: the tag }
    Inc(Result);                                                     { 22 }
    if WideString(PWideChar(PPointer(@gEco[5 * ECON_STRIDE + OFS_NAME])^)) <> UNUSED_NAME then Exit;       { an undeclared slot matches no text }
    Inc(Result);                                                     { 23 }
    if gIconMap[3] <> 2 then Exit;
    { the factor gate }
    row := b + 2 * GOODS_STRIDE;
    planet[PLANET_ECON] := 3;
    Inc(Result);                                                     { 24 }
    PLongWord(@s)^ := FactorCb(PtrUInt(row), PtrUInt(planet));
    if not Near(s, 1.9) then Exit;
    planet[PLANET_ECON] := 6;                                        { an economy that does not exist: 1.0 }
    PLongWord(@s)^ := FactorCb(PtrUInt(row), PtrUInt(planet));
    Inc(Result);                                                     { 25 }
    if not Near(s, 1.0) then Exit;
    { the loader loop }
    Inc(Result);                                                     { 26 }
    if (LoadLoopGate(3, 0, 0) <> GH_GATE_TAKEN) or (LoadLoopGate(8, 0, 0) <> GH_GATE_FALL) then Exit;
    { the dialog rule names }
    hay := 'Research,Industrial';
    EcoRuleCb(PtrUInt(rule), PtrUInt(PAnsiChar(hay)), $14);
    Inc(Result);                                                     { 27 }
    if rule[$14] <> $08 then Exit;
    hay := 'Free only';
    EcoRuleCb(PtrUInt(rule), PtrUInt(PAnsiChar(hay)), $29);
    Inc(Result);                                                     { 28 }
    if rule[$29] <> $10 then Exit;
    { generation: the roll decides, the slots of the block are the only ones }
    gRollOn := True;
    Inc(Result);                                                     { 29 }
    if not gRollOn then Exit;
    k := 0;
    for seed := 1 to 400 do
    begin
      planet[PLANET_RACE] := 0; planet[PLANET_ECON] := 9;
      PLongWord(planet + PLANET_SEED)^ := seed * 7919;
      EcoGenCb(PtrUInt(planet));
      if planet[PLANET_ECON] = 9 then Exit;                          { race 0 has a Roll block: every roll gives someone }
      if planet[PLANET_ECON] = 3 then Inc(k);
    end;
    Inc(Result);                                                     { 30 }
    if (k < 100) or (k > 220) then Exit;                             { about 40 % of 400 }
    planet[PLANET_RACE] := 3; planet[PLANET_ECON] := 1;              { race 3 has no block: untouched }
    EcoGenCb(PtrUInt(planet));
    Inc(Result);                                                     { 31 }
    if planet[PLANET_ECON] <> 1 then Exit;
    { the setting of the player: 0 % of an economy gives none of its planets, the others share them }
    gMulLoaded := True;
    EcMulDefault(gMul); gMul[3] := 0;
    k := 0;
    for seed := 1 to 400 do
    begin
      planet[PLANET_RACE] := 0; planet[PLANET_ECON] := 9;
      PLongWord(planet + PLANET_SEED)^ := seed * 7919;
      EcoGenCb(PtrUInt(planet));
      if planet[PLANET_ECON] = 3 then Inc(k);
    end;
    Inc(Result);                                                     { 30a }
    if k <> 0 then Exit;
    EcMulDefault(gMul);
    Inc(Result);                                                     { 30b }
    if (EcSliderToPct(5) <> 100) or (EcPctToSlider(120) <> 6) then Exit;
    { events and shop: the planet shows another economy for the call }
    gOrigEvents := @TestEventsRecorder; gOrigShop := @TestShopRecorder;
    planet[PLANET_ECON] := 3; gTestCalls := 0; gTestSeenEcon := -1;
    EventsHook(planet);
    Inc(Result);                                                     { 32 }
    if (gTestCalls <> 1) or (gTestSeenEcon <> 1) or (planet[PLANET_ECON] <> 3) then Exit;     { Events.3=1 : treated as mixed, then restored }
    planet[PLANET_ECON] := 2; gTestCalls := 0;
    EventsHook(planet);
    Inc(Result);                                                     { 33 }
    if (gTestCalls <> 1) or (gTestSeenEcon <> 2) then Exit;           { an engine economy without an edit: untouched }
    planet[PLANET_ECON] := 3; gTestCalls := 0;
    Inc(Result);                                                     { 34 }
    if ShopHook(planet) <> 18 then Exit;                              { 14 (mixed) + 4 }
    Inc(Result);                                                     { 35 }
    if (gTestSeenEcon <> 1) or (planet[PLANET_ECON] <> 3) then Exit;
    planet[PLANET_ECON] := 0; gTestCalls := 0;
    Inc(Result);                                                     { 36 }
    if (ShopHook(planet) <> 14) or (gTestSeenEcon <> 0) then Exit;    { the engine economy 0 with no edit: the engine's own call }

    { ---- the script guard value mask ---- }
    Inc(Result);                                                     { 37 }
    if ((gActiveMask shr 3) and 1 = 0) or ((gActiveMask shr 5) and 1 <> 0) then Exit;
  finally
    gOrigEvents := saveEv; gOrigShop := saveShop;
    TestLangSet([]);
    Apply;
    gTestOn := False;
    FreeMem(planet); FreeMem(rule);
  end;
  Result := 0;
end;
{$ENDIF}

end.
