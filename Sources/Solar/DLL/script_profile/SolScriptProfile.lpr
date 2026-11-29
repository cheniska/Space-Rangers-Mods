library SolScriptProfile;
{ Passive timing of the original VM and 96 verified TStar.NextDay stage sites.
  Stage callbacks observe execution between original Stage assignments; the
  relocated stores still run through SolHook trampolines. No game object changes.
  Settings: DLLSettings.ScriptProfile.Enable=1; Detail=0/1/2; Top=30;
  ReportTurns=1; SampleMs=0 (0 disables sampler).
  Build/ABI: generated hooks.json; Oct26 bodies checked against saved Oct06 IDA
  mappings and the current PE. Register/stack arguments follow EC_Expression.
  FPC try/finally must NOT surround Delphi exceptions: wrappers have no exception
  frame. Unwound records are discarded by ESP at the next callback, explicitly
  counted as interrupted and never presented as completed timings. }
{$mode objfpc}{$H+}{$A8}{$R-}{$Q-}{$B-}{$asmmode intel}
uses Windows, SysUtils, xeno_api, gh_types, gh_client, sol_engine, sol_lang,
  profile_logic, sol_script_gateway;
const
  HOOK_COUNT=30; MAX_STATS=16384; MAP_SIZE=65536; MAX_THREADS=32;
  K_RUN=0; K_DEBUG=1; K_LINK=2; K_COPY=3; K_EVAL=4; K_RESOLVE=5;
  K_FIND=6; K_ASSIGN=7; K_ACTION=8; K_UI=9; K_COMPILE=10;
  K_TEXT=11; K_GALAXY=12; K_CLEAR=13; K_JOB=14; K_STAR=15; K_MISSILE=16;
  K_STAR_SCRIPT=17;
  K_SHIP_DAY=18; K_SHIP_INVENTORY=19; K_SHIP_ARTEFACTS=20;
  K_SHIP_STATS=21; K_SHIP_HEALTH=22;
  K_PIRATE_DAY=23; K_WARRIOR_DAY=24; K_KLING_DAY=25;
  K_TRANSPORT_DAY=26; K_RANGER_DAY=27; K_TRANC_DAY=28; K_RUINS_DAY=29;
  MAX_STAGE_STATS=32768;
  CODE_PARENT=$04; CODE_NAME=$0C; CODE_FIRST=$10; CODE_LOCALS=$18;
  VAR_NAME=$04; VAR_COUNT=$04; VAR_DATA=$08; VAR_FUNCTION=$28;
  CACHE_CODE=$0C; CACHE_SOURCE=$08; SCRIPT_FILE=$08; GAL_TURN=$4C;
  INFO_TYPE=$00; INFO_ACTION_CODE=$20; LIST_ITEMS=$04; LIST_COUNT=$08;
  BP_FIRST=$04; EL_NEXT=$08; EL_KIND=$10; EL_NAME=$14; EL_CHILD=$20; THREAD_JOB=$2C;
  STAR_ID=$04; STAR_NAME=$10; STAR_SHIPS=$2C; STAR_MISSILES=$38;
  HK_NAMES:array[0..HOOK_COUNT-1]of PAnsiChar=('Run','RunDebug','LinkAll','CopyCode',
    'Evaluate','Resolve','FindName','Assign','ActionCache','UICache','CompileText',
    'ExecuteText','Galaxy','ClearCode','TurnJob','Star','MissileStep','StarScript',
    'ShipNextDay','AutoEquipInventory','AutoEquipArtefacts','RefreshDerivedStats','NpcHealth',
    'PirateNextDay','WarriorNextDay','KlingNextDay','TransportNextDay',
    'RangerNextDay','TranclucatorNextDay','RuinsNextDay');
  SHIP_SYMBOLS:array[K_SHIP_DAY..K_RUINS_DAY]of PAnsiChar=(
    'ADDR_TShip_NextDay','F_TShip_AutoEquipInventory',
    'F_TShip_AutoEquipArtefacts','F_TShip_RefreshDerivedStats',
    'F_TShip_SimulateNpcHealthEffects','ADDR_TPirate_NextDay',
    'ADDR_TWarrior_NextDay','ADDR_TKling_NextDay',
    'ADDR_TTransport_NextDay','ADDR_TRanger_NextDay',
    'ADDR_TTranclucator_NextDay','ADDR_TRuins_NextDay');
{$I stage_sites.inc}
type
  PSnapshot=^TSnapshot;
  TSnapshot=packed record
    Edi,Esi,Ebp,SavedEsp,Ebx,Edx,Ecx,Eax,Flags,ReturnAddress:LongWord;
  end;
  TStat=record
    Name:AnsiString;
    Kind:LongInt;
    Calls,Inclusive,Exclusive,Maximum,Interrupted:Int64;
    WindowCalls,WindowInclusive,WindowExclusive,WindowMax,WindowInterrupted:Int64;
    WindowShipVisits,WindowMissileVisits:Int64;
    WindowScriptOwn,WindowScriptCalls:Int64;
    WindowStageTicks,WindowStageMarkers:Int64;
    MissileStat:LongInt; { star row -> cached missile row + 1 }
  end;
  TStageStat=record
    StarStat,Stage:LongInt;
    WindowCalls:Int64;
    WindowTicks,WindowMax:Int64;
  end;
  TMap=record Key,First,Locals:Pointer; Name:AnsiString;end;
  TThread=record
    Id:LongInt;
    Handle:THandle;
    Stack:TProfileStack;
    Busy:LongInt;
    ActiveStat:LongInt;
    Dropped:Int64;
    Instrumentation:Int64;
    StageActive:Boolean;
    StageStat,StageIndex:LongInt;
    StageStarted,StageMarkers:Int64;
    StageTicks,StageMax,StageCalls:array[0..STAGE_SITE_COUNT]of Int64;
  end;
  TSample=record
    Stat:LongInt; Pc:array[0..7]of LongWord; Count:LongInt;
  end;
var
  Original:array[0..HOOK_COUNT-1]of Pointer;
  Ready,Enabled,HooksReady,HooksAttempted,FaultReported,StarHookReady,MissileHookReady,StageHooksReady:Boolean;
  ShipHooksInstalled:LongInt;
  Detail,ReportTurns,SampleMs:LongInt;
  Frequency,DayStart:Int64;
  DayActive,DaySerial:LongInt;
  ActiveJobs:LongInt;
  WindowJobTicks:Int64;
  PendingReport:Boolean;
  EventWindow:Boolean;
  Stats:array[0..MAX_STATS-1]of TStat;StatCount:LongInt;
  StageStats:array[0..MAX_STAGE_STATS-1]of TStageStat;StageStatCount,StageDropped,StageCallbackFaults:LongInt;
  StageHash:array[0..MAP_SIZE-1]of LongInt;
  OriginalStage:array[0..STAGE_SITE_COUNT-1]of Pointer;
  StatHash:array[0..MAP_SIZE-1]of LongInt;
  Codes,Blocks:array[0..MAP_SIZE-1]of TMap;
  Threads:array[0..MAX_THREADS-1]of TThread;
  Samples:array[0..16383]of TSample;
  SampleTotal,SampleDropped,StatsDropped,MapDropped,Aborted,CallbackFaults:LongInt;
  SamplePauseTicks:Int64;
  Lock:TRTLCriticalSection;
  CurrentScriptCell:PtrUInt;
  CurrentInfoCell:PtrUInt;
  GalaxyCell:PtrUInt;
  ConfigRoot:Pointer;
  ConfigTick:QWord;
  ConfigEpoch:LongInt;
  SamplingHandle:THandle;
  StopSampling:LongInt;
threadvar ThreadIndex:LongInt;

function EnsureHooks:Boolean;forward;
function Sampler(P:Pointer):DWORD;stdcall;forward;

function Tick:Int64;inline;
begin QueryPerformanceCounter(Result);end;
function Milliseconds(Value:Int64):AnsiString;
var Us:Int64;Part:AnsiString;
begin
  Us:=(Value div Frequency)*1000000+(Value mod Frequency)*1000000 div Frequency;
  Part:=IntToStr(Us mod 1000);while Length(Part)<3 do Part:='0'+Part;
  Result:=IntToStr(Us div 1000)+'.'+Part;
end;
function PtrAt(P:Pointer;Offset:PtrUInt):Pointer;inline;
begin if P=nil then Result:=nil else Result:=PPointer(PtrUInt(P)+Offset)^;end;
function StarListCount(Star:Pointer;Offset:PtrUInt):LongInt;inline;
var List:Pointer;
begin
  Result:=0;List:=PtrAt(Star,Offset);
  if List<>nil then Result:=PLongInt(PtrUInt(List)+LIST_COUNT)^;
  if (Result<0) or (Result>1000000) then Result:=0;
end;
function HashText(const S:AnsiString):LongWord;
var I:LongInt;
begin Result:=2166136261;for I:=1 to Length(S) do Result:=(Result xor Byte(S[I]))*16777619;end;
function TextAt(P:Pointer;Limit:LongInt=384):AnsiString;
var W:WideString;N:LongInt;
begin
  Result:='';if P=nil then Exit;
  N:=0;while (N<Limit) and (PWideChar(P)[N]<>#0) do Inc(N);
  SetString(W,PWideChar(P),N);Result:=UTF8Encode(W);
  Result:=StringReplace(Result,#9,' ',[rfReplaceAll]);
  Result:=StringReplace(Result,#13,' ',[rfReplaceAll]);
  Result:=StringReplace(Result,#10,' ',[rfReplaceAll]);
end;
function SourceName(P:Pointer):AnsiString;
var H:QWord;I,N:LongInt;B:PByte;
begin
  H:=QWord($CBF29CE484222325);
  if P<>nil then begin
    B:=PByte(P);Dec(B,SizeOf(LongInt));N:=PLongInt(B)^;
    if (N<0) or (N>32*1024*1024) then Exit('TEXT:invalid-length');
    B:=PByte(P);for I:=0 to N-1 do H:=(H xor B[I])*QWord($100000001B3);
  end;
  Result:='TEXT#'+IntToHex(H,16)+':'+TextAt(P,160);
end;
function StatId(const Name:AnsiString;Kind:LongInt):LongInt;
var H:LongWord;N,I:LongInt;
begin
  H:=(HashText(Name) xor LongWord(Kind)) and (MAP_SIZE-1);
  EnterCriticalSection(Lock);
  try
    for I:=0 to MAP_SIZE-1 do begin
      N:=StatHash[H];
      if N=0 then begin
        if StatCount=MAX_STATS then begin Inc(StatsDropped);Exit(-1);end;
        Result:=StatCount;Inc(StatCount);Stats[Result].Name:=Name;
        Stats[Result].Kind:=Kind;StatHash[H]:=Result+1;Exit;
      end;
      if (Stats[N-1].Kind=Kind) and (Stats[N-1].Name=Name) then Exit(N-1);
      H:=(H+1) and (MAP_SIZE-1);
    end;
    Inc(StatsDropped);Result:=-1;
  finally LeaveCriticalSection(Lock);end;
end;
function MapSlot(const M:array of TMap;Key:Pointer):LongInt;
var H,I:LongInt;
begin
  H:=(PtrUInt(Key) shr 3) and (MAP_SIZE-1);
  for I:=0 to MAP_SIZE-1 do begin
    if (M[H].Key=nil) or (M[H].Key=Key) then Exit(H);
    H:=(H+1) and (MAP_SIZE-1);
  end;
  Result:=-1;
end;
procedure BindCode(Code:Pointer;const Name:AnsiString);
var H:LongInt;
begin
  if Code=nil then Exit;
  EnterCriticalSection(Lock);
  try
    H:=MapSlot(Codes,Code);if H<0 then begin Inc(MapDropped);Exit;end;
    Codes[H].Key:=Code;Codes[H].First:=PtrAt(Code,CODE_FIRST);
    Codes[H].Locals:=PtrAt(Code,CODE_LOCALS);Codes[H].Name:=Name;
  finally LeaveCriticalSection(Lock);end;
end;
function CurrentInfoCodeName(Code,Cell:Pointer):AnsiString;
var Variable,List,Items,Info,Entry:Pointer;Count:LongInt;TypeName:AnsiString;
begin
  Result:='';if (Code=nil) or (Cell=nil) then Exit;
  { G_ScriptItemInfoContextStackCell -> variable -> TList. The current
    PCustomShipInfo and TScriptCacheUnit layouts are from aShip/aScript. }
  Variable:=PtrAt(Cell,0);List:=PtrAt(Variable,0);
  if List=nil then Exit;
  Count:=PLongInt(PtrUInt(List)+LIST_COUNT)^;
  if (Count<=0) or (Count>128) then Exit;
  Items:=PtrAt(List,LIST_ITEMS);if Items=nil then Exit;
  Info:=PPointer(PtrUInt(Items)+PtrUInt(Count-1)*SizeOf(Pointer))^;
  if Info=nil then Exit;
  Entry:=PtrAt(Info,INFO_ACTION_CODE);
  if (Entry=nil) or (PtrAt(Entry,CACHE_CODE)<>Code) then Exit;
  TypeName:=TextAt(PtrAt(Info,INFO_TYPE),120);if TypeName='' then Exit;
  Result:='DAT:Lang.ShipInfo.AddInfo.CustomInfos.'+TypeName+'.'+TypeName+'.OnActCode'+
    ' [source#'+Copy(SourceName(PtrAt(Entry,CACHE_SOURCE)),6,16)+']';
end;
function FunctionNameFromParent(Code:Pointer):AnsiString;
var Definition,Outer,Variables,Data,Cell:Pointer;Count,I:LongInt;
begin
  Result:='';Definition:=PtrAt(Code,CODE_PARENT);
  Outer:=PtrAt(Definition,CODE_PARENT);
  Variables:=PtrAt(Outer,CODE_LOCALS);
  if Variables=nil then Exit;
  Count:=PLongInt(PtrUInt(Variables)+VAR_COUNT)^;
  if (Count<=0) or (Count>1024) then Exit;
  Data:=PtrAt(Variables,VAR_DATA);if Data=nil then Exit;
  for I:=0 to Count-1 do begin
    Cell:=PPointer(PtrUInt(Data)+PtrUInt(I)*SizeOf(Pointer))^;
    if (Cell<>nil) and (PtrAt(Cell,VAR_FUNCTION)=Definition) then begin
      Result:=TextAt(PtrAt(Cell,VAR_NAME),120);Exit;
    end;
  end;
end;
function CodeName(Code:Pointer):AnsiString;
var H,I:LongInt;P,S:Pointer;N:AnsiString;
begin
  Result:='';P:=Code;
  EnterCriticalSection(Lock);
  try
    for I:=0 to 31 do begin
      if P=nil then Break;H:=MapSlot(Codes,P);
      if (H>=0) and (Codes[H].Key=P) and (Codes[H].Name<>'') and
         (Codes[H].First=PtrAt(P,CODE_FIRST)) and
         (Codes[H].Locals=PtrAt(P,CODE_LOCALS)) then begin
        Result:=Codes[H].Name;Break;
      end;
      P:=PtrAt(P,CODE_PARENT);
    end;
  finally LeaveCriticalSection(Lock);end;
  if Result='' then Result:=CurrentInfoCodeName(Code,Pointer(CurrentInfoCell));
  if Result='' then begin
    S:=PtrAt(Pointer(CurrentScriptCell),0);S:=PtrAt(S,0);
    if S<>nil then Result:='SCR:'+TextAt(PtrAt(S,SCRIPT_FILE));
  end;
  if Result='' then Result:='UNRESOLVED:'+IntToHex(PtrUInt(Code),8);
  N:=TextAt(PtrAt(Code,CODE_NAME),120);
  if (N='') and ((Pos('SCR:Script.Cat_Guns',Result)=1) or
      (Pos('SCR:Script.Mod_ShuBounty',Result)=1)) then
    N:=FunctionNameFromParent(Code);
  if N<>'' then Result:=Result+' / function '+N;
end;
procedure IndexBlocks(Block:Pointer;const Path:AnsiString;Depth:LongInt;var Budget:LongInt);
var E,C:Pointer;H,N:LongInt;Name,ChildPath:AnsiString;
begin
  if (Block=nil) or (Depth>64) or (Budget<=0) then Exit;
  Dec(Budget);H:=MapSlot(Blocks,Block);
  if H<0 then begin Inc(MapDropped);Exit;end;
  Blocks[H].Key:=Block;Blocks[H].Name:=Path;
  E:=PtrAt(Block,BP_FIRST);N:=0;
  while (E<>nil) and (N<100000) and (Budget>0) do begin
    Inc(N);Dec(Budget);
    if PLongInt(PtrUInt(E)+EL_KIND)^=2 then begin
      C:=PtrAt(E,EL_CHILD);Name:=TextAt(PtrAt(E,EL_NAME));
      ChildPath:=Path+'.'+Name;
      IndexBlocks(C,ChildPath,Depth+1,Budget);
    end;
    E:=PtrAt(E,EL_NEXT);
  end;
end;
procedure RefreshConfig;
var R:Pointer;I,Budget:LongInt;WasEnabled:Boolean;
begin
  R:=LangRoot;WasEnabled:=Enabled;
  Enabled:=LangGetInt('DLLSettings.ScriptProfile.Enable',0)<>0;
  if CallbackFaults<>0 then begin
    Enabled:=False;
    if not FaultReported then begin
      FaultReported:=True;GeLog('SP2 callback fault: profiler disabled until restart');
    end;
  end;
  Detail:=LangGetInt('DLLSettings.ScriptProfile.Detail',0);
  if Detail<0 then Detail:=0;if Detail>2 then Detail:=2;
  ReportTurns:=LangGetInt('DLLSettings.ScriptProfile.ReportTurns',1);
  if ReportTurns<1 then ReportTurns:=1;if ReportTurns>1000 then ReportTurns:=1000;
  SampleMs:=LangGetInt('DLLSettings.ScriptProfile.SampleMs',0);
  if SampleMs<0 then SampleMs:=0;if SampleMs>100 then SampleMs:=100;
  if not Enabled then Exit;
  if (R=ConfigRoot) and WasEnabled then Exit;
  EnterCriticalSection(Lock);
  try
    for I:=0 to MAP_SIZE-1 do begin Blocks[I].Key:=nil;Blocks[I].Name:='';
      Codes[I].Key:=nil;Codes[I].Name:='';end;
    Budget:=1000000;IndexBlocks(R,'Lang',0,Budget);
    IndexBlocks(MainDataBlock(''),'Main',0,Budget);
    ConfigRoot:=R;Inc(ConfigEpoch);
  finally LeaveCriticalSection(Lock);end;
  GeLog('SP2 CONFIG enabled detail='+IntToStr(Detail)+' sample_ms='+IntToStr(SampleMs));
end;
function BlockName(Block:Pointer):AnsiString;
var H:LongInt;
begin
  EnterCriticalSection(Lock);
  try H:=MapSlot(Blocks,Block);
    if (H>=0) and (Blocks[H].Key=Block) then Result:=Blocks[H].Name
    else Result:='Config@'+IntToHex(PtrUInt(Block),8);
  finally LeaveCriticalSection(Lock);end;
end;
function ThisThread:LongInt;
var I,Id:LongInt;Status:DWORD;
begin
  if ThreadIndex>0 then Exit(ThreadIndex-1);
  Id:=LongInt(GetCurrentThreadId);
  EnterCriticalSection(Lock);
  try
   for I:=0 to MAX_THREADS-1 do begin
    if (Threads[I].Id<>0) and (Threads[I].Handle<>0) and
       GetExitCodeThread(Threads[I].Handle,Status) and (Status<>STILL_ACTIVE) then begin
      CloseHandle(Threads[I].Handle);Threads[I].Handle:=0;Threads[I].Id:=0;
      if Threads[I].Stack.Depth>0 then Inc(Aborted,Threads[I].Stack.Depth);
      Threads[I].Stack.Depth:=0;
    end;
    if InterlockedCompareExchange(Threads[I].Id,Id,0)=0 then begin
      Threads[I].Handle:=OpenThread(THREAD_SUSPEND_RESUME or THREAD_GET_CONTEXT or THREAD_QUERY_INFORMATION,False,DWORD(Id));
      Threads[I].ActiveStat:=-1;ThreadIndex:=I+1;Exit(I);
    end;
   end;
  finally LeaveCriticalSection(Lock);end;
  Result:=-1;
end;
function StageSlot(StarStat,Stage:LongInt):LongInt;
var H,I,N:LongInt;
begin
  H:=(LongWord(StarStat)*2654435761 xor LongWord(Stage)*2246822519) and (MAP_SIZE-1);
  for I:=0 to MAP_SIZE-1 do begin
    N:=StageHash[H];
    if N=0 then begin
      if StageStatCount=MAX_STAGE_STATS then begin Inc(StageDropped);Exit(-1);end;
      Result:=StageStatCount;Inc(StageStatCount);StageHash[H]:=Result+1;
      StageStats[Result].StarStat:=StarStat;StageStats[Result].Stage:=Stage;
      Exit;
    end;
    if (StageStats[N-1].StarStat=StarStat) and (StageStats[N-1].Stage=Stage) then Exit(N-1);
    H:=(H+1) and (MAP_SIZE-1);
  end;
  Inc(StageDropped);Result:=-1;
end;
procedure StageAccumulate(T:LongInt;Now:Int64);
var S:LongInt;Elapsed:Int64;
begin
  S:=Threads[T].StageIndex;
  Elapsed:=Now-Threads[T].StageStarted;if Elapsed<0 then Elapsed:=0;
  Inc(Threads[T].StageTicks[S],Elapsed);
  Inc(Threads[T].StageCalls[S]);
  if Elapsed>Threads[T].StageMax[S] then Threads[T].StageMax[S]:=Elapsed;
  Threads[T].StageStarted:=Now;
end;
procedure StageClose(T:LongInt;Now:Int64);
var I,J,StarStat:LongInt;Total:Int64;
begin
  if not Threads[T].StageActive then Exit;
  StageAccumulate(T,Now);StarStat:=Threads[T].StageStat;
  Threads[T].StageActive:=False;
  Total:=0;
  EnterCriticalSection(Lock);
  try
    for I:=0 to STAGE_SITE_COUNT do
      if Threads[T].StageCalls[I]>0 then begin
        Inc(Total,Threads[T].StageTicks[I]);
        J:=StageSlot(StarStat,I);
        if J>=0 then with StageStats[J] do begin
          Inc(WindowCalls,Threads[T].StageCalls[I]);
          Inc(WindowTicks,Threads[T].StageTicks[I]);
          if Threads[T].StageMax[I]>WindowMax then WindowMax:=Threads[T].StageMax[I];
        end;
      end;
    Inc(Stats[StarStat].WindowStageTicks,Total);
    Inc(Stats[StarStat].WindowStageMarkers,Threads[T].StageMarkers);
  finally LeaveCriticalSection(Lock);end;
end;
procedure ProfStageImpl(Index:LongInt);
var T:LongInt;Now:Int64;
begin
  if not(Ready and Enabled and StageHooksReady) or (ThreadIndex=0) then Exit;
  if (Index<1) or (Index>STAGE_SITE_COUNT) then Exit;
  T:=ThreadIndex-1;if not Threads[T].StageActive then Exit;
  Now:=Tick;
  StageAccumulate(T,Now);
  Threads[T].StageIndex:=Index;
  Inc(Threads[T].StageMarkers);
  Inc(Threads[T].Instrumentation,Tick-Now);
end;
procedure ProfStage(Index:LongInt);cdecl;
begin
  try ProfStageImpl(Index);
  except InterlockedIncrement(StageCallbackFaults);StageHooksReady:=False;end;
end;
procedure Finish(T:LongInt;Now:Int64;WasInterrupted:Boolean);
var F:TProfileFrame;Elapsed,Own:Int64;I,StarId,PairId:LongInt;
begin
  if not PopFrame(Threads[T].Stack,Now,F,Elapsed,Own) then Exit;
  if (F.Kind=K_STAR) and WasInterrupted then Threads[T].StageActive:=False;
  if F.Kind=K_JOB then InterlockedDecrement(ActiveJobs);
  if WasInterrupted then begin Inc(Aborted);Elapsed:=0;Own:=0;end;
  StarId:=-1;PairId:=-1;
  if (not WasInterrupted) and (F.Stat>=0) and (F.Kind in [K_RUN,K_DEBUG]) then begin
    for I:=Threads[T].Stack.Depth-1 downto 0 do
      if Threads[T].Stack.Frames[I].Kind=K_STAR then begin
        StarId:=Threads[T].Stack.Frames[I].Stat;Break;
      end;
    if StarId>=0 then PairId:=StatId(Stats[StarId].Name+' | '+Stats[F.Stat].Name,K_STAR_SCRIPT);
  end;
  if F.Stat>=0 then begin
    EnterCriticalSection(Lock);
    try
    if StarId>=0 then with Stats[StarId] do begin
      Inc(WindowScriptOwn,Own);Inc(WindowScriptCalls);
    end;
    if PairId>=0 then with Stats[PairId] do begin
      Inc(Calls);Inc(Inclusive,Own);Inc(Exclusive,Own);
      Inc(WindowCalls);Inc(WindowInclusive,Own);Inc(WindowExclusive,Own);
      if Own>Maximum then Maximum:=Own;
      if Own>WindowMax then WindowMax:=Own;
    end;
    with Stats[F.Stat] do begin
      if WasInterrupted then begin Inc(Interrupted);Inc(WindowInterrupted);end
      else begin
        Inc(Calls);Inc(Inclusive,Elapsed);Inc(Exclusive,Own);
        Inc(WindowCalls);Inc(WindowInclusive,Elapsed);Inc(WindowExclusive,Own);
        if F.Kind=K_STAR then begin
          Inc(WindowShipVisits,PtrUInt(F.Arg2));
          Inc(WindowMissileVisits,PtrUInt(F.Arg3));
        end;
        if Elapsed>Maximum then Maximum:=Elapsed;
        if Elapsed>WindowMax then WindowMax:=Elapsed;
      end;
    end;finally LeaveCriticalSection(Lock);end;
  end;
  if Threads[T].Stack.Depth=0 then Threads[T].ActiveStat:=-1
  else Threads[T].ActiveStat:=Threads[T].Stack.Frames[Threads[T].Stack.Depth-1].Stat;
end;
procedure Report;
var I,J,K:LongInt;Overhead,Dropped:Int64;S:TStat;
  function Ms(V:Int64):AnsiString;
  begin Result:=IntToStr((V div Frequency)*1000000+(V mod Frequency)*1000000 div Frequency);end;
begin
  EnterCriticalSection(Lock);
  try
    Overhead:=0;Dropped:=0;
    for I:=0 to MAX_THREADS-1 do begin
      Inc(Overhead,Threads[I].Instrumentation);Inc(Dropped,Threads[I].Dropped);
      Threads[I].Instrumentation:=0;
    end;
    GeLog('SP2 REPORT day='+IntToStr(DaySerial)+' frequency='+IntToStr(Frequency)+
      ' interrupted='+IntToStr(Aborted)+' stats_dropped='+IntToStr(StatsDropped)+' map_dropped='+IntToStr(MapDropped)+
      ' stage_dropped='+IntToStr(StageDropped)+' stage_faults='+IntToStr(StageCallbackFaults)+
      ' depth_dropped='+IntToStr(Dropped)+' callback_us='+Ms(Overhead)+' detail='+IntToStr(Detail)+
      ' callback_faults='+IntToStr(CallbackFaults)+' compute_us='+Ms(WindowJobTicks));
    WindowJobTicks:=0;
    { Emit complete unsorted data. Offline reporting sorts it without dropping
      small scripts that may together make one mod expensive. }
    for J:=0 to StatCount-1 do
      if Stats[J].WindowCalls+Stats[J].WindowInterrupted>0 then begin
        S:=Stats[J];K:=S.Kind;
        GeLog('SP2 ROW'+#9+IntToStr(J)+#9+AnsiString(HK_NAMES[K])+#9+IntToStr(S.WindowCalls)+#9+
          Ms(S.WindowInclusive)+#9+Ms(S.WindowExclusive)+#9+Ms(S.WindowMax)+#9+
          IntToStr(S.WindowInterrupted)+#9+IntToStr(S.Calls)+#9+Ms(S.Inclusive)+#9+Ms(S.Exclusive)+#9+S.Name);
        if K=K_STAR then GeLog('SP2 STARCOUNT'+#9+IntToStr(J)+#9+
          IntToStr(S.WindowShipVisits)+#9+IntToStr(S.WindowMissileVisits));
        if K=K_STAR then GeLog('SP2 STARCODE'+#9+IntToStr(J)+#9+
          IntToStr(S.WindowScriptCalls)+#9+Ms(S.WindowScriptOwn));
        if K=K_STAR then GeLog('SP2 STARSTAGE'+#9+IntToStr(J)+#9+
          IntToStr(S.WindowStageMarkers)+#9+Ms(S.WindowStageTicks));
      end;
    for I:=0 to StageStatCount-1 do with StageStats[I] do
      if WindowCalls>0 then GeLog('SP2 STAGE'+#9+IntToStr(StarStat)+#9+
        IntToStr(StageValues[Stage])+#9+IntToStr(WindowCalls)+#9+
        Ms(WindowTicks)+#9+Ms(WindowMax));
    for I:=0 to High(Samples) do if Samples[I].Count>0 then begin
      S.Name:='SP2 SAMPLE'+#9+IntToStr(Samples[I].Stat)+#9+IntToStr(Samples[I].Count);
      for J:=0 to 7 do S.Name:=S.Name+#9+IntToHex(Samples[I].Pc[J],8);
      GeLog(S.Name);Samples[I].Count:=0;
    end;
    GeLog('SP2 END samples='+IntToStr(SampleTotal)+' samples_dropped='+IntToStr(SampleDropped)+
      ' sample_pause_us='+Ms(SamplePauseTicks));
    SampleTotal:=0;SampleDropped:=0;SamplePauseTicks:=0;
    for I:=0 to StatCount-1 do with Stats[I] do begin
      WindowCalls:=0;WindowInclusive:=0;WindowExclusive:=0;WindowMax:=0;WindowInterrupted:=0;
      WindowShipVisits:=0;WindowMissileVisits:=0;
      WindowScriptOwn:=0;WindowScriptCalls:=0;
      WindowStageTicks:=0;WindowStageMarkers:=0;
    end;
    for I:=0 to StageStatCount-1 do with StageStats[I] do begin
      WindowCalls:=0;WindowTicks:=0;WindowMax:=0;
    end;
  finally LeaveCriticalSection(Lock);end;
end;
procedure DayBegin(Galaxy,Unused:PtrUInt);cdecl;
begin
  if not Ready then Exit;RefreshConfig;
  if not Enabled or (DayActive<>0) then Exit;
  if not EnsureHooks then Exit;
  DayActive:=1;EventWindow:=True;DayStart:=Tick;
end;
procedure DayEnd(Galaxy,Unused:PtrUInt);cdecl;
var Elapsed:Int64;
begin
  if not Ready or (DayActive=0) then Exit;
  Elapsed:=Tick-DayStart;DayActive:=0;Inc(DaySerial);
  GeLog('SP2 DAY serial='+IntToStr(DaySerial)+' turn='+IntToStr(PLongInt(Galaxy+GAL_TURN)^)+
    ' ticks='+IntToStr(Elapsed)+' frequency='+IntToStr(Frequency)+' ms='+Milliseconds(Elapsed));
  if DaySerial mod ReportTurns=0 then
    if ActiveJobs=0 then Report else PendingReport:=True;
end;
procedure MapFrame(A,B:PtrUInt);cdecl;
begin
  if Ready and (GetTickCount64-ConfigTick>1000) then begin
    ConfigTick:=GetTickCount64;RefreshConfig;
    if Enabled then EnsureHooks;
    if Enabled and ((GetAsyncKeyState(VK_F8) and 1)<>0) then Report;
  end;
end;
function CallerContext(const Stack:TProfileStack):AnsiString;
var I,Id:LongInt;Name:AnsiString;
begin
  Result:='';
  for I:=Stack.Depth-1 downto 0 do begin
    if not(Stack.Frames[I].Kind in [K_RUN,K_DEBUG,K_ACTION,K_UI,K_TEXT]) then Continue;
    Id:=Stack.Frames[I].Stat;
    if (Id<0) or (Id>=MAX_STATS) then Continue;
    Name:=Stats[Id].Name;
    if (Name='') or (Pos('UNRESOLVED:',Name)=1) or
       (Pos(': UNRESOLVED:',Name)>0) then Continue;
    Exit(Name);
  end;
end;
function CurrentGalaxyTurn:LongInt;
var Galaxy:Pointer;
begin
  Result:=0;
  if GalaxyCell=0 then Exit;
  Galaxy:=PtrAt(Pointer(GalaxyCell),0);
  if Galaxy<>nil then Result:=PLongInt(PtrUInt(Galaxy)+GAL_TURN)^;
end;
procedure ProfEnterImpl(Kind:LongInt;R:PSnapshot);
var T,I,Id,StartTurn:LongInt;Name,Caller,StarLabel:AnsiString;Now:Int64;
begin
  if not Ready then Exit;
  if (Kind=K_GALAXY) and (DayActive=0) then begin DayBegin(R^.Eax,0);EventWindow:=False;end;
  if not Enabled then Exit;
  if (Kind in [K_LINK,K_COPY,K_EVAL]) and (Detail=0) then begin
    { Copy propagation is needed even without detailed timing. }
    if Kind<>K_COPY then Exit;
  end;
  if (Kind in [K_RESOLVE,K_FIND,K_ASSIGN]) and (Detail<2) then Exit;
  T:=ThisThread;if T<0 then Exit;
  Inc(Threads[T].Busy);
  try
    Now:=Tick;
    if Kind=K_CLEAR then begin
      EnterCriticalSection(Lock);
      try I:=MapSlot(Codes,Pointer(R^.Eax));if I>=0 then Codes[I].Name:='';
      finally LeaveCriticalSection(Lock);end;
      if Detail=0 then Exit;
    end;
    while StaleFrame(Threads[T].Stack,PtrUInt(R)+36) do Finish(T,Now,True);
    if Threads[T].Stack.Depth=PROFILE_DEPTH then begin Inc(Threads[T].Dropped);Exit;end;
    Name:='';Id:=-1;
    case Kind of
      K_RUN,K_DEBUG:begin
        Name:=CodeName(Pointer(R^.Eax));
        if Pos('UNRESOLVED:',Name)=1 then begin
          Caller:=CallerContext(Threads[T].Stack);
          if Caller<>'' then Name:=Name+' [caller='+Caller+']';
        end;
      end;
      K_ACTION:Name:='DAT:'+BlockName(Pointer(R^.Ecx))+'.'+TextAt(Pointer(R^.Edx))+'.OnActCode';
      K_UI:Name:='DAT:'+BlockName(Pointer(R^.Edx));
      K_COMPILE,K_TEXT:Name:=SourceName(Pointer(R^.Eax));
      K_GALAXY:Name:='Galaxy.NextDay';
      K_STAR:Name:='Star.NextDay id='+IntToStr(PLongWord(PtrUInt(R^.Eax)+STAR_ID)^)+
        ' film='+IntToStr(R^.Edx and $FF)+' '+TextAt(PtrAt(Pointer(R^.Eax),STAR_NAME),120);
      K_MISSILE:begin
        Name:='Missile.StepDay outside star';
        for I:=Threads[T].Stack.Depth-1 downto 0 do
          if Threads[T].Stack.Frames[I].Kind=K_STAR then begin
            Id:=Threads[T].Stack.Frames[I].Stat;
            if Id>=0 then Id:=Stats[Id].MissileStat-1;
            Break;
          end;
      end;
      K_SHIP_DAY..K_RUINS_DAY:begin
        Name:='Ship.'+AnsiString(HK_NAMES[Kind]);
        for I:=Threads[T].Stack.Depth-1 downto 0 do
          if Threads[T].Stack.Frames[I].Kind=K_STAR then begin
            Id:=Threads[T].Stack.Frames[I].Stat;
            if Id>=0 then begin
              StarLabel:=Stats[Id].Name;
              if Pos('turn: ',StarLabel)=1 then Delete(StarLabel,1,6)
              else if Pos('outside: ',StarLabel)=1 then Delete(StarLabel,1,9);
              Name:=StarLabel+' | '+Name;
            end;
            Id:=-1;
            Break;
          end;
      end;
      K_JOB:case PLongInt(R^.Eax+THREAD_JOB)^ of
        1:Name:='TurnJob.Galaxy';2:Name:='TurnJob.PlayerStar';else Name:='TurnJob.PreparePlayerStar';end;
    else
      for I:=Threads[T].Stack.Depth-1 downto 0 do
        if Threads[T].Stack.Frames[I].Kind in [K_RUN,K_DEBUG] then begin
          Id:=Threads[T].Stack.Frames[I].Stat;
          if Id>=0 then Name:=Stats[Id].Name;Break;
        end;
      if (Name='') and (Kind=K_EVAL) and (R^.Ecx<>0) then Name:=CodeName(Pointer(R^.Ecx));
      if Name='' then Name:='outside Run';
    end;
    if (Id<0) and not ((Kind in [K_LINK,K_COPY,K_EVAL,K_RESOLVE,K_FIND,K_ASSIGN,K_CLEAR]) and (Name<>'outside Run')) then
      if (DayActive<>0) or (ActiveJobs>0) or (Kind=K_JOB) then Name:='turn: '+Name else Name:='outside: '+Name;
    if Id<0 then Id:=StatId(Name,Kind);
    if (Kind=K_STAR) and (Id>=0) and (Stats[Id].MissileStat=0) then
      Stats[Id].MissileStat:=StatId(StringReplace(Stats[Id].Name,'Star.NextDay','Missile.StepDay',[]),K_MISSILE)+1;
    if Kind=K_JOB then begin
      StartTurn:=CurrentGalaxyTurn;
      PushFrame(Threads[T].Stack,PtrUInt(R)+36,Tick,Id,Kind,
        Pointer(R^.Eax),Pointer(PtrUInt(StartTurn)),Pointer(R^.Ecx));
      InterlockedIncrement(ActiveJobs);
      GeLog('SP2 JOB_BEGIN kind='+IntToStr(PLongInt(R^.Eax+THREAD_JOB)^)+
        ' start_turn='+IntToStr(StartTurn)+
        ' start_qpc='+IntToStr(Threads[T].Stack.Frames[Threads[T].Stack.Depth-1].Started)+
        ' frequency='+IntToStr(Frequency)+' thread='+IntToStr(GetCurrentThreadId));
    end else if Kind=K_STAR then begin
      PushFrame(Threads[T].Stack,PtrUInt(R)+36,Tick,Id,Kind,
        Pointer(R^.Eax),Pointer(PtrUInt(StarListCount(Pointer(R^.Eax),STAR_SHIPS))),
        Pointer(PtrUInt(StarListCount(Pointer(R^.Eax),STAR_MISSILES))));
      if StageHooksReady and (Id>=0) then begin
        FillChar(Threads[T].StageTicks,SizeOf(Threads[T].StageTicks),0);
        FillChar(Threads[T].StageMax,SizeOf(Threads[T].StageMax),0);
        FillChar(Threads[T].StageCalls,SizeOf(Threads[T].StageCalls),0);
        Threads[T].StageStat:=Id;Threads[T].StageIndex:=0;
        Threads[T].StageMarkers:=0;Threads[T].StageStarted:=Tick;
        Threads[T].StageActive:=True;
      end;
    end
    else
      PushFrame(Threads[T].Stack,PtrUInt(R)+36,Tick,Id,Kind,
        Pointer(R^.Eax),Pointer(R^.Edx),Pointer(R^.Ecx));
    Threads[T].ActiveStat:=Id;
  finally Inc(Threads[T].Instrumentation,Tick-Now);Dec(Threads[T].Busy);end;
end;
procedure ProfLeaveImpl(Kind:LongInt;R:PSnapshot);
var T,I:LongInt;F:TProfileFrame;Now:Int64;SourceTag:AnsiString;
begin
  if not Ready or (ThreadIndex=0) then Exit;
  T:=ThreadIndex-1;Inc(Threads[T].Busy);
  try
    Now:=Tick;
    while (Threads[T].Stack.Depth>0) and
      (Threads[T].Stack.Frames[Threads[T].Stack.Depth-1].Stack<PtrUInt(R)+36) do Finish(T,Now,True);
    I:=Threads[T].Stack.Depth-1;
    if (I<0) or (Threads[T].Stack.Frames[I].Stack<>PtrUInt(R)+36) or
      (Threads[T].Stack.Frames[I].Kind<>Kind) then Exit;
    F:=Threads[T].Stack.Frames[I];
    case Kind of
      K_COMPILE:if R^.Eax<>0 then BindCode(Pointer(R^.Eax),SourceName(F.Obj));
      K_COPY:BindCode(F.Obj,CodeName(F.Arg2));
    end;
    if (Kind in [K_ACTION,K_UI]) and (R^.Eax<>0) then begin
      SourceTag:=' [source#'+Copy(SourceName(PtrAt(Pointer(R^.Eax),CACHE_SOURCE)),6,16)+']';
      if Kind=K_ACTION then
        BindCode(PtrAt(Pointer(R^.Eax),CACHE_CODE),'DAT:'+BlockName(F.Arg3)+'.'+TextAt(F.Arg2)+'.OnActCode'+SourceTag)
      else BindCode(PtrAt(Pointer(R^.Eax),CACHE_CODE),'DAT:'+BlockName(F.Arg2)+SourceTag);
    end;
    if Kind=K_STAR then StageClose(T,Now);
    { Finish at the timestamp taken before attribution work. }
    Finish(T,Now,False);
    if (Kind=K_GALAXY) and (DayActive=1) and not EventWindow then DayEnd(PtrUInt(F.Obj),0);
    if Kind=K_JOB then begin
      EnterCriticalSection(Lock);
      try Inc(WindowJobTicks,Now-F.Started);finally LeaveCriticalSection(Lock);end;
      GeLog('SP2 JOB kind='+IntToStr(PLongInt(PtrUInt(F.Obj)+THREAD_JOB)^)+
        ' ticks='+IntToStr(Now-F.Started)+' frequency='+IntToStr(Frequency)+
        ' ms='+Milliseconds(Now-F.Started)+
        ' start_turn='+IntToStr(LongInt(PtrUInt(F.Arg2)))+
        ' end_turn='+IntToStr(CurrentGalaxyTurn)+
        ' start_qpc='+IntToStr(F.Started)+' end_qpc='+IntToStr(Now)+
        ' thread='+IntToStr(GetCurrentThreadId));
      if PendingReport then begin PendingReport:=False;Report;end;
    end;
  finally Inc(Threads[T].Instrumentation,Tick-Now);Dec(Threads[T].Busy);end;
end;

procedure ProfEnter(Kind:LongInt;R:PSnapshot);cdecl;
begin
  try ProfEnterImpl(Kind,R);
  except InterlockedIncrement(CallbackFaults);Enabled:=False;end;
end;
procedure ProfLeave(Kind:LongInt;R:PSnapshot);cdecl;
begin
  try ProfLeaveImpl(Kind,R);
  except InterlockedIncrement(CallbackFaults);Enabled:=False;end;
end;

{$I wrappers.inc}
{$I stage_wrappers.inc}

procedure SharedRunBegin(A,B:PtrUInt);cdecl;
begin
  if HooksReady and Enabled then ProfEnter(K_RUN,PSnapshot(A));
end;
procedure SharedRunEnd(A,B:PtrUInt);cdecl;
begin
  { Complete an already entered frame even if profiling was disabled inside
    the script. ProfLeave matches both entry ESP and kind before finishing. }
  if HooksReady then ProfLeave(K_RUN,PSnapshot(A));
end;
procedure SharedDebugBegin(A,B:PtrUInt);cdecl;
begin if HooksReady and Enabled then ProfEnter(K_DEBUG,PSnapshot(A));end;
procedure SharedDebugEnd(A,B:PtrUInt);cdecl;
begin if HooksReady then ProfLeave(K_DEBUG,PSnapshot(A));end;
procedure SharedCompileBegin(A,B:PtrUInt);cdecl;
begin if HooksReady and Enabled then ProfEnter(K_COMPILE,PSnapshot(A));end;
procedure SharedCompileEnd(A,B:PtrUInt);cdecl;
begin if HooksReady then ProfLeave(K_COMPILE,PSnapshot(A));end;
procedure SharedNativeBegin(A,B:PtrUInt);cdecl;
begin
  if not(HooksReady and Enabled)then Exit;
  case B of
    ScriptNativeLinkAll:if Detail>=1 then ProfEnter(K_LINK,PSnapshot(A));
    ScriptNativeActionCache:ProfEnter(K_ACTION,PSnapshot(A));
    ScriptNativeUiCache:ProfEnter(K_UI,PSnapshot(A));
  end;
end;
procedure SharedNativeEnd(A,B:PtrUInt);cdecl;
begin
  if not HooksReady then Exit;
  case B of
    ScriptNativeLinkAll:ProfLeave(K_LINK,PSnapshot(A));
    ScriptNativeActionCache:ProfLeave(K_ACTION,PSnapshot(A));
    ScriptNativeUiCache:ProfLeave(K_UI,PSnapshot(A));
  end;
end;

function EnsureHooks:Boolean;
const Wrappers:array[0..HOOK_COUNT-1]of Pointer=(@WrapRun,@WrapRunDebug,@WrapLinkAll,
  @WrapCopyCode,@WrapEvaluate,@WrapResolve,@WrapFindName,@WrapAssign,
  @WrapActionCache,@WrapUICache,@WrapCompileText,@WrapExecuteText,@WrapGalaxy,@WrapClearCode,@WrapTurnJob,@WrapStar,@WrapMissile,nil,
  @WrapShipDay,@WrapShipInventory,@WrapShipArtefacts,@WrapShipStats,@WrapShipHealth,
  @WrapPirateDay,@WrapWarriorDay,@WrapKlingDay,@WrapTransportDay,@WrapRangerDay,@WrapTrancDay,@WrapRuinsDay);
var I,StageInstalled:LongInt;Ok:Boolean;Tid:DWORD;StageBase:PtrUInt;
begin
  if HooksAttempted then Exit(HooksReady);
  HooksAttempted:=True;
  Ok:=EnsureScriptRunGateway and EnsureScriptDebugGateway and EnsureScriptCompileGateway and EnsureScriptNativeCallGateways;
  if not Ok then begin
    GeLog('SP2 shared Run gateway unavailable; profiler hooks remain disabled');
    Exit(False);
  end;
  Ok:=GeOn(ScriptRunBeginEvent,@SharedRunBegin) and Ok;
  Ok:=GeOn(ScriptRunEndEvent,@SharedRunEnd) and Ok;
  Ok:=GeOn(ScriptDebugBeginEvent,@SharedDebugBegin) and Ok;
  Ok:=GeOn(ScriptDebugEndEvent,@SharedDebugEnd) and Ok;
  Ok:=GeOn(ScriptCompileBeginEvent,@SharedCompileBegin) and Ok;
  Ok:=GeOn(ScriptCompileEndEvent,@SharedCompileEnd) and Ok;
  Ok:=GeOn(ScriptNativeCallBeginEvent,@SharedNativeBegin) and Ok;
  Ok:=GeOn(ScriptNativeCallEndEvent,@SharedNativeEnd) and Ok;
  for I:=2 to HOOK_COUNT-1 do
    if not(I in [K_LINK,K_ACTION,K_UI,K_COMPILE,K_STAR,K_MISSILE,K_STAR_SCRIPT,K_SHIP_DAY..K_RUINS_DAY])then
    Ok:=(SolHookEntryAuto(Api,'ScriptProfile.'+AnsiString(HK_NAMES[I]),GE_OWNER,
      GeSym('SP.'+AnsiString(HK_NAMES[I])),'',Wrappers[I],@Original[I])=GH_OK) and Ok;
  StarHookReady:=False;
  if Ok and (GeSym('ADDR_TStar_NextDay')<>0) then
    StarHookReady:=SolHookEntryAuto(Api,'ScriptProfile.Star',GE_OWNER,
      GeSym('ADDR_TStar_NextDay'),'',@WrapStar,@Original[K_STAR])=GH_OK;
  MissileHookReady:=False;
  if Ok and (GeSym('F_MissileStepDay')<>0) then
    MissileHookReady:=SolHookEntryAuto(Api,'ScriptProfile.MissileStep',GE_OWNER,
      GeSym('F_MissileStepDay'),'',@WrapMissile,@Original[K_MISSILE])=GH_OK;
  ShipHooksInstalled:=0;
  if Ok then for I:=K_SHIP_DAY to K_RUINS_DAY do begin
    if GeSym(AnsiString(SHIP_SYMBOLS[I]))=0 then begin
      GeLog('SP2 Ship hook symbol unavailable: '+AnsiString(HK_NAMES[I]));
      Continue;
    end;
    if SolHookEntryAuto(Api,'ScriptProfile.'+AnsiString(HK_NAMES[I]),GE_OWNER,
      GeSym(AnsiString(SHIP_SYMBOLS[I])),'',Wrappers[I],@Original[I])=GH_OK then
      Inc(ShipHooksInstalled)
    else GeLog('SP2 Ship hook conflict: '+AnsiString(HK_NAMES[I]));
  end;
  StageHooksReady:=False;StageInstalled:=0;
  StageBase:=GeSym('ADDR_TStar_NextDay');
  if Ok and StarHookReady and (StageBase<>0) then begin
    for I:=0 to STAGE_SITE_COUNT-1 do begin
      if SolHookSiteAuto(Api,'ScriptProfile.Stage.'+IntToStr(StageValues[I+1]),GE_OWNER,
        StageBase+StageOffsets[I],AnsiString(StagePatterns[I]),StageWrappers[I],
        @OriginalStage[I])<>GH_OK then Break;
      Inc(StageInstalled);
    end;
    StageHooksReady:=StageInstalled=STAGE_SITE_COUNT;
  end;
  HooksReady:=Ok;
  if Ok and not StarHookReady then GeLog('SP2 Star.NextDay hook unavailable; other timings remain active');
  if Ok and not MissileHookReady then GeLog('SP2 Missile.StepDay hook unavailable; other timings remain active');
  GeLog('SP2 Ship hooks installed='+IntToStr(ShipHooksInstalled)+'/12');
  GeLog('SP2 Stage hooks installed='+IntToStr(StageInstalled)+'/'+IntToStr(STAGE_SITE_COUNT));
  if not Ok then GeLog('SP2 installation incomplete: all installed callbacks remain pass-through')
  else if SamplingHandle=0 then SamplingHandle:=CreateThread(nil,0,@Sampler,nil,0,Tid);
  Result:=Ok;
end;

function Sampler(P:Pointer):DWORD;stdcall;
var I,J,H,Probe,Stat,ThreadId:LongInt;C:CONTEXT;Pc:array[0..7]of LongWord;
  Frame,NextFrame:LongWord;Pair:array[0..1]of LongWord;Read:SIZE_T;Ok,Recorded:Boolean;
  HThread:THandle;PauseStart,PauseTicks:Int64;
begin
  while InterlockedCompareExchange(StopSampling,0,0)=0 do begin
      if not Enabled or (SampleMs=0) then begin Sleep(50);Continue;end;
    Sleep(SampleMs);
    for I:=0 to MAX_THREADS-1 do begin
      HThread:=0;
      EnterCriticalSection(Lock);
      try
        ThreadId:=Threads[I].Id;
        if (ThreadId<>0) and (Threads[I].Handle<>0) and
           (Threads[I].ActiveStat>=0) and (Threads[I].Busy=0) then
          if not DuplicateHandle(GetCurrentProcess,Threads[I].Handle,GetCurrentProcess,
            @HThread,0,False,DUPLICATE_SAME_ACCESS) then HThread:=0;
      finally LeaveCriticalSection(Lock);end;
      if HThread=0 then Continue;
      FillChar(C,SizeOf(C),0);C.ContextFlags:=CONTEXT_CONTROL;FillChar(Pc,SizeOf(Pc),0);
      PauseStart:=Tick;
      if SuspendThread(HThread)=DWORD(-1) then begin CloseHandle(HThread);Continue;end;
      { NO heap, log, lock, or game calls between SuspendThread and ResumeThread. }
      Ok:=False;Stat:=-1;
      if (Threads[I].Id=ThreadId) and (Threads[I].Busy=0) and (Threads[I].ActiveStat>=0) then begin
        Stat:=Threads[I].ActiveStat;Ok:=GetThreadContext(HThread,C);
        if Ok then begin
          Pc[0]:=C.Eip;Frame:=C.Ebp;
          for J:=1 to 7 do begin
            if (Frame<C.Esp) or (Frame-C.Esp>4*1024*1024) then Break;
            if not ReadProcessMemory(GetCurrentProcess,Pointer(Frame),@Pair[0],SizeOf(Pair),Read) or (Read<>SizeOf(Pair)) then Break;
            Pc[J]:=Pair[1];NextFrame:=Pair[0];if NextFrame<=Frame then Break;Frame:=NextFrame;
          end;
        end;
      end;
      ResumeThread(HThread);PauseTicks:=Tick-PauseStart;CloseHandle(HThread);
      if not Ok then Continue;
      H:=Stat;for J:=0 to 7 do H:=(H xor LongInt(Pc[J]))*16777619;H:=H and High(Samples);
      EnterCriticalSection(Lock);
      try
        Inc(SampleTotal);Inc(SamplePauseTicks,PauseTicks);Recorded:=False;
        for Probe:=0 to High(Samples) do begin
          if (Samples[H].Count=0) or ((Samples[H].Stat=Stat) and CompareMem(@Samples[H].Pc,@Pc,SizeOf(Pc))) then begin
            Samples[H].Stat:=Stat;Move(Pc,Samples[H].Pc,SizeOf(Pc));Inc(Samples[H].Count);Recorded:=True;Break;
          end;
          H:=(H+1) and High(Samples);
        end;
        if not Recorded then Inc(SampleDropped);
      finally LeaveCriticalSection(Lock);end;
    end;
  end;
  Result:=0;
end;
function XenoPlugin_Query(Info:PXenoPluginInfoV1):DWORD;stdcall;
begin
  if (Info=nil) or (Info^.size<INFO_BASE_SIZE) then Exit(0);
  XenoFillInfo(Info,'SolScriptProfile','2.0','Turn/script/config VM profiler',0);Result:=1;
end;
function XenoPlugin_Initialize(Host:PXenoPluginHostV1):DWORD;stdcall;
var I:LongInt;Ok:Boolean;
begin
  if Ready then Exit(0);
  if not XenoHostOk(Host) then Exit(1);
  IsMultiThread:=True; { callbacks run on game-created threads; protect FPC's heap }
  GeAttach(SolHookConnect(Host));if Api=nil then Exit(2);GeSetGameRoot(Host^.gameRoot);
  for I:=0 to HOOK_COUNT-1 do
    if not(I in [K_STAR,K_MISSILE,K_STAR_SCRIPT,K_SHIP_DAY..K_RUINS_DAY]) and
       (GeSym('SP.'+AnsiString(HK_NAMES[I]))=0) then Exit(3);
  CurrentScriptCell:=GeSym('P_ScriptCur');if CurrentScriptCell=0 then Exit(3);
  CurrentInfoCell:=GeSym('G_ScriptItemInfoContextStackCell');
  GalaxyCell:=GeSym('P_Galaxy');if GalaxyCell=0 then Exit(3);
  InitializeCriticalSection(Lock);QueryPerformanceFrequency(Frequency);if Frequency<=0 then Exit(4);
  Ok:=GeOn(EV_DAY_BEGIN,@DayBegin) and GeOn(EV_DAY_END,@DayEnd) and GeOn(EV_MAP_FRAME,@MapFrame);
  if not Ok then Exit(6);
  Ready:=True;
  GeLog('SP2 installed; disabled unless DLLSettings.ScriptProfile.Enable=1; units in ROW are microseconds');
  Result:=0;
end;
{$IFDEF PROFILE_TEST}
{$I profile_tests.inc}
exports Profile_TestInstall,Profile_TestAbi,Profile_TestReport;
{$ENDIF}
exports XenoPlugin_Query,XenoPlugin_Initialize;
begin
end.
