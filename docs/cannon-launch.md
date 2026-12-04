# Cannon launch and snowball run

Map of the launch system for future changes. The code is the source of truth; check it before editing.
Rojo syncs `src/` (client, server, shared). The Mountain and cannon models live in the Studio place, not in Rojo.

## Flow
1. **Server `CannonLaunch`** rigs the cannon, fits the turn limits to the slope, and starts a session when a player walks within `TriggerRadius`. It snaps them beside the cannon (`LaunchBegin`).
2. **Client `LaunchController`** owns the whole client flow and starts `CannonAimer` (A/D aim, `ScoutView` on Q), `TrajectoryPreview` (rings), then `CannonQTE` after the fuse is lit.
3. Client sends the aim on `LaunchAim` (lock = light the fuse), then the needle angle on `LaunchResult`.
4. **Server `fire`** clamps the aim, computes the bonus from the angle, the velocity, and the landing, then broadcasts `CannonFX "Fire"` (Velocity, LandPosition, Tier, Bonus).
5. Clients animate the flight (`LaunchFX`, `CannonPose`, `CameraRig`, `LandingMarker`); server `SnowballRun` takes over the ball on landing and rolls it down the slope.

The server decides everything that matters (bonus, speed, landing). The client only reports aim and needle angle.

## Modules
| File | Role |
|---|---|
| `shared/LaunchConfig` | Every tuning number, tier names/colours, `bonusForAngle`, `multiplierForBonus`, `bonusText`, `markerSize` |
| `shared/CannonAim` | Shared aim maths; `yawLimits`, `clamp`, `fitYawToSlope` (turn limits per cannon) |
| `shared/LaunchTrajectory` | Arc and landing raycast, used by server and preview |
| `shared/CannonFuse`, `shared/Remotes` | Fuse model helpers; the one list of RemoteEvents |
| `server/CannonLaunch`, `server/SnowballRun` | Launch sessions; the ball run |
| `client/CannonAimer`, `ScoutView`, `CannonPose` | Aim input, scout camera, posing the cannon |
| `client/TrajectoryPreview`, `LandingMarker` | Ground rings before and during flight |
| `client/CannonQTE` | Timing ring and live bonus text |
| `client/CameraRig`, `LaunchFX` | Trauma shake, kick, FOV; sounds and effects |

## Decisions and gotchas
- **Aiming is left/right only.** Tilt is off (`PitchMin = PitchMax = 0`) but kept in code for a later upgrade. Each cannon's turn range is fitted so even a full-bonus shot lands `Aim.EdgeMargin` inside the walls, using the Mountain's `HalfWidth` attribute (Studio only; currently 180).
- **QTE bonus is a smooth multiplier, x1.0 to x2.0** (`QTEBonus`, 0.1 steps; full bonus within 14° of the centre; was +0..20% until 2026-12-03). `BonusFeel` makes the live ring grow and glow, ticks as it climbs, scales the fire blast, and flashes on a x2 press. The needle slows to 60% within 20° of the centre (`QTESlow`); server and client both place it with `LaunchConfig.needleAngle`. The shown % comes from `multiplierForBonus`, so it always equals the applied bonus. The coloured tiers only name and colour the result.
- **Aim rings** (`TrajectoryPreview`) are sized by camera distance (`Markers`) and have an AlwaysOnTop `Highlight` so they show through objects. Two coplanar neon rings at one spot z-fight and flicker; the live ring is lifted slightly and only shown during the timing ring.
- **In-flight landing marker** (`LandingMarker`, since 2026-12-03): two thin white rings, inner half the outer (`Markers.Landing`), drawn as AlwaysOnTop `CylinderHandleAdornment`s with `InnerRadius` on an invisible anchor at the server's `LandPosition`, so they stay centred. Outer size is `max(ball width x OuterScale, markerSize(camera distance))`; while the ball is high they are up to `HighGrow` (60%) bigger, easing down with smoothstep of height / highest height to normal at touchdown. `LaunchController` passes a `getBall` callback for the height. "LANDING" text shows only when the spot is off screen. Replaced the tier-coloured neon disc, Highlight and arrow.
- **Snowball steering** sets a target sideways speed and eases toward it, leaving downhill speed and mass alone so hits keep their weight.
- **Chase camera** turns back to `Config.Downhill` after landing. There is no free look on the cannon camera.
- **Shake** is trauma-based (shake = trauma squared) plus a damped spring `kick`, so stacked hits stay under the caps.
- Rojo sometimes misses edits: compare `#Source` in Studio to the file before playtesting. The Edit datamodel is unavailable while Play runs.

## Prototype: distance tilt and reach band (branch `prototype/tilt-reach-band`)
- W/S (stick or drag up/down) tilts the barrel down to `Aim.PitchMin` (-14). On this downhill slope the angle alone barely changes the distance (full tilt about -10 studs), so `CannonAim.power(pitch)` also eases launch speed to `Aim.TiltPower` (0.6) at full tilt: a straight shot lands about 178-232 studs out, full tilt about 92-113. Server shot, preview and the turn-limit fit all use `CannonAim.power`.
- `Markers.ReachBand`: a faint strip on the ground from the +0% landing to the +20% landing while aiming; the live ring slides along it during the timing ring.
- Compare against the old behaviour: `PitchMin = 0` (left/right only) and `ReachBand = false`.
- **Aim camera turns with the live aim.** The landing preview only recomputes ~15 times a second, so the aim camera takes the landing's distance and height but its direction from the current yaw (`CannonAimer` `aimShot`). Using the landing point directly made the camera turn in 15 Hz steps, which read as choppy rotation.
