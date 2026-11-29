function ScriptScalarLogic_SelfTest:LongInt;
type TCell=array[0..CellSize-1]of Byte;
const Values:array[0..6]of LongInt=(-2147483648,-1,0,1,2,2147483647,-2147483647);
var Dest,Left,Right,Expected:TCell;D,L,R:Pointer;
 M,Op,K,RK,I,J,Alias_,Offset,Value,BeforeCompared,BeforeOptimized:Integer;
 Bootstrap:TSolScriptSnapshot;
 procedure Require(B:Boolean;N:Integer);
 begin if not B then raise Exception.Create(IntToStr(N));end;
begin
 Result:=0;TestMode:=2;FillChar(Bootstrap,SizeOf(Bootstrap),0);
 if not Ready then SolEventRaiseIfAny(Api,SolEventId(Api,ScriptCompileBeginEvent),PtrUInt(@Bootstrap),0);
 if not Ready then begin TestMode:=-1;Exit(1);end;
 BeforeCompared:=Compared;BeforeOptimized:=Optimized;
 try
  for M:=0 to 2 do for Op:=0 to 1 do for K:=1 to 2 do for RK:=0 to 2 do
   for I:=0 to High(Values)do for J:=0 to High(Values)do for Alias_:=0 to 2 do begin
    if(Alias_=2)and(RK<>K)then Continue;
    FillChar(Dest,CellSize,$A5);FillChar(Left,CellSize,$A5);FillChar(Right,CellSize,$A5);
    Dest[CellKind]:=K;Left[CellKind]:=K;Right[CellKind]:=RK;
    PInteger(@Left[CellInt])^:=Values[I];PInteger(@Left[CellDword])^:=Values[I];
    PInteger(@Right[CellInt])^:=Values[J];PInteger(@Right[CellDword])^:=Values[J];
    L:=@Left[0];R:=@Right[0];D:=@Dest[0];
    if Alias_=1 then D:=L else if Alias_=2 then D:=R;
    Require(Predict(D,L,R,Op,Offset,Value),2);
    Move(D^,Expected,CellSize);PInteger(@Expected[Offset])^:=Value;
    TestMode:=M;
    if Op=0 then TBinary(Pointer(GeSym('ScriptOpt.TVarEC.OAnd')))(D,L,R)
    else TBinary(Pointer(GeSym('ScriptOpt.TVarEC.OOr')))(D,L,R);
    Require(CompareMem(D,@Expected[0],CellSize),10+M);Require(not Disabled,20);
   end;
  { Universal TVarEC types must never enter this fast path. }
  Dest[CellKind]:=1;Left[CellKind]:=1;Right[CellKind]:=3;
  Require(not Predict(@Dest,@Left,@Right,0,Offset,Value),25);
  Right[CellKind]:=1;Dest[CellKind]:=10;
  Require(not Predict(@Dest,@Left,@Right,1,Offset,Value),26);
  Require(Compared>BeforeCompared,30);Require(Optimized>BeforeOptimized,31);
 except on E:Exception do begin Result:=StrToIntDef(E.Message,999);
  GeLog('ScriptScalarLogic self-test failed '+E.Message);end;end;
 TestMode:=-1;
end;
