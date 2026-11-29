unit hyper_visual;
{ Per-engine graphics for ordinary intra-arm jumps. A gate is associated with the
  ship that creates it; the image path is changed only while that gate attaches.
  The inter-arm hole and the jump loading screen are outside this unit. }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function HyperVisual_Install: Boolean;

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_lang, equip_variant;

const
  ITEM_SPECIAL_OFS = $54;
  TPL_STRIDE = 292;
  TPL_NAME_OFS = $104;
  GATE_VANILLA = 'Bm.Gate2.00?NoConvertPF';
  EFFECT_VANILLA = 'Bm.Gate2.GateEffect?NoConvertPF';

type
  TPrepareFn = procedure(ship: Pointer; step: LongInt; recordFilm: Byte); register;
  TCreateGateFn = function(galaxy: Pointer; withEffect: Byte): Pointer; register;
  TClearGatesFn = procedure(galaxy: Pointer); register;
  TAttachFn = procedure(gate, space: Pointer); register;
  { Delphi passes both TPoint records by address: EAX=image, EDX=WideString,
    ECX=&ImageSize, [ESP+4]=&Pivot (verified at TGateSE.AttachToSpace). }
  TSetImageFn = procedure(image, path, sizePtr, pivotPtr: Pointer); register;
  TGetEngineFn = function(ship: Pointer): Pointer; register;
  TFindResourceFn = function(root, path: Pointer): Pointer; register;
  TGateRecord = record
    Gate, Effect: Pointer;
    GatePath, EffectPath: WideString;
  end;

var
  gOrigPrepare, gOrigCreate, gOrigClear: Pointer;
  gOrigAttachGate, gOrigAttachEffect, gOrigSetImage: Pointer;
  gGetEngine, gItemDB, gItemDBCount, gCacheCell, gFindResource: PtrUInt;
  gShip, gAttach: Pointer;
  gGates: array of TGateRecord;

function Enabled: Boolean; inline;
begin
  Result := LangGetInt('DLLSettings.HyperVisual.Enable', 0) <> 0;
end;

function LangText(const path: WideString): WideString;
var p: Pointer;
begin
  p := LangGetStr(path);
  if p = nil then Result := '' else Result := WideString(PWideChar(p));
end;

function ResourceExists(const path: WideString): Boolean;
var cell, root: Pointer;
begin
  Result := False;
  if (path = '') or (gCacheCell = 0) or (gFindResource = 0) then Exit;
  cell := PPointer(gCacheCell)^;
  if cell = nil then Exit;
  root := PPointer(cell)^;
  if root = nil then Exit;
  Result := TFindResourceFn(Pointer(gFindResource))(root, Pointer(path)) <> nil;
end;

procedure EnginePaths(engine: Pointer; out gatePath, effectPath: WideString);
var i, count: LongInt; arr, p: Pointer; name: WideString;
begin
  gatePath := '';
  effectPath := '';
  if engine = nil then Exit;
  { An explicit special-module visual takes priority, whether the engine is
    vanilla or a cosmetic variant. Stock acrins have no such Lang property. }
  i := PLongInt(PtrUInt(engine) + ITEM_SPECIAL_OFS)^ - 1;
  if (i >= 0) and (gItemDB <> 0) and (gItemDBCount <> 0) then
  begin
    count := PLongInt(gItemDBCount)^;
    arr := PPointer(gItemDB)^;
    if (arr <> nil) and (i < count) then
    begin
      p := PPointer(PtrUInt(arr) + PtrUInt(i) * TPL_STRIDE + TPL_NAME_OFS)^;
      if p <> nil then
      begin
        name := WideString(PWideChar(p));
        gatePath := LangText('MicroModuls.' + name + '.HyperJumpVisual');
        if gatePath <> '' then
          effectPath := LangText('MicroModuls.' + name + '.HyperJumpEffect');
      end;
    end;
  end;
  if (gatePath <> '') and not ResourceExists(gatePath) then
  begin
    gatePath := '';
    effectPath := '';
  end;
  if gatePath = '' then EquipVariantJump(engine, gatePath, effectPath);
  if (gatePath <> '') and not ResourceExists(gatePath) then
  begin
    gatePath := '';
    effectPath := '';
  end;
  if (effectPath <> '') and not ResourceExists(effectPath) then effectPath := '';
end;

function FindGate(obj: Pointer; effect: Boolean): LongInt;
var i: LongInt;
begin
  Result := -1;
  for i := 0 to High(gGates) do
    if ((not effect) and (gGates[i].Gate = obj)) or
       (effect and (gGates[i].Effect = obj)) then Exit(i);
end;

procedure HkPrepare(ship: Pointer; step: LongInt; recordFilm: Byte); register;
var saved: Pointer;
begin
  saved := gShip;
  gShip := ship;
  try TPrepareFn(gOrigPrepare)(ship, step, recordFilm);
  finally gShip := saved; end;
end;

function HkCreate(galaxy: Pointer; withEffect: Byte): Pointer; register;
var engine: Pointer; gp, ep: WideString; n: LongInt;
begin
  Result := TCreateGateFn(gOrigCreate)(galaxy, withEffect);
  if (Result = nil) or (gShip = nil) or not Enabled then Exit;
  engine := TGetEngineFn(Pointer(gGetEngine))(gShip);
  EnginePaths(engine, gp, ep);
  if gp = '' then Exit;
  n := Length(gGates);
  SetLength(gGates, n + 1);
  gGates[n].Gate := PPointer(Result)^;
  gGates[n].Effect := PPointer(PtrUInt(Result) + $0C)^;
  gGates[n].GatePath := gp;
  gGates[n].EffectPath := ep;
end;

procedure HkClear(galaxy: Pointer); register;
begin
  TClearGatesFn(gOrigClear)(galaxy);
  SetLength(gGates, 0);
end;

procedure HkAttachGate(gate, space: Pointer); register;
var saved: Pointer;
begin
  saved := gAttach;
  gAttach := gate;
  try TAttachFn(gOrigAttachGate)(gate, space);
  finally gAttach := saved; end;
end;

procedure HkAttachEffect(effect, space: Pointer); register;
var saved: Pointer;
begin
  saved := gAttach;
  gAttach := effect;
  try TAttachFn(gOrigAttachEffect)(effect, space);
  finally gAttach := saved; end;
end;

procedure HkSetImage(image, path, sizePtr, pivotPtr: Pointer); register;
var i: LongInt; newPath, fullPath, requested: WideString;
begin
  newPath := '';
  if (gAttach = nil) or not Enabled then
  begin
    TSetImageFn(gOrigSetImage)(image, path, sizePtr, pivotPtr);
    Exit;
  end;
  if path <> nil then requested := WideString(PWideChar(path)) else requested := '';
  if gAttach <> nil then
  begin
    if requested = GATE_VANILLA then
    begin
      i := FindGate(gAttach, False);
      if i >= 0 then newPath := gGates[i].GatePath;
    end
    else if requested = EFFECT_VANILLA then
    begin
      i := FindGate(gAttach, True);
      if i >= 0 then newPath := gGates[i].EffectPath;
    end;
  end;
  if (newPath <> '') and not ResourceExists(newPath) then newPath := '';
  if newPath <> '' then
  begin
    fullPath := newPath + '?NoConvertPF';
    TSetImageFn(gOrigSetImage)(image, Pointer(fullPath), sizePtr, pivotPtr);
  end
  else TSetImageFn(gOrigSetImage)(image, path, sizePtr, pivotPtr);
end;

function HyperVisual_Install: Boolean;
var ok: Boolean;
begin
  Result := False;
  if not GeSymsOk(['F_TShip_PrepareTurnMovement', 'F_TShip_GetEngine',
                   'TGalaxy.CreateJumpGate', 'TGalaxy.ClearJumpGates',
                   'TGateSE.AttachToSpace', 'TGateEffectSE.AttachToSpace',
                   'TRotateImageGaiGI.SetImage', 'G_ItemDB', 'G_ItemDBCount',
                   'Cfg.CacheDataRootCell', 'TDataEC.FindEntryByPath']) then
  begin GeLog('hyper_visual: symbols missing -> vanilla gate'); Exit; end;
  gGetEngine := GeSym('F_TShip_GetEngine');
  gItemDB := GeSym('G_ItemDB');
  gItemDBCount := GeSym('G_ItemDBCount');
  gCacheCell := GeSym('Cfg.CacheDataRootCell');
  gFindResource := GeSym('TDataEC.FindEntryByPath');
  ok := SolHookEntryAuto(Api, 'HyperVisual.Prepare', GE_OWNER, GeSym('F_TShip_PrepareTurnMovement'), '', @HkPrepare, @gOrigPrepare) = GH_OK;
  ok := (SolHookEntryAuto(Api, 'HyperVisual.Create', GE_OWNER, GeSym('TGalaxy.CreateJumpGate'), '', @HkCreate, @gOrigCreate) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'HyperVisual.Clear', GE_OWNER, GeSym('TGalaxy.ClearJumpGates'), '', @HkClear, @gOrigClear) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'HyperVisual.AttachGate', GE_OWNER, GeSym('TGateSE.AttachToSpace'), '', @HkAttachGate, @gOrigAttachGate) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'HyperVisual.AttachEffect', GE_OWNER, GeSym('TGateEffectSE.AttachToSpace'), '', @HkAttachEffect, @gOrigAttachEffect) = GH_OK) and ok;
  ok := (SolHookEntryAuto(Api, 'HyperVisual.SetImage', GE_OWNER, GeSym('TRotateImageGaiGI.SetImage'), '', @HkSetImage, @gOrigSetImage) = GH_OK) and ok;
  if not ok then begin GeLog('hyper_visual: hook installation incomplete'); Exit; end;
  Result := True;
end;

end.
