program spawn_test;
{ Host test of the pure ship queues (spawn_logic): the queue of freshly born / killed-in-system ships.
  (The tag table is tested by registry_test.) Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, spawn_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

var
  q: TShipQueue;
  i: LongInt;
begin
  QueueClear(q);
  Check(QueuePop(q) = 0, 'an empty queue pops 0');
  Check(QueuePush(q, 10) and QueuePush(q, 20) and QueuePush(q, 30), 'three pushes');
  Check(not QueuePush(q, 0), 'a nil ship is not queued');
  Check((QueuePop(q) = 10) and (QueuePop(q) = 20), 'FIFO order');
  Check(QueuePush(q, 40), 'push after a pop');
  Check((QueuePop(q) = 30) and (QueuePop(q) = 40) and (QueuePop(q) = 0), 'wrap-around keeps the order, then empty');
  for i := 1 to SPAWN_QUEUE_MAX do Check(QueuePush(q, PtrUInt(i)), 'fill ' + IntToStr(i));
  Check(not QueuePush(q, 9999), 'a full queue refuses');
  Check(QueuePop(q) = 1, 'the oldest comes first after overflow');
  Check(QueuePush(q, 9999), 'room again after a pop');
  for i := 2 to SPAWN_QUEUE_MAX do Check(QueuePop(q) = PtrUInt(i), 'drain ' + IntToStr(i));
  Check((QueuePop(q) = 9999) and (QueuePop(q) = 0), 'the wrapped item last, then empty');
  QueuePush(q, 5);
  QueueClear(q);
  Check(QueuePop(q) = 0, 'clear empties the queue');

  if fails = 0 then WriteLn('spawn_test: ALL PASSED') else WriteLn('spawn_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
