unit arcade_progress;
{ Scale only the hidden 5..70 kill progression of player damage in the
  Keller arcade encounter. 100 percent is the exact original call path. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}{$ASMMODE INTEL}
interface
function ArcadeProgress_Install: Boolean;
function ArcadeProgress_Available: Boolean;
function ArcadeProgress_Selected: LongInt;
procedure ArcadeProgress_Apply(value: LongInt);
procedure ArcadeProgress_AfterNewGame;
procedure ArcadeProgress_AfterLoad;
procedure ArcadeProgress_SetLifecycleReady(value: Boolean);
implementation
uses sol_engine, sol_lang, gh_types, gh_client, script_fns;
const
  KEY_LANG = 'DLLSettings.ArcadeProgress.Enable';
  KEY_USER = 'SolArcadeProgress';
  C_HUNDRED: LongInt = 100;
type
  TFnGetVar = function(vars: Pointer; name: Pointer): Pointer; register;
  TFnSave = procedure(root, filename: Pointer; ansiText, sorted: Boolean); register;
  TFnDir = procedure(out path: WideString); register;
var
  gOriginalScale: Pointer = nil;
  gReady: Boolean = False;
  gLifecycleReady: Boolean = False;
  gSelected: LongInt = 100;
  gSelectedReady: Boolean = False;
  gActive: LongInt = 100;

function Clamp(value: LongInt): LongInt;
begin
  if value < 0 then Result := 0
  else if value > 200 then Result := 200
  else Result := value;
end;

function ArcadeProgress_Available: Boolean;
begin
  Result := gReady and gLifecycleReady and (LangGetInt(KEY_LANG, 0) <> 0);
end;

procedure ArcadeProgress_SetLifecycleReady(value: Boolean);
begin
  gLifecycleReady := value;
end;

function ArcadeProgress_Selected: LongInt;
begin
  if not gSelectedReady then
  begin
    gSelected := Clamp(UserGetInt(KEY_USER, 100));
    gSelectedReady := True;
  end;
  Result := gSelected;
end;

procedure SaveUserSettings;
var cell, root, fn, dirFn: PtrUInt; path: WideString;
begin
  cell := GeSym('Cfg.UserSettingsRootCell');
  fn := GeSym('TBlockParEC.SaveTextFile');
  dirFn := GeSym('F_GetGameUserDirectory');
  if (cell = 0) or (fn = 0) or (dirFn = 0) then Exit;
  root := PtrUInt(PPointer(cell)^);
  if root = 0 then Exit;
  root := PtrUInt(PPointer(root)^);
  if root = 0 then Exit;
  path := '';
  TFnDir(Pointer(dirFn))(path);
  if path <> '' then TFnSave(Pointer(fn))(Pointer(root), PWideChar(path + 'cfg.txt'), True, False);
end;

procedure ArcadeProgress_Apply(value: LongInt);
begin
  if not ArcadeProgress_Available then Exit;
  gSelected := Clamp(value);
  gSelectedReady := True;
  UserSetInt(KEY_USER, gSelected);
  SaveUserSettings;
end;

function SavedVar: Pointer;
var cell, root, fn: PtrUInt; name: WideString;
begin
  Result := nil;
  cell := GeSym('DomDiff.P_SharedScriptVariables');
  fn := GeSym('ScriptRuntime.TVarArrayEC.GetVarNE');
  if (cell = 0) or (fn = 0) then Exit;
  root := PtrUInt(PPointer(cell)^);
  if root = 0 then Exit;
  root := PtrUInt(PPointer(root)^);
  if root = 0 then Exit;
  name := KEY_USER;
  Result := TFnGetVar(Pointer(fn))(Pointer(root), Pointer(name));
end;

procedure ArcadeProgress_AfterNewGame;
var v: Pointer;
begin
  gActive := 100;
  if not ArcadeProgress_Available then Exit;
  gActive := ArcadeProgress_Selected;
  v := SavedVar;
  if v <> nil then SvSetInt(v, gActive)
  else GeLog('ArcadeProgress: persistent script variable missing at new game');
end;

procedure ArcadeProgress_AfterLoad;
var v: Pointer;
begin
  gActive := 100;
  if not ArcadeProgress_Available then Exit;
  v := SavedVar;
  if v <> nil then gActive := Clamp(SvGet(v));
end;

function EffectivePercent: LongInt;
begin
  Result := 100;
  if ArcadeProgress_Available then Result := gActive;
end;

{ BUILD-SPECIFIC FACT (6ADF851C): TabHit.ApplyDamage calls RemapClamped
  at the selected call site with five Double arguments pushed left-to-right.
  The kill count is the last push, at [esp+36] on entry here. The original
  callee pops 40 bytes and returns its Double result in ST(0). }
procedure ScaleCall; assembler; nostackframe;
asm
  pushad
  call EffectivePercent
  mov [esp+28], eax
  popad
  cmp eax, 100
  je @original
  push eax
  fld qword ptr [esp+40]
  fimul dword ptr [esp]
  fidiv dword ptr [C_HUNDRED]
  fstp qword ptr [esp+40]
  pop eax
@original:
  jmp dword ptr [gOriginalScale]
end;

function ArcadeProgress_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['SITE_ARCADE_PROGRESS_DAMAGE', 'F_RemapClamped',
    'DomDiff.P_SharedScriptVariables', 'ScriptRuntime.TVarArrayEC.GetVarNE',
    'F_VarSetInt', 'F_VarGetStr', 'Cfg.UserSettingsRootCell',
    'TBlockParEC.SaveTextFile', 'F_GetGameUserDirectory']) then
  begin
    GeLog('ArcadeProgress: symbols missing; vanilla damage');
    Exit;
  end;
  Result := SolHookCallSite(Api, 'ArcadeProgress.DamageScale', GE_OWNER,
    GeSym('SITE_ARCADE_PROGRESS_DAMAGE'), GeSym('F_RemapClamped'),
    @ScaleCall, @gOriginalScale) = GH_OK;
  gReady := Result;
end;
end.
