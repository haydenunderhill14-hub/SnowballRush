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
| `client/SmoothBall` | Draws your own ball smoothly (unwelds the mesh locally, moves it every frame before the camera) |
| `client/WindRings` | Wind rings and trail in flight, synced to the shown flight time |

## Decisions and gotchas
- **Aiming is left/right only.** Tilt is off (`PitchMin = PitchMax = 0`) but kept in code for a later upgrade. Each cannon's turn range is fitted so even a full-bonus shot lands `Aim.EdgeMargin` inside the walls, using the Mountain's `HalfWidth` attribute (Studio only; currently 180).
- **QTE bonus is a smooth multiplier, x1.0 to x2.0** (`QTEBonus`, 0.1 steps; full bonus within 6° of the centre, so x2 shows within about 10.5° each side after rounding (was 14°, about 18°, which made x2 easier than any other step; 2026-12-04); was +0..20% until 2026-12-03). `BonusFeel` ticks as it climbs, scales the fire blast, and flashes on a x2 press. The needle slows to 70% within 20° of the centre (`QTESlow`, was 60%). Timing windows: x2 about 0.09 s, each lower step about 0.08 s (both sides together); server and client both place it with `LaunchConfig.needleAngle`. The shown % comes from `multiplierForBonus`, so it always equals the applied bonus. The coloured tiers only name and colour the result.
- **Landing marker = two white rings** (`LandingMarker.newRings`, 2026-12-04), the only ground marker: no coloured tier rings. Inner ring is half the outer (`Markers.Landing.InnerShare`) with a thinner line (`InnerLineWidth` 0.05 vs `LineWidth` 0.1 of the outer radius). Normal outer size is `normalRadius` = max(ball width x `OuterScale`, `markerSize(camera distance)`). `TrajectoryPreview` draws them on the x2 landing and keeps them there through the timing ring (no sliding and no multiplier label on the ground since 2026-12-04, at Hayden's request; the multiplier lives only in the timing ring UI). Pre-shot they are `HighGrow` (35%) bigger; on fire the preview drops its rings and `LandingMarker.show` takes over on the server's real `LandPosition`, shrinking with smoothstep of height / highest height to normal at touchdown (`getBall` callback from `LaunchController`). The drawn size only ever shrinks (`current = min(current, target)`): the camera-distance part of the size grows when the chase cam pulls back near landing, which made the rings swell just before touchdown. It is also capped so its on-screen width never grows: the chase cam closes in on the spot faster than the rings shrink in studs, which read as a "bounce" before landing, worst on turned shots (measured 28 px to 41 px wide). The landing camera punch (`LandFov` -5 zoom plus `LandKick` nod down) also made them *look* bigger on screen at touchdown, so `show` takes the touchdown time (`LaunchTime + FlightTime`) and over the last `VanishTime` (0.35 s) shrinks them to `VanishTo` (40%) and fades them out, gone by impact. If the run ends early, `stop()` shrinks to half while fading over 0.3 s. "LANDING" text shows only when the spot is off screen.
- **Ring drawing gotchas:** each ring is a circle of short white `BoxHandleAdornment`s (64 outer, 48 inner, AlwaysOnTop). A `CylinderHandleAdornment` with `InnerRadius` did not show up, and SurfaceGui/BillboardGui do not appear in Studio MCP screenshots, so they can't be checked that way. Studio screenshots also go stale when the viewport stops redrawing: verify ring sizes from the adornments instead.
- **Smooth ball path** (2026-12-03). Three fixes, measured in Studio per rendered frame:
  - The flight step is a `BindToRenderStep` at `Camera - 2` (was `RenderStepped`, which runs *after* bound functions, so the chase cam at `Camera + 1` aimed at last frame's ball). The shown flight time steps by frame `dt` and leans toward server time (`SmoothBall.ClockPull`), instead of reading the clock mid-frame.
  - **Landing hand-off:** the client used to park the ball on `LandPosition` until the server's `SnowballRun.land` (unanchor + `SetNetworkOwner`) arrived, a visible stall (174 → 0 → lurch studs/s). Now our ball keeps rolling with the exact landing velocity the server uses (`velocityAt` projected on the slope × `LandingSpeedKeep`), raycast onto the ground, for up to `MaxLandingGap`; when `Anchored` replicates false we own it, so the client writes that position, velocity and spin into the physics ball. Touchdown point unchanged.
  - **Rolling:** physics moves in 240 Hz steps that don't divide the frame time, so the raw ball alternated ~80/135 studs/s at ~100 fps. `SmoothBall` disables the mesh's weld *on this client only* (server weld intact, others unaffected), anchors the mesh locally and moves it each frame at `Camera - 1`: exact `set()` in flight, otherwise ball velocity + pull toward the physics ball (`Pull` 12, snaps past `SnapDistance`). The chase cam follows the drawn position. Result: drawn speed steady ±2%.
- **Ball outline** (`LaunchConfig.BallOutline`): Highlight on the mesh, outline only, transparency 0.6 from launch until the ball is destroyed.
- **Snowball steering** sets a target sideways speed and eases toward it, leaving downhill speed and mass alone so hits keep their weight.
- **Chase camera** turns back to `Config.Downhill` after landing. There is no free look on the cannon camera.
- **Shake** is trauma-based (shake = trauma squared) plus a damped spring `kick`, so stacked hits stay under the caps.
- Rojo sometimes misses edits: compare `#Source` in Studio to the file before playtesting. The Edit datamodel is unavailable while Play runs.

## Prototype: distance tilt and reach band (branch `prototype/tilt-reach-band`)
- W/S (stick or drag up/down) tilts the barrel down to `Aim.PitchMin` (-14). On this downhill slope the angle alone barely changes the distance (full tilt about -10 studs), so `CannonAim.power(pitch)` also eases launch speed to `Aim.TiltPower` (0.6) at full tilt: a straight shot lands about 178-232 studs out, full tilt about 92-113. Server shot, preview and the turn-limit fit all use `CannonAim.power`.
- **Turn limits depend on tilt** (branch `feature/tilt-aware-turn`, 2026-12-04). `CannonAim.fitYawToSlope` fits a `rig.YawTable` row per 1 deg of tilt (highest first; each row searches outward from the row above's limit, so it's cheap) with the full-bonus shot at that tilt; `CannonAim.yawLimits(rig, pitch)` interpolates it, capped by `yawRangeAt(pitch)` (`Aim.YawRange` 12 level, widening to `Aim.YawRangeTilted` 24 at full tilt). Giant cannon: -12..7 deg level (unchanged), -24..19 at full tilt. `CannonAim.clamp` clamps pitch first, then yaw for that pitch, so raising the barrel near a limit eases the turn back in. `CannonAimer` re-reads the limits every frame. The limit is about where shots land (`EdgeMargin` inside the walls), not the cannon body; an overlap check found the body clear of everything at the new extremes.
- `Markers.ReachBand` (off since 2026-12-04: Hayden disliked the moving bar): a faint strip on the ground from the x1 landing to the x2 landing while aiming; the white rings slides along it during the timing ring.
- Compare against the old behaviour: `PitchMin = 0` (left/right only) and `ReachBand = false`.
- **Aim camera turns with the live aim.** The landing preview only recomputes ~15 times a second, so the aim camera takes the landing's distance and height but its direction from the current yaw (`CannonAimer` `aimShot`). Using the landing point directly made the camera turn in 15 Hz steps, which read as choppy rotation.
