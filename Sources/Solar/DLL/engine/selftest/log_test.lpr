program log_test;
{ Host test of the pure log rules (log_logic): the effective level, the lines, the once-set. Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, log_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

var s: TOnceSet; i: LongInt; r: LongInt; sawFull: Boolean;
begin
  Check(EffectiveLevel(0, 0, 0) = 0, 'nothing set = 0');
  Check(EffectiveLevel(1, 0, 0) = 1, 'own level');
  Check(EffectiveLevel(0, 2, 0) = 2, 'the family level covers the channel');
  Check(EffectiveLevel(0, 0, 1) = 1, 'All covers every channel');
  Check(EffectiveLevel(1, 2, 0) = 2, 'the highest wins');
  Check(EffectiveLevel(-1, -5, -1) = 0, 'negative (absent) = 0');
  Check(EffectiveLevel(9, 0, 0) = LV_TRACE, 'clamped to the trace level');

  Check(LevelWanted(0, LV_ALWAYS), 'level 0 writes problems');
  Check(not LevelWanted(0, LV_INFO), 'level 0 does not write decisions');
  Check(LevelWanted(1, LV_INFO) and not LevelWanted(1, LV_TRACE), 'level 1 = decisions only');
  Check(LevelWanted(2, LV_TRACE), 'level 2 writes the trace');

  Check(ChannelKey('GovRulers') = 'DLLSettings.Log.GovRulers', 'channel key');
  Check(LogLine('Landing', LV_INFO, 'x') = 'Landing: x', 'info line');
  Check(LogLine('Landing', LV_TRACE, 'x') = 'Landing:   x', 'trace line is indented');

  s.Count := 0;
  Check(OnceAdd(s, 'a') = 1, 'first text is new');
  Check(OnceAdd(s, 'a') = 0, 'the same text is not new');
  Check(OnceAdd(s, 'b') = 1, 'another text is new');
  sawFull := False;
  for i := 1 to ONCE_MAX + 10 do
  begin
    r := OnceAdd(s, 'k' + IntToStr(i));
    if r = 2 then sawFull := True;
  end;
  Check(sawFull, 'the table reports when it becomes full');
  Check(OnceAdd(s, 'brand new') = 0, 'a full table drops new texts');
  Check(OnceAdd(s, 'a') = 0, 'a known text stays known');
  Check(s.Count = ONCE_MAX, 'the table never grows past ONCE_MAX');

  if fails = 0 then WriteLn('log_test: ALL PASSED') else WriteLn('log_test: ', fails, ' failed');
  Halt(Ord(fails <> 0));
end.
