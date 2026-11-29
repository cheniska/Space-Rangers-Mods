unit sol_script_gateway;
{$mode delphi}{$H+}{$asmmode intel}
{ Shared client, compiled independently into each consumer DLL. The first
  consumer owns one native hook; all others use the common SolHook event bus.
  No script interpreter or profiling implementation belongs to this unit. }
interface
const ScriptRunSelectEvent='Script.Run.Select.v1';
      ScriptRunBeginEvent='Script.Run.Begin.v1';
      ScriptRunEndEvent='Script.Run.End.v1';
      ScriptDebugSelectEvent='Script.RunDebug.Select.v1';
      ScriptDebugBeginEvent='Script.RunDebug.Begin.v1';
      ScriptDebugEndEvent='Script.RunDebug.End.v1';
      ScriptCompileSelectEvent='Script.CompileText.Select.v1';
      ScriptCompileBeginEvent='Script.CompileText.Begin.v1';
      ScriptCompileEndEvent='Script.CompileText.End.v1';
      ScriptLowCompileSelectEvent='Script.CodeCompile.Select.v1';
      ScriptNativeCallSelectEvent='Script.NativeCall.Select.v1';
      ScriptNativeCallBeginEvent='Script.NativeCall.Begin.v1';
      ScriptNativeCallEndEvent='Script.NativeCall.End.v1';
      ScriptNativeLinkAll=0;ScriptNativeActionCache=1;ScriptNativeUiCache=2;
type
  PSolScriptNativeCallRequest=^TSolScriptNativeCallRequest;
  TSolScriptNativeCallRequest=packed record
    Size,Kind:LongWord;Self,Arg1,Arg2,Target:Pointer;
  end;
  PSolScriptRunRequest=^TSolScriptRunRequest;
  TSolScriptRunRequest=packed record
    Size:LongWord;Code,Process,Target:Pointer;
  end;
  PSolScriptDebugRequest=^TSolScriptDebugRequest;
  TSolScriptDebugRequest=packed record
    Size:LongWord;Code,Process,Target,Debug:Pointer;
  end;
  PSolScriptCompileRequest=^TSolScriptCompileRequest;
  TSolScriptCompileRequest=packed record
    Size:LongWord;Source,Target:Pointer;
  end;
  PSolScriptSnapshot=^TSolScriptSnapshot;
  PSolScriptLowCompileRequest=^TSolScriptLowCompileRequest;
  TSolScriptLowCompileRequest=packed record
    Size:LongWord;Code,Analyzer,SourceContext,Resolver,FirstToken,NextTokenOut,ResultOut,Target:Pointer;
  end;
  TSolScriptSnapshot=packed record
    Edi,Esi,Ebp,SavedEsp,Ebx,Edx,Ecx,Eax,Flags,ReturnAddress:LongWord;
  end;
function EnsureScriptRunGateway:Boolean;
function EnsureScriptDebugGateway:Boolean;
function EnsureScriptCompileGateway:Boolean;
function EnsureScriptLowCompileGateway:Boolean;
function EnsureScriptNativeCallGateways:Boolean;
function ScriptNativeCallOriginal(Kind:LongInt):Pointer;
implementation
uses Windows,SysUtils,sol_engine,gh_types,gh_client;
var Original:Pointer;Ready:Boolean;SelectId,BeginId,EndId:LongInt;
    DebugOriginal:Pointer;DebugReady:Boolean;DebugSelectId,DebugBeginId,DebugEndId:LongInt;
    CompileOriginal:Pointer;CompileReady:Boolean;CompileSelectId,CompileBeginId,CompileEndId:LongInt;
    LowCompileOriginal:Pointer;LowCompileReady:Boolean;LowCompileSelectId:LongInt;
function PinModule(Flags:DWORD;Address:Pointer;var Module:HMODULE):BOOL;stdcall;
  external 'kernel32.dll' name 'GetModuleHandleExW';
procedure EnterGateway(R:PSolScriptSnapshot);cdecl;
var Request:TSolScriptRunRequest;
begin
  if Api^.HasSubscribers(BeginId)<>0 then Api^.RaiseEvent(BeginId,PtrUInt(R),0);
  Request.Size:=SizeOf(Request);Request.Code:=Pointer(R.Eax);Request.Process:=Pointer(R.Edx);Request.Target:=Original;
  if Api^.HasSubscribers(SelectId)<>0 then Api^.RaiseEvent(SelectId,PtrUInt(@Request),0);
  { POPAD ignores its saved ESP slot. Keep the selected destination there
    until CALL consumes it, without changing entry registers or flags. }
  if Request.Target=nil then Request.Target:=Original;
  R.SavedEsp:=PtrUInt(Request.Target);
end;
procedure LeaveGateway(R:PSolScriptSnapshot);cdecl;
begin if Api^.HasSubscribers(EndId)<>0 then Api^.RaiseEvent(EndId,PtrUInt(R),0);end;
procedure Gateway;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push eax
  call EnterGateway
  add esp,4
  popad
  popfd
  call dword ptr [esp-24]
  pushfd
  pushad
  mov eax,esp
  push eax
  call LeaveGateway
  add esp,4
  popad
  popfd
  ret
end;
function EnsureScriptRunGateway:Boolean;
var Address:PtrUInt;Owner:array[0..127]of AnsiChar;Module:HMODULE;
begin
  if Ready then Exit(True);Result:=False;if Api=nil then Exit;
  Address:=GeSym('ScriptRuntime.TCodeEC.Run');if Address=0 then Address:=GeSym('SP.Run');
  if Address=0 then Exit;
  SelectId:=Api^.EventId(PAnsiChar(ScriptRunSelectEvent));BeginId:=Api^.EventId(PAnsiChar(ScriptRunBeginEvent));
  EndId:=Api^.EventId(PAnsiChar(ScriptRunEndEvent));if(SelectId<0)or(BeginId<0)or(EndId<0)then Exit;
  FillChar(Owner,SizeOf(Owner),0);
  if Api^.Owner(Address,@Owner[0],Length(Owner))<>0 then begin
    Ready:=AnsiString(PAnsiChar(@Owner[0]))='SolScriptGateway';Exit(Ready);
  end;
  Module:=0;if not PinModule(1 or 4,@Gateway,Module)then Exit;
  Ready:=SolHookEntryAuto(Api,'SolScriptGateway.Run','SolScriptGateway',Address,'',@Gateway,@Original)=GH_OK;
  Result:=Ready;
end;
procedure EnterDebugGateway(R:PSolScriptSnapshot);cdecl;
var Request:TSolScriptDebugRequest;
begin
  if Api^.HasSubscribers(DebugBeginId)<>0 then Api^.RaiseEvent(DebugBeginId,PtrUInt(R),0);
  Request.Size:=SizeOf(Request);Request.Code:=Pointer(R.Eax);Request.Process:=Pointer(R.Edx);
  Request.Debug:=Pointer(R.Ecx);Request.Target:=DebugOriginal;
  if Api^.HasSubscribers(DebugSelectId)<>0 then Api^.RaiseEvent(DebugSelectId,PtrUInt(@Request),0);
  if Request.Target=nil then Request.Target:=DebugOriginal;
  R.SavedEsp:=PtrUInt(Request.Target);
end;
procedure LeaveDebugGateway(R:PSolScriptSnapshot);cdecl;
begin if Api^.HasSubscribers(DebugEndId)<>0 then Api^.RaiseEvent(DebugEndId,PtrUInt(R),0);end;
procedure DebugGateway;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push eax
  call EnterDebugGateway
  add esp,4
  popad
  popfd
  call dword ptr [esp-24]
  pushfd
  pushad
  mov eax,esp
  push eax
  call LeaveDebugGateway
  add esp,4
  popad
  popfd
  ret
end;
function EnsureScriptDebugGateway:Boolean;
var Address:PtrUInt;Owner:array[0..127]of AnsiChar;Module:HMODULE;
begin
  if DebugReady then Exit(True);Result:=False;if Api=nil then Exit;
  Address:=GeSym('SP.RunDebug');if Address=0 then Exit;
  DebugSelectId:=Api^.EventId(PAnsiChar(ScriptDebugSelectEvent));
  DebugBeginId:=Api^.EventId(PAnsiChar(ScriptDebugBeginEvent));
  DebugEndId:=Api^.EventId(PAnsiChar(ScriptDebugEndEvent));
  if(DebugSelectId<0)or(DebugBeginId<0)or(DebugEndId<0)then Exit;
  FillChar(Owner,SizeOf(Owner),0);
  if Api^.Owner(Address,@Owner[0],Length(Owner))<>0 then begin
    DebugReady:=AnsiString(PAnsiChar(@Owner[0]))='SolScriptGateway';Exit(DebugReady);
  end;
  Module:=0;if not PinModule(1 or 4,@DebugGateway,Module)then Exit;
  DebugReady:=SolHookEntryAuto(Api,'SolScriptGateway.RunDebug','SolScriptGateway',Address,'',@DebugGateway,@DebugOriginal)=GH_OK;
  Result:=DebugReady;
end;
procedure EnterCompileGateway(R:PSolScriptSnapshot);cdecl;
var Request:TSolScriptCompileRequest;
begin
  if Api^.HasSubscribers(CompileBeginId)<>0 then Api^.RaiseEvent(CompileBeginId,PtrUInt(R),0);
  Request.Size:=SizeOf(Request);Request.Source:=Pointer(R.Eax);Request.Target:=CompileOriginal;
  if Api^.HasSubscribers(CompileSelectId)<>0 then Api^.RaiseEvent(CompileSelectId,PtrUInt(@Request),0);
  if Request.Target=nil then Request.Target:=CompileOriginal;
  R.SavedEsp:=PtrUInt(Request.Target);
end;
procedure LeaveCompileGateway(R:PSolScriptSnapshot);cdecl;
begin if Api^.HasSubscribers(CompileEndId)<>0 then Api^.RaiseEvent(CompileEndId,PtrUInt(R),0);end;
procedure CompileGateway;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push eax
  call EnterCompileGateway
  add esp,4
  popad
  popfd
  call dword ptr [esp-24]
  pushfd
  pushad
  mov eax,esp
  push eax
  call LeaveCompileGateway
  add esp,4
  popad
  popfd
  ret
end;
function EnsureScriptCompileGateway:Boolean;
var Address:PtrUInt;Owner:array[0..127]of AnsiChar;Module:HMODULE;
begin
  if CompileReady then Exit(True);Result:=False;if Api=nil then Exit;
  Address:=GeSym('SP.CompileText');if Address=0 then Exit;
  CompileSelectId:=Api^.EventId(PAnsiChar(ScriptCompileSelectEvent));
  CompileBeginId:=Api^.EventId(PAnsiChar(ScriptCompileBeginEvent));
  CompileEndId:=Api^.EventId(PAnsiChar(ScriptCompileEndEvent));
  if(CompileSelectId<0)or(CompileBeginId<0)or(CompileEndId<0)then Exit;
  FillChar(Owner,SizeOf(Owner),0);
  if Api^.Owner(Address,@Owner[0],Length(Owner))<>0 then begin
    CompileReady:=AnsiString(PAnsiChar(@Owner[0]))='SolScriptGateway';Exit(CompileReady);
  end;
  Module:=0;if not PinModule(1 or 4,@CompileGateway,Module)then Exit;
  CompileReady:=SolHookEntryAuto(Api,'SolScriptGateway.CompileText','SolScriptGateway',Address,'',@CompileGateway,@CompileOriginal)=GH_OK;
  Result:=CompileReady;
end;
procedure EnterLowCompileGateway(R:PSolScriptSnapshot);cdecl;
var Request:TSolScriptLowCompileRequest;Stack:PByte;
begin
  { PUSHAD/PUSHFD snapshot includes the native return address. The four
    following stack slots are ResultOut, NextTokenOut, FirstToken, Resolver.
    Audited Delphi register ABI; TCodeEC.Compile removes these 16 bytes. }
  Stack:=PByte(R)+SizeOf(TSolScriptSnapshot);
  Request.Size:=SizeOf(Request);Request.Code:=Pointer(R.Eax);
  Request.Analyzer:=Pointer(R.Edx);Request.SourceContext:=Pointer(R.Ecx);
  Request.ResultOut:=PPointer(Stack)^;Request.NextTokenOut:=PPointer(Stack+4)^;
  Request.FirstToken:=PPointer(Stack+8)^;Request.Resolver:=PPointer(Stack+12)^;
  Request.Target:=LowCompileOriginal;
  if Api^.HasSubscribers(LowCompileSelectId)<>0 then
    Api^.RaiseEvent(LowCompileSelectId,PtrUInt(@Request),0);
  if Request.Target=nil then Request.Target:=LowCompileOriginal;
  R.SavedEsp:=PtrUInt(Request.Target);
end;
procedure LowCompileGateway;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push eax
  call EnterLowCompileGateway
  add esp,4
  popad
  popfd
  { Tail jump retains the original return address and all stack arguments;
    the chosen compiler owns the hidden result and RET 16 cleanup. }
  jmp dword ptr [esp-24]
end;
function EnsureScriptLowCompileGateway:Boolean;
var Address:PtrUInt;Owner:array[0..127]of AnsiChar;Module:HMODULE;
begin
  if LowCompileReady then Exit(True);Result:=False;if Api=nil then Exit;
  Address:=GeSym('ScriptRuntime.TCodeEC.Compile');if Address=0 then Exit;
  LowCompileSelectId:=Api^.EventId(PAnsiChar(ScriptLowCompileSelectEvent));if LowCompileSelectId<0 then Exit;
  FillChar(Owner,SizeOf(Owner),0);
  if Api^.Owner(Address,@Owner[0],Length(Owner))<>0 then begin
    LowCompileReady:=AnsiString(PAnsiChar(@Owner[0]))='SolScriptGateway';Exit(LowCompileReady);
  end;
  Module:=0;if not PinModule(1 or 4,@LowCompileGateway,Module)then Exit;
  LowCompileReady:=SolHookEntryAuto(Api,'SolScriptGateway.CodeCompile','SolScriptGateway',Address,'',@LowCompileGateway,@LowCompileOriginal)=GH_OK;
  Result:=LowCompileReady;
end;
{$I sol_script_native_calls.inc}
end.
