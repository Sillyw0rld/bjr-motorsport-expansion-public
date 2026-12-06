# Circuit pits with BJR:ME

This integration needs a BeamJoy-Revived development build with the public pit and
experimental tyre APIs. Released 2.0.1 and earlier development builds keep their
existing behaviour. Read the **Pits** capability lines in the server console:
the pit work arrived without changing the server/client build numbers.

Configure the lane in **BJR's race editor**: PIT IN, PIT OUT and a box for every grid
slot, on a circuit. Configure service, required stops, tow, start fuel and phase rules
in BJR's own race settings. Use BJR's start/phase editor when changing those options;
Motorsport's quick weekend button does not add another pit-settings editor.
A race without a usable pit lane behaves as before.

In a pit-enabled race, BJR:ME leaves **BJR's native race HUD** visible, including
its Pit / Tow / Retire actions, lane warnings and stop progress. Your frozen
class/PI badge also appears there through BJR's result-field API. The usual
Motorsport HUD and tower remain in use for races without pits. BJR's own HUD
layout setting still applies; enable it in BJR if you previously turned it off.
Fuel strategy remains a measurement aid; BJR performs the actual service.

BJR owns lane speed limiting, ghosting, box detection, fuel, repair time, required
stops, towing and penalties. BJR:ME does not send a second service request, reset
the car itself, or add BJR's penalties again. Its grid fuel restoration yields
to BJR in pit races, including the phase's starting-fuel percentage.

## Experimental tyres

BJR's **Config > General > Pits > Experimental tyre changes** is off by default.
With it enabled, and the race allowing tyres, the native pit menu offers Keep or
**Fresh fitted compound**. The latter inherits BJR's configured tyre-change time.
It fits a fresh set of the compound already on the car: no part, width, compound,
class or PI change. No soft/hard allocation or compound switching is introduced.
Other plugins remain responsible for their own tyre options.

When KTS is installed and exports `forzaRewindCaptureState` and
`forzaRewindRestoreState`, BJR:ME uses those public functions through BJR's
`onBJPitServiceStart` / `onBJPitServiceDone` vehicle hooks to keep both tyre wear
and temperature through a repair-only stop. A fresh-tyre stop keeps the normal
fresh reset state. KTS is optional; builds without that state API cannot preserve
KTS wear on a repair-only reset (reported in the integration status).

The service hooks are BJR's experimental-tyre hooks. With experimental tyres off,
a BJR repair remains the stock full reset, tyres included. BJR's experimental
shape-preserving reset has a known upstream damage-restoration discrepancy; it
has not become a validated damage simulation by installing this integration.

## Lap eligibility and evidence

BJR excludes the lap touching the lane and the following lap from its best laps
and leaderboard, while retaining their race time. BJR:ME now keeps that rule for
its own fastest lap, theoretical sectors and qualifying grid too, even with
Motorsport track limits disabled. Public pit-entry/session evidence is keyed by
session, phase and racer key, so a reconnect does not mix drivers or phases.

Source review: upstream `5210ec5f8736934b71899858b9aaa5205fc5b696`, matching the
installed server and client files byte for byte (server 2488, client 2761).
**Real multiplayer pit service still needs checking**:
entry/exit, a fuel stop, repair-only KTS state, fresh fitted tyres, required-stop
and speeding penalties, tow, and a weekend phase transition. Offline tests do not
establish the timing or damage restoration of the native service in game.
