program script_copy_targets_test;
{$mode delphi}{$H+}{$pointermath on}
uses SysUtils,Windows,script_copy_targets_logic;
type TNode=packed record Vmt,Prev,Next:Pointer;Opcode:LongWord;Expression,Target,ExceptionVar:Pointer;
  Start,Length:Integer;Context:Pointer;Breakpoint:LongWord;end;
  TCode=packed record Prefix:array[0..15]of Byte;First:Pointer;end;
var Source,Dest,Oracle:array of TNode;S,D,O:TCode;Plan:TCopyTargetPlan;Checks,N,CaseNo,I,J,First:Integer;
  External:Byte;Before:array of TNode;
procedure Check(B:Boolean;const Why:string);
begin Inc(Checks);if not B then raise Exception.Create(Why);end;
procedure OriginalRemap;
var A,B,C,E:Pointer;
begin
  A:=S.First;B:=O.First;
  while A<>nil do begin
    if PPointer(PByte(A)+20)^<>nil then begin
      C:=S.First;E:=O.First;
      while C<>nil do begin
        if PPointer(PByte(A)+20)^=C then PPointer(PByte(B)+20)^:=E;
        C:=PPointer(PByte(C)+8)^;E:=PPointer(PByte(E)+8)^;
      end;
    end;
    A:=PPointer(PByte(A)+8)^;B:=PPointer(PByte(B)+8)^;
  end;
end;
begin
  SetHeapTraceOutput('out/script_copy_targets.heap.log');HaltOnNotReleased:=True;
  RandSeed:=777;
  for CaseNo:=0 to 239 do begin
    N:=CaseNo mod 113;SetLength(Source,N);SetLength(Dest,N);SetLength(Oracle,N);SetLength(Before,N);
    S.First:=nil;D.First:=nil;O.First:=nil;
    if N>0 then begin S.First:=@Source[0];D.First:=@Dest[0];O.First:=@Oracle[0];end;
    for I:=0 to N-1 do begin
      FillChar(Source[I],SizeOf(TNode),0);Source[I].Start:=I*17;Source[I].Opcode:=I mod 9;
      if I+1<N then Source[I].Next:=@Source[I+1];
      J:=Random(N+3);
      if J<N then Source[I].Target:=@Source[J]else if J=N then Source[I].Target:=@External;
      Dest[I]:=Source[I];Oracle[I]:=Source[I];
      if I+1<N then begin Dest[I].Next:=@Dest[I+1];Oracle[I].Next:=@Oracle[I+1];end;
      Before[I]:=Source[I];
    end;
    if BuildCopyTargetPlan(@S,@D,True,Plan)=copy_plan_ready then begin
      OriginalRemap;ApplyCopyTargetPlan(Plan);
      Check(CompareCopyTargetPlan(Plan,First)=0,'optimized plan applied');
      for I:=0 to N-1 do begin
        if (Oracle[I].Target<>nil)and(Oracle[I].Target<>@External)then begin
          J:=(PtrUInt(Oracle[I].Target)-PtrUInt(@Oracle[0]))div SizeOf(TNode);
          Check(Dest[I].Target=@Dest[J],'internal jump identity');
        end else Check(Dest[I].Target=Oracle[I].Target,'nil/external jump retained');
        Check(CompareMem(@Source[I],@Before[I],SizeOf(TNode)),'source unchanged');
        Check((Dest[I].Start=Oracle[I].Start)and(Dest[I].Opcode=Oracle[I].Opcode),'unrelated fields unchanged');
      end;
      if N>0 then begin Dest[0].Target:=Pointer(1);Check(CompareCopyTargetPlan(Plan,First)=1,'mismatch detected');Check(First=0,'mismatch index');end;
    end;
    ClearCopyTargetPlan(Plan);
  end;
  Source:=nil;Dest:=nil;Oracle:=nil;Before:=nil;
  Writeln('PASS script copy targets ',Checks);
end.
