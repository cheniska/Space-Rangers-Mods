unit gov_regime;
(* ============================================================================
  gov_regime -- political regimes of the planets: the five vanilla regimes become EDITABLE from Lang and up to three NEW regimes
  (slots 5..7) can be declared there. Pure rules and the Lang schema: common\gov_regime_logic; the plan: GOV_REGIMES_PLAN.md.

  WHY THIS WORKS.  TPlanet.Government is a byte that the engine stores, saves and loads as it is, and the masks of the dialog
  rules / scripts are one byte (`bt` for 0..7), so the values 5..7 are legal for everything that does not index a table by it.
  Almost everything that varies by regime sits in ONE table: TGovermentInfo[regime] (revolution relation deltas, quest offer
  chances, price and stock factors of the eight goods, the names), read by the engine through a cell (MB_TGovermentInfo_ holds
  the address of the table) from twelve functions.  This entity builds its own 8-entry table and re-aims the cell at it.  The
  vanilla table is never written.

  STAGES (each is an independent part, all switched by Lang GovRegime.Enable = 1; absent / 0 = the vanilla table, copied):
    S1  the table: names, deltas, quests, goods factors of 0..7.
    S2  goods legality (11 gates).  The engine reads  legal[goods*25 + race*5 + regime]  with the strides in the code, so a regime
        5..7 would read the next race's row.  Every `cmp byte [table+index], 0/1 ; jcc` of the eight functions that read the table is a
        SolHook gate: the decision is taken from OUR legality array (the vanilla table, edited, plus the rows of the new regimes).
        A regime whose verdict does not differ from the engine's (0..4 without Lang edits) is left to the engine's own code.
    S3  the regime rolls (planet generation, revolution) and the goods events of a revolution:
        * the thresholds are per regime and race (vanilla: five per race kept by the engine); the roll goes from the highest regime to the
          lowest and the first whose threshold <= the roll wins, so a regime 5..7 gets its own band and the vanilla ones can be moved;
        * generation: the engine's loop is left alone, a hook after it replaces the result when Lang gives thresholds (the two random
          numbers of the engine are already drawn, the generator's random stream is untouched);
        * revolution: a hook before the engine's threshold loop picks the regime, a gate on each step of the loop agrees with the pick, and a
          gate on the final `switch` runs the goods events of the new regime (scarcity / surplus lists from Lang; the engine's own `switch`
          stays for the vanilla regimes without an edit).
    S4  the shipyard (which hull types a planet refuses), the "arms shortage" economic event, the script function PlanetGov (a value above 7
        is refused: it would index past the table) and the text-block loader of a planet (it knows the names of the regimes 5..7).
    S6  the names of the new regimes in the dialog rules (the five places that parse  Democracy / Republic / ...  out of a rule's text:
        the call of the engine's Pos is wrapped, the new bits are set in the rule's mask) and the script mask decoder (bits 6..8 of the
        value of a script planet binding; "all regimes" includes the declared ones). The evaluators (`cmp cl,7 ; ja ; bt`) already take 0..7.

  The table is rebuilt after EVERY run of MB_Galaxy_Initialization (the engine reloads its Lang there: the vanilla names are
  assigned into the vanilla table by it), so a mod switch / Lang reload is followed.  Problems of the Lang block are written to
  SolHook.log (channel GovRegime).
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}
{$ASMMODE INTEL}

interface

function GovRegime_Install: Boolean;

{ the Lang tag of the regime `slot` (vanilla 0..4: Anarchy .. Democracy; declared 5..15: the Tag of the block), '' when there is none }
function GovRegime_TagOf(slot: LongInt): WideString;
function GovRegime_GoodsLegal(good, race, gov: LongInt; out legal: Boolean): Boolean;

{$IFDEF GE_TESTHOOKS}
{ test builds only: drives the installed entity on the memory copy of the game image with a fake Lang. 0 = all checks passed, else the number of the first failed check. }
function GovRegime_SelfTest: LongInt;
{$ENDIF}

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, lang_reload, gov_regime_logic, gov_reroll, news_logic;

const
  KEY_ENABLE   = 'GovRegime.Enable';
  KEY_NAME_FMT = 'Goverment.Type.';       { the vanilla Lang key of a regime name }
  SIDE_N       = 8192;                    { entries of a side table (power of two) }
  EXT_FIRST    = 8;                       { the first regime the byte masks cannot hold }
  UNUSED_NAME  = '~unused~';              { InternalName of an undeclared slot: matches no text (an empty one would match an absent value) }

  { TGovermentInfo (aConst.pas, @size 0xA0) }
  ENT_SIZE   = $A0;
  ENT_NAME   = $00;      { InternalName: WideString }
  ENT_DISP   = $04;      { DisplayName: WideString }
  ENT_DELTA  = $08;      { RevolutionRelationDelta: array[career] of ShortInt (0 trader, 1 pirate, 2 warrior) }
  ENT_QUEST  = $0C;      { QuestOfferProbabilities: array[TQuestType] of Single }
  ENT_GOODS  = $20;      { GoodsFactors: array[TGoodsIndex] of record PriceFactor, StockFactor: Double }
  GOODS_SIZE = 16;

  PLANET_RACE   = $76;     { TPlanet.RaceId: Byte }
  PLANET_GOV    = $77;     { TPlanet.Government: Byte }
  PLANET_RSTATE = $0C;     { TPlanet.RandomState: Cardinal }
  PLANET_GOODS  = $7C;     { TPlanet.Goods[goods].PriceState: Single, 16 bytes per goods }
  RACE_STRIDE   = $A8;     { the engine's per-race record }
  RACE_THR      = $88;     { the five roll thresholds inside it }
  GOODS_AVG     = $44;     { goods table: the average price (integer) of goods 1..7, 0x30 apart }
  LEGAL_SIZE = 8 * 5 * 5;                 { the engine's table: [goods 0..7][race 0..4][regime 0..4] }

type
  { ForceGoodsScarcity / ForceGoodsSurplus: EAX = planet, DL = True, ECX = @set of goods (80 bits) }
  TFnGoodsEvent = procedure(planet: Pointer; flag: Byte; mask: Pointer); register;
  TRoll = procedure(planet, roll, frame: PtrUInt); cdecl;
  TFnRandRange = function(lo, hi: LongInt; state: Pointer): LongInt; register;      { RandRange: EAX = lo, EDX = hi, ECX = @seed }
  TFnRnd = function(lo, hi: LongInt; seed: LongWord): LongInt; register;            { Rnd: EAX = lo, EDX = hi, ECX = the seed value }

var
  gGen: TGrGen;                                  { the roll thresholds of Lang }
  gGenActive: Boolean = False;                   { some threshold comes from Lang: the rolls are decided here }
  gEv: TGrEvents;                                { the goods events of a revolution }
  gYards: TGrYards;                              { the shipyard rules }
  gArms, gArmsEd: TGrFlags;                      { the "arms shortage" event }
  gOrigPlanetGov: Pointer = nil;
  gOrigPos: Pointer = nil;
  gOrigScriptStore: Pointer = nil;
  gExtOk: Boolean = False;                       { the evaluators of the masks are gates: the regimes 8..15 may be declared }
  gExtCf: Byte = 0;                              { what the stub tells the evaluator: 0 = in the set (carry set), 1 = not in the set }
  gExtTarget: PtrUInt = 0;                       { where the stub continues: the `jnb` of the evaluator }
  gExtTargets: array[0..4] of PtrUInt;
  gLastFull: LongWord = 0;                       { the 16-bit regime mask of the last DecodeGovMask }
  gRuleKeys: array[0..SIDE_N - 1] of PtrUInt;    { side table of the dialog rules: address of the mask byte -> regimes 5..15 }
  gRuleVals: array[0..SIDE_N - 1] of Word;
  gScrKeys: array[0..SIDE_N - 1] of PtrUInt;     { side table of the script bindings }
  gScrVals: array[0..SIDE_N - 1] of Word;
  gTagAnsi: array[0..GR_SLOTS - 1] of AnsiString;       { the tags of the declared regimes 5..7, ASCII: '' = not declared }
  gDeclared: LongInt = 0;                              { bit n = the regime n (5..7) is declared }
  gRndFloat: PtrUInt = 0;
  gCand: LongInt = -1;                           { the regime the last roll gave (-1 = none) }
  gRaceCell: PtrUInt = 0;
  gGoodsCell: PtrUInt = 0;
  gScarcityFn: PtrUInt = 0;
  gSurplusFn: PtrUInt = 0;
  gOrigRevRoll: Pointer = nil;
  gOrigGenPost: Pointer = nil;
  gOrigRerollDomi: Pointer = nil;
  gOrigRerollLib: Pointer = nil;
  gRandRangeFn: PtrUInt = 0;                     { the engine's RandRange / Rnd (the picks of the two rerolls draw their roll with them) }
  gRndFn: PtrUInt = 0;
  gLegal: TGrLegal;                              { OUR legality of every regime 0..7 }
  gEdited: TGrFlags;                             { the slot's verdict is taken from gLegal (else the engine's code decides) }
  gLegalBase: PtrUInt = 0;                       { the engine's legality table (the value of the cell) }
  gLog: PLogChannel = nil;
  gCell: PtrUInt = 0;                          { MB_TGovermentInfo_: the engine's pointer to the regime table }
  gVanilla: PByte = nil;                        { the static vanilla table (5 entries); never written }
  gTable: array[0..GR_SLOTS * ENT_SIZE - 1] of Byte;    { OUR table: what the cell points at }
  gNames: array[0..GR_SLOTS - 1] of WideString;         { keeps the BSTRs of the names we put into the table alive }
  gTags: array[0..GR_SLOTS - 1] of WideString;

function GovRegime_GoodsLegal(good, race, gov: LongInt; out legal: Boolean): Boolean;
begin
  Result := (gLegalBase <> 0) and (good >= 0) and (good < 8) and
    (race >= 0) and (race < 5) and (gov >= 0) and (gov < GR_SLOTS);
  legal := True;
  if not Result then Exit;
  if gEdited[gov] then legal := gLegal[gov, good, race]
  else if gov < 5 then
    legal := PByte(gLegalBase + PtrUInt(good * 25 + race * 5 + gov))^ <> 0
  else
    legal := gLegal[gov, good, race];
end;

{$IFDEF GE_TESTHOOKS}
var
  gTestOn: Boolean = False;
  gTestLang: array of WideString;           { 'path=value' }

function TestLangGet(const path: WideString; out value: WideString): Boolean;
var i, k: LongInt;
begin
  Result := False; value := '';
  for i := 0 to High(gTestLang) do
  begin
    k := Pos('=', gTestLang[i]);
    if Copy(gTestLang[i], 1, k - 1) = path then begin value := Copy(gTestLang[i], k + 1, Length(gTestLang[i])); Exit(True); end;
  end;
end;
{$ENDIF}

{ side tables: open addressing, key 0 = free }
function SideSlot(keys: PPtrUInt; key: PtrUInt; create: Boolean): LongInt;
var h, n: LongInt;
begin
  h := LongInt(((key shr 2) * 2654435761) and (SIDE_N - 1));
  for n := 1 to SIDE_N do
  begin
    if keys[h] = key then Exit(h);
    if keys[h] = 0 then
    begin
      if create then begin keys[h] := key; Exit(h); end;
      Exit(-1);
    end;
    h := (h + 1) and (SIDE_N - 1);
  end;
  Result := -1;
end;

function RuleGet(key: PtrUInt; out v: Word): Boolean;
var s: LongInt;
begin
  s := SideSlot(@gRuleKeys[0], key, False);
  Result := s >= 0;
  if Result then v := gRuleVals[s] else v := 0;
end;

procedure RuleOr(key: PtrUInt; bits: Word);
var s: LongInt;
begin
  s := SideSlot(@gRuleKeys[0], key, True);
  if s >= 0 then gRuleVals[s] := gRuleVals[s] or bits
  else LogProblem(gLog, 'the side table of the dialog rules is full');
end;

function ScrGet(key: PtrUInt; out v: Word): Boolean;
var s: LongInt;
begin
  s := SideSlot(@gScrKeys[0], key, False);
  Result := s >= 0;
  if Result then v := gScrVals[s] else v := 0;
end;

procedure ScrSet(key: PtrUInt; v: Word);
var s: LongInt;
begin
  s := SideSlot(@gScrKeys[0], key, True);
  if s >= 0 then gScrVals[s] := v
  else LogProblem(gLog, 'the side table of the script bindings is full');
end;

function Rd(const path: WideString; out value: WideString): Boolean;
var p: Pointer;
begin
  {$IFDEF GE_TESTHOOKS}
  if gTestOn then begin Result := TestLangGet(path, value); Exit; end;
  {$ENDIF}
  p := LangGetStr(path);
  Result := p <> nil;
  if Result then value := WideString(PWideChar(p)) else value := '';
end;

function RdNone(const path: WideString; out value: WideString): Boolean;
begin
  value := ''; Result := False;
end;

{ the unchanged vanilla table must look like the one the rules were written for }
function LooksVanilla(tbl: PByte): Boolean;
var delta0: array[0..2] of ShortInt; i: LongInt; q: Single;
begin
  Result := False;
  if tbl = nil then Exit;
  for i := 0 to 2 do delta0[i] := PShortInt(tbl + ENT_DELTA + i)^;
  if (delta0[0] <> -30) or (delta0[1] <> 30) or (delta0[2] <> 0) then Exit;           { anarchy }
  q := PSingle(tbl + ENT_QUEST)^;
  if Abs(q - 0.2) > 1e-4 then Exit;
  if (PShortInt(tbl + 4 * ENT_SIZE + ENT_DELTA)^ <> 15) or (PShortInt(tbl + 4 * ENT_SIZE + ENT_DELTA + 1)^ <> -30) then Exit;   { democracy }
  q := PSingle(tbl + 4 * ENT_SIZE + ENT_QUEST + 3 * 4)^;
  Result := Abs(q - 0.7) < 1e-4;
end;

procedure PutString(slotBase: PByte; ofs: LongInt; const s: WideString; var holder: WideString);
begin
  holder := s;                                  { a WideString IS a BSTR: the engine reads it as its own }
  PPointer(slotBase + ofs)^ := Pointer(holder);
end;

procedure ReadEntry(src: PByte; var e: TGrEntry);
var j: LongInt;
begin
  for j := 0 to GR_CAREERS - 1 do e.Delta[j] := PShortInt(src + ENT_DELTA + j)^;
  for j := 0 to GR_QUESTS - 1 do e.Quest[j] := PSingle(src + ENT_QUEST + j * 4)^;
  for j := 0 to GR_GOODS - 1 do
  begin
    e.Goods[j].Price := PDouble(src + ENT_GOODS + j * GOODS_SIZE)^;
    e.Goods[j].Stock := PDouble(src + ENT_GOODS + j * GOODS_SIZE + 8)^;
  end;
  e.Tag := ''; e.Active := True;
end;

procedure WriteEntry(dst: PByte; const e: TGrEntry);
var j: LongInt;
begin
  for j := 0 to GR_CAREERS - 1 do PShortInt(dst + ENT_DELTA + j)^ := e.Delta[j];
  for j := 0 to GR_QUESTS - 1 do PSingle(dst + ENT_QUEST + j * 4)^ := e.Quest[j];
  for j := 0 to GR_GOODS - 1 do
  begin
    PDouble(dst + ENT_GOODS + j * GOODS_SIZE)^ := e.Goods[j].Price;
    PDouble(dst + ENT_GOODS + j * GOODS_SIZE + 8)^ := e.Goods[j].Stock;
  end;
end;

{ our table = the vanilla one (as it is NOW: the names are assigned into it by the engine's init), slots 5..7 start as anarchy }
procedure CopyVanilla;
var i: LongInt;
begin
  Move(gVanilla^, gTable[0], GR_VANILLA * ENT_SIZE);
  for i := GR_VANILLA to GR_SLOTS - 1 do
  begin
    Move(gVanilla^, gTable[i * ENT_SIZE], ENT_SIZE);
    gTags[i] := UNUSED_NAME;                                  { the text loader walks 8 names: an undeclared slot must match nothing }
    PPointer(@gTable[i * ENT_SIZE + ENT_NAME])^ := Pointer(gTags[i]);
  end;
end;

{ gLegal[0..4] = the engine's table; 5..7 = anarchy until the Lang block declares them }
procedure LoadLegalVanilla;
var g, r, v, s: LongInt;
begin
  for g := 0 to GR_GOODS - 1 do
    for r := 0 to GR_RACES - 1 do
    begin
      for v := 0 to GR_VANILLA - 1 do
        gLegal[v, g, r] := PByte(gLegalBase + PtrUInt(g * 25 + r * 5 + v))^ <> 0;
      for s := GR_VANILLA to GR_SLOTS - 1 do gLegal[s, g, r] := gLegal[0, g, r];
    end;
  for v := 0 to GR_VANILLA - 1 do gEdited[v] := False;
  for s := GR_VANILLA to GR_SLOTS - 1 do gEdited[s] := True;        { the engine's code cannot index them }
end;

procedure Rebuild;
var
  t: TGrTable;
  i, n: LongInt;
  problems, dn, rollProblems: WideString;
  base: PByte;
  active: LongInt;
  enabled, rollEd: Boolean;
  rdr: TGrReader;
begin
  CopyVanilla;
  LoadLegalVanilla;
  gDeclared := 0;
  FillChar(gRuleKeys, SizeOf(gRuleKeys), 0);          { the dialog rules are parsed again after this Lang reload }
  for i := 0 to GR_SLOTS - 1 do gTagAnsi[i] := '';
  {$IFDEF GE_TESTHOOKS}
  if gTestOn then enabled := TestLangGet(KEY_ENABLE, dn) and (dn = '1') else
  {$ENDIF}
  enabled := LangGetInt(KEY_ENABLE, 0) <> 0;
  if enabled then rdr := @Rd else rdr := @RdNone;       { disabled: the pure rules run on an empty Lang = the engine's own values }
  for i := 0 to GR_SLOTS - 1 do
  begin
    ReadEntry(@gTable[i * ENT_SIZE], t[i]);
    if i >= GR_VANILLA then t[i].Active := False;
  end;
  n := GrApply(t, rdr, problems);
  if not gExtOk then
    for i := EXT_FIRST to GR_SLOTS - 1 do
      if t[i].Active then
      begin
        t[i].Active := False;
        if problems <> '' then problems := problems + #10;
        problems := problems + 'slot ' + IntToStrW(i) + ': the regimes 8..15 need the mask gates, which are not installed in this build';
      end;
  n := n + GrApplyLegal(gLegal, t, rdr, gEdited);
  n := n + GrApplyGen(gGen, t, rdr, gGenActive);
  n := n + GrApplyRoll(gGen, t, rdr, rollEd, rollProblems);      { percents per race replace the thresholds of a sound race block }
  if rollEd then gGenActive := True;
  if rollProblems <> '' then
  begin
    if problems <> '' then problems := problems + #10;
    problems := problems + rollProblems;
  end;
  n := n + GrApplyEvents(gEv, t, rdr);
  n := n + GrApplyYard(gYards, t, rdr);
  n := n + GrApplyArms(gArms, gArmsEd, t, rdr);
  if not enabled then Exit;
  if problems <> '' then
    LogProblem(gLog, 'Lang GovRegime: ' + StringReplace(UTF8Encode(problems), #10, ' | ', [rfReplaceAll]));
  active := 0;
  gDeclared := 0;
  for i := GR_VANILLA to GR_SLOTS - 1 do
    if t[i].Active then begin gTagAnsi[i] := AnsiString(UTF8Encode(t[i].Tag)); gDeclared := gDeclared or (1 shl i); end
    else gTagAnsi[i] := '';
  for i := 0 to GR_SLOTS - 1 do
  begin
    base := @gTable[i * ENT_SIZE];
    if i >= GR_VANILLA then
    begin
      if not t[i].Active then Continue;
      Inc(active);
      PutString(base, ENT_NAME, t[i].Tag, gTags[i]);
      Rd(KEY_NAME_FMT + IntToStrW(i), dn);       { the name stays where Lang keeps all names: Goverment.Type.<n> }
      if dn = '' then dn := t[i].Tag;
      PutString(base, ENT_DISP, dn, gNames[i]);
    end;
    WriteEntry(base, t[i]);
  end;
  LogAt(gLog, LV_INFO, 'regime table rebuilt: ' + IntToStr(n) + ' keys applied, ' + IntToStr(active) +
    ' new regime(s) declared');
end;

{ after the engine's Lang reload (lang_reload): it has named the vanilla regimes again }
procedure OnLangReload;
begin
  try
    Rebuild;
  except
    LogProblem(gLog, 'exception while building the regime table -> the vanilla copy');
    try CopyVanilla; except end;
  end;
end;

{ ---- S2: goods legality gates ------------------------------------------------------------------------------------
  Every site is   cmp byte ptr [rP + rG], K ; jcc      with rP = legal-table + goods*25 + race*5 and rG = the regime byte (+77h of the planet).
  BUILD-SPECIFIC FACT (O+ 2026-10-06; facts.src `manual|GovLegal.*`): the two registers named per site below. K = 0 (is legal) or 1
  (is exactly 1), the jcc is jz or jnz.  The gate is told the two registers; it answers TAKEN / FALL / VANILLA. }

{ the verdict of OUR table for (rP, regime); False = leave it to the engine's code }
function LegalVerdict(ptrv, gov: PtrUInt; out legal: Boolean): Boolean;
var d: PtrUInt;
begin
  Result := False; legal := True;
  if (gov >= GR_SLOTS) or (gLegalBase = 0) or (not gEdited[gov]) then Exit;
  if ptrv < gLegalBase then Exit;
  d := ptrv - gLegalBase;
  if (d > 7 * 25 + 4 * 5) or (d mod 5 <> 0) then Exit;
  legal := gLegal[gov, d div 25, (d mod 25) div 5];
  Result := True;
end;

{ k = the constant compared with, jz = the branch is taken when equal }
function GateCore(ptrv, gov: PtrUInt; k: LongInt; jz: Boolean): LongInt;
var legal, equal, taken: Boolean;
begin
  Result := GH_GATE_VANILLA;
  if not LegalVerdict(ptrv, gov, legal) then Exit;
  equal := (Ord(legal) = k);
  if jz then taken := equal else taken := not equal;
  if taken then Result := GH_GATE_TAKEN else Result := GH_GATE_FALL;
end;

function GateIsLegalNz(a0, a1, a2: PtrUInt): LongInt; cdecl;      { cmp ..,0 ; jnz }
begin Result := GateCore(a0, a1, 0, False); end;

function GateIsLegalZ(a0, a1, a2: PtrUInt): LongInt; cdecl;       { cmp ..,0 ; jz }
begin Result := GateCore(a0, a1, 0, True); end;

function GateIsOneZ(a0, a1, a2: PtrUInt): LongInt; cdecl;         { cmp ..,1 ; jz }
begin Result := GateCore(a0, a1, 1, True); end;

function InstallLegalGates: Boolean;
const
  PAT_NZ  = '80 3C ?? 00 75 ??';
  PAT_Z8  = '80 3C ?? 00 74 ??';
  PAT_Z32 = '80 3C ?? 00 0F 84 ?? ?? ?? ??';
  PAT_1Z  = '80 3C ?? 01 0F 84 ?? ?? ?? ??';
var
  i: LongInt;
  ok: Boolean;
  pat, regs: AnsiString;
  fn: TSolGateFn;
begin
  Result := False;
  for i := 1 to 11 do
    if GeSym('SITE_GOVLEGAL_' + IntToStr(i)) = 0 then begin LogProblem(gLog, 'legality site symbols missing -> vanilla legality'); Exit; end;
  ok := True;
  for i := 1 to 11 do
  begin
    case i of
      1: begin pat := PAT_NZ;  regs := 'edx eax'; fn := @GateIsLegalNz; end;    { TShip.IsCargoGoodIllegalOnCurrentPlanet }
      2: begin pat := PAT_NZ;  regs := 'eax edx'; fn := @GateIsLegalNz; end;    { SE_ShipGoodsIllegalOnPlanet }
      3: begin pat := PAT_Z8;  regs := 'ecx ebx'; fn := @GateIsLegalZ;  end;    { TPlanet_CalcAvailableGoodsSetsMask }
      4, 5: begin pat := PAT_Z32; regs := 'eax edx'; fn := @GateIsLegalZ; end;  { TPlayer.FindProfitableTradeRoute x2 }
      6, 7: begin pat := PAT_NZ;  regs := 'eax edx'; fn := @GateIsLegalNz; end; { TfInfo.AddInfoSearchResult, TfInfo.RunSearch }
      8, 10: begin pat := PAT_Z32; regs := 'eax edx'; fn := @GateIsLegalZ; end; { TPlanet_BuildInfoPanel: is legal }
    else
      pat := PAT_1Z; regs := 'eax edx'; fn := @GateIsOneZ;                      { 9, 11: TPlanet_BuildInfoPanel: is exactly 1 }
    end;
    ok := (SolHookGate(Api, 'GovRegime.Legal' + IntToStr(i), GE_OWNER, GeSym('SITE_GOVLEGAL_' + IntToStr(i)), pat, fn, regs, 0) = GH_OK) and ok;
  end;
  Result := ok;
end;

{ ---- S3: the rolls and the goods events of a revolution ---------------------------------------------------------- }

{ the engine's five thresholds of `race` (a native race 0..4); anything else never wins for the vanilla regimes }
procedure EngineThresholds(race: LongInt; var thr: array of Byte);
var base: PByte; c: LongInt;
begin
  for c := 0 to High(thr) do thr[c] := GR_NEVER;
  if (race < 0) or (race >= GR_RACES) or (gRaceCell = 0) then Exit;
  base := PByte(PPointer(gRaceCell)^);
  if base = nil then Exit;
  for c := 0 to High(thr) do thr[c] := (base + race * RACE_STRIDE + RACE_THR + c)^;
end;

function PickFor(planet: PtrUInt; roll: LongInt): LongInt;
var vt: array[0..GR_VANILLA - 1] of Byte;
begin
  EngineThresholds(PByte(planet + PLANET_RACE)^, vt);
  Result := GrPickRegime(gGen, PByte(planet + PLANET_RACE)^, roll, vt);
end;

{ generation: the hook after the engine's loop. BUILD-SPECIFIC FACT (O+ 2026-10-06; facts.src GovGen.*): ESI = the planet, the roll byte is the
  frame slot [ebp-75h] of TStar_GeneratePlanets. Only when Lang gives thresholds; the engine's own result stands when nobody wins. }
procedure GenPostCb(planet, roll, frame: PtrUInt); cdecl;
var g: LongInt;
begin
  if (not gGenActive) or (planet < $10000) then Exit;
  try
    g := PickFor(planet, roll);
    if g >= 0 then PByte(planet + PLANET_GOV)^ := Byte(g);
  except
    LogProblem(gLog, 'exception while rolling the regime of a new planet -> the engine''s result');
  end;
end;

procedure GenPostHook; assembler; nostackframe;
asm
  pushad
  pushfd
  movzx eax, byte ptr [ebp-075h]
  push  ebp
  push  eax
  push  esi
  call  GenPostCb
  add   esp, 12
  popfd
  popad
  jmp   dword ptr [gOrigGenPost]
end;

{ revolution, step 1: the roll was drawn (EDI), the loop over the candidates comes next. BUILD-SPECIFIC FACT (O+ 2026-10-06; GovRev.*):
  ESI = the planet, EDI = the roll, EBP = the frame of TPlanet_CalcGovChange; its slots [ebp-1] = the new regime, [ebp-17h] = the news kind. For a
  regime 5..7 the vanilla loop is made to find nothing (the gate below), so the answer is written into the slot here. }
procedure RevRollCb(planet, roll, frame: PtrUInt); cdecl;
begin
  gCand := -1;
  if (not gGenActive) or (planet < $10000) then Exit;
  try
    gCand := PickFor(planet, roll);
    if gCand >= GR_VANILLA then
    begin
      PByte(frame - 1)^ := Byte(gCand);
      PByte(frame - $17)^ := Byte(gCand + 1);
    end;
  except
    gCand := -1;
    LogProblem(gLog, 'exception while rolling the regime of a revolution -> the engine''s roll');
  end;
end;

procedure RevRollHook; assembler; nostackframe;
asm
  pushad
  pushfd
  push  ebp
  push  edi
  push  esi
  call  RevRollCb
  add   esp, 12
  popfd
  popad
  jmp   dword ptr [gOrigRevRoll]
end;

{ revolution, step 2: `cmp edi, edx ; jl next` of the loop over the candidates (bl = the candidate): the pick of step 1 is the only one that matches }
function RevCandGate(bl, a1, a2: PtrUInt): LongInt; cdecl;
begin
  if not gGenActive then Exit(GH_GATE_VANILLA);
  if LongInt(bl and $FF) = gCand then Result := GH_GATE_FALL else Result := GH_GATE_TAKEN;
end;

{ the two random regimes of the engine outside of the generation and the revolution (gov_reroll.pas): a dominator on a planet of the Keller research star
  (20 % per ship per day) and the liberation of a pirate planet. The engine draws 0..4 uniformly; with Lang rolls the pick is made by the race's table, like a
  new planet's. The engine's own draw is made first (the random stream is untouched); the pick takes one more draw from the planet's own stream (kind 0) or
  derives the roll from the same seed (kind 1) -- the engine's functions are called, so the simulation mode is followed. -1 = nobody wins -> the engine's value. }
function RerollImpl(planet: PtrUInt; vanilla, kind: LongInt): LongInt;
var roll, g: LongInt;
begin
  Result := vanilla;
  if (not gGenActive) or (planet < $10000) or (vanilla < 0) or (vanilla > 4) then Exit;
  try
    if kind = GOVREROLL_DOMINATOR then
    begin
      if gRandRangeFn = 0 then Exit;
      roll := TFnRandRange(Pointer(gRandRangeFn))(0, 100, Pointer(planet + PLANET_RSTATE));
    end
    else
    begin
      if gRndFn = 0 then Exit;
      roll := TFnRnd(Pointer(gRndFn))(0, 100, PLongWord(planet + PLANET_RSTATE)^);
    end;
    g := PickFor(planet, roll);
    if g >= 0 then Result := g;
  except
    Result := vanilla;
    LogProblem(gLog, 'exception while rerolling the regime of a planet -> the engine''s value');
  end;
end;

function RerollCb(planet, vanilla, kind: PtrUInt): PtrUInt; cdecl;
begin
  Result := PtrUInt(RerollImpl(planet, LongInt(vanilla and $FF), LongInt(kind)));
end;

{ the call sites: Rnd / RandRange(0, 4) of the engine. The shim runs the engine's function (gOrigReroll*), then asks for the pick; EBX / ESI are the planet
  (callee-saved registers: still the caller's at the entry). BUILD-SPECIFIC FACT (O+ 2026-10-06; facts.src GovReroll.*). }
procedure RerollDomiShim; assembler; nostackframe;
asm
  call  dword ptr [gOrigRerollDomi]
  pushad
  pushfd
  push  GOVREROLL_DOMINATOR
  movzx eax, al
  push  eax
  push  ebx
  call  RerollCb
  add   esp, 12
  mov   byte ptr [esp+32], al
  popfd
  popad
  ret
end;

procedure RerollLibShim; assembler; nostackframe;
asm
  call  dword ptr [gOrigRerollLib]
  pushad
  pushfd
  push  GOVREROLL_LIBERATED
  movzx eax, al
  push  eax
  push  esi
  call  RerollCb
  add   esp, 12
  mov   byte ptr [esp+32], al
  popfd
  popad
  ret
end;

procedure GoodsEvent(fn: PtrUInt; planet: PtrUInt; mask: Byte);
var buf: array[0..9] of Byte;
begin
  FillChar(buf, SizeOf(buf), 0);
  buf[0] := mask;
  TFnGoodsEvent(Pointer(fn))(Pointer(planet), 1, @buf[0]);
end;

{ the engine's monarchy rule: goods 0 and every goods 1..7 whose average price is above the planet's price }
function BelowAverageMask(planet: PtrUInt): Byte;
var g: LongInt; tbl: PByte; avg: LongInt; price: Single;
begin
  Result := 1;
  if gGoodsCell = 0 then Exit;
  tbl := PByte(PPointer(gGoodsCell)^);
  if tbl = nil then Exit;
  for g := 1 to 7 do
  begin
    avg := PLongInt(tbl + GOODS_AVG + (g - 1) * $30)^;
    price := PSingle(planet + PLANET_GOODS + g * 16)^;
    if avg > price then Result := Result or (1 shl g);
  end;
end;

{ revolution, step 3: the engine's final `switch` on the candidate (EAX = bl, ESI = the planet; `cmp eax,4 ; ja default`). The goods events of the new
  regime come from Lang for the slots 5..7 and the edited vanilla ones; otherwise the engine's switch runs. TAKEN = skip it. }
function RevEventsGate(cand, planet, a2: PtrUInt): LongInt; cdecl;
var e: LongInt; sc, su: Byte;
begin
  Result := GH_GATE_VANILLA;
  try
    e := LongInt(cand and $FF);
    if e > 4 then
    begin
      e := -1;
      if (gCand > 4) and (planet >= $10000) and (PByte(planet + PLANET_GOV)^ = Byte(gCand)) then e := gCand;
    end;
    if (e < 0) or (e >= GR_SLOTS) or (not gEv[e].Edited) then Exit;
    sc := gEv[e].Scarcity;
    su := gEv[e].Surplus;
    if gEv[e].Below then su := su or BelowAverageMask(planet);
    if sc <> 0 then GoodsEvent(gScarcityFn, planet, sc);
    if su <> 0 then GoodsEvent(gSurplusFn, planet, su);
    Result := GH_GATE_TAKEN;
  except
    LogProblem(gLog, 'exception in the goods events of a revolution -> the engine''s switch');
    Result := GH_GATE_VANILLA;
  end;
end;

{ ---- S4: shipyard, arms event, PlanetGov, the text loader ---------------------------------------------------------- }

type
  TFnRndFloat = function(seed: LongWord): Extended; register;      { TPlanet RndFloat_0_1: EAX = the planet's RandomState value, result in ST0 }

{ does the shipyard of `planet` refuse the hull type `hull` (0..5)?  Only called for a regime whose rules come from here. }
function YardDeny(planet: PtrUInt; gov, hull: LongInt): Boolean;
var chance: LongInt; seed: LongWord;
begin
  Result := False;
  if (gov < 0) or (gov >= GR_SLOTS) or (hull < 0) or (hull >= GR_HULLS) then Exit;
  if ((gYards[gov].Deny shr hull) and 1) <> 0 then Exit(True);
  chance := gYards[gov].Chance[hull];
  if (chance = 0) or (PByte(planet + $74)^ = 1) then Exit;            { owner Peleng (1) is never refused by chance }
  if chance >= 100 then Exit(True);
  if gRndFloat = 0 then Exit;
  seed := PLongWord(planet + $0C)^;
  Result := TFnRndFloat(Pointer(gRndFloat))(seed) < chance / 100;     { the engine's own rule: a random float below the chance }
end;

{ the first compare of the engine's hull loop: `cmp [esi+77h],0 ; jnz` (ESI = the planet, EBX = the hull type just drawn).
  A regime with rules from here: refused -> the engine's retry (ALT), else the engine's four regime blocks are skipped. }
function YardGate1(planet, hull, a2: PtrUInt): LongInt; cdecl;
var gov: LongInt;
begin
  Result := GH_GATE_VANILLA;
  if planet < $10000 then Exit;
  gov := PByte(planet + PLANET_GOV)^;
  if (gov >= GR_SLOTS) or (not gYards[gov].Edited) then Exit;
  try
    if YardDeny(planet, gov, LongInt(hull and $FF)) then Result := GH_GATE_ALT else Result := GH_GATE_TAKEN;
  except
    Result := GH_GATE_VANILLA;
  end;
end;

{ the other three compares: a regime with rules from here skips the engine's block }
function YardGateSkip(planet, a1, a2: PtrUInt): LongInt; cdecl;
var gov: LongInt;
begin
  Result := GH_GATE_VANILLA;
  if planet < $10000 then Exit;
  gov := PByte(planet + PLANET_GOV)^;
  if (gov < GR_SLOTS) and gYards[gov].Edited then Result := GH_GATE_TAKEN;
end;

{ `movzx eax,[ebx+77h] ; sub al,4 ; jnz skip` of the arms-shortage event (EBX = the planet): the event runs for the regimes of Lang }
function ArmsGate(planet, a1, a2: PtrUInt): LongInt; cdecl;
var gov: LongInt;
begin
  Result := GH_GATE_VANILLA;
  if planet < $10000 then Exit;
  gov := PByte(planet + PLANET_GOV)^;
  if (gov >= GR_SLOTS) or (not gArmsEd[gov]) then Exit;
  if gArms[gov] then Result := GH_GATE_FALL else Result := GH_GATE_TAKEN;
end;

{ SE_PlanetGov reads the script's number with `call ScriptVM_VarGet_Str` and stores it into the regime byte (`mov [ebx+77h], al`). A value above 15 would index
  past every table: it is refused (the regime stays). The hook is on the CALL, not on the store: the read-only path (`PlanetGov(planet)`, no second argument)
  jumps to the instruction after the store, so a patch over the store would be entered in the middle by every plain read (an access violation in the script VM).
  BUILD-SPECIFIC FACT: the value is AL, the planet is EBX (callee-saved, still the caller's at the shim entry). }
procedure PlanetGovGuard; assembler; nostackframe;
asm
  call dword ptr [gOrigPlanetGov]
  cmp  al, 15
  jbe  @ok
  mov  al, byte ptr [ebx+077h]
@ok:
  ret
end;

{ the loop `for i := 0 to 4 do if InternalName[i] = text then Government := i` of the planet text loader: `cmp esi,5 ; jnz loop` -> eight names }
function LoaderLoopGate(i, a1, a2: PtrUInt): LongInt; cdecl;
begin
  if i < GR_SLOTS then Result := GH_GATE_TAKEN else Result := GH_GATE_FALL;
end;

{ ---- S6: the names in the dialog rules, the script mask ---------------------------------------------------------- }

{ does the AnsiString (a pointer to its characters, the length is the dword before them) contain `needle` }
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

{ called after the engine's  MB_LStrPos('Democracy', text)  of a rule parser: `rule` = the rule record (ESI), `ofs` = the mask byte inside it, `hay` = the text.
  A regime tag found in the text sets its bit. The vanilla  `or byte [rule+ofs], 10h`  that follows is the engine's own. }
procedure RuleNamesCb(rule, hay: PtrUInt; ofs: LongInt); cdecl;
var i: LongInt;
begin
  if (gDeclared = 0) or (rule < $10000) or (hay < $10000) then Exit;
  try
    for i := GR_VANILLA to GR_SLOTS - 1 do
      if (gTagAnsi[i] <> '') and LStrContains(PAnsiChar(hay), gTagAnsi[i]) then
      begin
        RuleOr(rule + PtrUInt(ofs), Word(1 shl i));
        if i < EXT_FIRST then PByte(rule + PtrUInt(ofs))^ := PByte(rule + PtrUInt(ofs))^ or Byte(1 shl i)
        else PByte(rule + PtrUInt(ofs))^ := PByte(rule + PtrUInt(ofs))^ or $80;     { placeholder: the byte 0 would mean "any regime" }
      end;
  except
    LogProblem(gLog, 'exception while reading a regime name of a dialog rule');
  end;
end;

{ the replacement of the call:  EAX = needle, EDX = text, ESI = the rule record (BUILD-SPECIFIC FACT of the five sites, facts.src GovRule.*).
  The result of the engine's Pos is returned unchanged. One shim per mask offset. }
procedure RuleShim15; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $15
  push edx
  push ecx
  call RuleNamesCb
  add  esp, 12
  pop  eax
end;

procedure RuleShim2A; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $2A
  push edx
  push ecx
  call RuleNamesCb
  add  esp, 12
  pop  eax
end;

procedure RuleShim47; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $47
  push edx
  push ecx
  call RuleNamesCb
  add  esp, 12
  pop  eax
end;

procedure RuleShim5E; assembler; nostackframe;
asm
  push edx
  push esi
  call dword ptr [gOrigPos]
  pop  ecx
  pop  edx
  push eax
  push $5E
  push edx
  push ecx
  call RuleNamesCb
  add  esp, 12
  pop  eax
end;

{ DecodeScriptGovernmentMask: EAX = the value of a script planet binding -> AL = the mask (bit n = regime n). Value bit 0 clear = every regime
  (the declared ones too); bits 1..5 = the vanilla regimes, 6..8 = the regimes 5..7. Until a regime is declared the bits 6..8 are ignored like the engine does. }
function DecodeGovMask(value: LongWord): LongWord; register;
var m: LongWord; i, top: LongInt;
begin
  if (value and 1) = 0 then m := $1F or LongWord(gDeclared)
  else
  begin
    m := 0;
    if gDeclared <> 0 then top := 8 + 8 * Ord(gExtOk) else top := 5;       { value bits 1..16 = the regimes 0..15 }
    for i := 1 to top do
      if ((value shr i) and 1) <> 0 then m := m or LongWord(1 shl (i - 1));
  end;
  gLastFull := m and $FFFF;                  { the byte the engine stores is the low part; the rest goes to the side table (the store hook) }
  Result := m and $FF;
end;

procedure ScriptStoreCb(key, full: PtrUInt); cdecl;
begin
  ScrSet(key, Word(full and $FFE0));
end;

{ site: `mov edx,[esi+14h] ; mov [edx+ebx*8+7],al` after the call of the decoder (ESI = the loader, EBX = index*3) }
procedure ScriptStoreHook; assembler; nostackframe;
asm
  pushad
  pushfd
  mov  eax, dword ptr [esi+014h]
  lea  eax, dword ptr [eax+ebx*8+7]
  push dword ptr [gLastFull]
  push eax
  call ScriptStoreCb
  add  esp, 8
  popfd
  popad
  jmp  dword ptr [gOrigScriptStore]
end;

{ ---- S7: the evaluators of the masks: `cmp cl,7 ; ja Lx ; and ecx,7Fh ; bt [mask],ecx ; Lx: jnb fail`, ECX = the regime, EDX = the array, EAX = the index.
  A record with an entry in a side table is answered here for the regimes 5..15: the gate goes to ExtStub, which sets the carry flag that the `jnb`
  reads (carry set = in the set = the engine goes on, carry clear = not in the set). Anything else is the engine's. }
function ExtCore(site: LongInt; gov, rec: PtrUInt): LongInt;
var v: Word; found: Boolean;
begin
  Result := GH_GATE_VANILLA;
  gov := gov and $FF;
  if (not gExtOk) or (gov < GR_VANILLA) or (gov >= GR_SLOTS) then Exit;
  if site = 0 then found := ScrGet(rec, v) else found := RuleGet(rec, v);
  if not found then Exit;
  if ((v shr gov) and 1) <> 0 then gExtCf := 0 else gExtCf := 1;
  gExtTarget := gExtTargets[site];
  Result := GH_GATE_ALT;
end;

function GateExt0(gov, base, idx: PtrUInt): LongInt; cdecl;
begin Result := ExtCore(0, gov, base + idx * 8 + 7); end;
function GateExt1(gov, base, idx: PtrUInt): LongInt; cdecl;
begin Result := ExtCore(1, gov, base + idx * 4 + $15); end;
function GateExt2(gov, base, idx: PtrUInt): LongInt; cdecl;
begin Result := ExtCore(2, gov, base + idx * 4 + $2A); end;
function GateExt3(gov, base, idx: PtrUInt): LongInt; cdecl;
begin Result := ExtCore(3, gov, base + idx * 4 + $5E); end;
function GateExt4(gov, base, idx: PtrUInt): LongInt; cdecl;
begin Result := ExtCore(4, gov, base + idx * 4 + $47); end;

{ the compare sets the carry flag (gExtCf = 0 -> carry), the jump keeps the flags }
procedure ExtStub; assembler; nostackframe;
asm
  cmp  byte ptr [gExtCf], 1
  jmp  dword ptr [gExtTarget]
end;

function InstallExt: Boolean;
const
  PAT = '80 F9 07 77 ??';                               { cmp cl,7 ; ja short }
var i: LongInt; site: PtrUInt; ok: Boolean; fn: TSolGateFn;
begin
  Result := False;
  if not GeSymsOk(['SITE_GOVMASK_1', 'SITE_GOVMASK_2', 'SITE_GOVMASK_3', 'SITE_GOVMASK_4', 'SITE_GOVMASK_5', 'SITE_GOVSCRIPTSTORE']) then
  begin LogProblem(gLog, 'mask symbols missing -> the regimes 8..15 are not available'); Exit; end;
  ok := True;
  for i := 0 to 4 do
  begin
    site := GeSym('SITE_GOVMASK_' + IntToStr(i + 1));
    if (PByte(site)^ <> $80) or (PByte(site + 3)^ <> $77) then
    begin LogProblem(gLog, 'the mask evaluator ' + IntToStr(i + 1) + ' does not look as expected -> the regimes 8..15 are not available'); Exit; end;
    gExtTargets[i] := site + 5 + PtrUInt(PtrInt(PShortInt(site + 4)^));        { the ja goes to the jnb }
    case i of
      0: fn := @GateExt0;
      1: fn := @GateExt1;
      2: fn := @GateExt2;
      3: fn := @GateExt3;
    else fn := @GateExt4;
    end;
    ok := (SolHookGate(Api, 'GovRegime.Mask' + IntToStr(i + 1), GE_OWNER, site, PAT, fn, 'ecx edx eax', PtrUInt(@ExtStub)) = GH_OK) and ok;
  end;
  ok := (SolHookSiteAuto(Api, 'GovRegime.ScriptStore', GE_OWNER, GeSym('SITE_GOVSCRIPTSTORE'), '8B 56 14 88 44 DA 07', @ScriptStoreHook, @gOrigScriptStore) = GH_OK) and ok;
  Result := ok;
end;

function InstallRules: Boolean;
const
  NAMES: array[1..5] of AnsiString = ('SITE_GOVRULE_1', 'SITE_GOVRULE_2', 'SITE_GOVRULE_3', 'SITE_GOVRULE_4', 'SITE_GOVRULE_5');
var i: LongInt; shim: Pointer; ok: Boolean;
begin
  Result := False;
  if not GeSymsOk(['F_MB_LStrPos', 'F_DecodeScriptGovMask', 'SITE_GOVRULE_1', 'SITE_GOVRULE_2', 'SITE_GOVRULE_3', 'SITE_GOVRULE_4', 'SITE_GOVRULE_5']) then
  begin LogProblem(gLog, 'rule symbols missing -> the new regimes are not named in the dialog rules / script masks'); Exit; end;
  ok := True;
  for i := 1 to 5 do
  begin
    case i of
      1: shim := @RuleShim15;     { GovGreetings CurPlanetGovernment }
      2: shim := @RuleShim2A;     { GovGreetings ToPlanetGovernment }
      3: shim := @RuleShim47;     { ShipGreetings LastPlanetGovernment }
    else
      shim := @RuleShim5E;        { ShipGreetings ToPlanetGovernment (two places) }
    end;
    ok := (SolHookCallSite(Api, 'GovRegime.Rule' + IntToStr(i), GE_OWNER, GeSym(NAMES[i]), GeSym('F_MB_LStrPos'), shim, @gOrigPos) = GH_OK) and ok;
  end;
  ok := (SolHookEntryAuto(Api, 'GovRegime.ScriptMask', GE_OWNER, GeSym('F_DecodeScriptGovMask'), '', @DecodeGovMask, nil) = GH_OK) and ok;
  Result := ok;
end;

function InstallYard: Boolean;
const
  PAT_C0 = '80 7E 77 00 75 ??';
  PAT_C1 = '80 7E 77 01 75 ??';
  PAT_C3 = '80 7E 77 03 75 ??';
  PAT_C4 = '80 7E 77 04 75 ??';
  PAT_ARMS = '0F B6 43 77 2C 04 0F 85 ?? ?? ?? ??';
  PAT_LOOP = '83 FE 05 75 ??';
begin
  Result := False;
  if not GeSymsOk(['F_RndFloat01', 'F_VarGetStr', 'SITE_GOVYARD_1', 'SITE_GOVYARD_2', 'SITE_GOVYARD_3', 'SITE_GOVYARD_4', 'SITE_GOVYARD_RETRY',
                   'SITE_GOVARMS', 'SITE_GOVPLANETGOV', 'SITE_GOVLOADLOOP']) then
  begin LogProblem(gLog, 'shipyard / event symbols missing -> vanilla shipyard'); Exit; end;
  gRndFloat := GeSym('F_RndFloat01');
  Result := (SolHookGate(Api, 'GovRegime.Yard1', GE_OWNER, GeSym('SITE_GOVYARD_1'), PAT_C0, @YardGate1, 'esi ebx', GeSym('SITE_GOVYARD_RETRY')) = GH_OK);
  Result := (SolHookGate(Api, 'GovRegime.Yard2', GE_OWNER, GeSym('SITE_GOVYARD_2'), PAT_C1, @YardGateSkip, 'esi', 0) = GH_OK) and Result;
  Result := (SolHookGate(Api, 'GovRegime.Yard3', GE_OWNER, GeSym('SITE_GOVYARD_3'), PAT_C3, @YardGateSkip, 'esi', 0) = GH_OK) and Result;
  Result := (SolHookGate(Api, 'GovRegime.Yard4', GE_OWNER, GeSym('SITE_GOVYARD_4'), PAT_C4, @YardGateSkip, 'esi', 0) = GH_OK) and Result;
  Result := (SolHookGate(Api, 'GovRegime.Arms', GE_OWNER, GeSym('SITE_GOVARMS'), PAT_ARMS, @ArmsGate, 'ebx', 0) = GH_OK) and Result;
  Result := (SolHookCallSite(Api, 'GovRegime.PlanetGov', GE_OWNER, GeSym('SITE_GOVPLANETGOV'), GeSym('F_VarGetStr'), @PlanetGovGuard, @gOrigPlanetGov) = GH_OK) and Result;
  Result := (SolHookGate(Api, 'GovRegime.LoadLoop', GE_OWNER, GeSym('SITE_GOVLOADLOOP'), PAT_LOOP, @LoaderLoopGate, 'esi', 0) = GH_OK) and Result;
end;

function InstallRolls: Boolean;
const
  PAT_GEN  = 'A1 ?? ?? ?? ??';                          { mov eax, ds:[Galaxy cell] }
  PAT_ROLL = 'B3 04 A1 ?? ?? ?? ??';                    { mov bl,4 ; mov eax, g_PerRace_GameParams_p }
  PAT_CAND = '0F B6 94 D0 88 00 00 00 3B FA 7C ??';      { movzx edx,[eax+edx*8+88h] ; cmp edi,edx ; jl next }
  PAT_EV   = '83 F8 04 0F 87 ?? ?? ?? ??';               { cmp eax,4 ; ja default }
begin
  Result := False;
  if not GeSymsOk(['G_PlanetRacePirateFactor', 'G_GoodsParamsCell', 'F_ForceGoodsScarcity', 'F_ForceGoodsSurplus',
                   'SITE_GOVGEN_POST', 'SITE_GOVREV_ROLL', 'SITE_GOVREV_CAND', 'SITE_GOVREV_EVENTS']) then
  begin LogProblem(gLog, 'roll symbols missing -> vanilla rolls'); Exit; end;
  gRaceCell := GeSym('G_PlanetRacePirateFactor');
  gGoodsCell := GeSym('G_GoodsParamsCell');
  gScarcityFn := GeSym('F_ForceGoodsScarcity');
  gSurplusFn := GeSym('F_ForceGoodsSurplus');
  Result := (SolHookSiteAuto(Api, 'GovRegime.GenPost', GE_OWNER, GeSym('SITE_GOVGEN_POST'), PAT_GEN, @GenPostHook, @gOrigGenPost) = GH_OK);
  Result := (SolHookSiteAuto(Api, 'GovRegime.RevRoll', GE_OWNER, GeSym('SITE_GOVREV_ROLL'), PAT_ROLL, @RevRollHook, @gOrigRevRoll) = GH_OK) and Result;
  Result := (SolHookGate(Api, 'GovRegime.RevCand', GE_OWNER, GeSym('SITE_GOVREV_CAND'), PAT_CAND, @RevCandGate, 'ebx', 0) = GH_OK) and Result;
  Result := (SolHookGate(Api, 'GovRegime.RevEvents', GE_OWNER, GeSym('SITE_GOVREV_EVENTS'), PAT_EV, @RevEventsGate, 'eax esi', 0) = GH_OK) and Result;
end;

{ S3b: the two random regimes of the engine (a dominator on a research planet, the liberation of a pirate planet) }
function InstallReroll: Boolean;
begin
  Result := False;
  if not GeSymsOk(['F_RandRange', 'F_Rnd', 'SITE_GOVREROLL_DOMI', 'SITE_GOVREROLL_LIB']) then
  begin LogProblem(gLog, 'reroll symbols missing -> the engine''s random regimes (dominator / liberation)'); Exit; end;
  gRandRangeFn := GeSym('F_RandRange');
  gRndFn := GeSym('F_Rnd');
  GovRerollFn := @RerollImpl;                    { the NextDay port asks through gov_reroll }
  Result := (SolHookCallSite(Api, 'GovRegime.RerollDomi', GE_OWNER, GeSym('SITE_GOVREROLL_DOMI'), gRandRangeFn, @RerollDomiShim, @gOrigRerollDomi) = GH_OK);
  Result := (SolHookCallSite(Api, 'GovRegime.RerollLib', GE_OWNER, GeSym('SITE_GOVREROLL_LIB'), gRndFn, @RerollLibShim, @gOrigRerollLib) = GH_OK) and Result;
end;

function GovRegime_TagOf(slot: LongInt): WideString;
begin
  Result := NewsVanillaTag(slot);
  if (Result = '') and (slot >= GR_VANILLA) and (slot < GR_SLOTS) then Result := WideString(UTF8Decode(gTagAnsi[slot]));
end;

function GovRegime_Install: Boolean;
begin
  Result := False;
  gLog := LogChannel('GovRegime');
  if not GeSymsOk(['G_GovInfoCell', 'G_GovLegalCell', 'F_MB_Galaxy_Initialization']) then
  begin LogProblem(gLog, 'symbols missing -> vanilla regimes'); Exit; end;
  gCell := GeSym('G_GovInfoCell');
  if PPointer(gCell)^ = Pointer(@gTable[0]) then begin Result := True; Exit; end;      { installed already (a second Initialize) }
  gVanilla := PByte(PPointer(gCell)^);
  if not LooksVanilla(gVanilla) then
  begin LogProblem(gLog, 'the regime table does not look like the vanilla one -> vanilla regimes'); Exit; end;
  gLegalBase := PtrUInt(PPointer(GeSym('G_GovLegalCell'))^);
  LoadLegalVanilla;
  CopyVanilla;                                    { valid from the first read; rebuilt after every Lang reload }
  if not SolHookHasData(Api) then begin LogProblem(gLog, 'SolHook is older than API v7 (data cells) -> vanilla regimes'); Exit; end;
  Result := SolHookDataPtr(Api, 'GovRegime.Table', GE_OWNER, gCell, PtrUInt(gVanilla), @gTable[0]) = GH_OK;
  if not Result then begin LogProblem(gLog, 'the table cell could not be re-aimed -> vanilla regimes'); Exit; end;
  Result := LangReload_Subscribe(@OnLangReload);
  gExtOk := InstallExt;                           { before the first Rebuild decides which slots may be declared }
  Result := gExtOk and Result;
  Result := InstallLegalGates and Result;
  Result := InstallRolls and Result;
  Result := InstallReroll and Result;
  Result := InstallYard and Result;
  Result := InstallRules and Result;
end;

{$IFDEF GE_TESTHOOKS}
var
  gTestScarcity, gTestSurplus: Byte;
  gTestEvents: LongInt;

procedure TestGoodsEvent(planet: Pointer; flag: Byte; mask: Pointer); register;
begin
  Inc(gTestEvents);
  if gTestEvents = 1 then gTestScarcity := PByte(mask)^ else gTestSurplus := PByte(mask)^;
end;

var
  gTestRoll: LongInt = 0;

function TestRandRange(lo, hi: LongInt; state: Pointer): LongInt; register;
begin
  Result := gTestRoll;
end;

function TestRnd(lo, hi: LongInt; seed: LongWord): LongInt; register;
begin
  Result := gTestRoll;
end;

procedure TestLangSet(const lines: array of WideString);
var i: LongInt;
begin
  SetLength(gTestLang, Length(lines));
  for i := 0 to High(lines) do gTestLang[i] := lines[i];
end;

function GovRegime_SelfTest: LongInt;
var
  planet, rule: PByte;
  hayS: AnsiString;
  dummy: LongInt;
  legal: Boolean;
  e: PByte;
  saveSc, saveSu, saveRR, saveRn: PtrUInt;
begin
  Result := 1;
  if gCell = 0 then Exit;                                           { the entity is not installed }
  saveRR := 0; saveRn := 0;
  gTestOn := True;
  GetMem(planet, 512); FillChar(planet^, 512, 0);
  GetMem(rule, 256);   FillChar(rule^, 256, 0);
  saveSc := gScarcityFn; saveSu := gSurplusFn;
  try
    Inc(Result);                                                    { 2 }
    if PPointer(gCell)^ <> Pointer(@gTable[0]) then Exit;           { the cell is re-aimed at our table }

    { ---- no config: the table is the engine's, the gates leave the engine alone ---- }
    TestLangSet([]);
    Rebuild;
    Inc(Result);                                                    { 3 }
    if CompareByte(gTable[0], gVanilla^, GR_VANILLA * ENT_SIZE) <> 0 then Exit;
    Inc(Result);                                                    { 4 }
    planet[PLANET_GOV] := 3; planet[PLANET_RACE] := 2;
    if LegalVerdict(gLegalBase + 7 * 25 + 2 * 5, 3, legal) then Exit;           { regime 3 is the engine's }
    Inc(Result);                                                    { 5 }
    if not LegalVerdict(gLegalBase + 7 * 25 + 2 * 5, 6, legal) then Exit;       { an undeclared slot is answered here ... }
    Inc(Result);                                                    { 6 }
    if legal <> (PByte(gLegalBase + 7 * 25 + 2 * 5)^ <> 0) then Exit;          { ... like anarchy }
    Inc(Result);                                                    { 7 }
    if RevCandGate(2, 0, 0) <> GH_GATE_VANILLA then Exit;
    Inc(Result);                                                    { 8 }
    if DecodeGovMask(0) <> $1F then Exit;
    Inc(Result);                                                    { 9 }
    if DecodeGovMask(1 or (1 shl 6)) <> 0 then Exit;                { bit 6 is ignored until a regime is declared }

    { ---- a config: an edit, a new regime of every kind ---- }
    TestLangSet(['GovRegime.Enable=1',
      'GovRegime.Regime.4.Delta.0=20',
      'GovRegime.Regime.5.Tag=Technocracy', 'GovRegime.Regime.5.Base=3', 'Goverment.Type.5=Techno rule',
      'GovRegime.Regime.5.Quest.2=0.33', 'GovRegime.Regime.5.Price.1=1.5', 'GovRegime.Regime.5.Stock.7=0.25',
      'GovRegime.Regime.5.Legal.7.0=0',
      'GovRegime.Regime.5.Gen.0=97',
      'GovRegime.Regime.5.Revolution.Scarcity=1,2', 'GovRegime.Regime.5.Revolution.Surplus=5',
      'GovRegime.Regime.5.Shipyard.Deny=0,1', 'GovRegime.Regime.5.Shipyard.Chance.2=0',
      'GovRegime.Regime.5.Event.ArmsShortage=1',
      'GovRegime.Regime.12.Tag=Cybernetic', 'GovRegime.Regime.12.Base=2', 'Goverment.Type.12=Cyber rule',
      'GovRegime.Regime.12.Gen.1=94', 'GovRegime.Regime.12.Price.3=1.7']);
    Rebuild;
    Inc(Result);                                                    { 10 }
    if PShortInt(@gTable[4 * ENT_SIZE + ENT_DELTA])^ <> 20 then Exit;                   { the vanilla regime edited ... }
    Inc(Result);                                                    { 11 }
    if PShortInt(gVanilla + 4 * ENT_SIZE + ENT_DELTA)^ <> 15 then Exit;                  { ... the engine's own table is untouched }
    Inc(Result);                                                    { 12 }
    e := @gTable[5 * ENT_SIZE];
    if (PShortInt(e + ENT_DELTA)^ <> 10) or (PShortInt(e + ENT_DELTA + 1)^ <> -20) then Exit;   { starts from the republic }
    Inc(Result);                                                    { 13 }
    if Abs(PSingle(e + ENT_QUEST + 2 * 4)^ - 0.33) > 1e-5 then Exit;
    Inc(Result);                                                    { 14 }
    if Abs(PDouble(e + ENT_GOODS + 1 * GOODS_SIZE)^ - 1.5) > 1e-9 then Exit;
    Inc(Result);                                                    { 15 }
    if Abs(PDouble(e + ENT_GOODS + 7 * GOODS_SIZE + 8)^ - 0.25) > 1e-9 then Exit;
    Inc(Result);                                                    { 16 }
    if PPointer(e + ENT_NAME)^ = nil then Exit;
    Inc(Result);                                                    { 17 }
    if WideString(PWideChar(PPointer(e + ENT_NAME)^)) <> 'Technocracy' then Exit;
    Inc(Result);                                                    { 18 }
    if WideString(PWideChar(PPointer(e + ENT_DISP)^)) <> 'Techno rule' then Exit;
    Inc(Result);                                                    { 19 }
    if WideString(PWideChar(PPointer(@gTable[6 * ENT_SIZE + ENT_NAME])^)) <> UNUSED_NAME then Exit;   { an undeclared slot matches no text }

    { legality }
    Inc(Result);                                                    { 20 }
    if (not LegalVerdict(gLegalBase + 7 * 25 + 0 * 5, 5, legal)) or legal then Exit;     { goods 7, race 0: refused }
    Inc(Result);                                                    { 21 }
    if (not LegalVerdict(gLegalBase + 7 * 25 + 1 * 5, 5, legal)) or (legal <> (PByte(gLegalBase + 7 * 25 + 1 * 5 + 3)^ <> 0)) then Exit;   { the rest = the republic }
    Inc(Result);                                                    { 22 }
    if GateIsLegalNz(gLegalBase + 7 * 25, 5, 0) <> GH_GATE_FALL then Exit;               { cmp 0 ; jnz: illegal -> not taken }
    Inc(Result);                                                    { 23 }
    if GateIsLegalZ(gLegalBase + 7 * 25, 5, 0) <> GH_GATE_TAKEN then Exit;               { cmp 0 ; jz: illegal -> taken }
    Inc(Result);                                                    { 24 }
    if GateIsOneZ(gLegalBase + 7 * 25, 5, 0) <> GH_GATE_FALL then Exit;                  { cmp 1 ; jz: illegal -> not taken }
    Inc(Result);                                                    { 25 }
    if GateIsLegalNz(gLegalBase + 7 * 25 + 5, 2, 0) <> GH_GATE_VANILLA then Exit;       { an unedited vanilla regime: the engine decides }

    { rolls }
    planet[PLANET_RACE] := 0;
    Inc(Result);                                                    { 26 }
    if PickFor(PtrUInt(planet), 99) <> 5 then Exit;
    Inc(Result);                                                    { 27 }
    if PickFor(PtrUInt(planet), 96) <> 4 then Exit;
    Inc(Result);                                                    { 28 }
    if PickFor(PtrUInt(planet), 91) <> 3 then Exit;
    Inc(Result);                                                    { 29 }
    if PickFor(PtrUInt(planet), 5) <> -1 then Exit;
    Inc(Result);                                                    { 30 }
    RevRollCb(PtrUInt(planet), 99, PtrUInt(rule) + 128);            { frame slots: [frame-1] and [frame-17h] of a fake frame }
    if (gCand <> 5) or (rule[127] <> 5) or (rule[128 - $17] <> 6) then Exit;
    Inc(Result);                                                    { 31 }
    if (RevCandGate(4, 0, 0) <> GH_GATE_TAKEN) or (RevCandGate(0, 0, 0) <> GH_GATE_TAKEN) then Exit;     { the vanilla loop finds nobody ... }
    RevRollCb(PtrUInt(planet), 96, PtrUInt(rule) + 128);
    Inc(Result);                                                    { 32 }
    if (gCand <> 4) or (RevCandGate(4, 0, 0) <> GH_GATE_FALL) or (RevCandGate(3, 0, 0) <> GH_GATE_TAKEN) then Exit;   { ... or the one the roll gave }

    { the goods events of a revolution (the engine's two functions are replaced by recorders) }
    gScarcityFn := PtrUInt(@TestGoodsEvent); gSurplusFn := PtrUInt(@TestGoodsEvent);
    gTestEvents := 0; gTestScarcity := 0; gTestSurplus := 0;
    planet[PLANET_GOV] := 5; gCand := 5;
    Inc(Result);                                                    { 33 }
    if RevEventsGate($FF, PtrUInt(planet), 0) <> GH_GATE_TAKEN then Exit;
    Inc(Result);                                                    { 34 }
    if (gTestEvents <> 2) or (gTestScarcity <> $06) or (gTestSurplus <> $20) then Exit;
    Inc(Result);                                                    { 35 }
    if RevEventsGate(3, PtrUInt(planet), 0) <> GH_GATE_VANILLA then Exit;       { the republic without an edit: the engine's switch }
    planet[PLANET_GOV] := 0;
    Inc(Result);                                                    { 36 }
    if RevEventsGate($FF, PtrUInt(planet), 0) <> GH_GATE_VANILLA then Exit;     { the engine's fallback: nothing }

    { shipyard }
    planet[PLANET_GOV] := 5;
    Inc(Result);                                                    { 37 }
    if YardGate1(PtrUInt(planet), 0, 0) <> GH_GATE_ALT then Exit;               { hulls 0 and 1 refused }
    Inc(Result);                                                    { 38 }
    if YardGate1(PtrUInt(planet), 2, 0) <> GH_GATE_TAKEN then Exit;
    Inc(Result);                                                    { 39 }
    if YardGateSkip(PtrUInt(planet), 0, 0) <> GH_GATE_TAKEN then Exit;
    planet[PLANET_GOV] := 2;
    Inc(Result);                                                    { 40 }
    if (YardGate1(PtrUInt(planet), 0, 0) <> GH_GATE_VANILLA) or (YardGateSkip(PtrUInt(planet), 0, 0) <> GH_GATE_VANILLA) then Exit;

    { arms shortage }
    planet[PLANET_GOV] := 5;
    Inc(Result);                                                    { 41 }
    if ArmsGate(PtrUInt(planet), 0, 0) <> GH_GATE_FALL then Exit;
    planet[PLANET_GOV] := 4;
    Inc(Result);                                                    { 42 }
    if ArmsGate(PtrUInt(planet), 0, 0) <> GH_GATE_VANILLA then Exit;

    { the dialog rules and the script masks }
    hayS := 'Technocracy,Monarchy';
    RuleNamesCb(PtrUInt(rule), PtrUInt(PAnsiChar(hayS)), $15);
    Inc(Result);                                                    { 43 }
    if rule[$15] <> $20 then Exit;
    hayS := 'Monarchy only';
    RuleNamesCb(PtrUInt(rule), PtrUInt(PAnsiChar(hayS)), $2A);
    Inc(Result);                                                    { 44 }
    if rule[$2A] <> 0 then Exit;
    Inc(Result);                                                    { 45 }
    if DecodeGovMask(0) <> ($1F or $20) then Exit;                  { "every regime" includes the declared one }
    Inc(Result);                                                    { 46 }
    if DecodeGovMask(1 or (1 shl 6) or (1 shl 2)) <> ($20 or $02) then Exit;
    Inc(Result);                                                    { 47 }
    if DecodeGovMask(1 or (1 shl 7)) <> $40 then Exit;             { the bit of an undeclared regime is the script's own business: it is set }

    { ---- S7: the regime 12 ---- }
    Inc(Result);                                                    { 48 }
    if not gExtOk then Exit;
    Inc(Result);                                                    { 49 }
    if ((gDeclared shr 12) and 1) = 0 then Exit;
    Inc(Result);                                                    { 50 }
    if (WideString(PWideChar(PPointer(@gTable[12 * ENT_SIZE + ENT_NAME])^)) <> 'Cybernetic') or
       (WideString(PWideChar(PPointer(@gTable[12 * ENT_SIZE + ENT_DISP])^)) <> 'Cyber rule') then Exit;
    Inc(Result);                                                    { 51 }
    if Abs(PDouble(@gTable[12 * ENT_SIZE + ENT_GOODS + 3 * GOODS_SIZE])^ - 1.7) > 1e-9 then Exit;
    Inc(Result);                                                    { 52 }
    planet[PLANET_RACE] := 1;
    if PickFor(PtrUInt(planet), 94) <> 12 then Exit;
    FillChar(rule^, 256, 0);
    hayS := 'Cybernetic';
    RuleNamesCb(PtrUInt(rule), PtrUInt(PAnsiChar(hayS)), $15);
    Inc(Result);                                                    { 53 }
    if rule[$15] <> $80 then Exit;                                  { the placeholder bit: the byte 0 would mean "any regime" }
    Inc(Result);                                                    { 54 }
    if (GateExt1(12, PtrUInt(rule), 0) <> GH_GATE_ALT) or (gExtCf <> 0) then Exit;          { in the set }
    Inc(Result);                                                    { 55 }
    if (GateExt1(11, PtrUInt(rule), 0) <> GH_GATE_ALT) or (gExtCf <> 1) then Exit;          { not in the set }
    Inc(Result);                                                    { 56 }
    if (GateExt1(7, PtrUInt(rule), 0) <> GH_GATE_ALT) or (gExtCf <> 1) then Exit;           { the placeholder bit does not make regime 7 a member }
    Inc(Result);                                                    { 57 }
    if (GateExt1(3, PtrUInt(rule), 0) <> GH_GATE_VANILLA) or (GateExt2(12, PtrUInt(rule), 0) <> GH_GATE_VANILLA) then Exit;   { vanilla regime / no entry }
    Inc(Result);                                                    { 58 }
    if (DecodeGovMask(1 or (1 shl 13)) <> 0) or (gLastFull <> $1000) then Exit;
    ScriptStoreCb(PtrUInt(rule) + 3 * 8 + 7, gLastFull);
    Inc(Result);                                                    { 59 }
    if (GateExt0(12, PtrUInt(rule), 3) <> GH_GATE_ALT) or (gExtCf <> 0) then Exit;
    Inc(Result);                                                    { 60 }
    if (GateExt0(13, PtrUInt(rule), 3) <> GH_GATE_ALT) or (gExtCf <> 1) then Exit;
    Inc(Result);                                                    { 61 }
    DecodeGovMask(0);
    if (gLastFull and $1000) = 0 then Exit;                         { "every regime" includes the declared ones }
    ScrSet(PtrUInt(rule) + 3 * 8 + 7, 0);

    { ---- percents per race (Roll): race 2 = 40 % Monarchy, 35 % Republic, 15 % Democracy, 10 % Technocracy ---- }
    TestLangSet(['GovRegime.Enable=1', 'GovRegime.Regime.5.Tag=Technocracy', 'GovRegime.Regime.5.Base=3',
      'GovRegime.Roll.2.Monarchy=40', 'GovRegime.Roll.2.Republic=35', 'GovRegime.Roll.2.Democracy=15', 'GovRegime.Roll.2.Technocracy=10',
      'GovRegime.Roll.3.Monarchy=60', 'GovRegime.Roll.3.Democracy=30']);        { race 3 sums to 90: the block is refused }
    Rebuild;
    planet[PLANET_RACE] := 2;
    Inc(Result);                                                    { 62 }
    { the engine rolls 0..100 (101 values): the cumulative shares 10, 25, 60, 100 become 10, 25, 61, 101 rolls from the top }
    if (PickFor(PtrUInt(planet), 100) <> 5) or (PickFor(PtrUInt(planet), 91) <> 5) or (PickFor(PtrUInt(planet), 90) <> 4) then Exit;
    Inc(Result);                                                    { 63 }
    if (PickFor(PtrUInt(planet), 76) <> 4) or (PickFor(PtrUInt(planet), 75) <> 3) or (PickFor(PtrUInt(planet), 40) <> 3) or
       (PickFor(PtrUInt(planet), 39) <> 2) or (PickFor(PtrUInt(planet), 0) <> 2) then Exit;
    planet[PLANET_RACE] := 3;
    Inc(Result);                                                    { 64 }
    if PickFor(PtrUInt(planet), 99) <> 4 then Exit;                 { the refused block leaves the engine's thresholds (democracy 70 for race 3) }

    { the random regimes of the engine (a dominator on a research planet, a liberated pirate planet): the pick follows the Lang rolls of the race }
    saveRR := gRandRangeFn; saveRn := gRndFn;
    gRandRangeFn := PtrUInt(@TestRandRange); gRndFn := PtrUInt(@TestRnd);
    planet[PLANET_RACE] := 2;
    gTestRoll := 100;
    Inc(Result);                                                    { 65 }
    if (RerollImpl(PtrUInt(planet), 1, GOVREROLL_DOMINATOR) <> 5) or (RerollImpl(PtrUInt(planet), 1, GOVREROLL_LIBERATED) <> 5) then Exit;
    gTestRoll := 0;
    Inc(Result);                                                    { 66 }
    if (RerollImpl(PtrUInt(planet), 4, GOVREROLL_DOMINATOR) <> 2) or (RerollImpl(PtrUInt(planet), 4, GOVREROLL_LIBERATED) <> 2) then Exit;
    planet[PLANET_RACE] := 3; gTestRoll := 99;                      { the refused block of race 3: the engine's thresholds (democracy 70) decide }
    Inc(Result);                                                    { 67 }
    if RerollImpl(PtrUInt(planet), 1, GOVREROLL_DOMINATOR) <> 4 then Exit;
    Inc(Result);                                                    { 68 }
    if (RerollImpl(PtrUInt(planet), 9, GOVREROLL_DOMINATOR) <> 9) then Exit;                  { not a vanilla draw: left alone }
    gGenActive := False;
    Inc(Result);                                                    { 69 }
    planet[PLANET_RACE] := 2; gTestRoll := 100;
    if RerollImpl(PtrUInt(planet), 1, GOVREROLL_DOMINATOR) <> 1 then Exit;                    { no rolls from Lang: the engine's draw stands }
    Inc(Result);                                                    { 70 }
    if GovReroll(PtrUInt(planet), 2, GOVREROLL_DOMINATOR) <> 2 then Exit;                     { the seam gives the same answer }
  finally
    if saveRR <> 0 then begin gRandRangeFn := saveRR; gRndFn := saveRn; end;
    gScarcityFn := saveSc; gSurplusFn := saveSu;
    TestLangSet([]);
    try Rebuild; except end;
    gTestOn := False;
    FreeMem(planet); FreeMem(rule);
  end;
  Result := 0;
end;
{$ENDIF}

end.
