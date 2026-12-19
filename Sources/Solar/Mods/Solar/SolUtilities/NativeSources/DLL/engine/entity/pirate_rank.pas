unit pirate_rank;
{ Two vanilla call sites pass a Word to AddRankPoints. The pirate method
  expects a Cardinal. Keep the conversions explicit, including in fallback.
  Service promotion is a separate SolNPC policy. }
{$mode objfpc}{$H+}{$B-}{$R-}{$Q-}
interface
function PirateRankInstall:Boolean;
implementation
uses npc_behavior,SysUtils,gh_types,gh_client,sol_engine,sol_lang,sol_log,log_logic,bugfix;
type
  TCoalitionPoints=procedure(ship:Pointer;n:Word);register;
  TPiratePoints=procedure(ship:Pointer;n:Cardinal);register;
  TPromote=function(ship:Pointer):Byte;register;
  TGetPlayer=function:Pointer;register;
  TRoll=function(lo,hi:LongInt;state:Pointer):LongInt;register;
  TService=procedure(ship:Pointer);register;
const
  shipId=$04; shipKind=$10; shipOwner=$11; scriptShip=$3CC; scriptOrder=$44C;
  destroyQueued=$460; pirateLevel=$508; piratePoints=$50C; pirateType=$514;
  galaxyDay=$4C; coalitionLevel=$500;
var
  origWarrior,origRaider,origService,addPirate,tryPromote:Pointer;
  playerFn,origRoll:Pointer;
  gal:PPointer;
  ready:Boolean;
  channel:PLogChannel;

function Level(s:Pointer):Byte;inline;
begin Result:=PByte(PtrUInt(s)+pirateLevel)^ end;
function Points(s:Pointer):Cardinal;inline;
begin Result:=PCardinal(PtrUInt(s)+piratePoints)^ end;
function Member(s:Pointer):Boolean;inline;
begin Result:=(s<>nil) and (PByte(PtrUInt(s)+shipKind)^=3) and (PByte(PtrUInt(s)+shipOwner)^=7) end;

{ Only the clan branch of InitGenerated. Keep the original PRNG state,
  one draw and the engine's post-draw cap of 3. Never change player fields. }
function SpawnRoll(lo,hi:LongInt;state:Pointer):LongInt;register;
var pl:Pointer; lvl:Byte;
begin
  if LangGetInt('SR2Rebuild.Pirates.SpawnPlayerRank',0)=1 then begin
    pl:=TGetPlayer(playerFn)();
    if (pl<>nil) and (PByte(PtrUInt(pl)+shipOwner)^<=4) then begin
      lvl:=PByte(PtrUInt(pl)+coalitionLevel)^;
      if lvl<=7 then hi:=lvl
    end
  end;
  Result:=TRoll(origRoll)(lo,hi,state)
end;

procedure Award(s:Pointer;n:Word;fallback:Pointer);
begin
  if ready and Member(s) and BugFixOn(bfPirateRankPoints) then TPiratePoints(addPirate)(s,Cardinal(n))
  else TCoalitionPoints(fallback)(s,n)
end;
procedure WarriorAward(s:Pointer;n:Word);register;
begin Award(s,n,origWarrior) end;
procedure RaiderAward(s:Pointer;n:Word);register;
begin Award(s,n,origRaider) end;

procedure Service(s:Pointer);register;
var old:Byte; available:Cardinal; earned:Boolean;
begin
  if not ready or not Member(s) or (Level(s)>=7) or
    (PPointer(PtrUInt(s)+scriptShip)^<>nil) or (PByte(PtrUInt(s)+scriptOrder)^<>0) or
    ((LangGetInt('SR2Rebuild.Pirates.Promotion',0)<>1) and
     ((LangGetInt('SolNPC.Pirates.Enable',0)<>1) or
      (LangGetInt('SolNPC.Pirates.Promotion',0)<>1))) then begin
    TService(origService)(s);Exit
  end;
  { Ordinary service stops at 4. Special appointments never auto-promote. }
  if RebuildActive and (Level(s)>=4) then begin
    TService(origService)(s);

    Exit
  end;
  old:=Level(s);available:=Points(s);
  TService(origService)(s);
  if (PByte(PtrUInt(s)+destroyQueued)^<>0) or not Member(s) then Exit;
  earned:=Level(s)=old;
  if earned then begin
    available:=Points(s);
    if (available=0) or (TPromote(tryPromote)(s)=0) then Exit
  end;
  if (gal^<>nil) and (LangGetInt('SolNPC.Pirates.Trace',0)=1) and (LangGetInt('SolNPC.Log.Enable',0)=1) then
    LogAt(channel,LV_INFO,'NPC_AI pirate_promotion turn='+IntToStr(PLongInt(PtrUInt(gal^)+galaxyDay)^)+
      ' ship='+IntToStr(PLongInt(PtrUInt(s)+shipId)^)+' type='+IntToStr(PByte(PtrUInt(s)+pirateType)^)+
      ' old='+IntToStr(old)+' new='+IntToStr(Level(s))+' points_before_check='+IntToStr(available)+
      ' remaining='+IntToStr(Points(s))+' independent='+IntToStr(Ord(earned)))
end;

function PirateRankInstall:Boolean;
var coalition:PtrUInt;
begin
  Result:=False;
  if not GeSymsOk(['PirateRank.Warrior','PirateRank.Raider','PirateRank.Pirate',
    'PirateRank.Coalition','PirateRank.Promote','F_ProcessUnseenProgression','P_Galaxy']) then Exit;
  gal:=PPointer(GeSym('P_Galaxy'));channel:=LogChannel('SolNPC');
  coalition:=GeSym('PirateRank.Coalition');
  addPirate:=Pointer(GeSym('PirateRank.Pirate'));tryPromote:=Pointer(GeSym('PirateRank.Promote'));
  if SolHookCallSite(Api,'PirateRank.Warrior',GE_OWNER,GeSym('PirateRank.Warrior'),
    coalition,@WarriorAward,@origWarrior)<>GH_OK then Exit;
  if SolHookCallSite(Api,'PirateRank.Raider',GE_OWNER,GeSym('PirateRank.Raider'),
    coalition,@RaiderAward,@origRaider)<>GH_OK then Exit;
  if SolHookEntryAuto(Api,'PirateRank.Service',GE_OWNER,GeSym('F_ProcessUnseenProgression'),
    '',@Service,@origService)<>GH_OK then Exit;
  ready:=True;Result:=True;
  { Older tables still support the two fixes above. }
  if GeSym('PirateRank.Spawn')<>0 then begin
    playerFn:=Pointer(GeSym('F_Player'));
    Result:=(playerFn<>nil) and (GeSym('ShopQuality.NextRandomIntRange')<>0) and
      (SolHookCallSite(Api,'PirateRank.Spawn',GE_OWNER,GeSym('PirateRank.Spawn'),
        GeSym('ShopQuality.NextRandomIntRange'),@SpawnRoll,@origRoll)=GH_OK)
  end;
end;
end.
