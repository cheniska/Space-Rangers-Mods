program profile_integration;
{$mode objfpc}{$H+}{$IMAGEBASE $10000000}
uses Windows,SysUtils,Classes,xeno_api,gh_types;
type TInit=function(H:PXenoPluginHostV1):LongWord;stdcall;
     TEnsure=function(H:PXenoPluginHostV1):LongInt;cdecl;
     TGetApi=function:PSolHookApi;cdecl;
     TTest=function:LongInt;cdecl;
const Names:array[0..14]of PAnsiChar=('Run','RunDebug','LinkAll','CopyCode','Evaluate',
  'Resolve','FindName','Assign','ActionCache','UICache','CompileText','ExecuteText','Galaxy','ClearCode','TurnJob');
var Host:XenoPluginHostV1;Base:Pointer;F:THandle;N,Size,Pe,Opt,Sec,I,Rva,Raw,Bytes:DWORD;
    Data:array of Byte;Core,Prof:HMODULE;Api:PSolHookApi;
    Root,Exe,Plugin:WideString;Addresses:array[0..14]of PtrUInt;Before:array[0..14]of Byte;
    Init:TInit;Test:TTest;ResultCode:LongInt;Lines,Parts:TStringList;Tamper,GatewayFirst,Missing:Boolean;Address:PtrUInt;
    Consumer:HMODULE;EnsureConsumer:TEnsure;
procedure Check(B:Boolean;const Name:string);
begin if not B then begin WriteLn('FAIL ',Name);Halt(1);end;WriteLn('PASS ',Name);end;
begin
  Exe:='E:\disasm2500\Rangers.exe';if ParamCount>0 then Exe:=WideString(ParamStr(1));
  Root:=WideString(ExtractFilePath(ParamStr(0)));Plugin:=Root;
  F:=CreateFileW(PWideChar(Exe),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_EXISTING,0,0);
  Check(F<>INVALID_HANDLE_VALUE,'open current EXE');Size:=GetFileSize(F,nil);SetLength(Data,Size);
  Check(ReadFile(F,Data[0],Size,N,nil) and (N=Size),'read image');CloseHandle(F);
  Pe:=PDWord(@Data[$3c])^;Opt:=Pe+24;
  WriteLn('mapping base=',IntToHex(PDWord(@Data[Opt+28])^,8),' size=',PDWord(@Data[Opt+56])^);
  Base:=VirtualAlloc(Pointer(PtrUInt(PDWord(@Data[Opt+28])^)),PDWord(@Data[Opt+56])^,
    MEM_COMMIT or MEM_RESERVE,PAGE_EXECUTE_READWRITE);
  if Base=nil then Base:=VirtualAlloc(Pointer(PtrUInt(PDWord(@Data[Opt+28])^)),PDWord(@Data[Opt+56])^,
    MEM_COMMIT,PAGE_EXECUTE_READWRITE);
  Check(Base=Pointer(PtrUInt(PDWord(@Data[Opt+28])^)),'map at preferred base WinError='+IntToStr(GetLastError));
  Move(Data[0],Base^,PDWord(@Data[Opt+60])^);
  Sec:=Opt+PWord(@Data[Pe+20])^;
  for I:=0 to PWord(@Data[Pe+6])^-1 do begin
    Rva:=PDWord(@Data[Sec+I*40+12])^;Bytes:=PDWord(@Data[Sec+I*40+16])^;
    Raw:=PDWord(@Data[Sec+I*40+20])^;
    if Bytes>0 then Move(Data[Raw],PByte(PtrUInt(Base)+Rva)^,Bytes);
  end;
  Tamper:=(ParamCount>1) and (ParamStr(2)='tamper');
  GatewayFirst:=(ParamCount>1) and (ParamStr(2)='gatewayfirst');
  Missing:=(ParamCount>1) and (ParamStr(2)='missing');
  if Tamper then begin
    Lines:=TStringList.Create;Parts:=TStringList.Create;
    try
      Lines.LoadFromFile(AnsiString(Root)+'SolSymbols.'+IntToHex(PDWord(@Data[Pe+8])^,8)+'.gsym');
      Parts.Delimiter:='|';Parts.StrictDelimiter:=True;Address:=0;
      for I:=0 to Lines.Count-1 do if Pos('func|SP.Run|',Lines[I])=1 then begin
        Parts.DelimitedText:=Lines[I];Address:=StrToInt('$'+Parts[5]);Break;
      end;
      Check(Address<>0,'tamper address from table');PByte(Address+32)^:=PByte(Address+32)^ xor 1;
    finally Parts.Free;Lines.Free;end;
  end;
  FillChar(Host,SizeOf(Host),0);Host.size:=SizeOf(Host);Host.apiVersion:=1;
  Host.gameModule:=HMODULE(Base);Host.gameRoot:=PWideChar(Root);Host.pluginRoot:=PWideChar(Plugin);
  Host.executablePath:=PWideChar(Exe);
  Core:=LoadLibraryW(PWideChar(Root+'SolHook.XenoPlugin.dll'));Check(Core<>0,'load SolHook');
  Check(TEnsure(GetProcAddress(Core,'SolHook_EnsureInit'))(@Host)=0,'initialize real hook core');
  Api:=TGetApi(GetProcAddress(Core,'SolHook_GetApi'))();Check(Api<>nil,'hook API');
  for I:=0 to High(Names) do begin
    Addresses[I]:=Api^.Resolve(PAnsiChar('SP.'+AnsiString(Names[I])));
    Check(Addresses[I]<>0,'resolve '+AnsiString(Names[I]));Before[I]:=PByte(Addresses[I])^;
    Check(Before[I]<>$e9,'before '+AnsiString(Names[I])+' vanilla entry');
  end;
  Consumer:=LoadLibraryW(PWideChar(Root+'gateway_consumer_test.dll'));
  Check(Consumer<>0,'load independent gateway consumer');
  EnsureConsumer:=TEnsure(GetProcAddress(Consumer,'GatewayConsumerEnsure'));
  Check(Assigned(EnsureConsumer),'consumer export');
  if GatewayFirst then begin
    Check(EnsureConsumer(@Host)=1,'independent DLL installs shared gateway first');
    Before[0]:=PByte(Addresses[0])^;
    Before[1]:=PByte(Addresses[1])^;
    Before[2]:=PByte(Addresses[2])^;
    Before[8]:=PByte(Addresses[8])^;
    Before[9]:=PByte(Addresses[9])^;
    Before[10]:=PByte(Addresses[10])^;
  end;
  if Missing then SetEnvironmentVariableA('SOL_TEST_MISSING_SYMBOL','SP.Run');
  Prof:=LoadLibraryW(PWideChar(Root+'SolScriptProfile.test.dll'));Check(Prof<>0,'load profiler');
  Init:=TInit(GetProcAddress(Prof,'XenoPlugin_Initialize'));ResultCode:=Init(@Host);
  if Missing then begin
    Check(ResultCode<>0,'missing required symbol refuses initialization');
    for I:=0 to High(Names) do Check(PByte(Addresses[I])^=Before[I],'missing-symbol leaves '+AnsiString(Names[I])+' unchanged');
    Halt(0);
  end;
  Check(ResultCode=0,'initialize profiler (lazy, off by default)');
  for I:=0 to High(Names) do Check(PByte(Addresses[I])^=Before[I],'disabled leaves '+AnsiString(Names[I])+' unchanged');
  Test:=TTest(GetProcAddress(Prof,'Profile_TestInstall'));Check(Assigned(Test),'test install export');
  if Tamper then begin
    Check(Test()=0,'altered function fingerprint refuses profiler group');
    for I:=0 to High(Names) do Check(PByte(Addresses[I])^=Before[I],'tamper leaves '+AnsiString(Names[I])+' entry unchanged');
    Halt(0);
  end;
  Check(Test()=1,'install all hooks through SolHook');
  Check(EnsureConsumer(@Host)=1,'independent DLL reuses shared gateway');
  for I:=0 to High(Names) do Check(PByte(Addresses[I])^=$e9,'after '+AnsiString(Names[I])+' detoured');
  Test:=TTest(GetProcAddress(Prof,'Profile_TestAbi'));Check(Assigned(Test),'ABI test export');
  ResultCode:=Test();Check(ResultCode=0,'registers/flags/stack forwarding, active and disabled callbacks: '+IntToStr(ResultCode));
  Test:=TTest(GetProcAddress(Prof,'Profile_TestReport'));Check(Assigned(Test),'report test export');
  Check(Test()=0,'native report through production logger');
  WriteLn('ALL PASSED (mapped image and synthetic originals; game not executed)');
end.
