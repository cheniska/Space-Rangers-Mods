{ Snapshot both fleets on the same turn. The planet roster and the system
  list can refer to the same warrior. Store IDs only in the log. }
procedure FleetCensus(gal:Pointer;turn:LongInt);
type
  TCounts=record
    systems,planets,regular,special,away,hyper,onlyRoster,defended,home,atBase:LongInt;
    power:Double;
    ids:AnsiString;
  end;
  TIndex=array of LongInt;
var
  side:array[0..1] of TCounts;
  ships,worlds,defense:TIndex;
  stars,st,ls,p,l:Pointer;i,j,k,d:LongInt;
  function Slot(var tab:TIndex;id:LongInt):LongInt;
  begin
    Result:=LongWord(id) and High(tab);
    while (tab[Result]<>0) and (tab[Result]<>id) do
      Result:=(Result+1) and High(tab)
  end;
  procedure FlushIds(f:LongInt);
  begin
    if side[f].ids='' then Exit;
    GeLog('Rebuild: ids day='+IntToStr(turn)+' side='+IntToStr(f)+' list='+side[f].ids);
    side[f].ids:=''
  end;
  procedure See(g:Pointer;fromRoster:Boolean);
  var f,idx,id:LongInt;h:Pointer;v:Single;
  begin
    if (g=nil) or (b(g,rDestroyed)<>0) then Exit;
    if ClanWarrior(g) then f:=1
    else if (b(g,rKind)=4) and (b(g,rOwner)<=4) then f:=0 else Exit;
    id:=num(g,rId);
    if id<=0 then Exit;
    idx:=Slot(ships,id);if ships[idx]<>0 then Exit;
    ships[idx]:=id;
    with side[f] do begin
      if fromRoster then Inc(onlyRoster);
      if ((f=0) and (b(g,$510)=1)) or ((f=1) and (RebuildAuthority(g) or RebuildPunisher(g))) then Inc(special)
      else Inc(regular);
      v:=PSingle(PtrUInt(g)+$B8)^;
      if (v>0) and (v<1.0e12) then power:=power+v;
      ids:=ids+IntToStr(id)+',';
      if Length(ids)>350 then FlushIds(f);
      h:=ptrAt(g,rHome);
      if b(g,rHyper)<>0 then Inc(hyper);
      if (h=nil) or (b(g,rHyper)<>0) or (ptrAt(g,rStar)<>PlanetStar(h)) or
        ((f=0) and (PlanetOwnerP(h)^>4)) or ((f=1) and (PlanetOwnerP(h)^<>7)) then begin
        Inc(away);Exit
      end;
      Inc(home);
      if ptrAt(g,$1C)=h then Inc(atBase);
      idx:=Slot(worlds,num(h,rId));
      if (worlds[idx]=num(h,rId)) and (defense[idx]=0) then begin
        defense[idx]:=1;Inc(defended)
      end
    end
  end;
  procedure Scan(l:Pointer;roster:Boolean);
  var q:LongInt;
  begin
    if l<>nil then for q:=0 to LCount(l)-1 do See(LGet(l,q),roster)
  end;
var cap,ns,np,id:LongInt;
begin
  stars:=GalStars(gal);if stars=nil then Exit;
  side[0]:=Default(TCounts);side[1]:=Default(TCounts);
  ns:=0;np:=0;
  for i:=0 to LCount(stars)-1 do begin
    st:=LGet(stars,i);l:=StarShips(st);if l<>nil then Inc(ns,LCount(l));
    ls:=StarPlanets(st);if ls=nil then Continue;
    Inc(np,LCount(ls));
    for j:=0 to LCount(ls)-1 do begin
      p:=LGet(ls,j);l:=ptrAt(p,$114);if l<>nil then Inc(ns,LCount(l))
    end
  end;
  cap:=16;while cap<2*ns do cap:=cap*2;SetLength(ships,cap);
  cap:=16;while cap<2*np do cap:=cap*2;SetLength(worlds,cap);SetLength(defense,cap);
  for i:=0 to LCount(stars)-1 do begin
    st:=LGet(stars,i);
    if b(st,rFaction)=0 then Inc(side[0].systems)
    else if b(st,rFaction)=2 then Inc(side[1].systems);
    ls:=StarPlanets(st);if ls=nil then Continue;
    for j:=0 to LCount(ls)-1 do begin
      p:=LGet(ls,j);
      if PlanetOwnerP(p)^<=4 then d:=0 else if PlanetOwnerP(p)^=7 then d:=1 else Continue;
      Inc(side[d].planets);id:=num(p,rId);worlds[Slot(worlds,id)]:=id
    end
  end;
  for i:=0 to LCount(stars)-1 do Scan(StarShips(LGet(stars,i)),False);
  for i:=0 to LCount(stars)-1 do begin
    ls:=StarPlanets(LGet(stars,i));if ls=nil then Continue;
    for j:=0 to LCount(ls)-1 do Scan(ptrAt(LGet(ls,j),$114),True)
  end;
  for k:=0 to 1 do with side[k] do begin
    FlushIds(k);
    GeLog('Rebuild: fleet day='+IntToStr(turn)+' side='+IntToStr(k)+
      ' stars='+IntToStr(systems)+' planets='+IntToStr(planets)+' regular='+IntToStr(regular)+
      ' special='+IntToStr(special)+' home='+IntToStr(home)+' base='+IntToStr(atBase)+
      ' away='+IntToStr(away)+' hyper='+IntToStr(hyper)+' roster_only='+IntToStr(onlyRoster)+
      ' defended='+IntToStr(defended)+' power='+IntToStr(Round(power)))
  end
end;
