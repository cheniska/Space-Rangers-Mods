unit script_copy_targets_logic;
{$mode delphi}{$H+}{$pointermath on}{$R-}{$Q-}
{ SolEngine branch only. Native CopyFromFast still copies expressions/locals;
  this module plans and applies only command Target remapping. }
interface
const SCT_CODE_FIRST=$10;SCT_UNIT_NEXT=$08;SCT_UNIT_TARGET=$14;
type TCopyTargetPlan=record
  Nodes,Targets:array of Pointer;
  TargetCount:Integer;
end;
  TCopyPlanResult=(copy_plan_skip,copy_plan_ready,copy_plan_invalid);
function BuildCopyTargetPlan(Source,Dest:Pointer;Force:Boolean;var Plan:TCopyTargetPlan):TCopyPlanResult;
procedure ApplyCopyTargetPlan(const Plan:TCopyTargetPlan);
function CompareCopyTargetPlan(const Plan:TCopyTargetPlan;out FirstMismatch:Integer):Integer;
procedure ClearCopyTargetPlan(var Plan:TCopyTargetPlan);
implementation
function Field(P:Pointer;Offset:Integer):Pointer;inline;
begin Result:=PPointer(PByte(P)+Offset)^;end;
procedure ClearCopyTargetPlan(var Plan:TCopyTargetPlan);
begin Plan.Nodes:=nil;Plan.Targets:=nil;Plan.TargetCount:=0;end;
function BuildCopyTargetPlan(Source,Dest:Pointer;Force:Boolean;var Plan:TCopyTargetPlan):TCopyPlanResult;
const MaxUnits=1000000;MinWork=4096;
var S,D,T:Pointer;N,J,I,Capacity,Slot,Index:Integer;Keys:array of Pointer;Slots:array of Integer;
  function Hash(P:Pointer):Integer;inline;
  var H:PtrUInt;
  begin H:=(PtrUInt(P)shr 4)xor(PtrUInt(P)shr 11);Result:=(H*$9E3779B1)and(Capacity-1);end;
begin
  ClearCopyTargetPlan(Plan);Result:=copy_plan_invalid;
  if(Source=nil)or(Dest=nil)then Exit;
  S:=Field(Source,SCT_CODE_FIRST);D:=Field(Dest,SCT_CODE_FIRST);N:=0;J:=0;
  while(S<>nil)and(D<>nil)do begin
    Inc(N);if N>MaxUnits then Exit;
    if Field(S,SCT_UNIT_TARGET)<>nil then Inc(J);
    S:=Field(S,SCT_UNIT_NEXT);D:=Field(D,SCT_UNIT_NEXT);
  end;
  if(S<>nil)or(D<>nil)then Exit;
  Result:=copy_plan_skip;
  if(J=0)or((not Force)and(QWord(N)*QWord(J)<MinWork))then Exit;
  SetLength(Plan.Nodes,N);SetLength(Plan.Targets,N);SetLength(Keys,N);
  Capacity:=16;while Capacity<N*2 do Capacity:=Capacity*2;
  SetLength(Slots,Capacity);
  S:=Field(Source,SCT_CODE_FIRST);D:=Field(Dest,SCT_CODE_FIRST);
  for I:=0 to N-1 do begin
    Keys[I]:=S;Plan.Nodes[I]:=D;Plan.Targets[I]:=Field(S,SCT_UNIT_TARGET);
    Slot:=Hash(S);
    while Slots[Slot]<>0 do begin
      if Keys[Slots[Slot]-1]=S then begin ClearCopyTargetPlan(Plan);Exit(copy_plan_invalid);end;
      Slot:=(Slot+1)and(Capacity-1);
    end;
    Slots[Slot]:=I+1;S:=Field(S,SCT_UNIT_NEXT);D:=Field(D,SCT_UNIT_NEXT);
  end;
  for I:=0 to N-1 do begin
    T:=Plan.Targets[I];if T=nil then Continue;
    Slot:=Hash(T);
    while Slots[Slot]<>0 do begin
      Index:=Slots[Slot]-1;
      if Keys[Index]=T then begin Plan.Targets[I]:=Plan.Nodes[Index];Break;end;
      Slot:=(Slot+1)and(Capacity-1);
    end;
    { An external Target is deliberately retained, as in the native loop. }
  end;
  Plan.TargetCount:=J;Result:=copy_plan_ready;
end;
procedure ApplyCopyTargetPlan(const Plan:TCopyTargetPlan);
var I:Integer;
begin
  for I:=0 to High(Plan.Nodes)do
    if Field(Plan.Nodes[I],SCT_UNIT_TARGET)<>Plan.Targets[I]then
      PPointer(PByte(Plan.Nodes[I])+SCT_UNIT_TARGET)^:=Plan.Targets[I];
end;
function CompareCopyTargetPlan(const Plan:TCopyTargetPlan;out FirstMismatch:Integer):Integer;
var I:Integer;
begin
  Result:=0;FirstMismatch:=-1;
  for I:=0 to High(Plan.Nodes)do if Field(Plan.Nodes[I],SCT_UNIT_TARGET)<>Plan.Targets[I]then begin
    if FirstMismatch<0 then FirstMismatch:=I;Inc(Result);
  end;
end;
end.
