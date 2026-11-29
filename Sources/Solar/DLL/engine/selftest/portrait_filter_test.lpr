program portrait_filter_test;
{$mode objfpc}{$H+}
uses SysUtils, portrait_filter_logic;
var e: TPortraitEntries; i,j: LongInt; role: WideChar;
procedure Check(value: Boolean; const message_: string);
begin
  if not value then begin WriteLn('FAIL ', message_); Halt(1); end;
end;
begin
  SetLength(e, 5);
  for i := 0 to High(e) do
  begin
    e[i].Enabled := True;
    e[i].Category := 'People';
    e[i].Key := 'People' + WideChar(Ord('0') + i);
    e[i].Roles := 'RWPTLD';
  end;
  e[4].Category := 'Gaal';
  e[1].Protected := True;
  Check(not PortraitSet(e, 1, False), 'selected player portrait is protected');
  PortraitSetCategory(e, 'People', False);
  Check(PortraitEnabledCount(e, 'People') = 1, 'category off keeps player selection');
  Check(e[1].Enabled and e[4].Enabled, 'other race is untouched');
  Check(not PortraitSet(e, 4, False), 'last portrait of another race protected');
  Check(PortraitReplacement(e, 0, 'R') = 1, 'NPC resolves to enabled portrait');
  e[1].Roles := '';
  Check(PortraitReplacement(e, 0, 'L') = 0, 'missing role never redirects to an ineligible face');
  PortraitSetCategory(e, 'People', True);
  e[1].Protected := False;
  PortraitSetCategory(e, 'People', False);
  Check(PortraitEnabledCount(e, 'People') = 1, 'category off without player still keeps one');
  Check(not PortraitSet(e, -1, False), 'unknown portrait rejected');
  Check(PortraitFind(e, 'People2') = 2, 'stable identity lookup');
  Check(PortraitFind(e, 'unloaded-mod') = -1, 'unknown mod identity');
  Check(PortraitReplacement(e, -1, '') = -1, 'unknown NPC unchanged');
  PortraitSetCategory(e,'People',True);
  e[0].Playable := True;
  Check(not PortraitSet(e,0,False),'orphan cached pictures cannot replace last playable portrait');
  SetLength(e,4);
  for i := 0 to 3 do
  begin
    e[i].Category := 'People'; e[i].Enabled := True; e[i].Protected := False;
    e[i].Playable := True; e[i].Source := 'PackA';
  end;
  e[0].Roles := 'RW'; e[1].Roles := 'PT'; e[2].Roles := 'LD'; e[3].Roles := 'RWPTLD';
  e[3].Source := 'PackB';
  Check(PortraitSet(e,3,False),'several images together cover all roles');
  Check(not PortraitSet(e,0,False),'last ranger/warrior image protected');
  Check(not PortraitSet(e,1,False),'last pirate/trader image protected');
  Check(not PortraitSet(e,2,False),'last ruler/liner/diplomat image protected');
  Check(PortraitSet(e,3,True),'restore multirole image from another mod');
  Check(PortraitSet(e,0,False) and PortraitSet(e,1,False) and PortraitSet(e,2,False),
    'one image from another mod covers every race/type');
  Check(not PortraitSet(e,3,False),'last multirole image protected');
  for i := 0 to 3 do e[i].Enabled := False;
  PortraitRepair(e);
  for j := 1 to 6 do
  begin
    role := 'RWPTLD'[j]; i := 0;
    while (i <= High(e)) and not (e[i].Enabled and (Pos(role,e[i].Roles)>0)) do Inc(i);
    Check(i <= High(e),'invalid saved config restores every role');
  end;
  Check(PortraitSource('Mods\Solar\PackA\DATA\captain.pkg')='PackA','relative source mod');
  Check(PortraitSource('E:/game/MODS/Community/PackB/a.pkg')='PackB','absolute source mod');
  Check(PortraitSource('data\Captain.pkg')='','vanilla source');
  Check(PortraitSource('mods/solar/PackA/data/image.gi')='PackA','loose mod resource');
  Check(PortraitFamily('2BlazerB')='Blazer','Blazer series');
  Check(PortraitFamily('2KellerN')='Keller','Keller series');
  Check(PortraitFamily('2TerronB')='Terron','Terron series');
  Check(PortraitFamily('2SubFactionKlissanAllyFixedStanding0')='Klissan','Machpella script alias family');
  SetLength(e,6);
  for i := 0 to High(e) do begin
    e[i].Enabled:=True; e[i].Protected:=False; e[i].Playable:=False;
    e[i].ImageId:=''; e[i].Roles:='B';
  end;
  e[0].Category:='Blazer'; e[1].Category:='Keller'; e[2].Category:='Terron';
  e[3].Category:='Blazer'; e[3].Roles:='N';
  e[4].Category:='Keller'; e[4].Roles:='N';
  e[5].Category:='Terron'; e[5].Roles:='N';
  for i := 0 to 5 do Check(not PortraitSet(e,i,False),'last dominator series/type protected independently');
  SetLength(e,4);
  for i:=0 to 3 do begin e[i].Category:='Klissan';e[i].Roles:='';end;
  for i:=0 to 2 do e[i].ImageId:='Machpella.gi|0|-1#Machpella.gai|0|-1';
  Check(PortraitRepresentative(e,1)=0,'same GI/GAI alias uses one card');
  Check(PortraitRepresentative(e,2)=0,'third Machpella alias uses same card');
  Check(PortraitSet(e,0,False),'another real Klissan image allows disabling alias group');
  Check(not e[0].Enabled and not e[1].Enabled and not e[2].Enabled,'all aliases disabled together');
  Check(not PortraitSet(e,3,False),'last real image protected, aliases do not inflate count');
  PortraitSet(e,0,True); e[1].Protected:=True;
  Check(not PortraitSet(e,2,False),'selection protects every alias');
  e[1].Protected:=False; e[3].Enabled:=False;
  Check(not PortraitSet(e,0,False),'one physical Machpella image cannot be removed');
  e[3].ImageId:='Machpella.gi|100|256#Machpella.gai|0|-1';
  Check(PortraitRepresentative(e,3)=3,'different PKG ranges are different images');
  e[0].Playable:=False; e[1].Playable:=True; e[2].Playable:=True; e[3].Playable:=False;
  Check(not PortraitVisibleInView(e,0,True),'NPC-only alias hidden from player view');
  Check(PortraitVisibleInView(e,1,True),'player alias shown even if NPC alias precedes it');
  Check(not PortraitVisibleInView(e,2,True),'duplicate player alias hidden');
  Check(PortraitVisibleInView(e,0,False),'NPC alias shown in NPC view');
  Check(not PortraitVisibleInView(e,1,False),'player portrait hidden from NPC-only view');
  Check(PortraitVisibleInView(e,3,False),'different NPC physical image shown');
  { More categories than the old fixed UI mask capacity; each command must
    affect its own source, including nonzero and high category indices. }
  SetLength(e,602);
  for i:=0 to High(e) do begin
    e[i].Key:=WideString(IntToStr(i)); e[i].Source:='Pack'+WideString(IntToStr(i div 2));
    e[i].Category:='People'; e[i].Roles:='R'; e[i].Playable:=True;
    e[i].Enabled:=True; e[i].Protected:=False; e[i].ImageId:='';
  end;
  Check(PortraitSetSource(e,'Pack300',True,False),'category 300 disables');
  Check(not e[600].Enabled and not e[601].Enabled and e[0].Enabled and e[598].Enabled,
    'high category command preserves other categories');
  Check(PortraitSetSource(e,'Pack300',True,False),'explicit disable is idempotent');
  Check(PortraitSetSource(e,'Pack300',True,True),'minus enables category');
  Check(e[600].Enabled and e[601].Enabled,'category restored');
  e[601].Playable:=False;
  Check(PortraitSetSource(e,'Pack300',True,False),'player category command');
  Check(not e[600].Enabled and e[601].Enabled,'NPC-only image preserved in player view');
  e[600].Protected:=True; e[600].Enabled:=True;
  Check(not PortraitSetSource(e,'Pack300',True,False),'category cannot disable selected player');
  Check(e[600].Enabled,'protected portrait remains enabled');
  WriteLn('ALL PASSED: portrait permissions, category actions, player lock, NPC fallback');
end.
