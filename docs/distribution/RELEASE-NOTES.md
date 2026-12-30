# v2.50.0 beta: a full-size menu, easier race setup, clearer upgrade names

## What's new

- **Open Grid in BeamJoy's side panel.** It's the first button, followed by the race shortcuts. The
  grid also opens when you enter a race lobby and gives you the controls back at the countdown.
- **Starting a race from a preset puts you in it.** You join as soon as the server has saved the
  race's rules. You still press Ready yourself.
- **Upgrades carry the engine's real name**, such as "2.4L I6 Engine · Sport".
- **The workshop shows the tyre sizes and body stages that fit** BeamNG's own cars and car mods.

## What's changed

- **The Motorsport menu always opens at full size**, and the tab and section you're in stand out more.
- **Challenges load when you open them** and appear sooner on servers with many tracks and times.
- The workshop and the grid do less work while they're open.

## What's fixed

- **Sport and Race limits now count for the engine and brake upgrades your server builds.** A race
  limited to Sport parts refuses a Race stage. A flywheel counts as an engine part.
- **Rebuilding upgrade parts keeps the brake, body and tyre parts a car mod came with.**
- **The menu says "saved" only after the server confirms it.** Presets and driver progress load again
  after you reconnect.
- **The Challenges page scrolls down to the leaderboard again.**
- **The update message shows the version you really have**, and an old parts builder left in the
  server folder no longer rebuilds your cars.

## For server owners

- **Update with the launcher:** type `bjrme update` in the server console and restart with the start
  script, or stop the server and unzip the new download over your server folder.
- **If you installed with `bj plugin install bjrme`:** stop the server and unzip
  `bjrme-beamjoy-plugin.zip` over your server folder. Don't run the install command again: that
  starts BJR:ME fresh, without your drivers, ratings, seasons and rules.
- Your server rebuilds its upgrade parts once (a couple of minutes), and players download those cars
  again the first time they join. Server data (ratings, drivers, crews, seasons, rules) is kept.
- **Check your races with part limits.** Upgrades that slipped past a Sport or Race limit before are
  refused now.
- Tested on BeamNG.drive 0.41.0 with BeamJoy-Revived 2.3.0.

---

# v2.42.0 beta: `bj plugin install bjrme` now builds upgrade parts too

## What's new

- **Installing from the server console gives you everything.** `bj plugin install bjrme` now
  includes the parts builder and the swap engines. After the restart, your server builds the upgrade
  parts for your Automation cars in the background and tells you when to type `reloadmods`. Before,
  this command installed BJR:ME without them. It needs BeamJoy-Revived 2.3.0 or newer; see the
  [installation guide](INSTALLATION.md#install-from-the-server-console).

## What's fixed

- **Modded cars with dots or brackets in a configuration's name get a rating.** Some car mods name
  their configurations like "2.0 Sport (M)" or "Cup Car (10)". The server refused those names, so
  the car had no class or PI for the other players and couldn't get ready for a race. One-make
  races can now be set to such a configuration too.
- **One car without visible wheels no longer stops everyone's upgrade parts.** Automation can export
  a car with its wheels hidden. With one of those on the server, the parts builder stopped and none
  of your Automation cars got new parts. Now that car gets its parts like the others.

## What's changed

- Files the mod didn't use were removed from the download.

## For server owners

- **Update with the launcher:** type `bjrme update` in the server console and restart with the start
  script, or stop the server and unzip the new download over your server folder.
- **If you installed with `bj plugin install bjrme`:** stop the server and unzip
  `bjrme-beamjoy-plugin.zip` over your server folder. Don't run the install command again: that
  starts BJR:ME fresh, without your drivers, ratings, seasons and rules.
- Your server rebuilds its upgrade parts once (a couple of minutes), and players download those cars
  again the first time they join. Server data (ratings, drivers, crews, seasons, rules) is kept.

---

# v2.41.0 beta: class badges in the car picker, more upgrades for BeamNG cars, a bigger radar that warns earlier

The first update since 2.39.2. The vehicle selector shows each car's class and PI range, BeamNG's
own cars get more upgrade choices, and the proximity radar is bigger, sits higher on the screen and
warns earlier. If you're coming from **2.16**, everything from the big update is included too: see
[What's new since 2.16.1](../../CHANGELOG.md#whats-new-since-2161-public-beta).

## What's new

- **Class badges in the vehicle selector.** Each car's tile shows the class and PI range of its own
  configurations in that group, for example A 601–671 under Class A, instead of only its default
  configuration's rating. Cars split into sub-models, like the Cherrier Ardente, get a badge too. A
  car whose configurations fall in two classes shows one tag with its slowest and fastest: E 230 |
  475 C means its slowest configuration is E 230 and its fastest C 475. The badges are in colour
  again.
- **More upgrades for BeamNG's own cars.** The workshop now builds brake, body and engine stage
  choices from the parts each factory or mod car already has. Choices that can't be measured
  reliably stay hidden, and every existing upgrade keeps working.
- **Speed limiter options are back** for factory cars, listed with the engine parts.
- **A bigger proximity radar that warns earlier.** It now shows a car from about 20 m away instead
  of 13 m, and turns amber from 7 m instead of 5 m (red still means almost touching). It's bigger by
  default and sits in the upper middle of the screen, where you're looking, like in GT and Forza. In
  **My preferences** (the gear icon), new **Size** (100–250 %) and **Height** sliders sit next to
  Brightness, and the side choice is now Left, Centre or Right. Your on/off, side and brightness
  settings are kept.

## What's fixed

- **An upgraded factory engine keeps its rated power after you reset the car.** Before, a reset
  could put back the factory engine friction, so the car felt different from its PI.
- **Part throttle matches an upgraded engine** and its current wear, not just full throttle.
- **Tyre choices keep their compound**, and Undo shows when a change is still waiting.
- **Modified factory cars are rated against measured factory configurations**, and the car ratings
  list is updated.
- **Big car mods load more smoothly:** their files are read in pieces instead of all at once.

## For server owners

- **Upgrade from 2.32, 2.36 or 2.39:** stop the server, back up `Resources/Server/RacePrep/`, unzip
  the new download over your server folder and start it with the start script. Your server
  rebuilds its upgrade parts once (a couple of minutes), and players download those cars again the
  first time they join. Server data (ratings, drivers, crews, seasons, rules) is kept.
- Tested on BeamNG.drive 0.41.0 with BeamJoy-Revived 2.3.0.
- **Pit stops** need a BeamJoy-Revived build with pit support. Races without a pit lane work as
  before. The [pit guide](PITS.md) explains the setup in BJR's race editor.
- Coming from **2.16**? Follow the steps below instead.

## Upgrading from 2.16 — beta

1. **Finish the session and stop BeamMP.** Back up the whole
   `Resources/Server/RacePrep/` folder, especially `rules.json`, `motorsport.json`,
   `ratings.json`, `skills.json`, `drivers.json`, `championships.json`, `history/`
   and any existing progression, crew, season, weekly, moderation or Discord files.
   This release adds `presets.json`, `challenges.json` and `rating-jobs.json`.
   Keep custom donors, car mods and BJR's own saved data too. The
   [data-file table](USAGE.md#server-data-files) identifies all saved data.
2. **Check dependencies.** Verified Rivals needs BeamMP Server 3.9.4+ and its
   server-time/position/configuration functions. Released BJR 2.0.1 runs
   classic weekends; a BJR build with race phases gives full single-event
   weekends. The yellow startup block says which, and how to switch. Install BJR separately.
3. **Download the matching Play or Custom edition for Windows/Linux.** For an
   older updater that rejects new files, install the full release ZIP into the
   stopped server folder. Do not delete existing saved data, donor folders or car
   mods. See [installation](INSTALLATION.md). BJR itself is not replaced.
4. **Start through the supplied launcher.** Let it check/generate parts before
   BeamMP starts. Read warnings instead of deleting active lock files. For a
   hosting panel that starts BeamMP directly, follow the background-parts
   `reloadmods` prompt; the launcher is needed to install staged software updates.
5. **Read the startup log.** BJR API lines show which required functions are
   available or missing. On the first progression import, look for:
   `Progression backfill: N drivers, N results, N trusted race results.`
   “Backfill” here means importing saved driver totals and up to 1,000 recent
   result files once. It does not invent missing clean/pole evidence or verify old times.
6. **Have players reconnect.** They download the updated client mod. Drivers
   shows imported progress; old unverified laps remain archived but do not rank
   on verified Rivals boards. There are no reward cards for imported old races.
   New servers start repeating monthly seasons with finish points and a clean
   bonus; medal/weekly season points start off. Personal notices can be muted with the gear icon at the top of the window.
7. **Review Motorsport settings before a race night.** Check permissions,
   weekend defaults, entry limits and season scoring. Discord stays off unless
   configured. Test a normal race and, with a compatible BJR build, a weekend.

## Known limitations — beta

- Recent progression, rewards, inbox and phase behavior has automated checks and
  browser previews, but still needs real multiplayer race-night validation.
  See [current status](../STATUS.md) for the distinction from earlier live-tested features.
- Pit stops are new and only work with a BeamJoy-Revived build that has pit support.
  Real multiplayer pit service (tyre stops, repair-only stops, penalties, tow) still
  needs more race nights; see the [pit guide](PITS.md).
- On released BJR 2.0.1, penalties are added to BJR:ME's results only (BJR's own
  standings show times without them), entry minimums are checked at Ready, and
  three awards (Most places gained, Comeback, Cleanest driver) are not given.
- BJR's version label alone does not establish phase support. Missing phase APIs
  are reported at startup; do not schedule a weekend until they are available.
- Server-verified Rivals checks observed positions, gates, timing and configuration;
  it cannot prove unchanged local car physics or detect every shortcut between gates.
- Network interruptions can invalidate a lap or suppress a pop-up. Reward totals
  remain saved when a race card is missed. Restore write access before restarting
  after a storage error; not every older data file has the newer corruption safeguards.
- Turbo and supercharger sounds for fitted induction (new in 2.35) have only been checked on
  one computer. Whether other players hear your turbo depends on BeamMP running
  the vehicle sound on their side; report it on Discord if they don't.
- Native tyre PI still needs refinement. Performance figures are estimates, not
  measured lap guarantees.

## Full changelog — beta

Read the [full public changelog](../../CHANGELOG.md) (a short summary of each public release at the
top) and the [everyday guide](USAGE.md) for settings, permissions and backups.
