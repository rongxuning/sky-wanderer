# Task 3 report: Detail + live + ZoneScale wiring (pace)

## Status
Complete. Production pace zone literals removed from Detail, Live, `ZoneScale.pace`, and `PaceScale` (route track coloring). Heart band wiring untouched.

## Changes
| Area | Behavior |
|------|----------|
| `WorkoutDetailMath.paceBands(profile:)` | `PaceZoneMath.bands(profile)`; default `HeartRateZoneStore.persisted()` |
| `LivePaceZones.bands` | Computed from persisted profile |
| `ZoneScale.pace(_:profile:)` | `firstIndex` on dynamic bands; 7 Friel bands → Z1–Z4 + Z5 for indices ≥4 |
| `PaceScale` | `edges(profile:)` from first four band lowers; `index`/`rgb`/`bucket` take optional profile |
| `TrackOverlay` | `PaceScale.edges()[0]` fallback |

Draft cutoffs remain only in `PaceZoneMath.draftBands` (and check harnesses).

## Verification
- `pace-zone-check`: **ok**
- `route-checkpoint-check`: PaceScale assertions pass (other checkpoint failures pre-existing / unrelated)
- Grep: no `lower: 420` / duplicate band arrays in app targets

## Concerns / limits
- **Route map colors**: `TrackOverlay` reads profile at draw time via default `persisted()`; no `EnvironmentObject` — colors update on next render after Me settings save.
- **Seven zones on live list**: Rows show Friel names/ranges but `SkyTheme.Color.Zone.orderedFive` only styles indices 0–4; indices 5–6 fall back to base color.
- **`sprintFloor`**: Still fixed 240 s/km for the Z5 color ramp; not scaled with FTPa.
- **Heart**: `WorkoutDetailMath.heartBands` / live heart zones unchanged (pace-scoped task; PR #282 separate).

## Commit
`iOS: detail and live pace zones follow FTPa profile` (not pushed per instructions).