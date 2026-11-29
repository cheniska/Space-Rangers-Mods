program script_array_bulk_test;
{$mode delphi}{$H+}
uses SysUtils,script_array_bulk_logic;
var Original,Fast:TBlankNameOrder;N,I,J,At,Checks:Integer;
begin
  SetHeapTraceOutput('out/script_array_bulk.heap.log');HaltOnNotReleased:=True;
  for N:=0 to 1024 do begin
    SetLength(Original,N);
    for I:=0 to N-1 do begin
      if I=0 then At:=0 else At:=(I-1)div 2;
      for J:=I downto At+1 do Original[J]:=Original[J-1];Original[At]:=I;
    end;
    Fast:=BlankNameOrder(N);
    for I:=0 to N-1 do begin Inc(Checks);
      if Fast[I]<>Original[I]then raise Exception.Create('NameOrder '+IntToStr(N));end;
  end;
  Original:=nil;Fast:=nil;Writeln('PASS blank-name native insertion order ',Checks);
end.
