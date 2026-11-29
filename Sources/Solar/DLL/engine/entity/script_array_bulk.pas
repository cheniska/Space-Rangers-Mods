unit script_array_bulk;
{$mode delphi}{$H+}{$pointermath on}
{$INLINE ON}
interface
uses script_opt_scope;
function ScriptArrayBulk_State:TOptState;
function ScriptArrayBulk_Install:Boolean;
{$IFDEF GE_TESTHOOKS}
function ScriptArrayBulk_SelfTest:LongInt;
{$ENDIF}
implementation
uses Windows,SysUtils,gh_types,gh_client,sol_engine,sol_lang,script_opt_events,script_array_bulk_logic;
const ArrayCount=4;ArrayData=8;ArrayNames=12;CellVmt=0;CellName=4;CellKind=8;
type TGrow=procedure(Values:Pointer;Dimensions:PInteger;Last,Index:Integer);register;
  TNewCell=function(Vmt:Pointer;Allocate,Kind:Byte):Pointer;register;
  TFree=procedure(Cell:Pointer);register;
var Original,NewCellFn,Vmt,FreeCell:Pointer;
  CachedRoot:Pointer;Valid,Disabled:Boolean;CachedMode:Integer;
  Compared,Different,Optimized,Skipped:LongInt;
{$IFDEF GE_TESTHOOKS}
  TestMode:Integer=-1;
{$ENDIF}
function GetModuleHandleExW(Flags:DWORD;Name:PWideChar;var Module:HMODULE):BOOL;stdcall;
 external 'kernel32' name 'GetModuleHandleExW';
function Field(P:Pointer;Offset:Integer):Pointer;inline;
begin Result:=PPointer(PByte(P)+Offset)^;end;
procedure Reloaded(A,B:PtrUInt);cdecl;
begin Valid:=False;end;
function Mode:Integer;
var Root:Pointer;
begin
{$IFDEF GE_TESTHOOKS}
 if TestMode>=0 then Exit(TestMode);
{$ENDIF}
 Root:=LangRoot;
 if not Valid or(Root<>CachedRoot)then begin CachedRoot:=Root;
  CachedMode:=LangGetInt('DLLSettings.ScriptOptimizations.ArrayCreate',0);Valid:=True;end;
 Result:=CachedMode;
end;
function CreateBulk(Values:Pointer;N:Integer):Boolean;
var Data,Order:Pointer;I,Created:Integer;Heap:THandle;
begin
 Result:=False;Data:=nil;Order:=nil;Created:=0;Heap:=GetProcessHeap;
 try
  Data:=HeapAlloc(Heap,HEAP_ZERO_MEMORY,N*4);if Data=nil then Exit;
  Order:=HeapAlloc(Heap,0,N*4);if Order=nil then Exit;
  FillBlankNameOrder(Order,N);
  for I:=0 to N-1 do begin
   PPointer(PByte(Data)+I*4)^:=TNewCell(NewCellFn)(Vmt,1,0);Inc(Created);
  end;
  PPointer(PByte(Values)+ArrayData)^:=Data;PPointer(PByte(Values)+ArrayNames)^:=Order;
  PInteger(PByte(Values)+ArrayCount)^:=N;Data:=nil;Order:=nil;Result:=True;
 finally
  if Data<>nil then begin
   try
    for I:=0 to Created-1 do
      try
        TFree(FreeCell)(PPointer(PByte(Data)+I*4)^);
      except
        { Keep the original creation error and dispose the remaining cells. }
      end;
   finally
    HeapFree(Heap,0,Data);
    if Order<>nil then HeapFree(Heap,0,Order);
    Order:=nil;
   end;
  end;
  if Order<>nil then HeapFree(Heap,0,Order);
 end;
end;
function Matches(Values:Pointer;N:Integer;const Names:TBlankNameOrder):Boolean;
var I:Integer;Cell:Pointer;
begin
 Result:=False;
 if PInteger(PByte(Values)+ArrayCount)^<>N then Exit;
 if(Field(Values,ArrayData)=nil)or(Field(Values,ArrayNames)=nil)then Exit;
 for I:=0 to N-1 do begin
  if PInteger(PByte(Field(Values,ArrayNames))+I*4)^<>Names[I]then Exit;
  Cell:=PPointer(PByte(Field(Values,ArrayData))+I*4)^;
  if(Cell=nil)or(Field(Cell,CellVmt)<>Vmt)or(Field(Cell,CellName)<>nil)or(PByte(PByte(Cell)+CellKind)^<>0)then Exit;
 end;
 Result:=True;
end;
procedure GrowHook(Values:Pointer;Dimensions:PInteger;Last,Index:Integer);register;
var M,N:Integer;Eligible,Done:Boolean;Names:TBlankNameOrder;Error:DWORD;
begin
 Error:=GetLastError;Eligible:=False;Done:=False;M:=0;N:=0;
 try
  if not Disabled then begin
   M:=Mode;
   if(M in[1,2])and(Values<>nil)and(Dimensions<>nil)and(Index>=0)and(Index=Last)then begin
    N:=Dimensions[Index];
    Eligible:=(N>=32)and(N<=4000000)and(PInteger(PByte(Values)+ArrayCount)^=0)and
      (Field(Values,ArrayData)=nil)and(Field(Values,ArrayNames)=nil);
    if Eligible then begin
     if M=1 then Done:=CreateBulk(Values,N)
     else Names:=BlankNameOrder(N);
    end;
   end;
  end;
 except
  Disabled:=True;Eligible:=False;OptRecord(optCreate,optError);
  GeLog('ScriptOptimizations ArrayCreate allocation failed; original path');
 end;
 SetLastError(Error);
 if Done then begin InterlockedIncrement(Optimized);OptRecord(optCreate,optOptimized);Exit;end;
 if(M in[1,2])and((not Eligible)or(M=1))then begin
  InterlockedIncrement(Skipped);OptRecord(optCreate,optSkipped);
 end;
 TGrow(Original)(Values,Dimensions,Last,Index);
 if Eligible and(M=2)then begin
  Error:=GetLastError;
  try
   InterlockedIncrement(Compared);OptRecord(optCreate,optCompared);
   if not Matches(Values,N,Names)then begin
    InterlockedIncrement(Different);OptRecord(optCreate,optDifferent);Disabled:=True;
    GeLog('ScriptOptimizations ArrayCreate differs; original retained, disabled');
   end;
  finally SetLastError(Error);end;
 end;
end;
procedure Report(A,B:PtrUInt);cdecl;
begin
 if(Compared+Different+Skipped=0)or((Mode<>2)and not Disabled)then Exit;
 GeLog('ScriptOptimizations ArrayCreate compared='+IntToStr(Compared)+
  ' different='+IntToStr(Different)+' optimized='+IntToStr(Optimized)+' skipped='+IntToStr(Skipped));
end;
function ScriptArrayBulk_Install:Boolean;
var Module:HMODULE;
begin
 if Original<>nil then Exit(True);Result:=False;
 if not GeSymsOk(['ScriptOpt.GrowScriptArray','ScriptRuntime.TVarEC.Create',
  'ScriptRuntime.TVarECVMT','F_TObjectFree'])then Exit;
 NewCellFn:=Pointer(GeSym('ScriptRuntime.TVarEC.Create'));
 Vmt:=Pointer(GeSym('ScriptRuntime.TVarECVMT'));FreeCell:=Pointer(GeSym('F_TObjectFree'));
 if not GetModuleHandleExW(1 or 4,PWideChar(@GrowHook),Module)then Exit;
 Result:=SolHookEntryAuto(Api,'ScriptOpt.ArrayCreate','SolScriptOptimizations',
  GeSym('ScriptOpt.GrowScriptArray'),'',@GrowHook,@Original)=GH_OK;
 if Result then begin ScriptOptOnReload(@Reloaded);ScriptOptOnReport(@Report);end;
end;
function ScriptArrayBulk_State:TOptState;
begin Result.Installed:=(Original<>nil);Result.Disabled:=Disabled;end;
{$IFDEF GE_TESTHOOKS}
{$I script_array_bulk_test.inc}
{$ENDIF}
end.
