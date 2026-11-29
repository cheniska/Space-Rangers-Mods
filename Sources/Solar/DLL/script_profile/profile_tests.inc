{ Test-only exports. Never execute a byte of the mapped game in the integration test. }
var TestInputs,TestResult,TestFlags,TestStack:LongWord;
    TestTarget,TestRunTarget:Pointer;
    TestEcx:LongWord=$12345678;
    TestEax:LongWord=$11223344;
    TestEdx:LongWord=$55667788;
    SyntheticCode:array[0..15]of LongWord;
procedure FakeOriginal;assembler;nostackframe;
asm
  pushfd
  pop dword ptr [TestFlags]
  mov dword ptr [TestInputs],0
  cmp eax,[TestEax]
  jne @@done
  cmp edx,[TestEdx]
  jne @@done
  cmp ecx,[TestEcx]
  jne @@done
  mov dword ptr [TestInputs],1
@@done:
  mov eax,44332211h
  mov edx,76543210h
  stc
  ret
end;
procedure FakeStackOriginal;assembler;nostackframe;
asm
  push eax
  mov eax,[esp+8]
  mov [TestStack],eax
  pop eax
  call FakeOriginal
  ret 4
end;
procedure FakeCompileOriginal;assembler;nostackframe;
asm
  call FakeOriginal
  lea eax,[SyntheticCode]
  ret
end;
procedure Probe;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,[TestEax]
  mov edx,[TestEdx]
  mov ecx,[TestEcx]
  stc
  call dword ptr [TestTarget]
  mov [TestResult],eax
  pushfd
  pop eax
  and eax,1
  mov [TestFlags],eax
  popad
  popfd
end;
procedure ProbeStack;assembler;nostackframe;
asm
  pushfd
  pushad
  mov eax,[TestEax]
  mov edx,[TestEdx]
  mov ecx,[TestEcx]
  stc
  push dword 13579BDFh
  call dword ptr [TestTarget]
  mov [TestResult],eax
  popad
  popfd
end;
procedure FakeRaise;
begin raise Exception.Create('profiler synthetic exception');end;
procedure TestSelectRun(A,B:PtrUInt);cdecl;
begin PSolScriptRunRequest(A)^.Target:=TestRunTarget;end;
procedure TestSelectDebug(A,B:PtrUInt);cdecl;
var R:PSolScriptDebugRequest;
begin
  R:=PSolScriptDebugRequest(A);
  if(R^.Size<>SizeOf(R^))or(PtrUInt(R^.Debug)<>TestEcx)then
    raise Exception.Create('Debug gateway request ABI mismatch');
  R^.Target:=TestRunTarget;
end;
procedure TestSelectCompile(A,B:PtrUInt);cdecl;
var R:PSolScriptCompileRequest;
begin
  R:=PSolScriptCompileRequest(A);
  if(R^.Size<>SizeOf(R^))or(PtrUInt(R^.Source)<>TestEax)then
    raise Exception.Create('Compiler gateway request ABI mismatch');
  R^.Target:=TestRunTarget;
end;
procedure TestSelectNative(A,B:PtrUInt);cdecl;
var R:PSolScriptNativeCallRequest;
begin
  R:=PSolScriptNativeCallRequest(A);
  if(R^.Size<>SizeOf(R^))or(PtrUInt(R^.Self)<>TestEax)or
    (PtrUInt(R^.Arg1)<>TestEdx)or(PtrUInt(R^.Arg2)<>TestEcx)or(R^.Kind<>B)then
    raise Exception.Create('Native shared gateway request ABI mismatch');
  R^.Target:=TestRunTarget;
end;
function Profile_TestInstall:LongInt;cdecl;
begin
  Enabled:=True;Detail:=2;SampleMs:=0;
  Result:=Ord(EnsureHooks);
  if (Result<>0) and not(StarHookReady and MissileHookReady and StageHooksReady and
     (ShipHooksInstalled=12)) then Result:=2;
end;
function Profile_TestReport:LongInt;cdecl;
begin Report;Result:=0;end;
function Profile_TestAbi:LongInt;cdecl;
var SavedFind,SavedEval,SavedJob,SavedStar,SavedMissile,SavedStage,SavedShip:Pointer;SavedEnabled:Boolean;SavedDetail:LongInt;
    Before,Started:Int64;CompileText,ScriptFileName:WideString;NativeKind,StarStat,RunStat,PairStat:Integer;ExpectedResult:LongWord;
    SavedCurrentScriptCell:PtrUInt;ScriptRef,ScriptCell:Pointer;
    ScriptRecord:array[0..5]of LongWord;
    ContextStack:TProfileStack;
    InfoCell,InfoVariable:Pointer;InfoList:array[0..3]of LongWord;
    InfoItems:array[0..0]of Pointer;InfoRecord:array[0..9]of LongWord;
    InfoEntry:array[0..6]of LongWord;InfoType,InfoSource:WideString;
    StarData:array[0..20]of LongWord;StarShips,StarMissiles:array[0..3]of LongWord;
    StarName:WideString;
    InvocationCode,DefinitionCode,OuterCode:array[0..10]of LongWord;
    FunctionVars:array[0..3]of LongWord;FunctionItems:array[0..0]of Pointer;
    FunctionCell:array[0..14]of LongWord;FunctionText:WideString;
const NativeNames:array[0..2]of AnsiString=('SP.LinkAll','SP.ActionCache','SP.UICache');
begin
  Result:=0;SavedFind:=Original[K_FIND];SavedEval:=Original[K_EVAL];
  SavedJob:=Original[K_JOB];SavedStar:=Original[K_STAR];SavedMissile:=Original[K_MISSILE];
  SavedStage:=OriginalStage[0];SavedCurrentScriptCell:=CurrentScriptCell;
  SavedShip:=Original[K_SHIP_DAY];
  SavedEnabled:=Enabled;SavedDetail:=Detail;
  try
    Original[K_FIND]:=@FakeOriginal;Original[K_EVAL]:=@FakeStackOriginal;
    TestTarget:=@WrapFindName;
    Enabled:=False;Probe;
    if (TestInputs<>1) or (TestResult<>$44332211) or (TestFlags<>1) then Exit(1);
    Enabled:=True;Detail:=2;Before:=CallbackFaults;Probe;
    if (TestInputs<>1) or (TestResult<>$44332211) or (TestFlags<>1) then Exit(2);
    if CallbackFaults<>Before then Exit(3);
    Enabled:=False;TestTarget:=@WrapEvaluate;ProbeStack;
    if (TestInputs<>1) or (TestResult<>$44332211) or (TestStack<>$13579BDF) then Exit(4);
    TestEcx:=LongWord(@SyntheticCode[0]);Enabled:=True;Before:=CallbackFaults;ProbeStack;
    if (TestInputs<>1) or (TestResult<>$44332211) or (TestStack<>$13579BDF) then Exit(5);
    if CallbackFaults<>Before then Exit(6);
    TestEcx:=$12345678;TestTarget:=@WrapFindName;Original[K_FIND]:=@FakeRaise;
    Before:=Aborted;
    try Probe;except on E:Exception do ;end;
    Original[K_FIND]:=@FakeOriginal;Probe;
    if (Aborted<=Before) or (Threads[ThreadIndex-1].Stack.Depth<>0) then Exit(7);
    SyntheticCode[THREAD_JOB div 4]:=2;TestEax:=LongWord(@SyntheticCode[0]);
    Original[K_JOB]:=@FakeOriginal;TestTarget:=@WrapTurnJob;Before:=CallbackFaults;Probe;
    if (TestInputs<>1) or (ActiveJobs<>0) or (CallbackFaults<>Before) then Exit(8);
    FillChar(StarData,SizeOf(StarData),0);
    FillChar(StarShips,SizeOf(StarShips),0);FillChar(StarMissiles,SizeOf(StarMissiles),0);
    StarName:='SyntheticStar';StarData[STAR_ID div 4]:=123;
    StarData[STAR_NAME div 4]:=PtrUInt(Pointer(StarName));
    StarData[STAR_SHIPS div 4]:=PtrUInt(@StarShips[0]);
    StarData[STAR_MISSILES div 4]:=PtrUInt(@StarMissiles[0]);
    StarShips[LIST_COUNT div 4]:=5;StarMissiles[LIST_COUNT div 4]:=2;
    TestEax:=PtrUInt(@StarData[0]);TestEdx:=0;
    Original[K_STAR]:=@FakeOriginal;TestTarget:=@WrapStar;Before:=CallbackFaults;Probe;
    if (TestInputs<>1) or (CallbackFaults<>Before) or
      (Threads[ThreadIndex-1].Stack.Depth<>0) then Exit(41);
    Original[K_MISSILE]:=@FakeOriginal;TestTarget:=@WrapMissile;Before:=CallbackFaults;Probe;
    if (TestInputs<>1) or (CallbackFaults<>Before) or
      (Threads[ThreadIndex-1].Stack.Depth<>0) then Exit(43);
    Original[K_SHIP_DAY]:=@FakeOriginal;TestTarget:=@WrapShipDay;Before:=CallbackFaults;Probe;
    if (TestInputs<>1) or (CallbackFaults<>Before) or
      (Threads[ThreadIndex-1].Stack.Depth<>0) then Exit(49);
    StarStat:=StatId('turn: Star.NextDay id=123 film=0 SyntheticStar',K_STAR);
    RunStat:=StatId('turn: SCR:Script.Mod_Test',K_RUN);
    Started:=Tick;
    if not PushFrame(Threads[ThreadIndex-1].Stack,High(PtrUInt),Started,StarStat,K_STAR,nil,nil,nil) then Exit(51);
    Original[K_SHIP_DAY]:=@FakeOriginal;TestTarget:=@WrapShipDay;Before:=CallbackFaults;Probe;
    if (TestInputs<>1) or (CallbackFaults<>Before) or
       (Threads[ThreadIndex-1].Stack.Depth<>1) then Exit(52);
    Finish(ThreadIndex-1,Tick,False);
    Started:=Tick;Before:=Stats[StarStat].WindowScriptCalls;
    if not PushFrame(Threads[ThreadIndex-1].Stack,$10000,Started,StarStat,K_STAR,nil,nil,nil) then Exit(44);
    if not PushFrame(Threads[ThreadIndex-1].Stack,$0FF00,Started,RunStat,K_RUN,nil,nil,nil) then Exit(45);
    Finish(ThreadIndex-1,Started+1000,False);
    PairStat:=StatId(Stats[StarStat].Name+' | '+Stats[RunStat].Name,K_STAR_SCRIPT);
    if (Stats[StarStat].WindowScriptCalls<>Before+1) or
       (Stats[PairStat].WindowCalls=0) then Exit(46);
    Finish(ThreadIndex-1,Started+2000,False);
    OriginalStage[0]:=@FakeOriginal;TestTarget:=@WrapStage0;
    Threads[ThreadIndex-1].StageStat:=StarStat;
    Threads[ThreadIndex-1].StageIndex:=0;
    Threads[ThreadIndex-1].StageMarkers:=0;
    Threads[ThreadIndex-1].StageStarted:=Tick;
    Threads[ThreadIndex-1].StageActive:=True;
    Before:=CallbackFaults;Probe;
    if (TestInputs<>1) or (CallbackFaults<>Before) or
       (Threads[ThreadIndex-1].StageMarkers<>1) then Exit(47);
    StageClose(ThreadIndex-1,Tick);
    if Stats[StarStat].WindowStageMarkers=0 then Exit(48);
    TestEax:=LongWord(@SyntheticCode[0]);TestEdx:=$55667788;
    { Exercise the actual common gateway without executing mapped game code. }
    if not GeOn(ScriptRunSelectEvent,@TestSelectRun) then Exit(9);
    try
      TestRunTarget:=@FakeOriginal;
      TestEax:=$11223344;TestTarget:=Pointer(GeSym('SP.Run'));
      Enabled:=False;Probe;
      if (TestInputs<>1) or (TestResult<>$44332211) or (TestFlags<>1) then Exit(10);
      TestEax:=LongWord(@SyntheticCode[0]);
      Enabled:=True;Before:=CallbackFaults;Probe;
      if (TestInputs<>1) or (TestResult<>$44332211) or (TestFlags<>1) then Exit(11);
      if CallbackFaults<>Before then Exit(12);
      TestRunTarget:=@FakeRaise;Before:=Aborted;
      try Probe;except on E:Exception do
        if E.Message<>'profiler synthetic exception' then Exit(13);end;
      TestRunTarget:=@FakeOriginal;Probe;
      if (Aborted<=Before) or (Threads[ThreadIndex-1].Stack.Depth<>0) then Exit(14);
    finally Api^.Unsubscribe(PAnsiChar(ScriptRunSelectEvent),@TestSelectRun);end;
    if not GeOn(ScriptDebugSelectEvent,@TestSelectDebug) then Exit(15);
    try
      TestRunTarget:=@FakeOriginal;TestEcx:=$12345678;
      TestEax:=$11223344;TestTarget:=Pointer(GeSym('SP.RunDebug'));
      Enabled:=False;Probe;
      if(TestInputs<>1)or(TestResult<>$44332211)or(TestFlags<>1)then Exit(16);
      TestEax:=LongWord(@SyntheticCode[0]);Enabled:=True;Before:=CallbackFaults;Probe;
      if(TestInputs<>1)or(TestResult<>$44332211)or(TestFlags<>1)or(CallbackFaults<>Before)then Exit(17);
      TestRunTarget:=@FakeRaise;Before:=Aborted;
      try Probe;except on E:Exception do
        if E.Message<>'profiler synthetic exception' then Exit(18);end;
      TestRunTarget:=@FakeOriginal;Probe;
      if(Aborted<=Before)or(Threads[ThreadIndex-1].Stack.Depth<>0)then Exit(19);
    finally Api^.Unsubscribe(PAnsiChar(ScriptDebugSelectEvent),@TestSelectDebug);end;
    if not GeOn(ScriptCompileSelectEvent,@TestSelectCompile)then Exit(20);
    try
      CompileText:='int gateway_test=17;';TestEax:=LongWord(Pointer(CompileText));
      TestTarget:=Pointer(GeSym('SP.CompileText'));TestRunTarget:=@FakeCompileOriginal;
      Enabled:=False;Probe;
      if(TestInputs<>1)or(TestResult<>PtrUInt(@SyntheticCode[0]))or(TestFlags<>1)then Exit(21);
      Enabled:=True;Before:=CallbackFaults;Probe;
      if(TestInputs<>1)or(TestResult<>PtrUInt(@SyntheticCode[0]))or(TestFlags<>1)or(CallbackFaults<>Before)then Exit(22);
      TestRunTarget:=@FakeRaise;Before:=Aborted;
      try Probe;except on E:Exception do
        if E.Message<>'profiler synthetic exception' then Exit(23);end;
      TestRunTarget:=@FakeCompileOriginal;Probe;
      if(Aborted<=Before)or(Threads[ThreadIndex-1].Stack.Depth<>0)then Exit(24);
    finally Api^.Unsubscribe(PAnsiChar(ScriptCompileSelectEvent),@TestSelectCompile);end;
    if not GeOn(ScriptNativeCallSelectEvent,@TestSelectNative)then Exit(25);
    try
      TestEax:=LongWord(@SyntheticCode[0]);TestEcx:=0;TestEdx:=0;
      for NativeKind:=0 to 2 do begin
        TestTarget:=Pointer(GeSym(NativeNames[NativeKind]));TestRunTarget:=@FakeOriginal;
        ExpectedResult:=$44332211;
        if NativeKind<>0 then begin TestRunTarget:=@FakeCompileOriginal;ExpectedResult:=PtrUInt(@SyntheticCode[0]);end;
        Enabled:=False;Probe;
        if(TestInputs<>1)or(TestResult<>ExpectedResult)or(TestFlags<>1)then Exit(26+NativeKind);
        Enabled:=True;Before:=CallbackFaults;Probe;
        if(TestInputs<>1)or(TestResult<>ExpectedResult)or(TestFlags<>1)or(CallbackFaults<>Before)then Exit(29+NativeKind);
        TestRunTarget:=@FakeRaise;Before:=Aborted;
        try Probe;except on E:Exception do
          if E.Message<>'profiler synthetic exception'then Exit(32+NativeKind);end;
        TestRunTarget:=@FakeOriginal;if NativeKind<>0 then TestRunTarget:=@FakeCompileOriginal;Probe;
        if(Aborted<=Before)or(Threads[ThreadIndex-1].Stack.Depth<>0)then Exit(35+NativeKind);
      end;
    finally Api^.Unsubscribe(PAnsiChar(ScriptNativeCallSelectEvent),@TestSelectNative);end;
    FillChar(ContextStack,SizeOf(ContextStack),0);
    Stats[MAX_STATS-2].Name:='turn: DAT:Lang.Test.Absorber.OnActCode [source#1234567890ABCDEF]';
    Stats[MAX_STATS-1].Name:='turn: UNRESOLVED:12345678';
    PushFrame(ContextStack,100,0,MAX_STATS-2,K_ACTION,nil,nil,nil);
    PushFrame(ContextStack,80,0,MAX_STATS-1,K_RUN,nil,nil,nil);
    if CallerContext(ContextStack)<>Stats[MAX_STATS-2].Name then Exit(38);
    FillChar(InfoList,SizeOf(InfoList),0);FillChar(InfoRecord,SizeOf(InfoRecord),0);
    FillChar(InfoEntry,SizeOf(InfoEntry),0);
    InfoType:='SyntheticInfo';InfoSource:='int synthetic=1;';
    InfoEntry[CACHE_SOURCE div 4]:=PtrUInt(Pointer(InfoSource));
    InfoEntry[CACHE_CODE div 4]:=PtrUInt(@SyntheticCode[0]);
    InfoRecord[INFO_TYPE div 4]:=PtrUInt(Pointer(InfoType));
    InfoRecord[INFO_ACTION_CODE div 4]:=PtrUInt(@InfoEntry[0]);
    InfoItems[0]:=@InfoRecord[0];
    InfoList[LIST_ITEMS div 4]:=PtrUInt(@InfoItems[0]);
    InfoList[LIST_COUNT div 4]:=1;
    InfoVariable:=@InfoList[0];InfoCell:=@InfoVariable;
    if Pos('DAT:Lang.ShipInfo.AddInfo.CustomInfos.SyntheticInfo.SyntheticInfo.OnActCode [source#',
      CurrentInfoCodeName(@SyntheticCode[0],@InfoCell))<>1 then Exit(39);
    InfoEntry[CACHE_CODE div 4]:=0;
    if CurrentInfoCodeName(@SyntheticCode[0],@InfoCell)<>'' then Exit(40);
    FillChar(InvocationCode,SizeOf(InvocationCode),0);
    FillChar(DefinitionCode,SizeOf(DefinitionCode),0);
    FillChar(OuterCode,SizeOf(OuterCode),0);
    FillChar(FunctionVars,SizeOf(FunctionVars),0);
    FillChar(FunctionCell,SizeOf(FunctionCell),0);
    FunctionText:='ProfileCatDaily';
    InvocationCode[CODE_PARENT div 4]:=PtrUInt(@DefinitionCode[0]);
    DefinitionCode[CODE_PARENT div 4]:=PtrUInt(@OuterCode[0]);
    OuterCode[CODE_LOCALS div 4]:=PtrUInt(@FunctionVars[0]);
    FunctionVars[VAR_COUNT div 4]:=1;
    FunctionVars[VAR_DATA div 4]:=PtrUInt(@FunctionItems[0]);
    FunctionItems[0]:=@FunctionCell[0];
    FunctionCell[VAR_NAME div 4]:=PtrUInt(Pointer(FunctionText));
    FunctionCell[VAR_FUNCTION div 4]:=PtrUInt(@DefinitionCode[0]);
    if FunctionNameFromParent(@InvocationCode[0])<>'ProfileCatDaily' then Exit(42);
    FillChar(ScriptRecord,SizeOf(ScriptRecord),0);
    ScriptFileName:='Script.Mod_ShuBounty';
    ScriptRecord[SCRIPT_FILE div 4]:=PtrUInt(Pointer(ScriptFileName));
    ScriptRef:=@ScriptRecord[0];ScriptCell:=@ScriptRef;
    CurrentScriptCell:=PtrUInt(@ScriptCell);
    if CodeName(@InvocationCode[0])<>'SCR:Script.Mod_ShuBounty / function ProfileCatDaily' then Exit(50);
  finally
    Stats[MAX_STATS-2].Name:='';Stats[MAX_STATS-1].Name:='';
    Original[K_FIND]:=SavedFind;Original[K_EVAL]:=SavedEval;
    Original[K_JOB]:=SavedJob;Original[K_STAR]:=SavedStar;Original[K_MISSILE]:=SavedMissile;
    Original[K_SHIP_DAY]:=SavedShip;
    OriginalStage[0]:=SavedStage;
    CurrentScriptCell:=SavedCurrentScriptCell;
    Enabled:=SavedEnabled;Detail:=SavedDetail;TestEcx:=$12345678;
    TestEax:=$11223344;TestEdx:=$55667788;
  end;
end;
