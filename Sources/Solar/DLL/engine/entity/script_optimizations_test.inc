{ Offline mapped-image test only. The retail CopyFromFast and both real site
  detours run; fixture-only allocation leaves avoid executing unmapped RTL. }
type
  PFixtureNode=^TFixtureNode;
  TFixtureNode=packed record
    Vmt,Prev,Next:Pointer;Opcode:LongWord;
    Expression,Target,ExceptionVar:Pointer;
    SourceStart,SourceLength:Integer;SourceContext:Pointer;Breakpoint:LongWord;
  end;
  PFixtureCode=^TFixtureCode;
  TFixtureCode=packed record
    Prefix:array[0..15]of Byte;
    First,Last,Locals,Reserved,Reserved2:Pointer;Linked:Byte;Padding:array[0..2]of Byte;
  end;
procedure FixtureClear(Self:Pointer);register;
var N,Next:PFixtureNode;
begin
  N:=PFixtureCode(Self)^.First;
  while N<>nil do begin Next:=N^.Next;Dispose(N);N:=Next;end;
  PFixtureCode(Self)^.First:=nil;PFixtureCode(Self)^.Last:=nil;
end;
function FixtureAdd(Self:Pointer):Pointer;register;
var N:PFixtureNode;C:PFixtureCode;
begin
  C:=Self;New(N);FillChar(N^,SizeOf(N^),0);
  N^.Prev:=C^.Last;
  if C^.Last<>nil then PFixtureNode(C^.Last)^.Next:=N else C^.First:=N;
  C^.Last:=N;Result:=N;
end;
procedure FixtureLocals(Self,Source:Pointer;CopyArrays:Byte);register;
begin if CopyArrays<>0 then raise Exception.Create('CopyArrays ABI mismatch');end;
procedure FixtureName(Dest,Source:Pointer);register;
begin PPointer(Dest)^:=Source;end;

function ScriptOptimizations_SelfTest:LongInt;
type TNativeCopy=procedure(Self,Source:Pointer);register;
var S,D:TFixtureCode;Nodes,DestNodes:array of PFixtureNode;
  I,J,M,N,Pass,Kind:Integer;T:Pointer;CopyFn:TNativeCopy;
  Ignored:Pointer;BeforeCompared,BeforeOptimized:LongInt;
  External:Byte;
  procedure Require(B:Boolean;Code:Integer);
  begin if not B then raise Exception.Create(IntToStr(Code));end;
begin
  Result:=0;
  if not Ready then Exit(1);
  FillChar(S,SizeOf(S),0);FillChar(D,SizeOf(D),0);
  try
    Require(SolHookEntryAuto(Api,'Test.CopyClear','ScriptOptTest',
      GeSym('ScriptRuntime.Lifecycle.CodeClear'),'',@FixtureClear,@Ignored)=GH_OK,2);
    Require(SolHookEntryAuto(Api,'Test.CopyAdd','ScriptOptTest',
      GeSym('ScriptRuntime.TCodeEC.AddCodeUnit'),'',@FixtureAdd,@Ignored)=GH_OK,3);
    Require(SolHookEntryAuto(Api,'Test.CopyLocals','ScriptOptTest',
      GeSym('ScriptRuntime.TVarArrayEC.CopyFrom'),'',@FixtureLocals,@Ignored)=GH_OK,4);
    Require(SolHookEntryAuto(Api,'Test.CopyName','ScriptOptTest',
      GeSym('F_WStrAsg'),'',@FixtureName,@Ignored)=GH_OK,5);
    BeforeCompared:=Compared;BeforeOptimized:=Optimized;
    for Pass:=0 to 3 do begin
      case Pass of 0:N:=0;1:N:=1;2:N:=17;else N:=257;end;
      SetLength(Nodes,N);SetLength(DestNodes,N);
      for I:=0 to N-1 do begin
        Nodes[I]:=FixtureAdd(@S);Nodes[I]^.Opcode:=I mod 12;
        Nodes[I]^.SourceStart:=17*I;Nodes[I]^.SourceLength:=I+3;
        Nodes[I]^.SourceContext:=@External;Nodes[I]^.Breakpoint:=I and 1;
      end;
      for I:=0 to N-1 do
        if I mod 7=0 then Nodes[I]^.Target:=@External
        else if I mod 7<>1 then Nodes[I]^.Target:=Nodes[(I*13)mod N];
      S.Linked:=1;
      for Kind:=0 to 1 do for M:=0 to 2 do begin
        if Kind=0 then CopyFn:=TNativeCopy(Pointer(GeSym('ScriptRuntime.TCodeEC.CopyFromFast')))
        else CopyFn:=TNativeCopy(Pointer(GeSym('ScriptRuntime.TCodeEC.CopyFrom')));
        TestMode:=M;CopyFn(@D,@S);
        T:=D.First;
        for I:=0 to N-1 do begin
          Require(T<>nil,10);DestNodes[I]:=T;T:=PFixtureNode(T)^.Next;
        end;
        Require(T=nil,11);Require(D.Linked=S.Linked,12);
        for I:=0 to N-1 do begin
          T:=Nodes[I]^.Target;
          for J:=0 to N-1 do if T=Nodes[J] then begin T:=DestNodes[J];Break;end;
          Require(DestNodes[I]^.Target=T,20+M);
          Require(DestNodes[I]^.Opcode=Nodes[I]^.Opcode,25);
          Require(DestNodes[I]^.SourceStart=Nodes[I]^.SourceStart,26);
          Require(DestNodes[I]^.SourceLength=Nodes[I]^.SourceLength,27);
          Require(DestNodes[I]^.SourceContext=Nodes[I]^.SourceContext,28);
          Require(DestNodes[I]^.Breakpoint=Nodes[I]^.Breakpoint,29);
          if I>0 then Require(DestNodes[I]^.Prev=DestNodes[I-1],30);
        end;
        Require(not HasPending,31);Require(not Disabled,32);
      end;
      FixtureClear(@S);FixtureClear(@D);
    end;
    Require(Compared>BeforeCompared,40);Require(Optimized>BeforeOptimized,41);
    { Deliberately wrong prediction must never change native result. }
    SetLength(Nodes,2);Nodes[0]:=FixtureAdd(@S);Nodes[1]:=FixtureAdd(@S);
    Nodes[0]^.Target:=Nodes[1];TestMode:=2;TestMismatch:=True;
    CopyFn(@D,@S);
    Require(PFixtureNode(D.First)^.Target=PFixtureNode(D.First)^.Next,42);
    Require(Disabled and (Different=1),43);
  except
    on E:Exception do begin
      Result:=StrToIntDef(E.Message,999);
      GeLog('ScriptOptimizations self-test failed: '+E.Message);
    end;
  end;
  FixtureClear(@S);FixtureClear(@D);
  TestMode:=-1;TestMismatch:=False;Disabled:=False;
end;
