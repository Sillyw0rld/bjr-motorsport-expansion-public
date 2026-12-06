# Roadmap

BJR:ME is an open beta. Priorities follow player/server reports and race-night
findings; nothing planned below has a fixed date.

## Done in the current beta

- **BJR event integration:** phase weekends share one lobby, with race-only
  results and BJR-owned timing/penalties. This needs a phase-enabled BJR build;
  released BJR 2.0.1 does not have phases.
- **BJR pit integration:** native pit controls and fuel rules, fresh fitted-compound
  tyre sets, repair-only KTS state preservation, and pit laps excluded from Motorsport
  best laps. Requires a compatible development build; multiplayer checks pending.
- **Competition:** verified/class Rivals, weekly targets, lap ghosts, awards,
  presets/spec cars, live race-gap estimates, shared tunes and fuel strategy.
- **Progression:** licences, XP/levels, medals with provisional confirmation,
  achievements, titles and reward cards.
- **Crews and seasons:** persistent membership, driver/crew standings, Hall of
  Fame, history and driver cards; rival inboxes and ghost-chase buttons.
- **Smaller Linux packages and repaired updates:** unnecessary debug data is
  removed and the installer accepts the support files added with competition.

Implemented does not mean every feature is live-tested. See
[current status](docs/STATUS.md) for what still needs a real multiplayer session.

## Next up

- **Open beta feedback:** fix reports from other servers and setups.
- **Race nights on the maintainer's server:** exercise weekends on a compatible
  BJR build, the HUD, caps, marbles and the new competition/progression features.
- **Screenshots:** refresh the HUD, vehicle selector and before/after dyno; take
  the new feature shots marked in the README.

## Planned

- **Rate new cars while loading:** new or changed cars get their PI while the game loads, instead of
  waiting for an idle staff player's game to rate them in the background.
- **Upgrades for car mods:** other car mods (not Automation) get the same upgrade
  path as BeamNG's own cars: their own factory parts plus generated Sport/Race
  brakes, weight-reduction stages and tyre compounds, from an automatic in-game
  check of each car. Their PI comes from the rating formula (shown as
  estimated), and each generated part must pass automatic checks before it is
  offered; cars with unusual layouts are skipped.
- **More upgrades for BeamNG's own cars:** improve tyre PI and model coverage,
  then aero kits with suitable visible parts and engine stages. See
  [factory parts](docs/distribution/NATIVE-FACTORY-PARTS.md).
- **Tyre compound accuracy in PI:** measure the full compound range for each
  Automation car using its actual tyre type rather than an average.
- **Same-PI track tests:** compare Automation and BeamNG cars at the same PI on
  real circuits.
- **First stable release:** after the beta has run on more servers.

## Long-term ideas (not scheduled)

- **AI drivers in multiplayer:** a few friends could race together with AI
  cars filling the empty grid spots, starting on West Coast USA. This is only
  an idea for now; we first need to find out whether BeamMP can run AI cars
  well enough. Servers that don't use it would not change.

## Known limitations

See [current status](docs/STATUS.md) for phase-build requirements, Rivals
verification limits, native tyres, data recovery and live checks. Factory
engine swaps/induction and other factory parts still follow their own upgrade
caps; they do not acquire Street/Sport/Race labels. X class remains for extreme
builds. Players reconnect to receive changed mods.

## Ideas and requests

Share ideas and faults on [Discord](https://discord.gg/m6urHk6EAK). Rating or
performance changes need reproducible evidence; see [Contributing](CONTRIBUTING.md).
