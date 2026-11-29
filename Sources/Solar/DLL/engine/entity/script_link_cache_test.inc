function ScriptLinkCache_SelfTest:LongInt;
type
 THeader=packed record Vmt:Pointer;Count:Integer;Data,Names:Pointer;end;
 TCell=packed record Vmt,Name:Pointer;Padding:array[0..47]of Byte;end;
 TVariable=packed record Vmt:Pointer;Kind:Byte;Padding:array[0..2]of Byte;
  Name,Unused,Value:Pointer;end;
 TExpression=packed record Vmt:Pointer;Count:Integer;Data:Pointer;Padding:array[0..11]of Byte;end;
 TUnit=packed record Vmt,Prev,Next:Pointer;Opcode:LongWord;Expression:Pointer;Padding:array[0..23]of Byte;end;
 TCode=packed record Prefix:array[0..15]of Byte;First,Last,Locals:Pointer;Padding:array[0..11]of Byte;end;
var
 Scope,Locals:THeader;Code:TCode;Unit_:TUnit;Expression:TExpression;
 Cells:array[0..127]of TCell;CellPtrs:array[0..127]of Pointer;Order:array[0..127]of Integer;
 Variables:array[0..99]of TVariable;VariablePtrs:array[0..99]of Pointer;
 Names:array[0..127]of WideString;Queries:array[0..99]of WideString;
 Expected:array[0..99]of Pointer;
 I,M,Only_,Query,BeforeCompared,BeforeHits:Integer;Empty:Word;
 OriginalDisplacement:LongInt;
 procedure Require(B:Boolean;N:Integer);
 begin if not B then raise Exception.Create(IntToStr(N));end;
begin
 Result:=0;if not Ready then Exit(1);Empty:=0;
 if LookupInstallState<>0 then Exit(2);
 OriginalDisplacement:=PLongInt(LookupSite+1)^;
 FillChar(Scope,SizeOf(Scope),0);FillChar(Locals,SizeOf(Locals),0);
 FillChar(Code,SizeOf(Code),0);FillChar(Unit_,SizeOf(Unit_),0);
 FillChar(Expression,SizeOf(Expression),0);FillChar(Variables,SizeOf(Variables),0);
 FillChar(Cells,SizeOf(Cells),0);
 Scope.Count:=128;Scope.Data:=@CellPtrs;Scope.Names:=@Order;
 Expression.Count:=100;Expression.Data:=@VariablePtrs;
 Unit_.Expression:=@Expression;Code.First:=@Unit_;Code.Last:=@Unit_;Code.Locals:=@Locals;
 BeforeCompared:=Compared;BeforeHits:=Hits;
 try
  for I:=0 to 127 do begin
   Names[I]:=WideString(Format('key%.4d',[I]));Cells[I].Name:=Pointer(Names[I]);
   CellPtrs[I]:=@Cells[I];Order[I]:=I;
  end;
  for M:=0 to 2 do for Only_:=0 to 1 do begin
   for I:=0 to 99 do begin
    Query:=I mod 10;Queries[I]:='';Variables[I].Kind:=0;
    case Query of
     0..3:begin Queries[I]:=Names[Query*7];Expected[I]:=@Cells[Query*7];end;
     4:begin Queries[I]:='missing';Expected[I]:=nil;end;
     5:begin Queries[I]:='KEY0007';Expected[I]:=nil;end;
     6:begin Queries[I]:=Names[7]+#0+'tail';Expected[I]:=@Cells[7];end;
     7,8:Expected[I]:=nil;
     9:begin Queries[I]:='key0000';Expected[I]:=Pointer(1234);Variables[I].Kind:=1;end;
    end;
    Variables[I].Name:=Pointer(Queries[I]);if Query=8 then Variables[I].Name:=@Empty;
    Variables[I].Value:=nil;
    if (I mod 2=0)or(Query=9)then Variables[I].Value:=Pointer(1234);
    if (Only_=1)and(Variables[I].Value<>nil)then Expected[I]:=Variables[I].Value
    else if Expected[I]=nil then Expected[I]:=Variables[I].Value;
    VariablePtrs[I]:=@Variables[I];
   end;
   TestMode:=M;TLink(Pointer(GeSym('SP.LinkAll')))(@Code,@Scope,Only_);
   if M=0 then
    Require((LookupInstallState=0) and (PLongInt(LookupSite+1)^=OriginalDisplacement),22)
   else
    Require((LookupInstallState=2) and (PLongInt(LookupSite+1)^<>OriginalDisplacement),23);
   for I:=0 to 99 do Require(Variables[I].Value=Expected[I],10+M);
   Require(Frame=nil,20);Require(not Disabled,21);
  end;
  Require(Compared>BeforeCompared,30);Require(Hits>BeforeHits,31);
 except on E:Exception do begin Result:=StrToIntDef(E.Message,999);
  GeLog('ScriptLinkCache self-test failed '+E.Message);end;end;
 TestMode:=-1;
end;
