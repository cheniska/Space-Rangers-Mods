unit script_optimizations;
{$mode delphi}{$H+}{$asmmode intel}{$R-}{$Q-}
{$INLINE ON}
interface
uses script_opt_scope;
function ScriptOptimizations_State:TOptState;
function ScriptOptimizations_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function ScriptOptimizations_SelfTest:LongInt;
{$ENDIF}
implementation
uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang,script_opt_events,
  script_copy_targets_logic;
function GetModuleHandleExW(Flags:DWORD;Name:PWideChar;var Module:HMODULE):BOOL;stdcall;
  external 'kernel32' name 'GetModuleHandleExW';
type
  PSnapshot=^TSnapshot;
  TSnapshot=packed record
    Edi,Esi,Ebp,SavedEsp,Ebx,Edx,Ecx,Eax,Flags:LongWord;
  end;
var
  OriginalBegin,OriginalEnd,AfterRemap:Pointer;
  OriginalCompileRaise,OriginalUiInitialize,NativeObjectFree:Pointer;
  CompileCleanupReady:Boolean;
  OriginalCopyBegin,OriginalCopyEnd,AfterCopyRemap:Pointer;
  Ready,Disabled:Boolean;
  CachedRoot:Pointer;
  CachedMode,CachedCopyMode:Integer;
  ConfigValid:Boolean;
  Compared,Different,Optimized,Skipped,Abandoned:LongInt;
{$IFDEF GE_TESTHOOKS}
  TestMode:Integer=-1;
  TestMismatch:Boolean=False;
{$ENDIF}
threadvar
  Pending:TCopyTargetPlan;
  HasPending:Boolean;
  PendingKind:Integer;

function CopyFeature(Kind:Integer):TOptFeature;inline;
begin if Kind=0 then Result:=optCopyFast else Result:=optCopy;end;

procedure Reloaded(A,B:PtrUInt);cdecl;
begin ConfigValid:=False;end;

function Mode(Kind:Integer=0):Integer;
var Root:Pointer;
begin
{$IFDEF GE_TESTHOOKS}
  if TestMode>=0 then Exit(TestMode);
{$ENDIF}
  Root:=LangRoot;
  if not ConfigValid or (Root<>CachedRoot) then begin
    CachedRoot:=Root;
    CachedMode:=LangGetInt('DLLSettings.ScriptOptimizations.CopyFromFast',0);
    CachedCopyMode:=LangGetInt('DLLSettings.ScriptOptimizations.CopyFrom',0);
    if (CachedMode<0) or (CachedMode>2) then CachedMode:=0;
    ConfigValid:=True;
  end;
  Result:=CachedMode;
  if Kind=1 then Result:=CachedCopyMode;
end;

function OnBegin(S:PSnapshot;Kind:Integer):LongInt;cdecl;
var SavedError:DWORD;M:Integer;Source:Pointer;Status:TCopyPlanResult;
begin
  SavedError:=GetLastError;Result:=0;
  try
    try
      if HasPending then begin
        HasPending:=False;ClearCopyTargetPlan(Pending);
        InterlockedIncrement(Abandoned);OptRecord(CopyFeature(PendingKind),optError);
      end;
      if not Ready or Disabled then Exit;
      M:=Mode(Kind);if not(M in[1,2])then Exit;
      { pushfd precedes pushad: SavedEsp points four bytes below native ESP. }
      Source:=PPointer(PtrUInt(S^.SavedEsp)+4)^;
      Status:=BuildCopyTargetPlan(Source,Pointer(S^.Edi),M=2,Pending);
      if Status<>copy_plan_ready then begin
        ClearCopyTargetPlan(Pending);InterlockedIncrement(Skipped);OptRecord(CopyFeature(Kind),optSkipped);Exit;
      end;
      if M=2 then begin
        HasPending:=True;PendingKind:=Kind;
{$IFDEF GE_TESTHOOKS}
        if TestMismatch then Pending.Targets[0]:=Pointer(1);
{$ENDIF}
      end
      else begin
        ApplyCopyTargetPlan(Pending);ClearCopyTargetPlan(Pending);
        InterlockedIncrement(Optimized);OptRecord(CopyFeature(Kind),optOptimized);Result:=1;
      end;
    except
      ClearCopyTargetPlan(Pending);HasPending:=False;Disabled:=True;
      OptRecord(CopyFeature(Kind),optError);
      GeLog('ScriptOptimizations: planning exception; disabled, original path');
    end;
  finally SetLastError(SavedError);end;
end;

procedure OnEnd;cdecl;
var SavedError:DWORD;First,N:Integer;
begin
  SavedError:=GetLastError;
  try
    if not HasPending then Exit;
    HasPending:=False;
    try
      N:=CompareCopyTargetPlan(Pending,First);
      InterlockedIncrement(Compared);OptRecord(CopyFeature(PendingKind),optCompared);
      if N<>0 then begin
        InterlockedIncrement(Different);OptRecord(CopyFeature(PendingKind),optDifferent);Disabled:=True;
        GeLog('ScriptOptimizations: CopyTargets mismatch at '+IntToStr(First)+
          '; original retained, optimization disabled');
      end;
    except
      Disabled:=True;
      OptRecord(CopyFeature(PendingKind),optError);
      GeLog('ScriptOptimizations: comparison exception; original retained');
    end;
    ClearCopyTargetPlan(Pending);
  finally SetLastError(SavedError);end;
end;

procedure BeginHook;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push dword 0
  push eax
  call OnBegin
  add esp,8
  test eax,eax
  jz @original
  popad
  popfd
  jmp [AfterRemap]
@original:
  popad
  popfd
  jmp [OriginalBegin]
end;

procedure CopyBeginHook;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push dword 1
  push eax
  call OnBegin
  add esp,8
  test eax,eax
  jz @original
  popad
  popfd
  jmp [AfterCopyRemap]
@original:
  popad
  popfd
  jmp [OriginalCopyBegin]
end;
procedure CopyEndHook;assembler;nostackframe;
asm
  pushfd
  pushad
  call OnEnd
  popad
  popfd
  jmp [OriginalCopyEnd]
end;

procedure EndHook;assembler;nostackframe;
asm
  pushfd
  pushad
  call OnEnd
  popad
  popfd
  jmp [OriginalEnd]
end;

procedure Report(A,B:PtrUInt);cdecl;
begin
  if Compared+Different+Optimized+Skipped+Abandoned=0 then Exit;
  if (Mode<>2) and(Mode(1)<>2)and not Disabled then Exit;
  GeLog('ScriptOptimizations CopyTargets compared='+IntToStr(Compared)+
    ' different='+IntToStr(Different)+' optimized='+IntToStr(Optimized)+
    ' skipped='+IntToStr(Skipped)+' abandoned='+IntToStr(Abandoned));
end;

type
  TNativeFree=procedure(Obj:Pointer);register;
  TNativeUiInitialize=procedure(Self,Block,Source:Pointer);register;

{ Only the audited error call inside CompileScriptText reaches this wrapper.
  EBX owns the analyzer, ESI owns the code, and EAX is the error BSTR. }
procedure CompileErrorCleanup;assembler;nostackframe;
asm
  push eax
  mov eax,esi
  call [NativeObjectFree]
  mov eax,ebx
  call [NativeObjectFree]
  pop eax
  jmp [OriginalCompileRaise]
end;

type
  TActCreate = function(vmt: Pointer; allocate: Byte): Pointer; register;
  TActEntry = function(nativeFrame: Pointer): Pointer; cdecl;
  TActInsert = procedure(list: Pointer; index: LongInt; entry: Pointer); register;
  TActAdd = function(list, entry: Pointer): LongInt; register;

threadvar
  ActEntryInConstruction: PPointer;

var
  OriginalActCreate, OriginalActEntry, OriginalActAdd, OriginalActInsert, ActIndexOf: Pointer;
  ActCleanupReady: Boolean;

function ActCreate(vmt: Pointer; allocate: Byte): Pointer; register;
begin
  Result := TActCreate(OriginalActCreate)(vmt,allocate);
  if ActEntryInConstruction <> nil then ActEntryInConstruction^ := Result;
end;

function ActEntry(nativeFrame: Pointer): Pointer; cdecl;
var old: PPointer; pending: Pointer;
begin
  if not ActCleanupReady then Exit(TActEntry(OriginalActEntry)(nativeFrame));
  old := ActEntryInConstruction;
  pending := nil;
  ActEntryInConstruction := @pending;
  try
    Result := TActEntry(OriginalActEntry)(nativeFrame);
    pending := nil;
  finally
    ActEntryInConstruction := old;
    if pending <> nil then TNativeFree(NativeObjectFree)(pending);
  end;
end;

function ActAdd(list, entry: Pointer): LongInt; register;
begin
  try
    Result := TActAdd(OriginalActAdd)(list,entry);
  except
    if ActCleanupReady and (TActAdd(ActIndexOf)(list,entry)<0) then
      TNativeFree(NativeObjectFree)(entry);
    raise;
  end;
end;

procedure ActInsert(list: Pointer; index: LongInt; entry: Pointer); register;
begin
  try
    TActInsert(OriginalActInsert)(list,index,entry);
  except
    if ActCleanupReady and (TActAdd(ActIndexOf)(list,entry)<0) then
      TNativeFree(NativeObjectFree)(entry);
    raise;
  end;
end;

procedure InstallActCleanup;
begin
  if ActCleanupReady or not GeSymsOk(['ResLife.ActCreateEntry','ResLife.ActCreateUnit','ResLife.ActNewCall',
    'ScriptOpt.ActAppendFirst','ScriptOpt.ActAppendLast','ScriptOpt.ActInsertFirst','ScriptOpt.ActInsertMiddle',
    'F_TListAdd','F_TEngineList_Insert','F_TListIndexOf']) then Exit;
  ActIndexOf := Pointer(GeSym('F_TListIndexOf'));
  if SolHookCallSite(Api,'ScriptOpt.ActNew','SolScriptOptimizations',
    GeSym('ResLife.ActNewCall'),GeSym('ResLife.ActCreateUnit'),@ActCreate,@OriginalActCreate)<>GH_OK then Exit;
  if SolHookCallSite(Api,'ScriptOpt.ActAppendFirst','SolScriptOptimizations',
    GeSym('ScriptOpt.ActAppendFirst'),GeSym('F_TListAdd'),@ActAdd,@OriginalActAdd)<>GH_OK then Exit;
  if SolHookCallSite(Api,'ScriptOpt.ActAppendLast','SolScriptOptimizations',
    GeSym('ScriptOpt.ActAppendLast'),GeSym('F_TListAdd'),@ActAdd,nil)<>GH_OK then Exit;
  if SolHookCallSite(Api,'ScriptOpt.ActInsertFirst','SolScriptOptimizations',
    GeSym('ScriptOpt.ActInsertFirst'),GeSym('F_TEngineList_Insert'),@ActInsert,@OriginalActInsert)<>GH_OK then Exit;
  if SolHookCallSite(Api,'ScriptOpt.ActInsertMiddle','SolScriptOptimizations',
    GeSym('ScriptOpt.ActInsertMiddle'),GeSym('F_TEngineList_Insert'),@ActInsert,nil)<>GH_OK then Exit;
  ActCleanupReady := SolHookEntryAuto(Api,'ScriptOpt.ActEntry','SolScriptOptimizations',
    GeSym('ResLife.ActCreateEntry'),'',@ActEntry,@OriginalActEntry)=GH_OK;
end;

{ The original caller publishes the entry only after initialization returns. }
procedure UiInitializeCleanup(Self,Block,Source:Pointer);register;
var Initialized:Boolean;
begin
  Initialized:=False;
  try
    TNativeUiInitialize(OriginalUiInitialize)(Self,Block,Source);
    Initialized:=True;
  finally
    if not Initialized then TNativeFree(NativeObjectFree)(Self);
  end;
end;

function InstallCompileCleanup:Boolean;
begin
  if CompileCleanupReady then Exit(True);
  Result:=False;
  if not GeSymsOk(['ScriptOpt.CompileErrorCall','ScriptOpt.UiInitializeCall',
    'ScriptOpt.RaiseWideError','TScriptGICacheUnit.Initialize','F_TObjectFree']) then Exit;
  NativeObjectFree:=Pointer(GeSym('F_TObjectFree'));
  if (OriginalCompileRaise=nil) and
     (SolHookCallSite(Api,'ScriptOpt.CompileErrorCleanup','SolScriptOptimizations',
       GeSym('ScriptOpt.CompileErrorCall'),GeSym('ScriptOpt.RaiseWideError'),
       @CompileErrorCleanup,@OriginalCompileRaise)<>GH_OK) then Exit;
  if (OriginalUiInitialize=nil) and
     (SolHookCallSite(Api,'ScriptOpt.UiInitializeCleanup','SolScriptOptimizations',
       GeSym('ScriptOpt.UiInitializeCall'),GeSym('TScriptGICacheUnit.Initialize'),
       @UiInitializeCleanup,@OriginalUiInitialize)<>GH_OK) then Exit;
  InstallActCleanup;
  CompileCleanupReady:=True;
  Result:=True;
end;

function ScriptOptimizations_Install:Boolean;
var Module:HMODULE;
begin
  if Ready then Exit(True);
  Result:=False;
  if not GeSymsOk(['ScriptRuntime.TCodeEC.CopyFromFast','ScriptRuntime.TCodeEC.CopyFrom',
    'ScriptOpt.CopyFast.RemapBegin','ScriptOpt.CopyFast.RemapEnd',
    'ScriptOpt.Copy.RemapBegin','ScriptOpt.Copy.RemapEnd']) then Exit;
  { Hooks cannot be unloaded. Pin before publishing either callback. }
  if not GetModuleHandleExW(1 or 4,PWideChar(@BeginHook),Module) then Exit;
  if not InstallCompileCleanup then
    GeLog('ScriptOptimizations: native compile cleanup unavailable for this build');
  AfterRemap:=Pointer(GeSym('ScriptOpt.CopyFast.RemapEnd'));
  AfterCopyRemap:=Pointer(GeSym('ScriptOpt.Copy.RemapEnd'));
  if SolHookSiteAuto(Api,'ScriptOpt.CopyFast.End','SolScriptOptimizations',
    GeSym('ScriptOpt.CopyFast.RemapEnd'),'8B 04 24 8B 50 18',@EndHook,@OriginalEnd)<>GH_OK then Exit;
  if SolHookSiteAuto(Api,'ScriptOpt.CopyFast.Begin','SolScriptOptimizations',
    GeSym('ScriptOpt.CopyFast.RemapBegin'),'8B 04 24 8B 58 10',
    @BeginHook,@OriginalBegin)<>GH_OK then Exit;
  if SolHookSiteAuto(Api,'ScriptOpt.Copy.End','SolScriptOptimizations',
    GeSym('ScriptOpt.Copy.RemapEnd'),'8B 04 24 8B 50 18',@CopyEndHook,@OriginalCopyEnd)<>GH_OK then Exit;
  if SolHookSiteAuto(Api,'ScriptOpt.Copy.Begin','SolScriptOptimizations',
    GeSym('ScriptOpt.Copy.RemapBegin'),'8B 04 24 8B 58 10',
    @CopyBeginHook,@OriginalCopyBegin)<>GH_OK then Exit;
  if not ScriptOptOnReload(@Reloaded) then Exit;
  if not ScriptOptOnReport(@Report) then Exit;
  Ready:=True;Result:=True;
end;
function ScriptOptimizations_State:TOptState;
begin Result.Installed:=(Ready);Result.Disabled:=Disabled;end;
{$IFDEF GE_TESTHOOKS}
{$I script_optimizations_test.inc}
{$ENDIF}
end.
