program dialog_keys_test;
{$mode objfpc}{$H+}{$R-}{$Q-}
uses Windows, gi_tree, dialog_keys_logic;
var n: TDialogNumber; failures, i: LongInt; rows: TDialogRows;
    objects: array[0..4,0..511] of Byte;
procedure Check(ok: Boolean; const what: string);
begin if not ok then begin WriteLn('FAIL ',what); Inc(failures); end; end;
procedure Number(const text: string; count, expected: LongInt);
var j: LongInt;
begin
  DialogNumberClear(n);
  for j := 1 to Length(text) do DialogNumberPush(n,Ord(text[j])-Ord('0'));
  Check(DialogNumberResult(n,count)=expected,'number '+text);
end;
begin
  failures := 0;
  for i:=0 to 9 do
  begin
    Check(DialogDigit($30+i)=i,'main row'); Check(DialogDigit($60+i)=i,'numpad');
  end;
  Check(DialogDigit(VK_ESCAPE)=-1,'escape is not a digit');
  Check(DialogDigit(High(LongWord))=-1,'invalid key');
  Number('',100,0); Number('0',100,0); Number('1',1,1); Number('9',9,9);
  Number('10',10,10); Number('19',19,19); Number('20',20,20);
  Number('100',100,100); Number('1050',1500,1050); Number('4096',4096,4096);
  Number('00010',10,10); Number('11',10,0); Number('999999999999999999999',1000,0);
  Number('2147483647',High(LongInt),High(LongInt));
  Number('2147483648',High(LongInt),0);
  DialogNumberClear(n); DialogNumberPush(n,1); DialogNumberClear(n);
  Check(DialogNumberResult(n,100)=0,'cancel clears pending number');
  FillChar(objects,SizeOf(objects),0); SetLength(rows,5);
  for i:=0 to 4 do rows[i]:=@objects[i,0];
  GiLocalPos(rows[0])^.Y:=40; GiLocalPos(rows[1])^.Y:=0;
  GiLocalPos(rows[2])^.Y:=20; GiLocalPos(rows[3])^.Y:=20; GiLocalPos(rows[4])^.Y:=80;
  DialogSortRows(rows);
  Check(rows[0]=@objects[1,0],'top answer first');
  Check((rows[1]=@objects[2,0]) and (rows[2]=@objects[3,0]),'stable order at same Y');
  Check(rows[3]=@objects[0,0],'tree order does not override screen order');
  Check(rows[4]=@objects[4,0],'last answer');
  if failures<>0 then Halt(1);
  WriteLn('ALL PASSED (dialog number input, overflow, cancel, visual ordering)');
end.
