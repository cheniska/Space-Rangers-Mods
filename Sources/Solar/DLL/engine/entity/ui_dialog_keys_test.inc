{ Production handlers exercised with synthetic UI objects and native-call spies. }
var
  dkForm, dkRoot, dkPanel: array[0..511] of Byte;
  dkRows: array[0..119,0..511] of Byte;
  dkCalls, dkSelected, dkBadAbi, dkRestarts, dkBreaks, dkJournalCalls: LongInt;
  dkText: WideString;
procedure DkClick(Self, Sender: Pointer; key: LongWord; pt: PPoint); register;
begin
  Inc(dkCalls); dkSelected := GiUserValue(Sender)-9000+1;
  if (Self<>@dkForm[0]) or (key<>0) or (pt=nil) then Inc(dkBadAbi)
  else if (pt^.X<>0) or (pt^.Y<>0) then Inc(dkBadAbi);
end;
procedure DkRuins(Self, Sender: Pointer; key: LongWord; pt: PPoint); register;
begin DkClick(Self,Sender,key,pt); end;
procedure DkTalk(Self, Sender: Pointer; key: LongWord; pt: PPoint); register;
begin DkClick(Self,Sender,key,pt); end;
procedure DkQuest(Self, Sender: Pointer; key: LongWord; pt: PPoint); register;
begin DkClick(Self,Sender,key,pt); end;
procedure DkDisabled(Self, Sender: Pointer; key: LongWord; pt: PPoint); register;
begin end;
procedure DkUp(Self: Pointer; key: LongWord); register;
begin end;
procedure DkSetText(Self, text: Pointer); register;
begin dkText := WideString(PWideChar(text)); end;
function DkFind(Self, name: Pointer; required_: LongInt): Pointer; register;
begin
  Result := nil;
  if (WideString(PWideChar(name))='TalkPA') or (WideString(PWideChar(name))='ActionListWindow') then Result:=@dkPanel[0];
end;
procedure DkAnswer(Self: Pointer; value: LongWord); register;
begin Inc(dkCalls); dkSelected:=LongInt(value); if Self<>@dkForm[0] then Inc(dkBadAbi); end;
procedure DkRestart(Self: Pointer); register;
begin Inc(dkRestarts); if Self<>@dkForm[0] then Inc(dkBadAbi); end;
procedure DkBreak; register;
begin Inc(dkBreaks); end;
function DkJournal(ParentLoop: Pointer): Boolean; register;
begin
  Inc(dkJournalCalls);
  if ParentLoop <> @dkForm[0] then Inc(dkBadAbi);
  Result := True;
end;
procedure DkSetup(kind: LongInt);
var i: LongInt;
begin
  FillChar(dkForm,SizeOf(dkForm),0); FillChar(dkRoot,SizeOf(dkRoot),0);
  FillChar(dkPanel,SizeOf(dkPanel),0); FillChar(dkRows,SizeOf(dkRows),0);
  FillChar(gHeld,SizeOf(gHeld),0); CancelNumber;
  gTestEnabled:=True; gTestShift:=False; gTestCtrl:=False; gTestAlt:=False;
  gTestJournalEnabled:=False; dkJournalCalls:=0;
  dkCalls:=0; dkSelected:=0; dkBadAbi:=0; dkRestarts:=0; dkBreaks:=0;
  PPointer(@dkForm[ML_ROOT])^:=@dkRoot[0]; PPointer(@dkForm[ML_CONTENT])^:=@dkRoot[0];
  PPointer(@dkRoot[GI_OFS_MLOOP])^:=@dkForm[0]; dkRoot[GI_OFS_ACTIVE]:=1;
  PPointer(@dkPanel[GI_OFS_PARENT])^:=@dkRoot[0]; dkPanel[GI_OFS_ACTIVE]:=1;
  PPointer(@dkPanel[GI_OFS_NAME])^:=Pointer(PANEL_NAMES[kind]);
  { Siblings deliberately reversed, with arbitrary UserValue ids. }
  PPointer(@dkPanel[GI_OFS_CHILD])^:=@dkRows[119,0];
  for i:=0 to 119 do
  begin
    PPointer(@dkRows[i,GI_OFS_PARENT])^:=@dkPanel[0]; dkRows[i,GI_OFS_ACTIVE]:=1;
    PPointer(@dkRows[i,GI_OFS_MLOOP])^:=@dkForm[0];
    PLongInt(@dkRows[i,GI_OFS_POS+4])^:=i*20;
    PLongInt(@dkRows[i,GI_OFS_USERV])^:=9000+i;
    PPointer(@dkRows[i,GI_OFS_LUP])^:=Pointer(gClicks[kind]);
    PPointer(@dkRows[i,GI_OFS_LUP+4])^:=@dkForm[0];
    if i>0 then PPointer(@dkRows[i,GI_OFS_NEXT])^:=@dkRows[i-1,0];
  end;
end;
procedure DkType(const digits: string; kind: LongInt);
var i: LongInt;
begin
  gTestShift:=True;
  for i:=1 to Length(digits) do
  begin
    HandleKey(@dkForm[0],Ord(digits[i]),kind);
    HkKeyUp(@dkRoot[0],Ord(digits[i]));
  end;
end;
procedure DkRelease;
begin gTestShift:=False; HkKeyUp(@dkRoot[0],VK_SHIFT); end;
function UiDialogKeys_SelfTest: LongInt;
var oldClicks: array[0..4] of PtrUInt; oldFind,oldRestart,oldBreak: PtrUInt;
    oldUp,oldText: Pointer; oldRunJournal: PtrUInt; oldReady: Boolean; i,kind,step: LongInt;
    labelObj,choice: array[0..511] of Byte; text: WideString;
  procedure Assert_(ok: Boolean);
  begin Inc(step); if not ok and (Result=0) then Result:=step; end;
begin
  Result:=0; step:=0; oldClicks:=gClicks; oldFind:=gFind; oldUp:=gOrigKeyUp;
  oldText:=gOrigText; oldRestart:=gTalkRestart; oldBreak:=gBreak;
  oldRunJournal:=gRunJournal; oldReady:=gReady;
  gTestMode:=True;
  try
    gClicks[0]:=PtrUInt(@DkClick); gClicks[1]:=PtrUInt(@DkRuins); gClicks[2]:=PtrUInt(@DkTalk);
    gClicks[3]:=PtrUInt(@DkQuest); gClicks[4]:=PtrUInt(@DkDisabled);
    gFind:=PtrUInt(@DkFind); gOrigKeyUp:=@DkUp; gOrigText:=@DkSetText;
    gTalkRestart:=PtrUInt(@DkRestart); gBreak:=PtrUInt(@DkBreak);
    gRunJournal:=PtrUInt(@DkJournal); gReady:=True;
    for kind:=0 to 3 do
    begin
      DkSetup(kind); Assert_(not TryOpenJournal(@dkForm[0],VK_F1));
      gTestJournalEnabled:=True;
      Assert_(not TryOpenJournal(@dkForm[0],Ord('1')));
      gTestShift:=True; Assert_(not TryOpenJournal(@dkForm[0],VK_F1)); gTestShift:=False;
      PPointer(@dkForm[ML_CHILD])^:=@dkRoot[0]; Assert_(not TryOpenJournal(@dkForm[0],VK_F1));
      PPointer(@dkForm[ML_CHILD])^:=nil;
      PLongInt(@dkForm[ML_EXIT])^:=1; Assert_(not TryOpenJournal(@dkForm[0],VK_F1));
      PLongInt(@dkForm[ML_EXIT])^:=0;
      case kind of
        0: HkGov(@dkForm[0],nil,VK_F1);
        1: HkRuins(@dkForm[0],nil,VK_F1);
        2: HkTalk(@dkForm[0],nil,VK_F1);
        3: HkQuest(@dkForm[0],nil,VK_F1);
      end;
      Assert_((dkJournalCalls=1) and (dkBadAbi=0));
    end;
    for kind:=0 to 3 do
    begin
      if kind=2 then Continue; { Talk has its own keyboard tail below. }
      DkSetup(kind); Assert_(HandleKey(@dkForm[0],Ord('1'),kind));
      Assert_((dkCalls=1) and (dkSelected=1) and (dkBadAbi=0));
      HandleKey(@dkForm[0],Ord('1'),kind); Assert_(dkCalls=1); { autorepeat }
      HkKeyUp(@dkRoot[0],Ord('1')); HandleKey(@dkForm[0],$61,kind); Assert_(dkCalls=2);
      DkSetup(kind); HandleKey(@dkForm[0],Ord('0'),kind); Assert_(dkCalls=0);
      DkSetup(kind); DkType('10',kind); Assert_(dkCalls=0); DkRelease;
      Assert_((dkCalls=1) and (dkSelected=10) and (dkBadAbi=0));
      DkSetup(kind); DkType('105',kind); DkRelease; Assert_((dkCalls=1) and (dkSelected=105));
      DkSetup(kind); DkType('120',kind); DkRelease; Assert_((dkCalls=1) and (dkSelected=120));
      DkSetup(kind); DkType('121',kind); DkRelease; Assert_(dkCalls=0);
      DkSetup(kind); DkType('999999999999999999',kind); DkRelease; Assert_(dkCalls=0);
      DkSetup(kind); DkType('10',kind); Inc(gRevision); DkRelease; Assert_(dkCalls=0);
      DkSetup(kind); DkType('10',kind); gTestEnabled:=False; DkRelease; Assert_(dkCalls=0);
      DkSetup(kind); gTestEnabled:=False; Assert_(not HandleKey(@dkForm[0],Ord('1'),kind)); Assert_(dkCalls=0);
      DkSetup(kind); gTestCtrl:=True; Assert_(not HandleKey(@dkForm[0],Ord('1'),kind)); Assert_(dkCalls=0);
      DkSetup(kind); gTestAlt:=True; Assert_(not HandleKey(@dkForm[0],Ord('1'),kind)); Assert_(dkCalls=0);
      DkSetup(kind); dkPanel[GI_OFS_ACTIVE]:=0; HandleKey(@dkForm[0],Ord('1'),kind); Assert_(dkCalls=0);
      DkSetup(kind); PLongInt(@dkForm[ML_EXIT])^:=1; HandleKey(@dkForm[0],Ord('1'),kind); Assert_(dkCalls=0);
      DkSetup(kind); PPointer(@dkForm[ML_CHILD])^:=@dkForm[0]; HandleKey(@dkForm[0],Ord('1'),kind); Assert_(dkCalls=0);
      DkSetup(kind); DkType('10',kind); HandleKey(@dkForm[0],VK_ESCAPE,kind); DkRelease; Assert_(dkCalls=0);
      DkSetup(kind); DkType('10',kind); HkKeyUp(@dkRoot[0],VK_SHIFT); Assert_(dkCalls=0); DkRelease; Assert_(dkCalls=1);
      FillChar(labelObj,SizeOf(labelObj),0); PPointer(@labelObj[GI_OFS_PARENT])^:=@dkRows[99,0];
      text:='<Object=0,20,14,0>Mod answer'; HkText(@labelObj[0],Pointer(text));
      Assert_(dkText='<Object=0,20,14,0>100. Mod answer');
      gTestEnabled:=False; HkText(@labelObj[0],Pointer(text)); Assert_(dkText=text);
    end;
    DkSetup(3); PPointer(@dkRows[0,GI_OFS_LUP])^:=Pointer(gClicks[4]);
    HandleKey(@dkForm[0],Ord('1'),3); Assert_(dkCalls=0);
    HandleKey(@dkForm[0],Ord('2'),3); Assert_((dkCalls=1) and (dkSelected=2));
    DkSetup(2); FillChar(choice,SizeOf(choice),0);
    PPointer(@choice[CHOICE_CALLBACK])^:=@DkAnswer; PPointer(@choice[CHOICE_CALLBACK+4])^:=@dkForm[0];
    PLongWord(@choice[CHOICE_VALUE])^:=123456;
    PPointer(@dkRows[0,GI_OFS_USERV])^:=@choice[0];
    HandleKey(@dkForm[0],Ord('1'),2);
    Assert_((dkCalls=1) and (dkSelected=123456) and (dkRestarts=1) and (dkBreaks=1) and (dkBadAbi=0));
    Assert_(dkForm[$F1]=0); { mouse-down state remains untouched }
    Assert_(PLongWord(@choice[CHOICE_VALUE])^=123456);
    for i:=0 to 255 do gHeld[i]:=False;
  finally
    gTestMode:=False; CancelNumber;
    gClicks:=oldClicks; gFind:=oldFind; gOrigKeyUp:=oldUp; gOrigText:=oldText;
    gTalkRestart:=oldRestart; gBreak:=oldBreak;
    gRunJournal:=oldRunJournal; gReady:=oldReady;
  end;
end;
