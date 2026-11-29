unit profile_logic;
{$mode objfpc}{$H+}
interface
const
  PROFILE_DEPTH = 256;
type
  TProfileFrame = record
    Stack: PtrUInt;
    Started, Children: Int64;
    Stat, Kind: LongInt;
    Obj, Arg2, Arg3: Pointer;
  end;
  TProfileStack = record
    Depth: LongInt;
    Frames: array[0..PROFILE_DEPTH-1] of TProfileFrame;
  end;
function OwnTicks(Elapsed, Children: Int64): Int64;
function StaleFrame(const S: TProfileStack; Stack: PtrUInt): Boolean;
function PushFrame(var S: TProfileStack; Stack: PtrUInt; Now: Int64; Stat, Kind: LongInt;
  Obj, Arg2, Arg3: Pointer): Boolean;
function PopFrame(var S: TProfileStack; Now: Int64; out F: TProfileFrame;
  out Elapsed, Own: Int64): Boolean;
implementation
function OwnTicks(Elapsed, Children: Int64): Int64;
begin
  Result:=Elapsed-Children;
  if Result<0 then Result:=0;
end;
function StaleFrame(const S: TProfileStack; Stack: PtrUInt): Boolean;
begin Result:=(S.Depth>0) and (S.Frames[S.Depth-1].Stack<=Stack);end;
function PushFrame(var S: TProfileStack; Stack: PtrUInt; Now: Int64; Stat, Kind: LongInt;
  Obj, Arg2, Arg3: Pointer): Boolean;
begin
  Result:=S.Depth<PROFILE_DEPTH;if not Result then Exit;
  S.Frames[S.Depth].Stack:=Stack;
  S.Frames[S.Depth].Started:=Now;S.Frames[S.Depth].Children:=0;
  S.Frames[S.Depth].Stat:=Stat;S.Frames[S.Depth].Kind:=Kind;
  S.Frames[S.Depth].Obj:=Obj;S.Frames[S.Depth].Arg2:=Arg2;S.Frames[S.Depth].Arg3:=Arg3;
  Inc(S.Depth);
end;
function PopFrame(var S: TProfileStack; Now: Int64; out F: TProfileFrame;
  out Elapsed, Own: Int64): Boolean;
begin
  Result:=S.Depth>0;if not Result then Exit;
  Dec(S.Depth);F:=S.Frames[S.Depth];Elapsed:=Now-F.Started;
  if Elapsed<0 then Elapsed:=0;
  Own:=OwnTicks(Elapsed,F.Children);
  if S.Depth>0 then Inc(S.Frames[S.Depth-1].Children,Elapsed);
end;
end.
