function FixtureCell(V:Pointer;Allocate,Kind:Byte):Pointer;register;
begin
 GetMem(Result,56);FillChar(Result^,56,0);
 PPointer(Result)^:=V;PByte(PByte(Result)+8)^:=Kind;
end;
procedure FixtureFree(Cell:Pointer);register;
begin if Cell<>nil then FreeMem(Cell);end;
function FixtureAdd(Values,Name:Pointer;Kind:Byte):Pointer;register;
var N,At,I:Integer;Data,Names:Pointer;Heap:THandle;
begin
 if(Name<>nil)or(Kind<>0)then raise Exception.Create('fixture supports leaf empty cells only');
 N:=PInteger(PByte(Values)+4)^;Heap:=GetProcessHeap;
 Data:=Field(Values,8);Names:=Field(Values,12);
 if Data=nil then Data:=HeapAlloc(Heap,0,(N+1)*4)
 else Data:=HeapReAlloc(Heap,0,Data,(N+1)*4);
 if Names=nil then Names:=HeapAlloc(Heap,0,(N+1)*4)
 else Names:=HeapReAlloc(Heap,0,Names,(N+1)*4);
 Result:=FixtureCell(Vmt,1,Kind);PPointer(PByte(Data)+N*4)^:=Result;
 if N=0 then At:=0 else At:=(N-1)div 2;
 for I:=N downto At+1 do PInteger(PByte(Names)+I*4)^:=PInteger(PByte(Names)+(I-1)*4)^;
 PInteger(PByte(Names)+At*4)^:=N;
 PPointer(PByte(Values)+8)^:=Data;PPointer(PByte(Values)+12)^:=Names;
 PInteger(PByte(Values)+4)^:=N+1;
end;
function ScriptArrayBulk_SelfTest:LongInt;
type TFind=function(Values,Name:Pointer):Pointer;register;
var Header:array[0..3]of Pointer;Dims:array[0..1]of Integer;
 CaseNo,I,N,M:Integer;OldConstructor,OldFree,Ignored:Pointer;
 BeforeCompared,BeforeOptimized:LongInt;Order:TBlankNameOrder;
 procedure Release;
 var J:Integer;
 begin
  for J:=0 to PInteger(@Header[1])^-1 do FixtureFree(PPointer(PByte(Header[2])+J*4)^);
  if Header[2]<>nil then HeapFree(GetProcessHeap,0,Header[2]);
  if Header[3]<>nil then HeapFree(GetProcessHeap,0,Header[3]);
  FillChar(Header,SizeOf(Header),0);
 end;
 procedure Require(B:Boolean;Code:Integer);
 begin if not B then raise Exception.Create(IntToStr(Code));end;
begin
 Result:=0;if Original=nil then Exit(1);FillChar(Header,SizeOf(Header),0);
 OldConstructor:=NewCellFn;OldFree:=FreeCell;
 NewCellFn:=@FixtureCell;FreeCell:=@FixtureFree;
 BeforeCompared:=Compared;BeforeOptimized:=Optimized;
 try
  try
   Require(SolHookEntryAuto(Api,'Test.ArrayAdd','ScriptOptTest',
    GeSym('ScriptOpt.TVarArrayEC.Add'),'',@FixtureAdd,@Ignored)=GH_OK,2);
   for CaseNo:=0 to 6 do begin
    N:=CaseNo*31;if CaseNo=6 then N:=64;
    Order:=BlankNameOrder(N);Dims[0]:=999;Dims[1]:=N;
    for M:=0 to 2 do begin
     TestMode:=M;
     TGrow(Pointer(GeSym('ScriptOpt.GrowScriptArray')))(@Header,@Dims[0],1,1);
     Require(PInteger(@Header[1])^=N,10);
     if N>0 then Require(Matches(@Header,N,Order),11);
     if N=64 then Require(TFind(Pointer(GeSym('ScriptRuntime.TVarArrayEC.GetVarNE')))(@Header,nil)=
       PPointer(PByte(Header[2])+63*4)^,13);
     for I:=0 to N-1 do Require(Field(PPointer(PByte(Header[2])+I*4)^,0)=Vmt,12);
     { Growing an already populated array must fall back and retain old cells. }
     if N>0 then begin
      Ignored:=PPointer(Header[2])^;Dims[1]:=N+1;
      TGrow(Pointer(GeSym('ScriptOpt.GrowScriptArray')))(@Header,@Dims[0],1,1);
      Require(PInteger(@Header[1])^=N+1,15);Require(PPointer(Header[2])^=Ignored,16);
      Dims[1]:=N;
     end;
     Release;Require(not Disabled,17);
    end;
   end;
   Require(Compared>BeforeCompared,20);Require(Optimized>BeforeOptimized,21);
  except on E:Exception do begin Result:=StrToIntDef(E.Message,999);
   GeLog('ScriptArrayBulk self-test failed '+E.Message);end;end;
 finally
  Release;NewCellFn:=OldConstructor;FreeCell:=OldFree;TestMode:=-1;
 end;
end;
