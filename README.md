# Sentinel Mk3 GTR Audio for FiveM

Standalone engine and exhaust audio for the Sentinel Mk3 GTR. The pack includes ignition, gearbox whine, upshifts and downshifts, lift-off pops and a rev limiter.

## Driving preview

Press play and unmute to hear the engine. [Watch on Streamable](https://streamable.com/b7k000)

https://github.com/user-attachments/assets/e0779538-b7c5-4481-8cba-630e9fa6770c

## Installation

`m3gtrheat` runs on FiveM's built-in Lua runtime and native audio system. It needs no framework, database or extra sound resource. You supply the vehicle.

1. Add this line to `server.cfg` before your vehicle resource.

   ```cfg
   ensure m3gtrheat
   ```

2. In the vehicle's `vehicles.meta`, set the audio name inside the entry for your model.

   ```xml
   <audioNameHash>m3gtrheat</audioNameHash>
   ```

3. Refresh the server's resource list, start `m3gtrheat` and restart the vehicle resource. Relaunch FiveM after replacing audio files, then spawn a fresh vehicle.

**Upgrading?** Save your changes to [shared/config.lua](shared/config.lua), replace the whole resource folder and reapply your settings. Keep the scripts, audio banks and metadata from the same release together.

## What to listen for

- **Acceleration** — Each upshift and downshift has its own sound. Gearbox whine fades in from third gear and grows louder through sixth.
- **Lift-off** — Release the throttle at high RPM to hear a short burst of exhaust pops.
- **Reverse** — The reverse whine starts when the car moves backward and stops at rest.
- **Rev limiter** — Hold the car still with the brake or handbrake and apply full throttle. Listen for the click and exhaust pop as the RPM needle dips.

## Configuration

Edit [shared/config.lua](shared/config.lua) and restart `m3gtrheat`. All effects start automatically. The resource registers no console or chat commands.

| Setting | Default | What it controls |
| --- | --- | --- |
| `autoDiscoverModels` | `true` | Finds vehicles assigned to `m3gtrheat` in registered metadata |
| `gearshiftsEnabled`, `gearboxEnabled`, `popsEnabled` | `true` each | Toggles shift sounds, gearbox whine and exhaust pops independently |
| `audibleDistance` | 45 m | Range for nearby vehicle effects |
| `maxTrackedVehicles` | 16 | Maximum matching vehicles tracked per listener |
| `pops.volumeDb` | +6 dB | Volume of shift and lift-off bursts, in whole dB from −12 to +6 |
| `stationaryLimiter.enabled` | `true` | Rev limiter while stopped |
| `movingLimiter.enabled` | `true` | Redline effects while driving and in the air |
| `topSpeedLimiter.enabled` | `true` | Final-gear effects at redline or sustained top speed |

<details>
<summary>Vehicle matching and model overrides</summary>

The server reads registered `VEHICLE_METADATA_FILE` entries from running resources. When a vehicle resource restarts, the server refreshes that resource's cached definitions. A resource-list refresh rebuilds the entire cache. Conflicting audio assignments produce a warning and exclude the model from automatic matching.

If a car already uses this sound but its metadata cannot be discovered, set its model name to `true` in `models`. Use `false` to exclude it. These overrides control the scripted effects. They do not assign the engine sound or change vehicle handling.

The supplied configuration explicitly enables `ig_sentienkmk4gtr` and gives it a gearbox pitch multiplier of `1.44` to compensate for earlier shifts. Remove both entries if that model uses other audio on your server. Other models use `1.0`. Models with `m3gtrheat` in their vehicle metadata are discovered automatically.

</details>

<details>
<summary>Gearbox and limiter tuning</summary>

Gearbox pitch follows road speed using a 0.3305 m wheel radius, a 3.16 final drive and a 2 Hz filter. Forward gain rises from 20% in third to 35% in fourth, 65% in fifth and 100% in sixth and higher. Sixth and higher gears reuse the fifth-gear recording. Reverse defaults to 65%. The forward whine fades in over 1.2 seconds and fades out over 0.35 seconds when shifting below third.

The default redline threshold is 94% normalized RPM at 95% throttle. Each 85 ms cycle dips RPM by up to four percentage points for 35 ms.

- At a standstill, the limiter briefly cuts throttle. In first gear, the engine can rev through an upshift while accelerating. Holding first at redline or revving in the air produces repeated pulses.
- In intermediate gears, one short pulse leaves room for the automatic upshift. Shifting, lifting or dropping below the RPM band rearms it.
- In final gear from 30 m/s, the redline effect pulses while the driver holds full throttle. If acceleration levels off before redline, the top-speed effect can start after 1.4 seconds of steady speed near the estimated maximum on a nearly level road, at 90% RPM and 90% throttle or higher.

The vehicle's handling determines its attainable speed. The driver hears the limiter click locally. The default `pops.drivingLimiterIntervalMs` spaces exhaust pops during intermediate and final-gear pulses by at least 500 ms.

</details>

<details>
<summary>Optional integrations</summary>

- The limiter checks the vehicle state bag named by `nitrousStateKey`. A table with `active = true` suspends cuts during boost. Missing state has no effect. Set `nitrousStateKey = false` to skip this check.
- The local event `m3gtrheat:popPlayed` passes the vehicle and reason when a positional pop starts. A visual effect can listen for this event. No particle effects are included.
- Server scripts can call `exports.m3gtrheat:IsAudioModel(modelHash)` with a signed or unsigned 32-bit model hash.

</details>

<details>
<summary>Audio banks and mix</summary>

| File in `sfx/dlc_m3gtrheat` | Contents |
| --- | --- |
| `m3gtrheat.awc` | Six player engine and exhaust streams |
| `m3gtrheat_npc.awc` | Four distant-vehicle streams |
| `m3gtrheat_aux.awc` | Startup, shutdown, gearbox and shift recordings |
| `m3gtrheat_fx.awc` | Exhaust pops, backfires and the limiter click |

The four REL files in `audioconfig` register the audio banks and sound definitions. Engine and exhaust gains of +15 dB and +18 dB are compiled into the metadata.

GTA handles spatial audio, shift timing and the vehicle's horn, body, tyre and collision sounds.

</details>
