program music_interop_test;
{$mode objfpc}{$H+}
uses music_interop_logic;
var slot: TMiFilterSlot; a, b, ctxA, ctxB: Pointer; fails: LongInt = 0;
procedure Check(ok: Boolean; const what: string);
begin if not ok then begin Inc(fails); WriteLn('FAIL ', what); end; end;
begin
  FillChar(slot, SizeOf(slot), 0);
  a := Pointer(PtrUInt($1000)); b := Pointer(PtrUInt($2000));
  ctxA := Pointer(PtrUInt($11)); ctxB := Pointer(PtrUInt($22));
  Check(MiSetFilter(slot, '', a, ctxA) = 1, 'empty owner rejected');
  Check(slot.Filter = nil, 'rejected owner leaves no filter');
  Check(MiSetFilter(slot, 'MusicModAlpha', a, ctxA) = 0, 'first filter registered');
  Check((slot.Filter = a) and (slot.Context = ctxA), 'filter and context stored');
  Check(MiSetFilter(slot, 'MusicModAlpha', a, ctxA) = 0, 'idempotent registration');
  Check(MiSetFilter(slot, 'MusicModAlpha', b, ctxB) = 0, 'owner replaces its own filter');
  Check((slot.Filter = b) and (slot.Context = ctxB), 'replacement stored');
  Check(MiSetFilter(slot, 'MusicModBeta', a, ctxA) = 2, 'second owner refused');
  Check((slot.Filter = b) and (slot.Owner = 'MusicModAlpha'), 'refusal keeps the first owner');
  Check(MiSetFilter(slot, 'MusicModBeta', nil, nil) = 0, 'foreign release is a no-op');
  Check(slot.Filter = b, 'another owner cannot release the filter');
  Check(MiSetFilter(slot, 'MusicModAlpha', nil, nil) = 0, 'owner releases');
  Check((slot.Filter = nil) and (slot.Context = nil) and (slot.Owner = ''), 'slot empty after release');
  Check(MiSetFilter(slot, 'MusicModAlpha', nil, nil) = 0, 'repeated release idempotent');
  Check(MiSetFilter(slot, 'MusicModBeta', a, ctxA) = 0, 'released slot free for another owner');
  WriteLn('music_interop_tests=', fails, ' failures');
  if fails <> 0 then Halt(1);
end.
