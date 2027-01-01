# Installing BJR:ME on your server

This guide is for server owners. Players don't install anything: BeamMP
downloads BJR:ME for them when they join.

## What you need

- A **BeamMP server**, version 3.9 or newer (3.9.4 or newer for Challenges
  laps), on **64-bit Windows or Linux**.
- **BeamJoy-Revived**, already installed and working on that server. We recommend
  2.3.0 or newer. The oldest that works is 2.0.1, with simpler race weekends and
  no pit stops.
- **BeamNG.drive 0.40 or newer** (tested on 0.41.0) for you and your players.

You don't need Python, pip or Automation on the server.

## Which download?

| Your server runs | Download |
| --- | --- |
| Windows | `bjrme-play-windows-x64.zip` |
| Linux | `bjrme-play-linux-x64.zip` |

**Play** is the one for most servers. It includes the swap engines and the
front, rear and all-wheel-drive conversions, so everything works straight away.
The **Custom** downloads (`bjrme-custom-…`) leave those out, for servers that
want to add their own engines. See [adding your own swap engines](CUSTOM-DONORS.md).

## Install

1. **Stop your BeamMP server.**

2. **Updating from an older BJR:ME? Back up two folders first.**
   Skip this step on a fresh install.
   - `Resources/Server/RacePrep/`: your rules, ratings, drivers and
     championships.
   - `BJRME-donors/custom/`: your own swap engines, if you added any.

3. **Unzip the download into your BeamMP server folder.** That's the folder
   with `BeamMP-Server` (or `BeamMP-Server.exe`) and `ServerConfig.toml` in it.
   The zip has no folder of its own, so everything lands in the right place:

   ```text
   your BeamMP server folder/
   ├── BeamMP-Server(.exe)           already there
   ├── ServerConfig.toml             already there
   ├── start-bjrme-server.cmd        new: the launcher (start-bjrme-server.sh on Linux)
   ├── bjrme-generator/              new: builds the upgrade parts
   ├── BJRME-donors/                 new: swap engines and drivetrains
   ├── docs/                         new: these guides
   └── Resources/
       ├── Client/BJR_RacePrep.zip   new: the mod players download
       └── Server/RacePrep/          new: the server plugin and its data
   ```

   BJR:ME doesn't change any BeamJoy-Revived file.

   **On Linux**, unzip with the `unzip` command so the launcher can still run.
   If you used another tool and the launcher won't start, run this in the
   server folder:

   ```sh
   chmod +x start-bjrme-server.sh bjrme-generator/bjrme-generator
   ```

4. **Put your Automation car mods in `Resources/Client/`**, where BeamMP car
   mods always go. These are the cars BJR:ME builds upgrades for.

5. **Start the server with the launcher**, not with `BeamMP-Server`:
   - **Windows:** double-click `start-bjrme-server.cmd`.
   - **Linux:** run `./start-bjrme-server.sh` in the server folder.

   The launcher builds the upgrade parts for your cars, then starts BeamMP
   itself. **The first start takes a few minutes.** Later starts only build
   parts for new or changed cars, so they're quick. BeamMP still uses your
   normal `ServerConfig.toml`.

6. **Join the server.** Players get the mod automatically when they join.

> **Your server program has another name or is in another folder?** Give the
> launcher its path:
>
> - Windows: `start-bjrme-server.cmd D:\BeamMP\BeamMP-Server.exe`
> - Linux: `./start-bjrme-server.sh /opt/beammp/BeamMP-Server`
>
> You can run the launcher from any folder. It always works on the server
> folder it sits in.

## Install from the server console

BeamJoy-Revived 2.3.0 and newer can install BJR:ME for you:

1. Type `bj plugin install bjrme` in the server console.
2. Wait until the console says it's installed, then restart the server.
3. BJR:ME now builds the upgrade parts for your Automation cars and car mods
   in the background. The first time takes a few minutes.
4. When it's done, the console asks you to type `reloadmods`. Players who join
   after that get the new parts.

> **Good to know:** the parts are made by BJR:ME's own parts builder, a small
> program that comes with the plugin and runs on your server. You'll find it in
> `Resources/Server/RacePrep/generator/`. Players never download it, only the
> finished parts.

This installs the same as the **Play** download, swap engines included, except
the launcher. You start the server the way you always did, and BJR:ME looks for
new cars at every start. Without the launcher, two console commands work
differently:

- `bjrme update` tells you about a new version, and you
  [install it yourself](#updating-bjrme);
- `bjrme get` gives you the optional mod's page instead of downloading it.

**If you installed 2.41.0 or older this way,** you got the version without the
parts builder. Stop the server and unzip `bjrme-beamjoy-plugin.zip` from the
[download page](https://github.com/Sillyw0rld/bjr-motorsport-expansion-public/releases/latest)
into the server folder. Your drivers, ratings and settings stay.

**If you used the zip download before,** your server folder still has the old
launcher and parts builder. Start the server directly from now on, not with
`start-bjrme-server`. You can delete these leftovers while the server is
stopped:

- the `bjrme-generator` folder
- `bjrme-release.json`
- `start-bjrme-server.sh` or `start-bjrme-server.cmd`

Keep the `BJRME-donors` folder if you added your own engines to it.

**To switch to the launcher later,** stop the server, unzip the **Play** download
for your system into the server folder and start with the launcher, as in steps 3
to 5 of [Install](#install). Your data stays then too.

**Use `bj plugin install bjrme` for the first install only.** Running it again
replaces the whole `Resources/Server/RacePrep/` folder, so BJR:ME starts without
your drivers, ratings, seasons and rules. If that happened, your old folder is
still there: stop the server and look in `Resources/Server/BeamJoyData/plugins/`
for a folder starting with `backup-bjrme-`. To update, see
[Updating BJR:ME](#updating-bjrme).

## If your host starts the server for you

Some hosting panels start `BeamMP-Server` themselves, so you can't use the
launcher. BJR:ME still works:

1. Start the server as usual.
2. BJR:ME builds the upgrade parts in the background while the server runs.
3. When it's done, the console asks you to type `reloadmods`. If the server
   runs inside tmux, BJR:ME types it for you.
4. Players who join after that get the new parts. Players who were already on
   the server need to rejoin.

**Only the launcher installs downloads.** BJR:ME updates you downloaded with
`bjrme update`, and optional mods you downloaded with `bjrme get`, wait until
the server is started with the launcher. If your panel lets you change the start
command, set it to the launcher. If it doesn't, stop the server, run the launcher
once, and stop it again after BeamMP has started.

## Adding or changing cars later

1. Stop the server.
2. Add or remove car mods in `Resources/Client/`, or your own swap engines in
   `BJRME-donors/custom/` (see [adding your own swap engines](CUSTOM-DONORS.md)).
3. Start the server with the launcher again. It only rebuilds the parts that
   changed.
4. Players get the changed parts when they join again.

## BeamNG cars and mods

The workshop lists compatible factory parts. The expansion also includes parts for
selected cars. For other supported models, the builder reads the vehicle files it
can find and generates upgrades for compatible parts. Some cars get fewer choices.

- For mods, keep the original vehicle ZIP in `Resources/Client/`.
- To generate extra options from your own installed BeamNG cars, set the
  `RACEPREP_NATIVE_SOURCES` environment variable for the launcher to a local
  folder containing the vehicle ZIPs and `common.zip`. Keep the originals
  outside the server download folder. Leave the variable set on later starts.
- Use the check below before rebuilding. A listed car can still have parts that
  are unsuitable for an upgrade. The car must also pass the engine check in game.

The generated options can include Sport and Race engines, brakes and lighter
body parts. Factory tyres remain available where they fit. New generated tyre
compounds are still awaiting rating checks.

## Check for changes without starting the server

From the server folder:

- Windows: `bjrme-generator\bjrme-generator.exe --beammp . --check`
- Linux: `./bjrme-generator/bjrme-generator --beammp . --check`

If you installed with `bj plugin install bjrme`, the program is in
`Resources/Server/RacePrep/generator/`, in the `windows` or `linux` folder.

It lists the parts that would be built and changes nothing. Leave out `--check`
to build the parts without starting BeamMP. Add `--verbose` for more detail.

**Never build parts by hand while the server is running.** Stop it first.

## Updating BJR:ME

Type `bjrme update` in the server console. It downloads the new version and
installs it the next time you start the server with the launcher. See the
[usage guide](USAGE.md#beammp-console-commands) for all console commands.

If you installed with `bj plugin install bjrme`, `bjrme update` only tells you
whether there's a new version. To install it, stop the server, unzip the new
`bjrme-beamjoy-plugin.zip` from the
[download page](https://github.com/Sillyw0rld/bjr-motorsport-expansion-public/releases/latest)
into the server folder and start the server again. If you use the launcher, keep
to `bjrme update` instead.

Updates never touch your own swap engines in `BJRME-donors/custom/`, your
settings, or your rules, ratings and history.

## When something goes wrong

- **The launcher stops with an error and BeamMP doesn't start.** The message
  names the file or car that caused it, for example a broken car export or a
  folder BJR:ME can't write to. Fix that file, or restore your backup, and start
  again. Nothing changes until a build finishes, so the previous parts stay as
  they were.
- **"Server launcher is already active, or was interrupted".** A server or a
  parts build is still running, or one crashed. Make sure no BeamMP server and no
  `bjrme-generator` is still running. Only then delete these folders, if they
  exist:
  - `Resources/Server/RacePrep/updater/server-session.lock`
  - `Resources/Server/RacePrep/updater/generation.lock`

  Never delete them while a server is running.
- **You want to rebuild all parts from scratch.** Delete
  `Resources/Server/RacePrep/updater/generation-state.json`. That's safe; the
  next start just takes as long as the first one.
- **Don't edit the built parts by hand.** The next build replaces them.

## For advanced setups

- **Running the server as a service** (for example with systemd): make the
  launcher the service's main program, and let stopping the service end the
  whole process group. On systemd, the default `KillMode=control-group` does
  that.
- **Extra arguments for BeamMP:** start the parts builder directly and pass each
  argument with `--server-arg=`. For example:

  ```sh
  ./bjrme-generator/bjrme-generator --beammp . --server ./BeamMP-Server --server-arg=<argument>
  ```

  Repeat `--server-arg=` for each argument.

## How it works

Many of BeamNG's own cars come with ready-made parts in the download. The rest
are made on your server by the parts builder, for the cars you have. Before each
start it checks the bundled swap engines, finds your Automation cars and car
mods, and compares them with the last build. If nothing changed,
it doesn't rewrite anything. If a car changed, it rebuilds that car's parts.
Changing a tyre compound's source car also rebuilds the cars that use that
compound, and a tested engine pair is always rebuilt together. Missing or
damaged built files are repaired.

New parts go into `Resources/Client/BJR_RacePrep.zip` only once the whole
build has passed its checks, and the old file is replaced in one step. A failed
build or a crash never leaves a half-written file behind; the next start simply
builds again. Nothing runs Python at runtime.

When you use the launcher, the build finishes before BeamMP loads its mod list,
so you never need `reloadmods`. The server plugin sees that the launcher already
built the parts and doesn't build them a second time.

For what has been tested, see the [validation report](VALIDATION.md).
