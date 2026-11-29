function ScriptArraySort_SelfTest:LongInt;
type
  TCell=packed record Prefix:array[0..7]of Byte;Kind:Byte;Pad:array[0..2]of Byte;
    IntValue:Integer;DwordValue:LongWord;Middle:array[0..27]of Byte;Arr:Pointer;Ref:Pointer;end;
  THeader=packed record Vmt:Pointer;Count:Integer;Data,Names:Pointer;end;
  TPointerList=array of Pointer;
var
  Headers:array[0..2]of THeader;Cells:array of TCell;
  ArgCells:array[0..2]of TCell;Args:array[0..3]of Pointer;
  Data,Expected:array[0..2]of TPointerList;
  Names:array[0..2]of array of Integer;
  Map:array[0..2]of Integer;
  CaseNo,N,M,A,I,J,K,Kind,BeforeCompared,BeforeOptimized:Integer;
  Aliased:Boolean;Swap:Pointer;Plan:TSortPlan;
  function Key(P:Pointer):Integer;
  begin case PByte(PByte(P)+8)^of
    0:Result:=0;1:Result:=PInteger(PByte(P)+12)^;
    else Result:=PInteger(PByte(P)+16)^;end;end;
  procedure Require(B:Boolean;Code:Integer);
  begin if not B then raise Exception.Create(IntToStr(Code));end;
begin
 Result:=0;if Original=nil then Exit(1);
 BeforeCompared:=Compared;BeforeOptimized:=Optimized;
 try
  for CaseNo:=0 to 11 do begin
   N:=(CaseNo mod 6)*31;
   Aliased:=CaseNo>=6;
   SetLength(Cells,N*3);FillChar(ArgCells,SizeOf(ArgCells),0);Args[0]:=nil;
   for A:=0 to 2 do begin
    Map[A]:=A;SetLength(Data[A],N);SetLength(Expected[A],N);SetLength(Names[A],N);
    Headers[A].Count:=N;
    Headers[A].Data:=Pointer(Data[A]);Headers[A].Names:=Pointer(Names[A]);
    ArgCells[A].Kind:=9;ArgCells[A].Arr:=@Headers[A];Args[A+1]:=@ArgCells[A];
   end;
   if Aliased then begin Map[2]:=0;ArgCells[2].Arr:=@Headers[0];end;
   for I:=0 to High(Cells)do begin
    FillChar(Cells[I],SizeOf(TCell),0);Kind:=I mod 3;Cells[I].Kind:=Kind;
    Cells[I].IntValue:=((I*73)mod 17)-8;Cells[I].DwordValue:=LongWord(Cells[I].IntValue);
   end;
   for M:=0 to 2 do begin
    for A:=0 to 2 do for I:=0 to N-1 do begin
     Data[A][I]:=@Cells[A*N+I];Expected[A][I]:=Data[A][I];Names[A][I]:=N-I;
    end;
    { Independent native adjacent-swap oracle, including repeated-array effects. }
    for I:=1 to N-1 do for J:=N-1 downto I do
     if Key(Expected[0][J])<Key(Expected[0][J-1])then
      for A:=0 to 2 do begin K:=Map[A];Swap:=Expected[K][J];
       Expected[K][J]:=Expected[K][J-1];Expected[K][J-1]:=Swap;end;
    TestMode:=M;TSortFn(Pointer(GeSym('ScriptOpt.ArraySort')))(@Args[0],3,nil);
    for A:=0 to 2 do for I:=0 to N-1 do begin
     Require(Data[A][I]=Expected[A][I],10+M);
     Require(Names[A][I]=N-I,20);
    end;
    Require(not Disabled,21);
   end;
   if(N>=2)and not Aliased then begin
    Cells[0].Kind:=3;
    { Put the float into the primary data explicitly after the sort. }
    Data[0][0]:=@Cells[0];
    Require(not BuildSortPlan(@Args[0],3,True,Plan),25);
   end;
  end;
  Require(Compared>BeforeCompared,30);Require(Optimized>BeforeOptimized,31);
 except on E:Exception do begin Result:=StrToIntDef(E.Message,999);
  GeLog('ScriptArraySort self-test failed '+E.Message);end;end;
 TestMode:=-1;
end;
