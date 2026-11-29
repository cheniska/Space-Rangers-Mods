unit old_campaigns_jump;
{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface
function OldCampaignsJump_Install: Boolean;
function OldCampaignsJump_Available: Boolean;
function OldCampaignsJump_Enabled: Boolean;
function OldCampaignsJump_Selected: Boolean;
function OldCampaignsJump_SaveChoice(Value: LongInt): Boolean;
function OldCampaignsJump_TestOriginalAbi: Boolean;

implementation
uses Math, gh_types, gh_client, sol_engine, sol_lang, nd_core, old_campaigns_storage, script_fns;

const
  KEY_AVAILABLE = 'OldCampaigns.JumpTrajectory.Available';
  KEY_DEFAULT = 'OldCampaigns.JumpTrajectory.Enable';

var
  gOriginal: Pointer = nil;
  gInstalled: Boolean = False;
  gAbiTestShip, gAbiTestDirection: LongWord;
  gPartyEnabled: Boolean = False;
  gInitialEnabled: LongInt = -1;

function OldCampaignsJump_Selected: Boolean;
begin
  if gInitialEnabled >= 0 then Result := gInitialEnabled <> 0
  else Result := LangGetInt(KEY_DEFAULT, 0) <> 0;
end;

function OldCampaignsJump_Available: Boolean;
begin
  Result := gInstalled and (LangGetInt(KEY_AVAILABLE, 0) <> 0);
end;

function OldCampaignsJump_Enabled: Boolean;
begin
  Result := OldCampaignsJump_Available and
    OldStorage_FineSettingsActive and gPartyEnabled;
end;

function OldCampaignsJump_SaveChoice(Value: LongInt): Boolean;
begin
  Result := OldCampaignsJump_Available and ((Value = 0) or (Value = 1));
  if Result then gInitialEnabled := Value;
end;

function HandleInitialJump(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var mode: LongInt;
begin
  mode := 0;
  if OldStorage_FineSettingsActive and OldCampaignsJump_Selected then mode := 1;
  gInitialEnabled := -1;
  SvSet(argArray[0], mode);
  Result := LongInt(argArray[0]);
end;

function HandleSetJump(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
begin
  gPartyEnabled := OldCampaignsJump_Available and (argCount >= 1) and
    (SvGet(argArray[1]) <> 0);
  SvSet(argArray[0], Ord(gPartyEnabled));
  Result := LongInt(argArray[0]);
end;

function RegisterFns(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'SolOldCampaignsJumpInitialMode', @HandleInitialJump);
  RegisterScriptFn(registry, 'SolOldCampaignsJumpSetMode', @HandleSetJump);
  Result := 2;
end;

{ Cdecl wrapper: let FPC locate Ship and Direction, then use the game's
  EAX=self, stack=Single convention. The original cleans its stack argument. }
procedure CallOriginal(Ship: Pointer; Direction: Single); cdecl; assembler;
asm
  push ebx
  sub esp, 4
  fld dword ptr Direction
  fstp dword ptr [esp]
  mov eax, Ship
  mov ebx, gOriginal
  call ebx
  pop ebx
end;

procedure CaptureOriginalAbi; assembler; nostackframe;
asm
  mov dword ptr [gAbiTestShip], eax
  mov edx, dword ptr [esp+4]
  mov dword ptr [gAbiTestDirection], edx
  ret 4
end;

function OldCampaignsJump_TestOriginalAbi: Boolean;
var saved: Pointer;
begin
  saved := gOriginal;
  try
    gOriginal := @CaptureOriginalAbi;
    gAbiTestShip := 0;
    gAbiTestDirection := 0;
    CallOriginal(Pointer(PtrUInt($12345678)), 1.0);
    Result := (gAbiTestShip = $12345678) and (gAbiTestDirection = $3F800000);
  finally
    gOriginal := saved;
  end;
end;

procedure AppendCore(Ship: Pointer; Direction: Single); cdecl;
var
  S: TShip;
  P: TSPath;
  OldTail, Node: PSPathNode;
  X, Y, DX, DY, Len, Minimum, Maximum, Speed, Ratio: Double;
  N, I, Strength, Distance: LongInt;
begin
  S := TShip(Ship);
  P := nil;
  OldTail := nil;
  if (S <> nil) and (S.MovementPath <> nil) then begin
    P := TSPath(S.MovementPath);
    OldTail := P.ActiveTail;
  end;
  CallOriginal(Ship, Direction);
  { Only outbound animation. The incoming path has a separate spawn position. }
  if (Direction <= 0) or (P = nil) or (S.CurrentStar = nil) then Exit;
  if not OldCampaignsJump_Enabled then Exit;
  Strength := EnsureRange(LangGetInt('OldCampaigns.JumpTrajectory.StrengthPercent', 100), 0, 100);
  Distance := EnsureRange(LangGetInt('OldCampaigns.JumpTrajectory.Distance', 5000), 500, 20000);
  if Strength = 0 then Exit;
  if OldTail = nil then begin
    X := S.PositionX; Y := S.PositionY;
    Node := P.ActiveHead;
  end else begin
    X := OldTail^.PositionX; Y := OldTail^.PositionY;
    Node := OldTail^.Next;
  end;
  if Node = nil then Exit;
  DX := Node^.PositionX - X;
  DY := Node^.PositionY - Y;
  Len := Hypot(DX, DY);
  if Len < 1.0e-6 then Exit;
  DX := DX / Len; DY := DY / Len;
  N := 0;
  while (Node <> nil) and (N < 400) do begin Inc(N); Node := Node^.Next; end;
  if (N = 0) or (N >= 400) then Exit;
  { Preserve HD's per-step scale: 200 steps in the player's system, 50 elsewhere.
    The original SR1 NPC path uses MovementSpeedPerTurn rather than MovementSpeed. }
  Minimum := S.MovementSpeed * 200 * S.CurrentStar.MovementStepScale;
  Maximum := Distance / N;
  if (Minimum < 0) or (Minimum >= Maximum) then Exit;
  if OldTail = nil then Node := P.ActiveHead else Node := OldTail^.Next;
  Ratio := Strength / 100;
  for I := 1 to N do begin
    { KR1 increments speed on every node; Strength=100 reproduces that ramp.
      The unchanged HD node count keeps film timing and turn boundaries intact. }
    Speed := Minimum + (Maximum - Minimum) * (I / N);
    Speed := Len * (1 - Ratio) + Speed * Ratio;
    X := X + DX * Speed;
    Y := Y + DY * Speed;
    Node^.PositionX := X;
    Node^.PositionY := Y;
    Node := Node^.Next;
  end;
end;

procedure HkAppend; assembler; nostackframe;
asm
  push dword ptr [esp+4]
  push eax
  call AppendCore
  add esp, 8
  ret 4
end;

function OldCampaignsJump_Install: Boolean;
begin
  if gInstalled then Exit(True);
  ScriptFns_AddRegistrar(@RegisterFns);
  Result := GeSymsOk(['F_nd_AppendHyperspaceTransitionPath']);
  if not Result then Exit;
  Result := SolHookEntryAuto(Api, 'OldCampaigns.JumpTrajectory', GE_OWNER,
    GeSym('F_nd_AppendHyperspaceTransitionPath'), '', @HkAppend, @gOriginal) = GH_OK;
  gInstalled := Result;
end;
end.
