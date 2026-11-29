unit script_sort_logic;
{$mode delphi}{$H+}{$pointermath on}{$Q-}{$R-}{$B-}
interface
type
  TSortPlan=record
    Data:array of Pointer;
    Expected:array of Pointer;
    Order:array of Integer;
    Count:Integer;
  end;
function BuildSortPlan(Args:PPointer;High:Integer;Force:Boolean;out Plan:TSortPlan):Boolean;
procedure ApplySortPlan(var Plan:TSortPlan);
function CompareSortPlan(const Plan:TSortPlan):Integer;
implementation
const CellKind=8;CellInt=12;CellDword=16;CellArray=48;
  ArrayCount=4;ArrayData=8;MaxCells=4000000;
function Ptr(P:Pointer;Offset:Integer):Pointer;inline;
begin Result:=PPointer(PByte(P)+Offset)^;end;
function BuildSortPlan(Args:PPointer;High:Integer;Force:Boolean;out Plan:TSortPlan):Boolean;
var N,A,I,Width,Left,Middle,Right,L,R,OutIndex:Integer;
  Headers:array of Pointer;Keys,Order,Scratch:array of Integer;Cell:Pointer;
begin
  Plan.Data:=nil;Plan.Expected:=nil;Plan.Order:=nil;Plan.Count:=0;Result:=False;
  if (Args=nil)or(High<1)or(High>1024)then Exit;
  SetLength(Headers,High);
  for A:=0 to High-1 do begin
    Cell:=Args[A+1];if (Cell=nil)or(PByte(PByte(Cell)+CellKind)^<>9)then Exit;
    Headers[A]:=Ptr(Cell,CellArray);if Headers[A]=nil then Exit;
  end;
  N:=PInteger(PByte(Headers[0])+ArrayCount)^;
  if (N<2)or(N>MaxCells div High)then Exit;
  if not Force and(N<32)then Exit;
  SetLength(Plan.Data,High);
  for A:=0 to High-1 do begin
    if PInteger(PByte(Headers[A])+ArrayCount)^<>N then Exit;
    Plan.Data[A]:=Ptr(Headers[A],ArrayData);if Plan.Data[A]=nil then Exit;
    for I:=0 to A-1 do
      if (Headers[A]=Headers[I])or(Plan.Data[A]=Plan.Data[I])then Exit;
  end;
  SetLength(Keys,N);SetLength(Order,N);SetLength(Scratch,N);
  for I:=0 to N-1 do begin
    Cell:=PPointer(PByte(Plan.Data[0])+I*4)^;if Cell=nil then Exit;
    case PByte(PByte(Cell)+CellKind)^of
      0:Keys[I]:=0;
      1:Keys[I]:=PInteger(PByte(Cell)+CellInt)^;
      2:Keys[I]:=PInteger(PByte(Cell)+CellDword)^;
      else Exit; { References, floats and strings retain native conversions/errors. }
    end;
    Order[I]:=I;
  end;
  Width:=1;
  while Width<N do begin
    Left:=0;
    while Left<N do begin
      Middle:=Left+Width;if Middle>N then Middle:=N;
      Right:=Middle+Width;if Right>N then Right:=N;
      L:=Left;R:=Middle;OutIndex:=Left;
      while OutIndex<Right do begin
        if (L<Middle)and((R>=Right)or(Keys[Order[L]]<=Keys[Order[R]]))then begin
          Scratch[OutIndex]:=Order[L];Inc(L);
        end else begin Scratch[OutIndex]:=Order[R];Inc(R);end;
        Inc(OutIndex);
      end;
      Left:=Right;
    end;
    for I:=0 to N-1 do Order[I]:=Scratch[I];
    Width:=Width*2;
  end;
  Keys:=nil;Scratch:=nil;
  if Force then begin
    SetLength(Plan.Expected,N*High);
    for A:=0 to High-1 do for I:=0 to N-1 do
      Plan.Expected[A*N+I]:=PPointer(PByte(Plan.Data[A])+Order[I]*4)^;
  end else Plan.Order:=Order;
  Plan.Count:=N;Result:=True;
end;
procedure ApplySortPlan(var Plan:TSortPlan);
var A, Start, Dest, Source:Integer;
    Saved:array[0..1023]of Pointer;
begin
  for Start:=0 to Plan.Count-1 do begin
    if Plan.Order[Start]=Start then Continue;
    for A:=0 to High(Plan.Data)do Saved[A]:=PPointer(PByte(Plan.Data[A])+Start*4)^;
    Dest:=Start;
    repeat
      Source:=Plan.Order[Dest];
      Plan.Order[Dest]:=Dest;
      if Source=Start then Break;
      for A:=0 to High(Plan.Data)do
        PPointer(PByte(Plan.Data[A])+Dest*4)^:=PPointer(PByte(Plan.Data[A])+Source*4)^;
      Dest:=Source;
    until False;
    for A:=0 to High(Plan.Data)do PPointer(PByte(Plan.Data[A])+Dest*4)^:=Saved[A];
  end;
end;
function CompareSortPlan(const Plan:TSortPlan):Integer;
var A,I:Integer;
begin
  Result:=0;
  for A:=0 to High(Plan.Data)do for I:=0 to Plan.Count-1 do
    if PPointer(PByte(Plan.Data[A])+I*4)^<>Plan.Expected[A*Plan.Count+I]then Inc(Result);
end;
end.
