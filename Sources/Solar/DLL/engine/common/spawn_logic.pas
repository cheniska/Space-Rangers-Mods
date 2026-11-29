unit spawn_logic;
{ ============================================================================
  spawn_logic -- the PURE rules of the ship queues of the faction entities (no game, host-testable): the queue of ships freshly
  born on a planet of a faction (faction_spawn, drained by CustomFactionSpawnPop) and of the systems where the player killed a
  faction ship (faction_kill). The tag table those entities read is common\faction_registry.
  ============================================================================ }

{$mode objfpc}{$H+}

interface

const
  SPAWN_QUEUE_MAX = 4096;   { one populate turn of a big galaxy births ~1700 ships }

type
  TShipQueue = record
    head, count: LongInt;
    items: array[0..SPAWN_QUEUE_MAX - 1] of PtrUInt;
  end;

procedure QueueClear(var q: TShipQueue);
{ False when full (the ship is not queued) }
function QueuePush(var q: TShipQueue; item: PtrUInt): Boolean;
{ the oldest queued ship, 0 when empty }
function QueuePop(var q: TShipQueue): PtrUInt;

implementation

procedure QueueClear(var q: TShipQueue);
begin
  q.head := 0;
  q.count := 0;
end;

function QueuePush(var q: TShipQueue; item: PtrUInt): Boolean;
begin
  Result := False;
  if (item = 0) or (q.count >= SPAWN_QUEUE_MAX) then Exit;
  q.items[(q.head + q.count) mod SPAWN_QUEUE_MAX] := item;
  Inc(q.count);
  Result := True;
end;

function QueuePop(var q: TShipQueue): PtrUInt;
begin
  Result := 0;
  if q.count <= 0 then Exit;
  Result := q.items[q.head];
  q.head := (q.head + 1) mod SPAWN_QUEUE_MAX;
  Dec(q.count);
end;

end.
