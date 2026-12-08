# v2.39.2 beta: BeamJoy-Revived pit stop support, a dark rubber line you can tune, tyre app and radar for everyone

The first big update since 2.36.1. Motorsport now works with BeamJoy-Revived's pit stops, the rubbered racing line
is dark again on BeamNG 0.40.6, and the tyre app and proximity radar are on for everyone. If you're
coming from **2.16**, everything from the big update is included too: see
[What's new since 2.16.1](../../CHANGELOG.md#whats-new-since-2161-public-beta).

## What's new

- **Works with BeamJoy-Revived's pit stops.** Pit stops come from BeamJoy-Revived, not from this
  mod: you need a BeamJoy-Revived version that has them, and you set up the pit lane in its race
  editor. When a race uses pits, this mod keeps BeamJoy-Revived's pit menu and race screen on, with
  your car's class and PI shown on it. Pit laps don't count for best laps or the qualifying grid. If
  BeamJoy-Revived's experimental tyre changes are on, you can choose a fresh set of the tyres you have
  on. With KTS, a repair-only stop keeps your tyre wear and heat. Pit stops are new, so please tell us
  on Discord how they work for you. Setup and limits: [pit guide](PITS.md).
- **The rubbered racing line is dark again.** On BeamNG 0.40.6 it had turned into a white or light
  grey strip. It now starts dark grey and gets almost black as more cars lap. It sits flat on the
  road and no longer paints onto cars driving over it.
- **Rubber line opacity.** Admins can choose how strongly the line is drawn on each map, from full
  to hidden (Track settings → Rubber). Grip doesn't change.
- **Tyre app and radar on by default.** The first time you drive on a server, the proximity radar
  switches on, and Kagoni's Tyre Simulation tyre app appears at the lower right beside the rev
  counter (when KTS is installed). Move them or switch them off and they stay your way.

## What's fixed

- **Track temperature reaches your tyres properly with KTS.** Before, the tyres also cooled down
  towards the track temperature instead of the air.
- **Brakes cool properly again with KTS** on stock and street brakes. The brake duct settings only
  show when race brakes are fitted, and a duct setting you saved yourself is kept.
- **Getting out and walking** no longer tries to rate you like a car.
- **Race presets** open from the BeamJoy lobby again.
- **Part generation can't get stuck** after an interrupted run.

## For server owners

- **Upgrade from 2.32 or 2.36:** stop the server, back up `Resources/Server/RacePrep/`, unzip the
  new download over your server folder and start it with the start script. Your server rebuilds its
  upgrade parts once, and players download those cars again the first time they join. Server data
  (ratings, drivers, crews, seasons, rules) is kept.
- Tested on BeamNG.drive 0.40.6 with BeamJoy-Revived 2.2.0.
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
