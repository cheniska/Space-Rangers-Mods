program news_test;
{ Host test of the pure news rules (news_logic): the clan key, the arm of a star, the whole-word star-name match and the verdict.
  Exit code 0 = all passed. }
{$mode objfpc}{$H+}
uses SysUtils, news_logic;

var fails: LongInt = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

begin
  Check(NewsClanKey('GalaxyNews.Globals.Take1') = 'GalaxyNewsPirate.Globals.Take1', 'clan key of a news key');
  Check(NewsClanKey('GalaxyNews.') = 'GalaxyNewsPirate.', 'clan key of the bare prefix');
  Check(NewsClanKey('GalaxyNewsPirate.X') = '', 'a clan key is not mapped again');
  Check(NewsClanKey('FormGov.Text') = '', 'another block is not a news key');
  Check(NewsClanKey('') = '', 'empty key');
  Check(NewsClanKey('GalaxyNews') = '', 'prefix without the dot');

  Check(NewsRegimeKey('GalaxyNews.Planet.NeedFood2', 'Theocracy') = 'GalaxyNewsRegime.Theocracy.Planet.NeedFood2', 'regime key of a planet news key');
  Check(NewsRegimeKey('GalaxyNews.Planet.NeedFood', '') = '', 'no tag, no regime key');
  Check(NewsRegimeKey('GalaxyNews.Globals.Take1', 'Theocracy') = '', 'only planet news have a regime key');
  Check(NewsRegimeKey('GalaxyNewsRegime.Theocracy.Planet.X', 'Theocracy') = '', 'a regime key is not mapped again');
  Check(NewsStripVariant('GalaxyNews.Planet.NeedFood2') = 'GalaxyNews.Planet.NeedFood', 'variant digit stripped');
  Check(NewsStripVariant('GalaxyNews.Planet.NeedFood') = '', 'no digit: nothing to strip');
  Check(NewsStripVariant('12') = '', 'all digits: nothing to strip');
  Check(NewsStripVariant('GalaxyNews.Planet.Revolution.10') = 'GalaxyNews.Planet.Revolution.', 'two digits stripped');
  Check(NewsVanillaTag(0) = 'Anarchy', 'vanilla tag 0');
  Check(NewsVanillaTag(4) = 'Democracy', 'vanilla tag 4');
  Check(NewsVanillaTag(5) = '', 'slot 5 is not vanilla');

  Check(NewsArmBit(0) = 1, 'arm 0 bit');
  Check(NewsArmBit(15) = $8000, 'arm 15 bit');
  Check(NewsArmBit(16) = 0, 'arm 16 is out of range');
  Check(NewsArmBit(-1) = 0, 'arm -1 is out of range');

  Check(NewsArmOfX(0, 2000) = 0, 'x=0 -> arm 0');
  Check(NewsArmOfX(1999.5, 2000) = 0, 'x just below the stride -> arm 0');
  Check(NewsArmOfX(2000, 2000) = 1, 'x=stride -> arm 1');
  Check(NewsArmOfX(5000, 2000) = 2, 'x=5000 -> arm 2');
  Check(NewsArmOfX(-1, 2000) = -1, 'negative x -> arm -1 (floor)');
  Check(NewsArmOfX(-2000, 2000) = -1, 'x=-stride -> arm -1');
  Check(NewsArmOfX(100, 0) = -1, 'no stride -> -1');

  Check(NewsMentions('The pirates took Zorgon today', 'Zorgon'), 'a name inside a sentence');
  Check(NewsMentions('Zorgon', 'Zorgon'), 'the whole text is the name');
  Check(NewsMentions('Zorgon, Hatsu', 'Hatsu'), 'a name after a comma');
  Check(not NewsMentions('Zorgonians took it', 'Zorgon'), 'a prefix of a longer word is not the star');
  Check(not NewsMentions('Big Zorgon2', 'Zorgon'), 'a digit after the name');
  Check(NewsMentions('Zorgonians and Zorgon', 'Zorgon'), 'the second occurrence counts');
  Check(not NewsMentions('Ab went', 'Ab'), 'names shorter than 3 chars never match');
  Check(NewsMentions('<clr>Zorgon<clrEnd> fell', 'Zorgon'), 'a name between colour tags');

  Check(NewsHideVerdict(True, False), 'hidden only -> drop');
  Check(not NewsHideVerdict(True, True), 'hidden and visible -> keep');
  Check(not NewsHideVerdict(False, False), 'no star named -> keep');
  Check(not NewsHideVerdict(False, True), 'visible only -> keep');

  if fails = 0 then WriteLn('news_test: ALL PASSED') else Halt(1);
end.
