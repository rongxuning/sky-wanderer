### Task 3: Detail + live + ZoneScale wiring

**Files:**
- Modify: `DetailView` `WorkoutDetailMath.paceBands` → function of current profile FTPa/method
- Modify: `LivePaceZones.bands` similarly (read store / injected profile)
- Modify: `ZoneScale.pace` to map via dynamic bands when profile available; keep draft when not
- Modify: `RouteStats` pace zone palette if it duplicates draft edges
- Keep `ZoneDwell.shares` API; only pass new bands

- [x] Grep for `420,` / `≥7'00` draft literals in production paths; replace with `PaceZoneMath`
- [x] Commit: `iOS: detail and live pace zones follow FTPa profile`

---

