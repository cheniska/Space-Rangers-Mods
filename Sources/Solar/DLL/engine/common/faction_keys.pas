unit faction_keys;
{ ============================================================================
  faction_keys -- the ONE place the Lang / Main keys of the faction entities (gov_rulers, planet_card, landing) are spelled.
  A key is renamed here and nowhere else. The GRAPHIC\tools\gov_panels generator writes the same keys (flags GovRulers.Panels ...);
  the log keys live in log_logic (DLLSettings.Log.<Channel>).
  ============================================================================ }

{$mode objfpc}{$H+}

interface

const
  { Lang flags }
  KEY_GOV_PANELS = 'DLLSettings.GovRulers.Panels';          { 1 = mod ruler panels / pools / city backgrounds }
  KEY_GOV_PIRATE = 'DLLSettings.GovRulers.PiratePanels';    { 1 = Pirate<Race> panels as well }
  KEY_LANDING    = 'DLLSettings.Galaxy.DominatorPlanetLanding';  { 0 / absent vanilla, 1 any dominator + tagged, 2 tagged only }
  KEY_CARD       = 'DLLSettings.Galaxy.CanBeLandedCard';    { explicit 0/1; absent follows KEY_LANDING > 0 }
  KEY_STATION_PANELS = 'DLLSettings.StationRulers.Panels';  { 1 = mod commander panels / pools on the station screen }
  KEY_PLANET_MUSIC = 'DLLSettings.PlanetMusic.Enable';      { 1 = a planet with a custom-faction tag plays the Main music of its tag }
  KEY_STATION_MUSIC = 'DLLSettings.StationMusic.Enable';    { 1 = a station with a custom-faction tag plays the Main music of its tag }
  MAIN_MUSIC     = 'Music.';                                { Main section Music: Music.Nation.<Tag> / <Tag>Pirate / <Tag>PirateMain }
  { Main section GovCity, one entry per tag: <Tag>=Bm.<Mod>.<Key> }
  MAIN_GOV_CITY  = 'GovCity.';

implementation

end.
