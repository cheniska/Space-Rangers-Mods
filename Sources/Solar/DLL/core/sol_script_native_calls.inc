{ Three register-only Delphi calls shared by the profiler and DLL engine.
  LinkAll is void; both cache getters return EAX. No callee stack arguments. }
var NativeCallsReady:Boolean;NativeCallOriginals:array[0..2]of Pointer;
    NativeSelectId,NativeBeginId,NativeEndId:LongInt;
procedure EnterNativeCall(R:PSolScriptSnapshot;Kind:LongInt);cdecl;
var Request:TSolScriptNativeCallRequest;
begin
  if Api^.HasSubscribers(NativeBeginId)<>0 then Api^.RaiseEvent(NativeBeginId,PtrUInt(R),Kind);
  Request.Size:=SizeOf(Request);Request.Kind:=Kind;Request.Self:=Pointer(R.Eax);
  Request.Arg1:=Pointer(R.Edx);Request.Arg2:=Pointer(R.Ecx);Request.Target:=NativeCallOriginals[Kind];
  if NativeCallsReady and(Api^.HasSubscribers(NativeSelectId)<>0)then
    Api^.RaiseEvent(NativeSelectId,PtrUInt(@Request),Kind);
  if Request.Target=nil then Request.Target:=NativeCallOriginals[Kind];
  R.SavedEsp:=PtrUInt(Request.Target);
end;
procedure LeaveNativeCall(R:PSolScriptSnapshot;Kind:LongInt);cdecl;
begin
  if Api^.HasSubscribers(NativeEndId)<>0 then Api^.RaiseEvent(NativeEndId,PtrUInt(R),Kind);
end;
procedure NativeLinkCall;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push dword 0
  push eax
  call EnterNativeCall
  add esp,8
  mov edi,[esp]
  mov esi,[esp+4]
  mov ebp,[esp+8]
  mov ebx,[esp+16]
  mov edx,[esp+20]
  mov ecx,[esp+24]
  mov eax,[esp+28]
  push dword ptr [esp+32]
  popfd
  lea esp,[esp+12]
  call dword ptr [esp]
  lea esp,[esp+24]
  pushfd
  pushad
  mov eax,esp
  push dword 0
  push eax
  call LeaveNativeCall
  add esp,8
  popad
  popfd
  ret
end;
procedure NativeActionCacheCall;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push dword 1
  push eax
  call EnterNativeCall
  add esp,8
  mov edi,[esp]
  mov esi,[esp+4]
  mov ebp,[esp+8]
  mov ebx,[esp+16]
  mov edx,[esp+20]
  mov ecx,[esp+24]
  mov eax,[esp+28]
  push dword ptr [esp+32]
  popfd
  lea esp,[esp+12]
  call dword ptr [esp]
  lea esp,[esp+24]
  pushfd
  pushad
  mov eax,esp
  push dword 1
  push eax
  call LeaveNativeCall
  add esp,8
  popad
  popfd
  ret
end;
procedure NativeUiCacheCall;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,esp
  push dword 2
  push eax
  call EnterNativeCall
  add esp,8
  mov edi,[esp]
  mov esi,[esp+4]
  mov ebp,[esp+8]
  mov ebx,[esp+16]
  mov edx,[esp+20]
  mov ecx,[esp+24]
  mov eax,[esp+28]
  push dword ptr [esp+32]
  popfd
  lea esp,[esp+12]
  call dword ptr [esp]
  lea esp,[esp+24]
  pushfd
  pushad
  mov eax,esp
  push dword 2
  push eax
  call LeaveNativeCall
  add esp,8
  popad
  popfd
  ret
end;
function ScriptNativeCallOriginal(Kind:LongInt):Pointer;
begin
  Result:=nil;if(Kind>=0)and(Kind<=High(NativeCallOriginals))then Result:=NativeCallOriginals[Kind];
end;
function EnsureScriptNativeCallGateways:Boolean;
const Symbols:array[0..2]of AnsiString=('SP.LinkAll','SP.ActionCache','SP.UICache');
var Addresses:array[0..2]of PtrUInt;Targets:array[0..2]of Pointer;
    I:Integer;Owner:array[0..127]of AnsiChar;Module:HMODULE;
begin
  if NativeCallsReady then Exit(True);Result:=False;if Api=nil then Exit;
  for I:=0 to High(Addresses)do begin Addresses[I]:=GeSym(Symbols[I]);if Addresses[I]=0 then Exit;end;
  NativeSelectId:=Api^.EventId(PAnsiChar(ScriptNativeCallSelectEvent));
  NativeBeginId:=Api^.EventId(PAnsiChar(ScriptNativeCallBeginEvent));
  NativeEndId:=Api^.EventId(PAnsiChar(ScriptNativeCallEndEvent));
  if(NativeSelectId<0)or(NativeBeginId<0)or(NativeEndId<0)then Exit;
  Targets[0]:=@NativeLinkCall;Targets[1]:=@NativeActionCacheCall;Targets[2]:=@NativeUiCacheCall;
  Module:=0;if not PinModule(1 or 4,@NativeLinkCall,Module)then Exit;
  for I:=0 to High(Addresses)do begin
    if NativeCallOriginals[I]<>nil then Continue;
    FillChar(Owner,SizeOf(Owner),0);
    if Api^.Owner(Addresses[I],@Owner[0],Length(Owner))<>0 then begin
      if AnsiString(PAnsiChar(@Owner[0]))<>'SolScriptGateway'then Exit;
      Continue;
    end;
    if SolHookEntryAuto(Api,'SolScriptGateway.'+Symbols[I],'SolScriptGateway',Addresses[I],'',
      Targets[I],@NativeCallOriginals[I])<>GH_OK then Exit;
  end;
  NativeCallsReady:=True;Result:=True;
end;
