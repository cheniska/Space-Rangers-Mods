program gh_flags_test;
{ Executable regression: guard must preserve arithmetic flags, all general registers and ESP.
  Tests the replacement and the original path after a real access violation auto-disables a hook. }
{$mode objfpc}{$H+}{$ASMMODE INTEL}
uses Windows, SysUtils, xeno_api, gh_types, gh_client;
const
  FLAG_MASK = $CD5; { CF PF AF ZF SF DF OF }
  INPUT_FLAGS: array[0..8] of LongWord = ($202,$203,$206,$212,$242,$282,$A02,$AD7,$ED7);
var
  fails: LongInt = 0;
  entry, original: Pointer;
  inputFlags, seenFlags, expectedEsp, seenEsp: LongWord;
  seen: array[0..7] of LongWord;
  nilPtr: PLongInt = nil;

procedure Check(ok: Boolean; const msg: string);
begin
  if ok then WriteLn('PASS  ',msg) else begin WriteLn('FAIL  ',msg); Inc(fails) end;
end;

procedure Capture; assembler; nostackframe;
asm
  mov dword ptr [seen], eax
  mov dword ptr [seen+4], ecx
  mov dword ptr [seen+8], edx
  mov dword ptr [seen+12], ebx
  mov dword ptr [seen+16], ebp
  mov dword ptr [seen+20], esi
  mov dword ptr [seen+24], edi
  mov dword ptr [seenEsp], esp
  pushfd
  pop dword ptr [seenFlags]
  ret
end;

procedure Invoke; assembler; nostackframe;
asm
  pushad
  mov dword ptr [expectedEsp], esp
  mov eax, $11223344
  mov ecx, $22334455
  mov edx, $33445566
  mov ebx, $44556677
  mov ebp, $55667788
  mov esi, $66778899
  mov edi, $778899AA
  push dword ptr [inputFlags]
  popfd
  call dword ptr [entry]
  popad
  cld { the DF=1 fixture must never escape into the Pascal RTL }
  ret
end;

procedure PassThrough; assembler; nostackframe;
asm jmp dword ptr [original] end;

function Fault: LongInt; cdecl;
begin nilPtr^ := 1; Result := 0 end;

procedure HostLog(a,b:PWideChar); stdcall;
begin end;

procedure CheckMatrix(const path: string);
var i: LongInt;
begin
  for i := Low(INPUT_FLAGS) to High(INPUT_FLAGS) do
  begin
    inputFlags := INPUT_FLAGS[i]; Invoke;
    Check((seenFlags and FLAG_MASK)=(inputFlags and FLAG_MASK),path+' EFLAGS '+HexStr(inputFlags,4));
    Check((seen[0]=$11223344) and (seen[1]=$22334455) and (seen[2]=$33445566) and
          (seen[3]=$44556677) and (seen[4]=$55667788) and (seen[5]=$66778899) and (seen[6]=$778899AA),
          path+' general registers '+IntToStr(i));
    Check(seenEsp=expectedEsp-4,path+' ESP '+IntToStr(i));
  end;
end;

var
  mem: PByte; host: XenoPluginHostV1; api: PSolHookApi;
  buf: array[0..519] of WideChar; root: UnicodeString;
  iniF: Text; i, r: LongInt; rel: LongInt; faultSeen: Boolean; unused: Pointer;
begin
  GetModuleFileNameW(0,@buf[0],Length(buf));
  root := ExtractFilePath(UnicodeString(PWideChar(@buf[0])));
  AssignFile(iniF,AnsiString(root+'SolHook.XenoPlugin.ini')); Rewrite(iniF);
  WriteLn(iniF,'[Safety]'); WriteLn(iniF,'Guard=1'); WriteLn(iniF,'AutoDisable=1');
  WriteLn(iniF,'TestAnyModule=1'); WriteLn(iniF,'DumpEverySec=0'); CloseFile(iniF);
  FillChar(host,SizeOf(host),0); host.size:=SizeOf(host); host.apiVersion:=1;
  host.gameModule:=GetModuleHandleW(nil); host.gameRoot:=PWideChar(root);
  host.pluginRoot:=PWideChar(root); host.log:=@HostLog;
  api:=SolHookConnect(@host); Check(api<>nil,'connect'); if api=nil then Halt(1);
  mem:=VirtualAlloc(nil,4096,MEM_COMMIT or MEM_RESERVE,PAGE_EXECUTE_READWRITE);
  Check(mem<>nil,'fixture allocation'); if mem=nil then Halt(1);
  { two independent sites: five NOPs then a jump to the capture routine }
  for i:=0 to 1 do
  begin
    FillChar((mem+i*32)^,5,$90); mem[i*32+5]:=$E9;
    rel:=LongInt(PtrUInt(@Capture))-LongInt(PtrUInt(mem)+PtrUInt(i*32)+10);
    Move(rel,mem[i*32+6],4);
  end;
  entry:=mem; CheckMatrix('baseline');
  r:=SolHookSiteAuto(api,'Flags.Pass','flags-test',PtrUInt(mem),'90 90 90 90 90',@PassThrough,@original);
  Check(r=GH_OK,'pass-through hook installed'); if r<>GH_OK then Halt(1);
  CheckMatrix('guard enabled');
  Check(SolHookHits(api,'Flags.Pass')=Length(INPUT_FLAGS),'guard hit counter still works');
  r:=SolHookSiteAuto(api,'Flags.Fault','flags-test',PtrUInt(mem)+32,'90 90 90 90 90',@Fault,@unused);
  Check(r=GH_OK,'fault hook installed'); if r<>GH_OK then Halt(1);
  entry:=mem+32; faultSeen:=False;
  try Invoke except on E: EAccessViolation do faultSeen:=True end;
  Check(faultSeen,'real access violation surfaced');
  Check(LongWord(SolHookHits(api,'Flags.Fault'))=$80000001,'fault auto-disabled the hook');
  CheckMatrix('guard disabled after fault');
  Check(LongWord(SolHookHits(api,'Flags.Fault'))=$80000000+1+Length(INPUT_FLAGS),'disabled guard still counts calls');
  if fails=0 then WriteLn('ALL PASSED (flags, registers, stack)') else WriteLn(fails,' FAILED');
  Halt(Ord(fails<>0));
end.
