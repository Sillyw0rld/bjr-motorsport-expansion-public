-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Only the standalone career package supplies this marker. Multiplayer stays default.
local F={}
-- Never cache a negative: a level/mission transition can remount the mod VFS
-- between extension loads, and a read taken in that gap must not pin the
-- whole session to the multiplayer shape. Re-probe until the marker reads
-- positive, then latch (a build cannot lose its marker mid-session).
-- Detected once the JSON reader exists (it can be missing when this module is
-- first required); both answers are then cached, so multiplayer never re-reads
-- the marker file on hot paths (net sends, rubber, platform lookups).
local career
local function detect()
 if career==nil and jsonReadFile then
  local config=jsonReadFile('/lua/ge/extensions/raceprep/frontend.json')
  career=type(config)=='table' and config.frontend=='ascension'
 end
 return career==true
end
function F.isCareer() return detect() end
function F.host()
 return require(detect() and 'ge/extensions/raceprep/career/host' or 'ge/extensions/raceprep/bjr/host')
end
return F
