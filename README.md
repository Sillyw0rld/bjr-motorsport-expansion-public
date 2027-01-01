<p align="center"><img src="docs/artwork/banner.png" alt="BeamJoy-Revived: Motorsport Expansion" width="800"></p>

**BJR:ME turns a BeamMP server into a motorsport server.** Every car gets a class and a
performance number, like in Forza. You can upgrade and tune your car, race in fair classes, and drive
on a track that gets grippier as people lap it. It runs on top of
[BeamJoy-Revived](https://github.com/foodcache3/BeamJoy-Revived).

**[⬇ Download](https://github.com/Sillyw0rld/bjr-motorsport-expansion-public/releases/latest)** ·
**[Install guide](docs/distribution/INSTALLATION.md)** ·
**[Picture gallery](https://github.com/Sillyw0rld/bjr-motorsport-expansion-public/tree/main/docs/artwork/menus)** ·
**[Discord](https://discord.gg/m6urHk6EAK)**

![Vehicle selector with class and PI ranges](docs/screenshots/vehicle-selector-pi.webp)

> **Open beta.** Things can still change between versions. The [changelog](CHANGELOG.md) lists
> what's new and the [roadmap](ROADMAP.md) what's next.

Created by Sillyw0rld.

## New here?

**I want to play.** You don't install anything. Join a BeamMP server that runs BJR:ME and the game
downloads it for you. Then:

1. Open BeamJoy-Revived's menu and choose **Motorsport**.
2. Pick a car. Its badge shows the class and PI.
3. Upgrade it, tune it, or go straight to a race and press **Ready**.

**I run a server.** With BeamJoy-Revived 2.3.0 or newer, type this in the server console and restart:

```text
bj plugin install bjrme
```

See [Hosting a server](#hosting-a-server) for the other ways to install it.

## What you get

*The menu pictures use sample drivers and races. Your version may look slightly different.*

### Fair classes for every car

Every car gets a **class letter** (E, D, C, B, A, S, R, P, X, from slowest to fastest) and a **PI
number** (100–999). PI stands for Performance Index: the higher the number, the faster the car. Limit
a race to one class and everyone drives a car of similar speed.

- The vehicle selector shows the class and PI range of each model. Open the model to see the
  number for each version of the car.
- PI comes from how the car accelerates, brakes and corners, checked against real laps in the game.
- **Parts change PI, tuning doesn't.** Adjusting your setup never moves you into another class.

### Upgrade your car

![Engine packages for an Automation car, with the dyno](docs/screenshots/upgrades-workshop.webp)

**Automation cars** (cars made in the game Automation) get the full workshop:

- **Engine:** intake, exhaust, ECU, camshaft, forged internals, bigger displacement, turbos,
  superchargers and cooling. You can also swap in a different engine.
- **Tyres:** road tyres to race slicks, and wider tyres.
- **The rest:** brakes, aero, weight reduction, and front, rear or all-wheel drive.

A **dyno** shows what engine parts do to your power, and each part has a short guide. Every engine
has a realistic limit: a small one has lots of room to grow, one that already makes huge power doesn't.
Want to go much faster? Swap the engine.

**BeamNG's own cars and car mods** can use the factory parts that fit them. Some also get lighter
bodies, upgraded brakes, or Sport and Race engine stages. Which ones you see depends on the car and on
[how the server is set up](docs/distribution/INSTALLATION.md#beamng-cars-and-mods).

![Engine options for an ETK I](docs/screenshots/upgrades-dyno.webp)

### Set up your car

![Gearing setup](docs/screenshots/setup-gearing.webp)

Tyre pressure, gearing, alignment, springs, damping, anti-roll bars, aero, brakes, differential and
fuel. Race parts unlock more sliders. Save your setups and load them later.

### Start a race

![Start a race with a server preset](docs/screenshots/start-race-presets.webp)

Pick a track and one of the server's **presets**, for example "Stock Cup" or "B-class road cars",
then press **Open race lobby**. The preset sets the rules for you. In the lobby, check your car and
press **Ready**. Other drivers join through BeamJoy-Revived.

### Race weekends

Practice, qualifying, then the race. Qualifying decides the starting grid. Any driver with permission
can start a weekend.

### Challenges and rivals

![Challenges](docs/screenshots/challenges.webp)

Daily and weekly challenges, plus leaderboards for every track and class: best lap, sectors, speed
trap, tyre saving, clean driving and more. Race another driver's **ghost car**, and get a notice when
someone beats your time. The server checks the laps, which helps keep the boards honest.

### Licences, crews and seasons

![Driver card](docs/screenshots/driver-card.webp)

Racing earns you XP, medals, achievements and **licences**. Click a driver's name to see their card.
Start a **crew** with your friends and race for the season table.

### A track that changes

![Track settings: rubber, wind and weather](docs/screenshots/track-settings.webp)

- A dark **rubber line** builds up lap by lap and gives more grip. Off the line there are
  **marbles** (bits of tyre rubber) that cost grip.
- **Track temperature** follows the sun, clouds and rain.
- **Wind and weather** can be set for the whole server.

Track grip and tyre compounds work through the optional
[Kagoni's Tyre Simulation](#optional-mods) mod.

### On your screen while you race

Position, gaps, sector times, penalties and the session clock, plus a timing tower and a radar that
warns you about cars beside you. Switch each one on or off with the **gear icon** at the top of the
Motorsport window.

**[See every menu in the picture gallery →](https://github.com/Sillyw0rld/bjr-motorsport-expansion-public/tree/main/docs/artwork/menus)**

## Hosting a server

### What you need

- A **BeamMP server** on 64-bit Windows or Linux. Use version 3.9.4 or newer for the Challenges
  leaderboards.
- **[BeamJoy-Revived](https://github.com/foodcache3/BeamJoy-Revived/releases/latest)**, installed first
  and working. We recommend 2.3.0 or newer.
- **BeamNG.drive 0.40 or newer** for you and your players (tested on 0.41.0).

You don't need Python or Automation on the server.

> **Good to know:** BJR:ME comes with its own parts builder, a small program that runs on your server
> and makes the upgrade parts for your Automation cars and car mods. Many of BeamNG's own cars come
> with ready-made parts, and the builder
> [can make more for them too](docs/distribution/INSTALLATION.md#beamng-cars-and-mods). Players never
> download the program, only the finished parts.

### Install from the server console

This is the quickest way. It needs BeamJoy-Revived 2.3.0 or newer.

1. Type `bj plugin install bjrme` in the server console.
2. Restart the server. It builds the upgrade parts for your Automation cars and car mods in the
   background, which takes a few minutes the first time.
3. When the console asks, type `reloadmods`.

> **Use this command for the first install only.** Running it again starts BJR:ME fresh, without your
> drivers, ratings, seasons and rules. To update, see
> [Updating BJR:ME](docs/distribution/INSTALLATION.md#updating-bjrme).

### Or install from a download

1. Stop your server and download the **Play** version for your system from the
   [latest release](https://github.com/Sillyw0rld/bjr-motorsport-expansion-public/releases/latest):
   `bjrme-play-windows-x64.zip` or `bjrme-play-linux-x64.zip`.
2. Unzip it into your **BeamMP server folder**. It doesn't change any BeamJoy-Revived file.
3. Start the server with `start-bjrme-server.cmd` (Windows) or `./start-bjrme-server.sh` (Linux). The
   first start builds the upgrade parts and takes a few minutes. Later starts are quick.

With this version, `bjrme update` in the server console downloads new versions for you.

**Play or Custom?** Pick **Play** if you're not sure: it includes 18 swap engines and the front, rear
and all-wheel-drive conversions. **Custom** leaves those out, for servers that want to
[add their own engines](docs/distribution/CUSTOM-DONORS.md).

### Optional mods

These aren't included. If you installed from the download, type the command in the server console and
the mod installs at the next start. Otherwise the command gives you the mod's page.

| Mod | What it adds | Command |
| --- | --- | --- |
| [Kagoni's Tyre Simulation](https://www.beamng.com/resources/kagoni%E2%80%99s-tyre-simulation.39079/) by Kagoni | Tyre heat and wear. **Recommended:** BJR:ME's tyre compounds and track grip work through it. | `bjrme get kts` |
| [Fluid Spill Mod](https://www.beamng.com/resources/fluid-spill-mod.38681/) by Dirt 2 | Oil, coolant and fuel spills | `bjrme get fluidspill` |
| [Dynamic Damage Particles](https://www.beamng.com/resources/dynamic-damage-particles.38670/) by samllea1 | Debris from crashes | `bjrme get ddp` |

Put your Automation car mods in `Resources/Client/`, like any other BeamMP car mod. BJR:ME builds the
upgrades for them.

### Good to know

- **Settings:** who can change rules, race presets, seasons and more are in the window under
  **Motorsport settings**.
- **Race weekends and pit stops** use BeamJoy-Revived's own practice, qualifying and pit lane. Those
  come with BeamJoy-Revived 2.1.1 and newer. Pit stops need a pit lane set up in its race editor; see
  the [pit guide](docs/distribution/PITS.md).
- **On BeamJoy-Revived 2.0.1**, weekends still work in a simpler **classic mode**: BJR:ME times
  practice and qualifying, and the race is a normal BeamJoy-Revived race.
- **Your host starts the server for you?** That works too. See the
  [install guide](docs/distribution/INSTALLATION.md#if-your-host-starts-the-server-for-you).

### Guides

[Install and update](docs/distribution/INSTALLATION.md) ·
[Everyday use and console commands](docs/distribution/USAGE.md) ·
[Pit stops](docs/distribution/PITS.md) ·
[Your own swap engines](docs/distribution/CUSTOM-DONORS.md) ·
[What's been tested](docs/STATUS.md) · [All documentation](docs/README.md)

For the curious: [how PI works](docs/methodology/PI-AND-CLASSES.md),
[how the upgrades are made](docs/methodology/CONVERSIONS.md),
[how changes are tested](docs/methodology/TESTING.md) and
[how it came together](docs/AUTHORSHIP.md).

## How it started
BJR:ME started as something I built for myself and my friends. We race Automation cars on our own
BeamMP server most weekends, and I wanted a more curated racing experience than free-for-all
lobbies: cars grouped into fair classes, real upgrade paths like in Forza, proper race procedures,
and a track that changes as you drive on it. It began as a small race-preparation window and grew
from there, one race night at a time, into the expansion it is now. I'm sharing it so other servers
can race the same way.

   -Sillyw0rld

## Contributing
Found a bug or have a question? Report it on the [Discord](https://discord.gg/m6urHk6EAK). Contributions are welcome: please
read [CONTRIBUTING.md](CONTRIBUTING.md) and [GOVERNANCE.md](GOVERNANCE.md) first. Performance and
rating changes need reproducible evidence.

## Credits
| Project / people | Contribution |
| --- | --- |
| [BeamJoy-Revived — Captain Nugget / foodcache3 and contributors](https://github.com/foodcache3/BeamJoy-Revived) | Multiplayer framework this expansion runs on. BJR:ME works through BJR's plugin API and adds nothing to BJR's own folders. |
| [BeamJoy — my-name-is-samael and contributors](https://github.com/my-name-is-samael/BeamJoy), including [BeamJoy-sandbox](https://github.com/my-name-is-samael/BeamJoy-sandbox) | Original project and upstream lineage continued by BeamJoy-Revived. |
| [Kagoni Tyre Simulation — Kagoni](https://www.beamng.com/resources/kagoni%E2%80%99s-tyre-simulation.39079/) | Optional tyre simulation; integrated unmodified through its public interfaces. Installed separately. |
| [Fluid Spill Mod — Dirt 2](https://www.beamng.com/resources/fluid-spill-mod.38681/) | Optional oil, coolant and fuel spills, with its own BeamMP server plugin. Installed separately; BJR:ME contains none of its code. |
| [Dynamic Damage Particles — samllea1](https://www.beamng.com/resources/dynamic-damage-particles.38670/) | Optional crash debris. Its debris technique inspired BJR:ME's tyre debris; no code is shared. Installed separately. |
| [BeamMP team and contributors](https://beammp.com/) | Multiplayer platform and server/client transport. Installed separately. |
| [BeamNG GmbH and the BeamNG.drive team](https://www.beamng.com/) | Game, vehicle physics, native vehicles/parts and modding interfaces. Installed separately. |
| [Camshaft Software / Automation team](https://automationgame.com/) | Vehicle/engine design and BeamNG export tools used to create the Automation cars and donor exports. |
| Vehicle and mod authors | The installed cars from which compatible upgrades are generated. Their models, sounds and source assets remain their work. |

Design inspiration, development tools and more: [CREDITS.md](CREDITS.md). Legal notices: [NOTICE](NOTICE).
