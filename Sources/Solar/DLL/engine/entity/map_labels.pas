unit map_labels;
{ ============================================================================
  map_labels -- per-cluster NAMING (all opt-in; nothing happens unless more than one arm exists, so a
  vanilla/single-galaxy game is untouched):
    (1) per-cluster star names: the two `Block_Get(langRoot,"Star")` calls inside TStar.GenerateSystemContents are
        redirected to "Star.<text ID>" or legacy "Star.<cluster>" when present, else the original "Star" block;
        named arms use a local star ordinal for the name pool instead of the global Stars.IndexOf
    (2) the cluster-name reader: AddedArms.<text ID>.Name, then legacy Constellations.ClusterNames.<idx>
    (3) the galaxy-map cluster LABEL: a config element `Label Name=ClusterName` in the form's object tree,
        refreshed every galaxy-map frame (a map_view frame handler); absent element/names -> nothing.
  Transcribed from the legacy GalaxyGrowth.pas (clusternames.cpp).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function MapLabels_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function MapLabels_TestActive: LongInt;
{$ENDIF}

implementation

uses Windows, gh_types, gh_client, sol_engine, sol_lang, gg_syms, gg_types, gg_calls, arms_config,
     cluster_view, map_view;

var
  gOrigBlkA: Pointer = nil;     { the engine's Block_Get (original call target) at site A }
  gOrigBlkB: Pointer = nil;     { ... at site B }
  gPassBlock: Pointer = nil;    { original target for an inactive call-site wrapper }
  gFnParamCount, gFnParamValue: PtrUInt;
  gLabelsActive: Byte = 0;

type TFnParamCount = function(block: Pointer): LongInt; register;

{ Vanilla TStar_InitProperties names each star from Lang block "Star". In an
  added arm prefer Star.<text ID>; Star.<number> is the legacy fallback. The
  cluster is derived from coordinates because arms can have different counts. }
function GgStarBlockC(root, name, star: Pointer): Pointer; register;
var starBlock, el: Pointer; cluster: LongInt; id: WideString;
begin
  starBlock := ConfigBlockGet(root, name);
  Result := starBlock;
  if GgGetGalaxyCount < 2 then Exit;
  if PtrUInt(star) < $10000 then Exit;
  cluster := GgGetObjectCluster(star);
  if cluster <= 0 then Exit;

  id := GgGetArmId(cluster);
  el := nil;
  if id <> '' then el := ConfigGetElNoThrow(starBlock, id);
  if PtrUInt(el) < $10000 then
    el := ConfigGetElNoThrow(starBlock, GeIntToWS(cluster));
  if (PtrUInt(el) > $10000) and (PLongInt(PtrUInt(el) + $10)^ = 2) then  { El->tip==2 => block }
  begin
    if (PtrUInt(PPointer(PtrUInt(el) + $20)^) > $10000) and
       (TFnParamCount(Pointer(gFnParamCount))(PPointer(PtrUInt(el) + $20)^) > 0) then
      Result := PPointer(PtrUInt(el) + $20)^;               { El->block }
  end;
end;

{ The game has already computed global Stars.IndexOf mod pool size when the
  second Block_Get returns. For a named pool, replace EDI with the position
  among stars of this arm. Game/script star indices themselves are untouched. }
function GgStarLocalNameIndexC(star, block: Pointer): LongInt; register;
var arm, local, poolSize: LongInt; id: WideString;
begin
  Result := -1;
  if (PtrUInt(star) < $10000) or (PtrUInt(block) < $10000) then Exit;
  arm := GgGetObjectCluster(star);
  if arm <= 0 then Exit;
  id := GgGetArmId(arm);
  if (id = '') or (LangBlock('Star.' + id) <> block) then Exit;
  poolSize := TFnParamCount(Pointer(gFnParamCount))(block);
  if poolSize <= 0 then Exit;
  local := GgStarOrdinalInArm(star);
  if local >= 0 then Result := local mod poolSize;
end;

{ naked wrapper installed over the two `call TBlockParEC_Block_Get` sites
  inside TStar_InitProperties. On entry (mirroring the original call):
  eax=root, edx="Star"; the InitProperties frame is live so [ebp-4] = the
  star. All 3 args already fit EAX/EDX/ECX -- no push/pop needed. }
procedure StarBlockGetHook; assembler; nostackframe;
asm
  pushfd
  cmp  byte ptr [gLabelsActive], 0
  jne  @active
  popfd
  jmp  dword ptr [gPassBlock]
@active:
  popfd
  mov  ecx, esi             { star (Self) }
  call GgStarBlockC           { EAX=root,EDX=name,ECX=star -> EAX=result }
  ret
end;

{ Only site B follows the global-index modulo calculation and immediately
  passes EDI to GetParamValue. Keep site A's wrapper and both fallback paths. }
procedure StarBlockGetHookB; assembler; nostackframe;
asm
  pushfd
  cmp  byte ptr [gLabelsActive], 0
  jne  @active
  popfd
  jmp  dword ptr [gPassBlock]
@active:
  popfd
  mov  ecx, esi
  call GgStarBlockC
  push edi
  push eax
  mov  edx, eax
  mov  eax, esi
  call GgStarLocalNameIndexC
  mov  ecx, eax
  pop  eax
  pop  edi
  cmp  ecx, 0
  jl   @done
  mov  edi, ecx
@done:
  ret
end;

{ BUILD-SPECIFIC FACT (2026-10-06, O+): TStar_InitProperties keeps Self in ESI (`push ebx,esi,edi; mov ebx,edx; mov esi,eax;
  xor eax,eax; push ebp; push handler`); [ebp-4] is the Par element local there (nil at site A), not the star. The
  prologue is pinned here: 8B DA 8B F0 33 C0 55 68 must sit within 0x80 bytes before site A. }
function StarInEsi(site: PtrUInt): Boolean;
const PAT: array[0..7] of Byte = ($8B, $DA, $8B, $F0, $33, $C0, $55, $68);
var i, j: LongInt; p: PByte; ok: Boolean;
begin
  Result := False;
  if site < $400000 + $80 then Exit;
  for i := 0 to $80 - Length(PAT) do
  begin
    p := PByte(site - $80 + PtrUInt(i));
    ok := True;
    for j := 0 to High(PAT) do if p[j] <> PAT[j] then begin ok := False; Break; end;
    if ok then begin Result := True; Exit; end;
  end;
end;

{ BUILD-SPECIFIC FACT (2026-10-06, O+): after Block_Get at site B the
  instructions are `lea ecx,[ebp-4]; mov edx,edi; call GetParamValue`.
  Verify the actual call target as well as the register flow before touching EDI. }
function StarNameIndexInEdi(site: PtrUInt): Boolean;
const PAT: array[0..5] of Byte = ($8D, $4D, $FC, $8B, $D7, $E8);
var i: LongInt;
begin
  Result := False;
  if (site = 0) or (gFnParamValue = 0) then Exit;
  for i := 0 to High(PAT) do
    if PByte(site + 5 + PtrUInt(i))^ <> PAT[i] then Exit;
  Result := site + 15 + PLongInt(site + 11)^ = gFnParamValue;
end;

{ Lang "Constellations.ClusterNames.<idx>" (a WideString), or nil if absent. }
function GgGetClusterName(idx: LongInt): Pointer; inline;
begin
  Result := GgGetArmName(idx);
  if Result = nil then Result := LangGetStr('Constellations.ClusterNames.' + GeIntToWS(idx));
end;

{ galaxy-map cluster label (config `Label Name=ClusterName` in the form's
  object tree) -- called every galaxy-map frame from ApplyFix (starmap_fix
  section, below), which already has the form pointer. Absent element or
  absent ClusterNames -> silently does nothing. }
procedure GgUpdateClusterLabel(form: Pointer);
var idx: LongInt; name, root, obj: Pointer;
begin
  if PtrUInt(form) < $10000 then Exit;
  idx := GgViewClusterIdx;
  if idx < 0 then Exit;
  name := GgGetClusterName(idx);
  if name = nil then Exit;
  root := PPointer(PtrUInt(form) + $1C)^;
  if PtrUInt(root) < $10000 then Exit;
  obj := FindNamedObj(root, 'ClusterName');
  if PtrUInt(obj) > $10000 then SetElementText(obj, name);
end;

procedure ClusterLabelEvent(arg1, arg2: PtrUInt); cdecl;
begin
  if gLabelsActive = 0 then Exit;
  GgUpdateClusterLabel(Pointer(arg1));
end;

function MapLabels_Install: Boolean;
var r1, r2: LongInt;
begin
  Result := False;
  if gLabelsActive <> 0 then Exit(True);
  if not GgSymsResolve(['F_BlockGet', 'F_FindObj', 'F_GetEl', 'F_SetText',
    'P_Galaxy', 'SITE_STARBLK_A_ADDR', 'SITE_STARBLK_B_ADDR']) then
  begin GeLog('map_labels: symbols missing -> vanilla naming'); Exit; end;
  gFnParamCount := GeSym('TBlockParEC.GetParamCount');
  gFnParamValue := GeSym('TBlockParEC.GetParamValue');
  if (gFnParamCount = 0) or (gFnParamValue = 0) then
  begin GeLog('map_labels: name-pool symbols missing -> vanilla naming'); Exit; end;
  if not StarInEsi(SITE_STARBLK_A_ADDR) then
  begin GeLog('map_labels: TStar_InitProperties prologue does not keep the star in ESI -> vanilla naming'); Exit; end;
  if not StarNameIndexInEdi(SITE_STARBLK_B_ADDR) then
  begin GeLog('map_labels: star-name index flow differs -> vanilla naming'); Exit; end;
  r1 := SolHookCallSite(Api, 'MapLabels.StarBlockA', GE_OWNER, SITE_STARBLK_A_ADDR, F_BlockGet,
                        @StarBlockGetHook, @gOrigBlkA);
  if r1 = GH_OK then gPassBlock := gOrigBlkA;
  {$IFDEF GE_TESTHOOKS}
  if GetEnvironmentVariableA('SOL_TEST_PARTIAL', nil, 0) > 0 then r2 := GH_E_BADSPEC else
  {$ENDIF}
  r2 := SolHookCallSite(Api, 'MapLabels.StarBlockB', GE_OWNER, SITE_STARBLK_B_ADDR, F_BlockGet,
                        @StarBlockGetHookB, @gOrigBlkB);
  if (r2 = GH_OK) and (gPassBlock = nil) then gPassBlock := gOrigBlkB;
  if (r1 <> GH_OK) or (r2 <> GH_OK) then Exit;
  if not GeOn(EV_MAP_FRAME, @ClusterLabelEvent) then Exit;
  gLabelsActive := 1;
  Result := True;
end;

{$IFDEF GE_TESTHOOKS}
function MapLabels_TestActive: LongInt;
begin Result := gLabelsActive; end;
{$ENDIF}

end.
