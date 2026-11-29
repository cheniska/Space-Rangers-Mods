unit nd_star;
{ ============================================================================
  nd_star -- port of the engine function from the legacy NextDayEngine (source star_nextday_part1.inc).
  TStar.NextDay
  ============================================================================ }
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

uses Windows, Math, nd_syms, nd_core, nd_planet, nd_star_digest;

procedure TStar_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
procedure TStar_NextDay_Full(Star: TStar; dl: Byte);
procedure TStar_NextDay_Full_Opt(Star: TStar; dl: Byte);
{$IFDEF GE_TESTHOOKS}
function Star_TestCombatCleanup: LongInt;
{$ENDIF}

implementation

procedure ClearCombatEvents(events: TEngineList);
var i: LongInt; entry: Pointer;
begin
  if events = nil then Exit;
  for i := 0 to events.Count - 1 do
  begin
    entry := events[i];
    events[i] := nil;
    if entry <> nil then FreeEC(entry);
  end;
  events.Clear;
end;

{ The native destructor frees every non-nil payload still in this list.
  Once inserted, a payload is owned by the star's items or ships list. }
procedure DetachPublishedMovingDrops(drops: TEngineList);
var i: LongInt; entry: PMovingDropItem;
begin
  if drops = nil then Exit;
  for i := 0 to drops.Count - 1 do
  begin
    entry := PMovingDropItem(drops[i]);
    if (entry <> nil) and (entry^.InsertedIntoStar <> 0) then entry^.Payload := nil;
  end;
end;

{$I nd_star_body.inc}
{$DEFINE STAR_OPT}
{$I nd_star_body.inc}
{$UNDEF STAR_OPT}


procedure TStar_NextDay_Body(SelfPtr: Pointer; Arg: LongInt);
begin
  try
    if gStarUseOptimized then
      TStar_NextDay_Full_Opt(TStar(SelfPtr), Arg)
    else
      TStar_NextDay_Full(TStar(SelfPtr), Arg);
  except
    try
      DetachPublishedMovingDrops(TStar(SelfPtr).MovingDropItems);
    finally
      ClearCombatEvents(TStar(SelfPtr).CombatEvents);
    end;
    raise;
  end;
end;

{$IFDEF GE_TESTHOOKS}
var TestFreeCount: LongInt;

procedure TestFreeEvent(entry: Pointer); register;
begin
  Inc(TestFreeCount);
end;

function TestClearEvents(list: Pointer): LongInt; register;
begin
  PLongInt(PtrUInt(list) + 8)^ := 0; { TList.Count }
  Result := 0;
end;

function Star_TestCombatCleanup: LongInt;
var list: record
      Vmt, Items: Pointer;
      Count, Capacity: LongInt;
    end;
    vmt, entries: array[0..2] of Pointer;
    queued, placed: TMovingDropItem;
    saved: PtrUInt;
begin
  FillChar(vmt, SizeOf(vmt), 0);
  vmt[2] := @TestClearEvents;
  list.Vmt := @vmt[0]; list.Items := @entries[0];
  list.Count := Length(entries); list.Capacity := list.Count;
  entries[0] := @entries[0]; entries[1] := nil; entries[2] := @entries[2];
  saved := F_FreeEC;
  F_FreeEC := PtrUInt(@TestFreeEvent);
  TestFreeCount := 0;
  try
    ClearCombatEvents(TEngineList(@list));
    if (TestFreeCount <> 2) or (list.Count <> 0) then Exit(1);
    if (entries[0] <> nil) or (entries[2] <> nil) then Exit(2);
    ClearCombatEvents(TEngineList(@list));
    if TestFreeCount <> 2 then Exit(3);

    list.Count := Length(entries);
    queued.Payload := @queued; queued.InsertedIntoStar := 0;
    placed.Payload := @placed; placed.InsertedIntoStar := 1;
    entries[0] := @queued; entries[1] := @placed; entries[2] := nil;
    DetachPublishedMovingDrops(TEngineList(@list));
    if (queued.Payload <> @queued) or (placed.Payload <> nil) or
       (list.Count <> Length(entries)) then Exit(4);
    Result := 0;
  finally
    F_FreeEC := saved;
  end;
end;
{$ENDIF}

end.
