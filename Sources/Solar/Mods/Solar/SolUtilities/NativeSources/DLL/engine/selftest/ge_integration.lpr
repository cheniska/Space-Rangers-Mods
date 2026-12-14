program ge_integration;
{ Integration test of SolHook + SolEngine against a memory copy of the REAL Rangers.exe image.

  The test exe is linked at a high image base, so 0x400000 is free: the game's image is laid out
  there (headers + sections by RVA), then SolHook and SolEngine are loaded
  exactly as the Xeno loader would and SolEngine.Initialize is called. Checks the whole chain:
  symbol table -> resolver -> SolEngine -> SolHook patcher, on the real VMT/slot layout of the game.
  Script optimization tests also EXECUTE selected retail functions. Their fixture-only
  allocation/copy leaves avoid unmapped RTL imports; they are not a game-session test.

  BUILD-INDEPENDENT (rewritten 2026-10-14 for the O+ build): the test holds NO game address. What it asserts comes from SolHook's
  own registry (SolHook.log: one line per hook, `name @addr installed | skipped: <why>`):
    - every hook SolEngine tries must be `installed`, except the ones listed in ALLOWED_SKIPPED (lazy / optional by design);
    - the total number of installed hooks is printed, and must not fall below MIN_INSTALLED;
    - a hook that reports skipped with a byte mismatch / bad spec / write failure is a FAIL (the report names it).
  Exit code 0 = all passed. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$IMAGEBASE $10000000}      { keep 0x400000 free for the game image }

uses Windows, xeno_api, gh_types;

const
  GAME_BASE = $400000;
  EXE_DEFAULT = 'E:\disasm2500\Rangers.exe';       { env SOL_EXE overrides: check_build.ps1 -Exe }

type
  TInitFn = function(host: PXenoPluginHostV1): LongWord; stdcall;

const
  { the classes of tools\gen_equip_kinds.py: the suffix of the hook names (Hook, Engine, Fuel ...) and the hooks every class has }
  KIND_CLASSES: array[0..6] of string = ('CargoHook', 'Engine', 'FuelTanks', 'Radar', 'Scaner', 'RepairRobot', 'DefGenerator');   { T<name> = the class }
  KIND_SUFFIX: array[0..6] of string = ('Hook', 'Engine', 'Fuel', 'Radar', 'Scaner', 'Droid', 'DefGen');
  KIND_HOOKS: array[0..4] of string = ('Save', 'Load', 'Init', 'Info', 'Create');
  SHARED_HOOKS: array[0..10] of string = ('Clone', 'ShopOffer', 'Compat', 'ApplySpecial', 'RemoveSpecial', 'CanHandle', 'LocText', 'BrokenBattle',
                                          'BrokenUse', 'BrokenForce', 'Condition');

var
  fails: Integer = 0;

function IStr(v: LongInt): string;
begin
  Str(v, Result);
end;

procedure Check(cond: Boolean; const what: string);
begin
  if cond then WriteLn('PASS  ', what) else begin WriteLn('FAIL  ', what); Inc(fails); end;
end;


var evHits, evSum: LongInt;
  hname: string;
  ki: Integer;

procedure EvHandlerA(a, b: PtrUInt); cdecl;
begin Inc(evHits); Inc(evSum, LongInt(a + b)); end;

procedure EvHandlerB(a, b: PtrUInt); cdecl;
begin Inc(evHits); Inc(evSum, LongInt(a * b)); end;

procedure HostLog(pluginId, msg: PWideChar); stdcall;
begin
  WriteLn('      [host.log] ', UnicodeString(pluginId), ': ', UnicodeString(msg));
end;

function ReadAll(const path: UnicodeString; out buf: PByte; out size: DWORD): Boolean;
var h: THandle; nr: DWORD;
begin
  Result := False; buf := nil; size := 0;
  h := CreateFileW(PWideChar(path), GENERIC_READ, FILE_SHARE_READ, nil, OPEN_EXISTING, 0, 0);
  if h = INVALID_HANDLE_VALUE then Exit;
  size := GetFileSize(h, nil);
  GetMem(buf, size);
  Result := ReadFile(h, buf^, size, nr, nil) and (nr = size);
  CloseHandle(h);
end;

{ ---- the registry (SolHook.log) ------------------------------------------------------------------------------- }
const
  MIN_INSTALLED = 90;
  DIALOG_SITES: array[0..7] of string = ('TfGov.MainPanelKeyDown', 'TfRuinsTalk.MainPanelKeyDown',
    'TfTalk.MainPanelKeyDown', 'TfPlanetQuest.QuestKeyDown', 'TObjectGI.BroadcastKeyUp',
    'TLabelGI.SetText', 'TfCfgSettings.AddOptionLabel', 'TfCfgSettings.ApplyClicked');
  { skip reasons that are not failures: a hook asked for twice (the second Initialize) is refused as a duplicate on purpose }
  ALLOWED_SKIPPED: array[0..0] of string = ('duplicate name/address');

var
  installedCount: LongInt = 0;
  installedBefore: LongInt = 0;
  logRoot: UnicodeString = '';

function ReadText(const path: UnicodeString): string;
var h: THandle; sz, nr: DWORD; b: PAnsiChar;
begin
  Result := '';
  h := CreateFileW(PWideChar(path), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
  if h = INVALID_HANDLE_VALUE then Exit;
  sz := GetFileSize(h, nil);
  if sz > 0 then
  begin
    GetMem(b, sz + 1);
    if ReadFile(h, b^, sz, nr, nil) then begin b[nr] := #0; Result := string(PAnsiChar(b)); end;
    FreeMem(b);
  end;
  CloseHandle(h);
end;

function FunctionAddress(const table, symbol: string; const kind: string = 'func'): PtrUInt;
var p, q, k, code: Integer; line: string;
begin
  Result := 0;
  p := Pos(kind + '|' + symbol + '|', table);
  if p = 0 then Exit;
  line := Copy(table, p, Length(table));
  q := Pos(#10, line);
  if q > 0 then SetLength(line, q - 1);
  k := Length(line);
  while (k > 0) and (line[k] <> '|') do Dec(k);
  if k = 0 then Exit;
  Val('$' + Copy(line, k + 1, Length(line)), Result, code);
  if code <> 0 then Result := 0;
end;

function Allowed(const nm: string): Boolean;
var i: Integer;
begin
  Result := False;
  for i := 0 to High(ALLOWED_SKIPPED) do
    if (ALLOWED_SKIPPED[i] <> '') and (Pos(ALLOWED_SKIPPED[i], nm) > 0) then Exit(True);
end;

{ is there a log line containing both `a` and `b` }
function LineHas(const txt, a, b: string): Boolean;
var p, q: Integer; ln: string;
begin
  Result := False;
  p := 1;
  while p <= Length(txt) do
  begin
    q := p;
    while (q <= Length(txt)) and (txt[q] <> #10) do Inc(q);
    ln := Copy(txt, p, q - p);
    if (Pos(a, ln) > 0) and (Pos(b, ln) > 0) then Exit(True);
    p := q + 1;
  end;
end;

{ every hook line of SolHook.log: `HH:MM:SS.mmm [owner] name @$ADDR installed ...` or `... skipped: <reason>` }
procedure CheckRegistry(const stage: string);
var txt, ln: string; i, st, nInst, nSkip, nBad: Integer; p: Integer;
begin
  txt := ReadText(logRoot + 'SolHook.log');
  nInst := 0; nSkip := 0; nBad := 0; st := 1;
  for i := 1 to Length(txt) + 1 do
  begin
    if (i <= Length(txt)) and (txt[i] <> #10) then Continue;
    ln := Copy(txt, st, i - st); st := i + 1;
    p := Pos(' @$', ln);
    if p = 0 then Continue;
    if Pos(' installed', ln) > p then Inc(nInst)
    else if Pos(' skipped', ln) > p then
    begin
      Inc(nSkip);
      if not Allowed(ln) then
      begin Inc(nBad); WriteLn('      SKIPPED: ', Copy(ln, 14, 220)); end;
    end;
  end;
  installedCount := nInst;
  WriteLn('      registry ', stage, ': ', nInst, ' installed, ', nSkip, ' skipped');
  Check(nBad = 0, 'registry ' + stage + ': no hook is skipped unexpectedly (' + IStr(nBad) + ' unexpected)');
  Check(nInst >= MIN_INSTALLED, 'registry ' + stage + ': at least ' + IStr(MIN_INSTALLED) + ' hooks installed (' + IStr(nInst) + ')');
end;

type
  TTestFn = function: LongInt; cdecl;
  TQueryFn = function(info: PXenoPluginInfoV1): DWORD; stdcall;
  TGetApiFn = function: PSolHookApi; cdecl;

var
  mapZoomFn, mapLoupeFn: TTestFn;
  queryFn: TQueryFn;
  info: XenoPluginInfoV1;
  hHook: HMODULE; hookApi: PSolHookApi; evId: LongInt;
  restInstall, stageInstall, spriteInstall, innerInstall, alphaInstall, jumpAbiTest, govFn, ecoFn, raceFn, gtFn: TTestFn;
  govRes, ecoRes, raceRes, gtRes: LongInt;
  fbuf: PByte; fsize: DWORD; img: PByte;
  nt, opt, sh, i, nsec, optSize, imgSize, hdrSize, rva, rs, raw: LongWord;
  root, dllPath: UnicodeString;
  buf: array[0..519] of WideChar;
  host: XenoPluginHostV1;
  hEng: HMODULE; init: TInitFn; r: LongWord;
  mbi: TMemoryBasicInformation;
  EXE_PATH: AnsiString;
  tamperVa: LongWord; vcode: LongInt; tamperGroup, logTxt: string; tenv: array[0..63] of AnsiChar;
  envBuf: array[0..519] of AnsiChar;
  dialogVa: array[0..7] of PtrUInt;
  dialogBefore: array[0..7] of Byte;
  dialogSupported: Boolean;
  dialogFn: TTestFn;
  dialogCode, di, dp, dj: LongInt;
  dialogTable, dialogLine: string;
  safetyVa: array[0..3] of PtrUInt;
  safetyBefore: array[0..3] of LongWord;
  portraitVa: array[0..3] of PtrUInt;
  portraitBefore: array[0..3] of Byte;
  spawnCountVa: PtrUInt;
  spawnCountBefore: LongWord;
  shopRandomVa, shopRefreshVa, stationTargetVa, stationRefreshVa, stationSourceVa: PtrUInt;
  planetlessLabelVa: PtrUInt;
  stationPositionVa: PtrUInt;
  stationSpawnGateVa, stationSpawnNextVa: PtrUInt;
  planetlessPatrolVa, planetlessArrivalVa: PtrUInt;
  planetlessGenerateVa, planetlessOrbitVa, planetlessInvestmentVa, planetlessAcceptVa: PtrUInt;
  shopRandomBefore, stationSourceBefore: LongWord;
  kellerVa, planetRelationsVa, spaceCloseVa, sectorDestroyVa: PtrUInt;
  kellerBefore: Byte;
  oldJumpVa: PtrUInt;
  routeClickVa: PtrUInt;
  compileCleanupSite: array[0..1] of PtrUInt;
  compileCleanupRel: array[0..1] of LongInt;
  variantVisualVa: array[0..9] of PtrUInt;
  variantVisualBefore: array[0..9] of Byte;
const
  COMPILE_CLEANUP_SITES: array[0..1] of string = ('ScriptOpt.CompileErrorCall','ScriptOpt.UiInitializeCall');
  COMPILE_CLEANUP_TARGETS: array[0..1] of string = ('ScriptOpt.RaiseWideError','TScriptGICacheUnit.Initialize');
  VARIANT_VISUAL_SITES: array[0..9] of string = (
    'TEquipment.GetBitmapResourceName', 'THull.GetBitmapResourceName',
    'TEquipment.GetDisplayName', 'THull.GetDisplayName',
    'F_TShip_PrepareTurnMovement', 'TGalaxy.CreateJumpGate',
    'TGalaxy.ClearJumpGates', 'TGateSE.AttachToSpace',
    'TGateEffectSE.AttachToSpace', 'TRotateImageGaiGI.SetImage');
  VARIANT_VISUAL_HOOKS: array[0..9] of string = (
    'EquipVariant.Bitmap', 'EquipVariant.HullBitmap',
    'EquipVariant.Name', 'EquipVariant.HullName',
    'HyperVisual.Prepare', 'HyperVisual.Create',
    'HyperVisual.Clear', 'HyperVisual.AttachGate',
    'HyperVisual.AttachEffect', 'HyperVisual.SetImage');
  PORTRAIT_SITES: array[0..3] of string = ('TShip.GetCaptainPortraitResourceBase',
    'TPlanet.GetGovernmentPortraitGraph','TDataEC.FindEntryByPath','TDataEC.ReadBufferByPath');
  SAFETY_SITES: array[0..3] of string = ('TfMainForm.NewGameClicked', 'TfMainForm.LoadGameClicked', 'TfMainForm.MainPanelKeyDown', 'SITE_MAP_PREVIEW_COPY');
begin
  EXE_PATH := EXE_DEFAULT;
  if GetEnvironmentVariableA('SOL_EXE', @envBuf[0], SizeOf(envBuf)) > 0 then EXE_PATH := AnsiString(PAnsiChar(@envBuf[0]));
  WriteLn('exe under test: ', EXE_PATH);
  if not ReadAll(UnicodeString(EXE_PATH), fbuf, fsize) then begin WriteLn('cannot read ', EXE_PATH); Halt(2); end;
  nt := PLongWord(fbuf + $3C)^;
  nsec := PWord(fbuf + nt + 6)^;
  optSize := PWord(fbuf + nt + 20)^;
  opt := nt + 24;
  imgSize := PLongWord(fbuf + opt + 56)^;
  hdrSize := PLongWord(fbuf + opt + 60)^;
  sh := opt + optSize;

  img := VirtualAlloc(Pointer(GAME_BASE), imgSize, MEM_COMMIT or MEM_RESERVE, PAGE_EXECUTE_READWRITE);
  if PtrUInt(img) <> GAME_BASE then      { the range may already be RESERVED by the process: commit into it }
    img := VirtualAlloc(Pointer(GAME_BASE), imgSize, MEM_COMMIT, PAGE_EXECUTE_READWRITE);
  if PtrUInt(img) <> GAME_BASE then
  begin
    VirtualQuery(Pointer(GAME_BASE), mbi, SizeOf(mbi));
    WriteLn('SKIP: cannot reserve 0x400000 in the test process (err ', GetLastError, '); exe module at ',
            HexStr(Int64(GetModuleHandleW(nil)), 8), '; region there: base ', HexStr(Int64(PtrUInt(mbi.AllocationBase)), 8),
            ' state ', HexStr(mbi.State, 4), ' size ', HexStr(Int64(mbi.RegionSize), 8));
    Halt(3);
  end;
  Move(fbuf^, img^, hdrSize);
  for i := 0 to nsec - 1 do
  begin
    rva := PLongWord(fbuf + sh + i * 40 + 12)^;
    rs  := PLongWord(fbuf + sh + i * 40 + 16)^;
    raw := PLongWord(fbuf + sh + i * 40 + 20)^;
    if (rs > 0) and (raw + rs <= fsize) and (rva + rs <= imgSize) then Move((fbuf + raw)^, (img + rva)^, rs);
  end;
  WriteLn('game image mapped at ', HexStr(GAME_BASE, 8), ', ', imgSize, ' bytes');
  GetModuleFileNameW(0, @buf[0], 520);
  root := UnicodeString(PWideChar(@buf[0]));
  while (root <> '') and (root[Length(root)] <> '\') do Delete(root, Length(root), 1);
  dialogTable := ReadText(root + 'SolSymbols.' + HexStr(PLongWord(fbuf + nt + 8)^,8) + '.gsym');
  { SOL_TAMPER_SYMBOL=<name> SOL_TAMPER_GROUP=<group>: flip one byte INSIDE a hooked function of the memory image, then expect the build check to
    switch that hook group off (no hook of it installed, the others unaffected). The message box is suppressed in tests. }
  tamperVa := 0; tamperGroup := '';
  if GetEnvironmentVariableA('SOL_TAMPER', @tenv[0], SizeOf(tenv)) > 0 then Val('$' + string(PAnsiChar(@tenv[0])), tamperVa, vcode);
  if GetEnvironmentVariableA('SOL_TAMPER_SYMBOL', @tenv[0], SizeOf(tenv)) > 0 then
  begin
    tamperVa := FunctionAddress(dialogTable, string(PAnsiChar(@tenv[0])));
    Check(tamperVa <> 0, 'tamper function resolves in this build');
    if tamperVa = 0 then Halt(2);
    Inc(tamperVa, $18); { beyond the entry signature, within CalcShopCapacity }
  end;
  if GetEnvironmentVariableA('SOL_TAMPER_GROUP', @tenv[0], SizeOf(tenv)) > 0 then tamperGroup := string(PAnsiChar(@tenv[0]));
  SetEnvironmentVariableA('SOL_NO_MESSAGEBOX', '1');
  if tamperVa <> 0 then
  begin
    PByte(img + (tamperVa - GAME_BASE))^ := PByte(img + (tamperVa - GAME_BASE))^ xor $FF;
    WriteLn('TAMPER: byte at ', HexStr(tamperVa, 8), ' flipped; expecting group "', tamperGroup, '" to be switched off');
  end;


  logRoot := root;
  DeleteFileW(PWideChar(logRoot + 'SolHook.log'));
  FillChar(host, SizeOf(host), 0);
  host.size := SizeOf(host);
  host.apiVersion := 1;
  host.gameModule := GAME_BASE;
  host.gameRoot := PWideChar(root);
  host.pluginRoot := PWideChar(root);
  host.log := @HostLog;

  { SolEngine sorts BEFORE SolHook (the loader's order): load only SolEngine; it connects to SolHook itself }
  dllPath := root + 'SolEngine.XenoPlugin.dll';
  hEng := LoadLibraryW(PWideChar(dllPath));
  Check(hEng <> 0, 'SolEngine.XenoPlugin.dll loads');
  if hEng = 0 then Halt(2);
  init := TInitFn(GetProcAddress(hEng, 'XenoPlugin_Initialize'));
  for di := 0 to High(VARIANT_VISUAL_SITES) do
  begin
    variantVisualVa[di] := FunctionAddress(dialogTable, VARIANT_VISUAL_SITES[di]);
    Check(variantVisualVa[di] <> 0, 'variant/visual symbol resolves: ' + VARIANT_VISUAL_SITES[di]);
    if variantVisualVa[di] <> 0 then
    begin
      variantVisualBefore[di] := PByte(variantVisualVa[di])^;
      Check(variantVisualBefore[di] <> $E9, 'variant/visual before: vanilla entry ' + VARIANT_VISUAL_SITES[di]);
    end;
  end;
  spawnCountVa := 0;
  dp := Pos('func|SITE_DOMSPAWN_COUNT|', dialogTable);
  if dp > 0 then
  begin
    dialogLine := Copy(dialogTable, dp, Length(dialogTable));
    dp := Pos(#10, dialogLine); if dp > 0 then SetLength(dialogLine, dp - 1);
    if (dialogLine <> '') and (dialogLine[Length(dialogLine)] = #13) then SetLength(dialogLine, Length(dialogLine) - 1);
    dj := Length(dialogLine); while (dj > 0) and (dialogLine[dj] <> '|') do Dec(dj);
    Val('$' + Copy(dialogLine, dj + 1, Length(dialogLine)), spawnCountVa, dialogCode);
    if dialogCode <> 0 then spawnCountVa := 0;
  end;
  Check(spawnCountVa <> 0, 'dominator subtype count call-site symbol resolves');
  shopRandomVa := FunctionAddress(dialogTable, 'SITE_PLANET_SHOP_ITEMTYPE_RANDOM');
  shopRefreshVa := FunctionAddress(dialogTable, 'F_TPlanet_RefreshEquipmentShopInventory');
  stationTargetVa := FunctionAddress(dialogTable, 'F_RuinsShopTargetCount');
  stationRefreshVa := FunctionAddress(dialogTable, 'F_RuinsRefreshShopInventory');
  stationSourceVa := FunctionAddress(dialogTable, 'SITE_STATION_SHOP_PLANET_GET');
  stationPositionVa := FunctionAddress(dialogTable, 'F_TRuins_RandomizePosition');
  if stationPositionVa <> 0 then
    Check(PByte(stationPositionVa)^ <> $E9, 'planetless proxy position before: native entry');
  stationSpawnGateVa := FunctionAddress(dialogTable, 'SITE_RUINS_CLUSTERGATE_ADDR');
  stationSpawnNextVa := FunctionAddress(dialogTable, 'RUINS_CLUSTERGATE_NEXT');
  planetlessPatrolVa := FunctionAddress(dialogTable, 'F_MoveToRandomPlanetOrbit');
  planetlessArrivalVa := FunctionAddress(dialogTable, 'F_TRuins_SelectTeleportArrivalPoint');
  planetlessGenerateVa := FunctionAddress(dialogTable, 'SITE_PLANETLESS_GENERATION');
  planetlessOrbitVa := FunctionAddress(dialogTable, 'SITE_PLANETLESS_ORBIT');
  planetlessInvestmentVa := FunctionAddress(dialogTable, 'SITE_INVESTMENT_RANGER_STAR');
  planetlessAcceptVa := FunctionAddress(dialogTable, 'F_AcceptBusinessInvestment');
  if planetlessGenerateVa <> 0 then
  begin
    Check(PByte(planetlessGenerateVa)^ = $85, 'planetless create before: native planet loop');
    Check((planetlessOrbitVa <> 0) and (PByte(planetlessOrbitVa)^ = $8B),
      'planetless create before: native last orbit');
    Check((planetlessInvestmentVa <> 0) and (PByte(planetlessInvestmentVa)^ = $E8) and
      (planetlessAcceptVa <> 0) and (PByte(planetlessAcceptVa)^ = $55),
      'planetless investment before: native count and accept entry');
  end;
  if stationSpawnNextVa <> 0 then
  begin
    Check((planetlessPatrolVa <> 0) and (PByte(planetlessPatrolVa)^ = $53),
      'planetless flight before: native patrol entry');
    Check((planetlessArrivalVa <> 0) and (PByte(planetlessArrivalVa)^ = $55),
      'planetless flight before: native station arrival entry');
  end;
  if stationSpawnNextVa <> 0 then
  begin
    Check((stationSpawnGateVa <> 0) and (PByte(stationSpawnGateVa)^ = $B2),
      'station spawn before: native station creation');
    Check(PByte(stationSpawnNextVa)^ = $FF, 'station spawn before: native constellation advance');
  end;
  planetlessLabelVa := FunctionAddress(dialogTable, 'SITE_MAP_PLANETLESS_LABEL');
  if planetlessLabelVa <> 0 then Check(PByte(planetlessLabelVa)^ = $8B,
    'planetless map label before: native list load');
  Check(shopRandomVa <> 0, 'planet shop item-type call-site resolves');
  Check(shopRefreshVa <> 0, 'planet shop refresh function resolves');
  Check(stationTargetVa <> 0, 'station shop target function resolves');
  Check(stationRefreshVa <> 0, 'station shop refresh function resolves');
  Check(stationSourceVa <> 0, 'station shop planet-source call-site resolves');
  kellerVa := 0;
  dp := Pos('func|TShip.ApplyDamage|', dialogTable);
  if dp > 0 then
  begin
    dialogLine := Copy(dialogTable, dp, Length(dialogTable));
    dp := Pos(#10, dialogLine); if dp > 0 then SetLength(dialogLine, dp - 1);
    if (dialogLine <> '') and (dialogLine[Length(dialogLine)] = #13) then SetLength(dialogLine, Length(dialogLine)-1);
    dj := Length(dialogLine); while (dj > 0) and (dialogLine[dj] <> '|') do Dec(dj);
    Val('$' + Copy(dialogLine, dj + 1, Length(dialogLine)), kellerVa, dialogCode);
    if dialogCode <> 0 then kellerVa := 0;
  end;
  Check(kellerVa <> 0, 'Keller space damage symbol resolves');
  oldJumpVa := 0;
  dp := Pos('func|F_nd_AppendHyperspaceTransitionPath|', dialogTable);
  if dp > 0 then
  begin
    dialogLine := Copy(dialogTable, dp, Length(dialogTable));
    dp := Pos(#10, dialogLine); if dp > 0 then SetLength(dialogLine, dp - 1);
    if (dialogLine <> '') and (dialogLine[Length(dialogLine)] = #13) then SetLength(dialogLine, Length(dialogLine) - 1);
    dj := Length(dialogLine); while (dj > 0) and (dialogLine[dj] <> '|') do Dec(dj);
    Val('$' + Copy(dialogLine, dj + 1, Length(dialogLine)), oldJumpVa, dialogCode);
    if dialogCode <> 0 then oldJumpVa := 0;
  end;
  Check(oldJumpVa <> 0, 'OldCampaigns jump path symbol resolves');
  if oldJumpVa <> 0 then Check(PByte(oldJumpVa)^ <> $E9, 'OldCampaigns before: vanilla jump path entry');
  routeClickVa := 0;
  dp := Pos('func|TfStarMap.MapLeftButtonDown|', dialogTable);
  if dp > 0 then
  begin
    dialogLine := Copy(dialogTable, dp, Length(dialogTable));
    dp := Pos(#10, dialogLine); if dp > 0 then SetLength(dialogLine, dp - 1);
    if (dialogLine <> '') and (dialogLine[Length(dialogLine)] = #13) then SetLength(dialogLine, Length(dialogLine) - 1);
    dj := Length(dialogLine); while (dj > 0) and (dialogLine[dj] <> '|') do Dec(dj);
    Val('$' + Copy(dialogLine, dj + 1, Length(dialogLine)), routeClickVa, dialogCode);
    if dialogCode <> 0 then routeClickVa := 0;
  end;
  Check(routeClickVa <> 0, 'Routes map-click symbol resolves');
  if routeClickVa <> 0 then Check(PByte(routeClickVa)^ <> $E9, 'Routes before: vanilla map-click entry');
  if kellerVa <> 0 then
  begin
    kellerBefore := PByte(kellerVa)^;
    Check(kellerBefore <> $E9, 'KellerSpace before: vanilla damage entry');
  end;
  if spawnCountVa <> 0 then
  begin
    Check(PByte(spawnCountVa)^ = $E8, 'dominator subtype count before: vanilla call');
    spawnCountBefore := PLongWord(spawnCountVa + 1)^;
  end;
  if shopRandomVa <> 0 then
  begin
    Check(PByte(shopRandomVa)^ = $E8, 'planet shop quota before: vanilla random call');
    shopRandomBefore := PLongWord(shopRandomVa + 1)^;
  end;
  if shopRefreshVa <> 0 then
    Check(PByte(shopRefreshVa)^ <> $E9, 'shop demand before: vanilla planet refresh entry');
  if stationTargetVa <> 0 then
    Check(PByte(stationTargetVa)^ <> $E9, 'station shop target before: vanilla entry');
  if stationRefreshVa <> 0 then
    Check(PByte(stationRefreshVa)^ <> $E9, 'station shop refresh before: vanilla entry');
  if stationSourceVa <> 0 then
  begin
    Check(PByte(stationSourceVa)^ = $E8, 'station shop source before: vanilla list call');
    stationSourceBefore := PLongWord(stationSourceVa + 1)^;
  end;
  dialogSupported := True;
  for di := 0 to High(DIALOG_SITES) do
  begin
    dp := Pos('func|' + DIALOG_SITES[di] + '|', dialogTable);
    if dp = 0 then begin dialogSupported := False; Continue; end;
    dialogLine := Copy(dialogTable,dp,Length(dialogTable));
    dp := Pos(#10,dialogLine);
    if dp > 0 then SetLength(dialogLine,dp-1);
    if (dialogLine <> '') and (dialogLine[Length(dialogLine)]=#13) then SetLength(dialogLine,Length(dialogLine)-1);
    dj := Length(dialogLine);
    while (dj>0) and (dialogLine[dj]<>'|') do Dec(dj);
    Val('$' + Copy(dialogLine,dj+1,Length(dialogLine)),dialogVa[di],dialogCode);
    if dialogCode<>0 then begin dialogSupported:=False; Continue; end;
    dialogBefore[di] := PByte(dialogVa[di])^;
  end;
  for di := 0 to High(SAFETY_SITES) do
  begin
    dp := Pos('|' + SAFETY_SITES[di] + '|', dialogTable);
    if dp = 0 then Continue;  { older tables do not support this optional fix }
    dialogLine := Copy(dialogTable, dp, Length(dialogTable));
    dp := Pos(#10, dialogLine); if dp > 0 then SetLength(dialogLine, dp-1);
    if (dialogLine <> '') and (dialogLine[Length(dialogLine)] = #13) then SetLength(dialogLine, Length(dialogLine)-1);
    dj := Length(dialogLine); while (dj > 0) and (dialogLine[dj] <> '|') do Dec(dj);
    Val('$' + Copy(dialogLine,dj+1,Length(dialogLine)), safetyVa[di], dialogCode);
    if dialogCode = 0 then safetyBefore[di] := PLongWord(safetyVa[di])^ else safetyVa[di] := 0;
  end;
  for di := 0 to High(PORTRAIT_SITES) do
  begin
    dp := Pos('func|' + PORTRAIT_SITES[di] + '|', dialogTable);
    if dp = 0 then Continue;
    dialogLine := Copy(dialogTable,dp,Length(dialogTable));
    dp := Pos(#10,dialogLine); if dp>0 then SetLength(dialogLine,dp-1);
    if (dialogLine <> '') and (dialogLine[Length(dialogLine)] = #13) then SetLength(dialogLine,Length(dialogLine)-1);
    dj := Length(dialogLine); while (dj>0) and (dialogLine[dj]<>'|') do Dec(dj);
    Val('$'+Copy(dialogLine,dj+1,Length(dialogLine)),portraitVa[di],dialogCode);
    if dialogCode = 0 then portraitBefore[di] := PByte(portraitVa[di])^
    else portraitVa[di] := 0;
  end;
  for di := 0 to High(COMPILE_CLEANUP_SITES) do
  begin
    compileCleanupSite[di] := FunctionAddress(dialogTable, COMPILE_CLEANUP_SITES[di]);
    if compileCleanupSite[di] = 0 then Continue;
    compileCleanupRel[di] := PLongInt(compileCleanupSite[di] + 1)^;
    Check((PByte(compileCleanupSite[di])^ = $E8) and
      (compileCleanupSite[di] + 5 + compileCleanupRel[di] =
       FunctionAddress(dialogTable, COMPILE_CLEANUP_TARGETS[di])),
      'compile cleanup before: original call ' + COMPILE_CLEANUP_SITES[di]);
  end;
  planetRelationsVa := FunctionAddress(dialogTable, 'PlanetFix.RelationsAfterClear');
  if planetRelationsVa <> 0 then Check(PByte(planetRelationsVa)^ = $83,
    'planet relations before: native cleanup tail');
  sectorDestroyVa := FunctionAddress(dialogTable, 'TConstellation.Destroy');
  if sectorDestroyVa <> 0 then Check(PByte(sectorDestroyVa)^ = $53, 'sector destroy before: native entry');
  spaceCloseVa := FunctionAddress(dialogTable, 'TfStarMap.OnClose.slot', 'vslot');
  if spaceCloseVa <> 0 then Check(PtrUInt(PPointer(spaceCloseVa)^) =
    FunctionAddress(dialogTable, 'TfStarMap.OnClose', 'vfunc'), 'space close before: native VMT slot');
  r := init(@host);
  Check(r = 0, 'SolEngine.Initialize returns 0');
  logTxt := ReadText(logRoot + 'SolHook.log');
  if planetRelationsVa <> 0 then Check(PByte(planetRelationsVa)^ = $E9,
    'planet relations after: cleanup tail redirected');
  if sectorDestroyVa <> 0 then Check(PByte(sectorDestroyVa)^ = $E9, 'sector destroy after: entry redirected');
  if (spaceCloseVa <> 0) and LineHas(logTxt, 'SpaceZoom.TfStarMap.DrawFrame', ' installed') then
    Check(PtrUInt(PPointer(spaceCloseVa)^) <> FunctionAddress(dialogTable, 'TfStarMap.OnClose', 'vfunc'),
      'space close after: VMT slot redirected');
  for di := 0 to High(COMPILE_CLEANUP_SITES) do
  begin
    if compileCleanupSite[di] = 0 then Continue;
    Check((PByte(compileCleanupSite[di])^ = $E8) and
      (PLongInt(compileCleanupSite[di] + 1)^ <> compileCleanupRel[di]),
      'compile cleanup after: call redirected ' + COMPILE_CLEANUP_SITES[di]);
  end;
  dialogFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_InstallStates'));
  Check(Assigned(dialogFn), 'install-state test export is present');
  if GetEnvironmentVariableA('SOL_TEST_MISSING_SYMBOL', nil, 0) > 0 then
  begin
    Check(Pos('module MapLoupe: Install returned FALSE', logTxt) > 0,
      'missing symbol: the dependent map-loupe module stays off');
    if Assigned(dialogFn) then Check(dialogFn() = 7,
      'missing graphics symbol: map view, labels and hyperjump isolation stay active');
    if fails = 0 then begin WriteLn('ALL PASSED (independent symbols)'); Halt(0); end
    else begin WriteLn(fails, ' FAILED (independent symbols)'); Halt(1); end;
  end;
  if GetEnvironmentVariableA('SOL_TEST_PARTIAL', nil, 0) > 0 then
  begin
    Check(LineHas(logTxt, 'MapView.StarmapXform', ' installed'), 'partial: first map-view hook installed');
    Check(LineHas(logTxt, 'MapLabels.StarBlockA', ' installed'), 'partial: first map-label hook installed');
    Check(LineHas(logTxt, 'Isolation.OrderJump', ' installed'), 'partial: first isolation hook installed');
    Check(not LineHas(logTxt, 'MapView.DivisorGuard', ' installed'), 'partial: second map-view hook failed');
    if planetlessLabelVa <> 0 then Check(PByte(planetlessLabelVa)^ = $8B,
      'partial: planetless map label still uses the native list load');
    Check(not LineHas(logTxt, 'MapLabels.StarBlockB', ' installed'), 'partial: second map-label hook failed');
    Check(not LineHas(logTxt, 'Isolation.BuildTrajectory', ' installed'), 'partial: second isolation hook failed');
    if Assigned(dialogFn) then Check(dialogFn() = 0, 'partial: no incomplete feature is active');
    if fails = 0 then begin WriteLn('ALL PASSED (partial install)'); Halt(0); end
    else begin WriteLn(fails, ' FAILED (partial install)'); Halt(1); end;
  end;
  if Assigned(dialogFn) then Check(dialogFn() = 7, 'all three multi-hook features are active after complete install');
  if planetlessLabelVa <> 0 then
  begin
    Check(LineHas(logTxt, 'MapPlanetless.NameLabel', ' installed'),
      'planetless map label after: registered');
    Check(PByte(planetlessLabelVa)^ = $E9, 'planetless map label after: entry redirected');
  end;
  if tamperVa <> 0 then
  begin
    if Pos('the table has no fingerprints', logTxt) > 0 then
    begin
      WriteLn('SKIP tamper test: the table of this build has no fingerprints (fp| lines)');
      Halt(0);
    end;
    Check(Pos('BUILD CHECK: hook group "' + tamperGroup + '" is switched OFF', logTxt) > 0, 'tamper: the group "' + tamperGroup + '" is switched off');
    Check(Pos('FINGERPRINT MISMATCH', logTxt) > 0, 'tamper: the log names the function that differs');
    Check(Pos(tamperGroup + '.', logTxt) > 0, 'tamper: the group''s hooks appear in the log');
    Check((Pos('BUILD CHECK: OFF ' + tamperGroup, logTxt) > 0), 'tamper: the report names the group and its mods');
    Check(Pos(' ' + tamperGroup + '.', logTxt) > 0, 'tamper: hook lines of the group exist');
    { no hook of the group may be installed }
    Check(not LineHas(logTxt, tamperGroup + '.', ' installed'), 'tamper: no hook of the group is installed');
    Check(LineHas(logTxt, tamperGroup + '.', 'skipped'), 'tamper: the group''s hooks are reported as skipped');
    Check(LineHas(logTxt, 'Landing.', ' installed'), 'tamper: hooks of other groups are still installed');
    if fails = 0 then begin WriteLn('ALL PASSED (tamper)'); Halt(0); end
    else begin WriteLn(fails, ' FAILED (tamper)'); Halt(1); end;
  end;
  Check(Pos('BUILD CHECK: ', logTxt) > 0, 'the start-up build check ran (SolHook.log)');
  Check(Pos(' 0 hook group(s) switched off', logTxt) > 0, 'build check: nothing switched off on the untouched exe');

  CheckRegistry('after Initialize');
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_StarFactionOffset'));
  Check(Assigned(gtFn), 'star faction layout test export is present');
  if Assigned(gtFn) then
  begin
    if PLongWord(fbuf + nt + 8)^ = $6B0A7494 then gtRes := $114 else gtRes := $44;
    Check(gtFn() = gtRes, 'TStar has the expected custom faction and hostility slots');
  end;
  Check(LineHas(logTxt, 'Factions.SubFactionBattle', ' installed') = (PLongWord(fbuf + nt + 8)^ = $6B0A7494),
    'split-tag battle wrapper is installed only on the November build');
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_FactionSplitTag'));
  Check(Assigned(gtFn), 'split-tag faction test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'split-tag alliances and battle, preserving stock ownership: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_HostilePlanetDay'));
  Check(Assigned(gtFn), 'hostile planet day test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'TPlanet.NextDay: hostile faction activity matches the build: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_EquipVariantOwners'));
  Check(Assigned(gtFn), 'equipment variant owner-list test export is present');
  if Assigned(gtFn) then Check(gtFn() = 0,
    'equipment variant: five exact owners, prefix rejection and spaces');
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_LangBorrowing'));
  Check(Assigned(gtFn), 'Lang borrowing test export is present');
  if Assigned(gtFn) then Check(gtFn() = 0,
    'Lang: borrow the exact BSTR, parse it once and preserve defaults');
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_NextDayHotPaths'));
  Check(Assigned(gtFn), 'NextDay hot-path test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'NextDay: weapon damage and TList first match/nil/empty/miss: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_WeaponRules'));
  Check(Assigned(gtFn), 'WeaponInfo rules test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'WeaponInfo: first rule, native fallback, graph/palette and reload: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_MapDivisor'));
  Check(Assigned(gtFn), 'MapView divisor guard test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'MapView: zero divisor becomes one and nonzero divisor stays unchanged: ' + IStr(gtRes));
  end;
  if planetlessLabelVa <> 0 then
  begin
    gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_MapPlanetlessLabel'));
    Check(Assigned(gtFn), 'MapView planetless label test export is present');
    if Assigned(gtFn) then
      Check(gtFn() = 0, 'MapView: planetless labels handle tagged, plain and tinted systems');
  end;
  if stationPositionVa <> 0 then
  begin
    Check(LineHas(logTxt, 'RuinsProxy.Position', ' installed'), 'planetless proxy position after: registered');
    Check(PByte(stationPositionVa)^ = $E9, 'planetless proxy position after: entry redirected');
    gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_PlanetlessProxy'));
    Check(Assigned(gtFn), 'planetless proxy test export is present');
    if Assigned(gtFn) then
    begin
      gtRes := gtFn();
      Check(gtRes = 0, 'planetless proxy: position, shop skip and native fallbacks: ' + IStr(gtRes));
    end;
  end;
  if stationSpawnNextVa <> 0 then
  begin
    Check(LineHas(logTxt, 'EmptyGalaxy.RuinsClusterGate', ' installed'),
      'station spawn after: existing gate registered');
    Check((stationSpawnGateVa <> 0) and (PByte(stationSpawnGateVa)^ = $E9),
      'station spawn after: creation redirected');
    Check(PByte(stationSpawnNextVa)^ = $FF, 'station spawn after: native constellation advance');
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_StationSpawnPath'));
  Check(Assigned(gtFn), 'station spawn path test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'station spawn: skip planetless stars, preserve generic-cluster and native paths: ' + IStr(gtRes));
  end;
  if stationSpawnNextVa <> 0 then
  begin
    Check((planetlessPatrolVa <> 0) and (PByte(planetlessPatrolVa)^ = $E9),
      'planetless flight after: patrol redirected');
    Check((planetlessArrivalVa <> 0) and (PByte(planetlessArrivalVa)^ = $E9),
      'planetless flight after: station arrival redirected');
    Check(LineHas(logTxt, 'Planetless.PiratePatrol', ' installed') and
      LineHas(logTxt, 'Planetless.WarriorPatrol', ' installed') and
      LineHas(logTxt, 'Planetless.KlingPatrol', ' installed') and
      LineHas(logTxt, 'Planetless.Liberation', ' installed') and
      LineHas(logTxt, 'Planetless.StationArrival', ' installed'),
      'planetless flight after: patrols, rewards and station arrival registered');
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_PlanetlessFlight'));
  Check(Assigned(gtFn), 'planetless flight test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'planetless flight: patrol, station arrival, first orbit and native fallback: ' + IStr(gtRes));
  end;
  if planetlessGenerateVa <> 0 then
  begin
    Check((PByte(planetlessGenerateVa)^ = $E9) and (planetlessOrbitVa <> 0) and
      (PByte(planetlessOrbitVa)^ = $E9),
      'planetless create after: generation loop and first orbit redirected');
    Check(LineHas(logTxt, 'Planetless.GenerateSystemContents', ' installed') and
      LineHas(logTxt, 'Planetless.FirstOrbit', ' installed') and
      LineHas(logTxt, 'Planetless.FirstInsert', ' installed') and
      LineHas(logTxt, 'Planetless.FirstCreated', ' installed'),
      'planetless create after: generation and insertion hooks registered');
    Check((planetlessAcceptVa <> 0) and (PByte(planetlessAcceptVa)^ = $E9) and
      LineHas(logTxt, 'Planetless.AcceptInvestment', ' installed'),
      'planetless investment after: accept entry redirected');
    Check(LineHas(logTxt, 'module PlanetlessTargets:', 'Install OK'),
      'planetless targets after: all target filters and purchase guards installed');
    gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_PlanetlessReady'));
    Check(Assigned(gtFn) and (gtFn() = 1), 'planetless create after: full creation path enabled');
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_PlanetlessInvestment'));
  Check(Assigned(gtFn), 'planetless investment test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'planetless investment: filter a quote before payment: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_FactionSpawnState'));
  Check(Assigned(gtFn), 'FactionSpawn initial-state test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'FactionSpawn: valid state, invalid group and saved binding repair: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_ArmMerge'));
  Check(Assigned(gtFn), 'Arm merge test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'Arm merge: both tails rolled back on failure, transferred entries kept on success: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_FailureCleanup'));
  Check(Assigned(gtFn), 'Failure cleanup test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'Failure cleanup: deferred menu, combat records, image queue, polygon and surface loot: ' + IStr(gtRes));
  end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_SaveCrc'));
  Check(Assigned(gtFn), 'Save CRC test export is present');
  if Assigned(gtFn) then
    Check(gtFn() = 0, 'Save CRC: disabled hook preserves original CRC across the address boundary');
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_SamplerHandle'));
  Check(Assigned(gtFn), 'Sampler target lifetime test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'Sampler: signalled target is closed and the slot is reusable: ' + IStr(gtRes));
  end;
  for di := 0 to High(VARIANT_VISUAL_SITES) do
    if variantVisualVa[di] <> 0 then
    begin
      Check(PByte(variantVisualVa[di])^ = $E9,
        'variant/visual after: entry redirects ' + VARIANT_VISUAL_SITES[di]);
      Check(LineHas(logTxt, VARIANT_VISUAL_HOOKS[di] + ' @$', ' installed'),
        'variant/visual registry: ' + VARIANT_VISUAL_HOOKS[di]);
    end;
  if oldJumpVa <> 0 then
  begin
    Check(PByte(oldJumpVa)^ = $E9, 'OldCampaigns after: jump path entry redirects to hook');
    Check(LineHas(logTxt, 'OldCampaigns.JumpTrajectory', ' installed'), 'OldCampaigns jump hook installed');
  end;
  if routeClickVa <> 0 then
  begin
    Check(PByte(routeClickVa)^ = $E9, 'Routes after: map-click entry redirects to hook');
    Check(LineHas(logTxt, 'Routes.MapClick', ' installed'), 'Routes map-click hook installed');
    Check(LineHas(logTxt, 'Routes.OrderMove', ' installed'), 'Routes move hook installed');
    Check(LineHas(logTxt, 'Routes.OrderNone', ' installed'), 'Routes arrival hook installed');
  end;
  if kellerVa <> 0 then
  begin
    Check(PByte(kellerVa)^ = kellerBefore, 'KellerSpace disabled: damage entry remains vanilla');
    Check(not LineHas(logTxt, 'KellerSpace.', ' installed'), 'KellerSpace hooks stay disabled');
  end;
  Check(LineHas(logTxt, 'DomDiff.Level', ' installed'), 'per-series difficulty getter hook installed');
  Check(LineHas(logTxt, 'Economy.MarketFlow', ' installed'),
    'market flow: automatic stock hook installed');
  Check(LineHas(logTxt, 'Economy.TradeFlow', ' installed'),
    'market flow: all-ship goods event hook installed');
  Check(LineHas(logTxt, 'Economy.GoodsScarcity', ' installed'),
    'market flow: forced scarcity hook installed');
  Check(LineHas(logTxt, 'Economy.GoodsSurplus', ' installed'),
    'market flow: forced surplus hook installed');
  Check(LineHas(logTxt, 'TextureLockGuard.LockTexture', ' installed'),
    'texture lock guard: checked LockRect entry hook installed');
  dialogFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_TextureLockGuard'));
  Check(Assigned(dialogFn), 'texture lock guard self-test export present');
  if Assigned(dialogFn) then
    Check(dialogFn() = 0, 'texture lock guard: failed lock uses memory, successful lock keeps texture');
  Check(LineHas(logTxt, 'DomDiff.InitGenerated', ' installed'), 'per-series generated ship hook installed');
  Check(LineHas(logTxt, 'DomDiff.NewGame', ' installed'), 'per-series difficulty new-game hook installed');
  Check(LineHas(logTxt, 'DomDiff.Load', ' installed'), 'per-series difficulty load hook installed');
  if spawnCountVa <> 0 then
  begin
    Check(PByte(spawnCountVa)^ = $E8, 'dominator subtype count after: call-site ABI preserved');
    Check(PLongWord(spawnCountVa + 1)^ <> spawnCountBefore,
      'dominator subtype count after: call redirected to scaling hook');
    Check(LineHas(logTxt, 'DominatorSpawnScale.Count', ' installed'),
      'dominator subtype count hook installed');
  end;
  if shopRandomVa <> 0 then
  begin
    Check(PByte(shopRandomVa)^ = $E8, 'planet shop quota after: call-site ABI preserved');
    Check(PLongWord(shopRandomVa + 1)^ <> shopRandomBefore,
      'planet shop quota after: random call redirected');
    Check(LineHas(logTxt, 'ShopBugfix.PlanetQuota', ' installed'),
      'planet shop quota hook installed');
  end;
  if shopRefreshVa <> 0 then
  begin
    Check(PByte(shopRefreshVa)^ = $E9, 'shop demand after: planet refresh entry hooked');
    Check(LineHas(logTxt, 'SolEconomics.ShopRefresh', ' installed'),
      'shop demand planet refresh hook installed');
  end;
  if stationTargetVa <> 0 then
    Check(PByte(stationTargetVa)^ = $E9, 'station shop target after: entry hooked');
  if stationRefreshVa <> 0 then
    Check(PByte(stationRefreshVa)^ = $E9, 'station shop refresh after: entry hooked');
  Check(LineHas(logTxt, 'ShopBugfix.StationTarget', ' installed'),
    'station shop target hook installed');
  Check(LineHas(logTxt, 'ShopBugfix.StationRefresh', ' installed'),
    'station shop refresh hook installed');
  if stationSourceVa <> 0 then
  begin
    Check(PByte(stationSourceVa)^ = $E8, 'station shop source after: call-site ABI preserved');
    Check(PLongWord(stationSourceVa + 1)^ <> stationSourceBefore,
      'station shop source after: list call redirected');
    Check(LineHas(logTxt, 'ShopBugfix.StationSource', ' installed'),
      'station shop source hook installed');
  end;
  dialogFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_ScriptRegistrarCount'));
  Check(Assigned(dialogFn), 'script registrar count export is present');
  if Assigned(dialogFn) then Check(dialogFn() = 24, 'all 24 native script registrars fit in the table');
  for di := 0 to High(PORTRAIT_SITES) do
    if portraitVa[di] <> 0 then
    begin
      Check(portraitBefore[di] <> $E9,'PortraitFilter before: '+PORTRAIT_SITES[di]+' is vanilla');
      Check(PByte(portraitVa[di])^ = $E9,'PortraitFilter after: '+PORTRAIT_SITES[di]+' enters hook');
    end;
  dialogFn := TTestFn(GetProcAddress(hEng,'SolEngine_Test_UiTemplate'));
  Check(Assigned(dialogFn),'UI template lifetime self-test export present');
  if Assigned(dialogFn) then Check(dialogFn()=0,'UI template layout freed after control destructor; handlers remain valid');
  dialogFn := TTestFn(GetProcAddress(hEng,'SolEngine_Test_ResourceLifetime'));
  Check(Assigned(dialogFn),'resource lifetime self-test export present');
  if Assigned(dialogFn) then Check(dialogFn()=0,'failed package slot reservation restores free slot');
  dialogFn := TTestFn(GetProcAddress(hEng,'SolEngine_Test_TempLists'));
  Check(Assigned(dialogFn),'temporary-list cleanup self-test export present');
  if Assigned(dialogFn) then Check(dialogFn()=0,'temporary lists free once on success, nested calls and allocation exceptions');
  dialogFn := TTestFn(GetProcAddress(hEng,'SolEngine_Test_Portraits'));
  Check(Assigned(dialogFn),'PortraitFilter production self-test export');
  if Assigned(dialogFn) then Check(dialogFn()=0,
    'PortraitFilter: real wrappers, NPC remap, preview bypass, selected face, sparse picker and persistent preferences');
  for di := 0 to High(SAFETY_SITES) do
    if safetyVa[di] <> 0 then
    begin
      Check(safetyBefore[di] <> PLongWord(safetyVa[di])^, 'map safety before/after: ' + SAFETY_SITES[di]);
      if di < 3 then Check(PByte(safetyVa[di])^ = $E9, 'main menu entry redirects to guard')
      else Check(PByte(safetyVa[di])^ = $E8, 'preview call retains call-site ABI');
    end;
  dialogFn := TTestFn(GetProcAddress(hEng,'SolEngine_Test_MapPreview'));
  Check(Assigned(dialogFn),'MapPreview ABI self-test export is present');
  if Assigned(dialogFn) then Check(dialogFn() = 0, 'MapPreview production shim: capture, crop, registers, stack cleanup and disabled passthrough');
  if dialogSupported then
    for di := 0 to High(DIALOG_SITES) do
    begin
      Check(dialogBefore[di]<>$E9, 'DialogKeys before: ' + DIALOG_SITES[di] + ' is vanilla');
      Check(PByte(dialogVa[di])^=$E9, 'DialogKeys after: ' + DIALOG_SITES[di] + ' enters the hook');
    end;
  dialogFn := TTestFn(GetProcAddress(hEng,'SolEngine_Test_DialogKeys'));
  Check(Assigned(dialogFn),'DialogKeys self-test export is present');
  if Assigned(dialogFn) then
  begin
    dialogCode:=dialogFn();
    Check(dialogCode=0,'DialogKeys production handlers: input, selection, native callbacks, numbering (failed step ' + IStr(dialogCode) + ')');
  end;
  dialogFn := TTestFn(GetProcAddress(hEng,'SolEngine_Test_KeyBindings'));
  Check(Assigned(dialogFn),'KeyBindings self-test export is present');
  if Assigned(dialogFn) then
  begin
    dialogCode:=dialogFn();
    Check(dialogCode=0,'KeyBindings dialog journal follows reassignment (failed step ' + IStr(dialogCode) + ')');
  end;
  { equip_ext: every class of equipment has its allocation size changed (a data cell, vanilla value verified before the write) and its hooks installed }
  for ki := 0 to 6 do
  begin
    Check(LineHas(logTxt, 'EquipExt.InstanceSize.VMT_T' + KIND_CLASSES[ki], ' installed'), 'equip_ext: the allocation size of T' + KIND_CLASSES[ki] + ' is changed');
    for hname in KIND_HOOKS do
      Check(LineHas(logTxt, 'EquipExt.' + KIND_SUFFIX[ki] + '.' + hname, ' installed'), 'equip_ext: ' + KIND_SUFFIX[ki] + '.' + hname + ' installed');
  end;
  for hname in SHARED_HOOKS do
    Check(LineHas(logTxt, 'EquipExt.' + hname, ' installed'), 'equip_ext: shared hook ' + hname + ' installed');
  Check(LineHas(logTxt, 'EquipAct.Config', ' installed') and LineHas(logTxt, 'EquipAct.OwnerEquip', ' installed') and
        LineHas(logTxt, 'EquipAct.OwnerUnequip', ' installed') and LineHas(logTxt,'EquipAct.Destroy',' installed'),
        'equip_act: config runner, owner context and destruction hooks installed');
  for ki:=0 to 31 do
  begin
    if ki<10 then hname:='0'+IStr(ki) else hname:=IStr(ki);
    Check(LineHas(logTxt,'EquipAct.Class'+hname,' installed'),
      'equip_act: audited original event gate '+IStr(ki)+' installed');
  end;
  Check(not LineHas(logTxt,'EquipAct.ItemsAct',' installed'), 'equip_act: no second inventory traversal');
  Check(LineHas(logTxt,'EquipUse.Run',' installed') and LineHas(logTxt,'EquipUse.Mouse',' installed'),
        'equip_use: use runner and original activation button hooks installed');
  Check(LineHas(logTxt, 'ShipView.Refresh', ' installed') and
    not LineHas(logTxt, 'OldCampaigns.Storage.Refresh', ' installed'),
    'ship view: shared refresh entry point installed once');
  Check(Pos('module ArtefactHighlights: Install OK', logTxt) > 0,
    'ship view: artefact highlight subscriber installed');
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_ArtefactHighlights'));
  Check(Assigned(gtFn), 'ship view: frame transition test export is present');
  if Assigned(gtFn) then
  begin
    gtRes := gtFn();
    Check(gtRes = 0, 'ship view: activate and restore only owned frames, preserve repair: ' + IStr(gtRes));
  end;
  Check(not Assigned(GetProcAddress(hEng, 'SolEngine_GetGenProgress')), 'the progress seam is gone (progress output migrated)');
  queryFn := TQueryFn(GetProcAddress(hEng, 'XenoPlugin_Query'));
  FillChar(info, SizeOf(info), 0);
  info.size := SizeOf(info);
  Check(Assigned(queryFn) and (queryFn(@info) = 1), 'XenoPlugin_Query ok');
  Check(info.exclusiveCapabilities = XENO_PLUGIN_CAP_GALAXY_GENERATOR, 'SolEngine owns the galaxy-generator capability (bit 0)');

  { ---- the lazily installed families (first map frame): run their install steps through the test exports, then re-read the registry ---- }
  mapZoomFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_MapZoomInstall'));
  mapLoupeFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_MapLoupeInstall'));
  restInstall := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_SpaceZoomInstallRest'));
  stageInstall := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_RenderStagesInstall'));
  spriteInstall := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_RenderSpriteInstall'));
  innerInstall := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_RenderInnerInstall'));
  alphaInstall := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_RenderAlphaInstall'));
  jumpAbiTest := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_OldCampaignsOriginalAbi'));
  Check(Assigned(mapZoomFn) and Assigned(mapLoupeFn) and Assigned(restInstall) and Assigned(stageInstall) and Assigned(spriteInstall) and Assigned(innerInstall) and Assigned(alphaInstall) and Assigned(jumpAbiTest), 'the test exports are present');
  if Assigned(jumpAbiTest) then Check(jumpAbiTest() = 1, 'OldCampaigns: original receives ship pointer and direction through the correct ABI');
  dialogFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_RoutesInternalMove'));
  Check(Assigned(dialogFn), 'Routes: internal move test export present');
  if Assigned(dialogFn) then Check(dialogFn() = 1,
    'Routes: restoring a path preserves queued points; an ordinary move clears them');
  if Assigned(mapZoomFn) then Check(mapZoomFn() = 1, 'map_zoom: the first-frame patch step succeeds');
  if Assigned(mapLoupeFn) then Check(mapLoupeFn() = 1, 'map_loupe: the patch step succeeds');
  if Assigned(restInstall) then Check(restInstall() = 1, 'SpaceZoom: the first-frame patch step succeeds');
  if Assigned(stageInstall) then Check(stageInstall() = 1, 'RenderProfile: all 17 stage markers install');
  if Assigned(spriteInstall) then Check(spriteInstall() = 1, 'RenderProfile: sprite Draw entry hook installs');
  if Assigned(innerInstall) then Check(innerInstall() = 1, 'RenderProfile: alpha and rotation call timers install');
  if Assigned(alphaInstall) then Check(alphaInstall() = 1, 'RenderAlpha: palette blit call hook installs');
  CheckRegistry('after the lazy steps');
  govFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_GovRegime'));
  Check(Assigned(govFn), 'the GovRegime self-test export is present');
  if Assigned(govFn) then begin govRes := govFn(); Check(govRes = 0, 'GovRegime self-test (the first failed check: ' + IStr(govRes) + ')'); end;
  ecoFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_Economy'));
  Check(Assigned(ecoFn), 'the Economy self-test export is present');
  if Assigned(ecoFn) then begin ecoRes := ecoFn(); Check(ecoRes = 0, 'Economy self-test (the first failed check: ' + IStr(ecoRes) + ')'); end;
  raceFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_RaceParams'));
  Check(Assigned(raceFn), 'the RaceParams self-test export is present');
  if Assigned(raceFn) then begin raceRes := raceFn(); Check(raceRes = 0, 'RaceParams self-test (the first failed check: ' + IStr(raceRes) + ')'); end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_GalaxyTech'));
  Check(Assigned(gtFn), 'the GalaxyTech self-test export is present');
  if Assigned(gtFn) then begin gtRes := gtFn(); Check(gtRes = 0, 'GalaxyTech self-test (the first failed check: ' + IStr(gtRes) + ')'); end;
  gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_SolEconomics'));
  Check(Assigned(gtFn), 'the SolEconomics self-test export is present');
  if Assigned(gtFn) then begin gtRes := gtFn(); Check(gtRes = 0, 'SolEconomics wealth and ratio self-test (first failed check: ' + IStr(gtRes) + ')'); end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_EquipAct'));
  Check(Assigned(gtFn),'equipment ActCode self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn(); Check(gtRes=0,'equipment ActCode context/masks/exception cleanup: '+IStr(gtRes));end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_EquipUse'));
  Check(Assigned(gtFn),'equipment UseCode self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();Check(gtRes=0,'equipment UseCode nested context/exception cleanup: '+IStr(gtRes));end;

  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ShipCargo'));
  Check(Assigned(gtFn),'hyperspace cargo guard self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn(); Check(gtRes=0,'cargo: hyperspace deferred, disabled/normal original preserved: '+IStr(gtRes)); end;

  { ---- SolHook events (API v2): subscribe / raise / dedupe / unsubscribe, through the real API ---- }
  hHook := GetModuleHandleW('SolHook.XenoPlugin.dll');
  if hHook <> 0 then hookApi := TGetApiFn(GetProcAddress(hHook, 'SolHook_GetApi'))() else hookApi := nil;
  Check((hookApi <> nil) and (hookApi^.version >= 2) and (hookApi^.size >= SizeOf(TSolHookApi)), 'events: the API is v2 with the event functions');
  if (hookApi <> nil) and (hookApi^.size >= SizeOf(TSolHookApi)) then
  begin
    evHits := 0; evSum := 0;
    evId := hookApi^.EventId('Test.Event');
    Check(evId >= 0, 'events: an event is created on first use');
    Check(hookApi^.EventId('Test.Event') = evId, 'events: the same name gives the same id');
    Check(hookApi^.HasSubscribers(evId) = 0, 'events: no subscribers yet');
    Check(hookApi^.Subscribe('Test.Event', @EvHandlerA, 'test') = 1, 'events: subscribe');
    Check(hookApi^.Subscribe('Test.Event', @EvHandlerA, 'test') = 1, 'events: subscribing the same handler again is accepted');
    Check(hookApi^.Subscribe('Test.Event', @EvHandlerB, 'test') = 1, 'events: a second handler');
    Check(hookApi^.HasSubscribers(evId) = 1, 'events: HasSubscribers after subscribing');
    hookApi^.RaiseEvent(evId, 5, 7);
    Check(evHits = 2, 'events: both handlers ran once (the duplicate was not added)');
    Check(evSum = (5 + 7) + (5 * 7), 'events: the payload reaches the handlers');
    Check(hookApi^.Unsubscribe('Test.Event', @EvHandlerA) = 1, 'events: unsubscribe');
    evHits := 0;
    hookApi^.RaiseEvent(evId, 1, 1);
    Check(evHits = 1, 'events: only the remaining handler runs');
    Check(hookApi^.Unsubscribe('Test.Event', @EvHandlerA) = 0, 'events: unsubscribing a stranger returns 0');
    hookApi^.RaiseEvent(-1, 0, 0);   { an unknown id is ignored }
    Check(hookApi^.HasSubscribers(9999) = 0, 'events: an unknown id has no subscribers');
    Check(hookApi^.HasSubscribers(hookApi^.EventId('Galaxy.DayBegin')) = 0, 'events: a published event without subscribers is idle');
  end;

  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ScriptArraySort'));
  Check(Assigned(gtFn),'array sort self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();
    Check(gtRes=0,'retail ArraySort modes 0/1/2, signed/stable/companions/aliases: '+IStr(gtRes));end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ScriptArrayBulk'));
  Check(Assigned(gtFn),'bulk array self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();
    Check(gtRes=0,'retail GrowScriptArray modes 0/1/2 with fixture allocation leaves: '+IStr(gtRes));end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ScriptLinkCache'));
  Check(Assigned(gtFn),'link cache self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();
    Check(gtRes=0,'retail LinkAll lookup: idle call stays native, modes 1/2 install, names/nil/OnlyUnlinked: '+IStr(gtRes));end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ScriptBindingLookup'));
  Check(Assigned(gtFn),'binding lookup self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();
    Check(gtRes=0,'retail binding lookup modes 0/1/2, first duplicate/nil/list changes/NPC: '+IStr(gtRes));end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ScriptOptimizations'));
  Check(Assigned(gtFn),'script optimizations self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();
    Check(gtRes=0,'retail CopyFrom/CopyFromFast with real site hooks modes 0/1/2: '+IStr(gtRes));end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ScriptScalarLogic'));
  Check(Assigned(gtFn),'scalar logic self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();
    Check(gtRes=0,'retail TVarEC logical int/dword/empty/alias modes 0/1/2: '+IStr(gtRes));end;
  gtFn:=TTestFn(GetProcAddress(hEng,'SolEngine_Test_ScriptOptReport'));
  Check(Assigned(gtFn),'optimization test reporter self-test export present');
  if Assigned(gtFn) then begin gtRes:=gtFn();
    Check(gtRes=0,'retail Run report scope, nested calls, missing END and reset: '+IStr(gtRes));end;
  CheckRegistry('after offline script fixture hooks');
  { second Initialize (SolEngine -> SolHook EnsureInit again) must not install twice }
  installedBefore := installedCount;
  r := init(@host);
  CheckRegistry('after the second Initialize');
  if planetlessGenerateVa <> 0 then
  begin
    gtFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_PlanetlessReady'));
    Check(Assigned(gtFn) and (gtFn() = 1), 'planetless create after second Initialize: still enabled');
  end;
  Check(installedCount = installedBefore, 'second Initialize: no hook installed twice, none lost (' + IStr(installedCount) + ')');
  dialogFn := TTestFn(GetProcAddress(hEng, 'SolEngine_Test_ScriptRegistrarCount'));
  if Assigned(dialogFn) then Check(dialogFn() = 24, 'second Initialize: native script registrars are not duplicated');

  WriteLn;
  if fails = 0 then begin WriteLn('ALL PASSED'); Halt(0); end
  else begin WriteLn(fails, ' FAILED'); Halt(1); end;
end.
