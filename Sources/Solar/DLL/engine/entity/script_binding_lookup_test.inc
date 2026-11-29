function ScriptBindingLookup_SelfTest:LongInt;
type TBinding=packed record Vmt,Script:Pointer;end;
 TList=packed record Vmt,Data:Pointer;Count,Capacity:Integer;end;
var Ship:array[0..$58F]of Byte;List:TList;
 Bindings:array[0..3]of TBinding;Items:array[0..3]of Pointer;
 M,I,CaseNo,BeforeCompared,BeforeOptimized:Integer;Owner,Expected:Pointer;
 procedure Require(B:Boolean;Code:Integer);
 begin if not B then raise Exception.Create(IntToStr(Code));end;
begin
 Result:=0;if Original=nil then Exit(1);
 FillChar(Ship,SizeOf(Ship),0);FillChar(List,SizeOf(List),0);
 PPointer(@Ship[PlayerBindings])^:=@List;List.Data:=@Items;List.Capacity:=4;
 for I:=0 to 3 do begin Bindings[I].Script:=Pointer(100+I);Items[I]:=@Bindings[I];end;
 Bindings[2].Script:=Bindings[0].Script;Bindings[3].Script:=nil;
 BeforeCompared:=Compared;BeforeOptimized:=Optimized;
 try
  for M:=0 to 2 do for CaseNo:=0 to 6 do begin
   TestMode:=M;PPointer(@Ship[0])^:=PPointer(ClassCell)^;List.Count:=4;
   Owner:=Bindings[0].Script;Expected:=@Bindings[0];
   case CaseNo of
    1:begin Owner:=Bindings[1].Script;Expected:=@Bindings[1];end;
    2:begin Owner:=nil;Expected:=@Bindings[3];end;
    3:begin Owner:=Pointer(10000);Expected:=nil;end;
    4:begin List.Count:=0;Expected:=nil;end;
    5:begin Items[0]:=@Bindings[2];Expected:=@Bindings[2];end;
    6:begin
      PPointer(@Ship[0])^:=Pointer(GeSym('ScriptRuntime.TVarECVMT'));
      PPointer(@Ship[ShipBinding])^:=@Bindings[1];Expected:=@Bindings[1];
    end;
   end;
   Require(TLookup(Pointer(GeSym('ScriptOpt.ShipBinding')))(@Ship[0],Owner)=Expected,10+CaseNo);
   Items[0]:=@Bindings[0];Require(not Disabled,20);
  end;
  Require(Compared>BeforeCompared,30);Require(Optimized>BeforeOptimized,31);
 except on E:Exception do begin Result:=StrToIntDef(E.Message,999);
  GeLog('ScriptBindingLookup self-test failed '+E.Message);end;end;
 TestMode:=-1;
end;
