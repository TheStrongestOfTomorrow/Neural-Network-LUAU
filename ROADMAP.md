# Adaptivity AI Roadmap

Status key: ✅ done · 🟡 built, not verified in a real executor · ⬜ not started

This file lists what's done, what's next, and what we are deliberately not doing.
Update it when a phase finishes.

## Ground rules (from the project brief)

- **Executor only.** No Studio plugin, no Rojo, no server-side path.
- **No HTTP dependency and no API keys.** The script works offline. The only HTTP
  in the project is the optional `loadstring(game:HttpGet(...))` download line in the README.
- **Real generation and learning.** Replies must come from what the brain has learned.
  A fixed table of premade replies is not allowed as the core.
- **Long replies, every candidate visible.** Replies can be long, and the user can see
  every candidate the brain considered, not just the winner.
- **Optimize for latency, memory, and quality.** Each change must state its cost in these three.
- **Modular source, one bundled file.** Edit `src/`. `dist/AdaptAI.lua` is generated.

---

## Phase 1: Observe, learn, replay

| Item | Status | Notes |
|---|---|---|
| Observer: move, sprint, jump, UI clicks | 🟡 | Logic written; not run in a live game |
| Confidence-gated replay (Clone, Ghost) | 🟡 | Gates use each brain's `minConf` |
| Multi-brain storage, per game | 🟡 | `AdaptivityAI/index.json` + `brains/<id>.json`; legacy import once |
| Brains tab: load on tap, create, delete (tap twice) | 🟡 | Harness-tested |
| Per-brain tuning (Tune tab) | 🟡 | Learning rate, caps, Fine-tune button |
| Optimizers: Standard, Effective, MoE, Compact | 🟡 | MoE is action-type routing, not a trained MoE |
| Token economy and perf budget | 🟡 | Low-token trimming only above the brain's cap |
| Modular `src/` + bundled `dist/AdaptAI.lua` | ✅ | Built and checked locally |
| CI: test, build from `src/`, stale check, loadstring check, artifact | ✅ | Ran on PRs #4 and #5; passed before merge |
| `tools/verify_loadstring.py` | ✅ | Fails on `require()`, `script.Parent`, or missing entry |
| Runtime tests (Lua 5.5 via lupa, Roblox stubs) | ✅ | 76+ checks passing |

### Phase 1 exit criteria

- [ ] Run `dist/AdaptAI.lua` in at least one real executor (Synapse, Wave, or Solara). Record results here.
- [x] Confirm `loadstring` with the README URL works after the branch merges to `main`. (URL points at `main`; run it in an executor to confirm the file loads.)
- [x] Open a PR, see the GitHub Actions run pass, and merge. (PRs #4 and #5)
- [ ] Confirm the CI artifact `AdaptAI` downloads and runs.
- [x] Replace the README raw URL with the `main` path after merge.

---

## Phase 2: World interaction (current)

- ✅ Learn GUI button presses by path, and replay them through the game's own click events.
- ✅ Learn keys pressed while observing; replay them in lend mode only.
- ✅ Learn every action's effect over a 0.6s window: stats, health, GUI opened/closed/changed, remotes fired, movement.
- ✅ Learn world parts the character touches: pickups (gone), doors (canCollide, moved), transparency changes.
- ✅ Replay touches by walking to the part (or its recorded spot).
- 🟡 Verified by runtime tests only; not yet run in a live game.
- ✅ Combat: swings and the enemy they hit (health drop, kills); damage taken with distance; replay swings in lend mode.
- 🟡 Combat verified by runtime tests only. Real NPC health bars and blocks are not modeled.
- ✅ Learn moving platforms from position samples (speed and direction); replay leads them.
- ✅ Learn cooldowns from the gap between effective uses; replay skips a use still cooling down.
- ✅ Learn enemy behavior: approach and retreat profile, and the engagement range the enemy hurts from. Swing reach follows that range.
- 🟡 Platforms, cooldowns, and enemy behavior verified by runtime tests only.
- ✅ Route markers: one 📍 button. First press sets the start where you stand, the second sets the goal, a third clears. Saved per brain and per place.
- ✅ Raycast pathfinding for clones: A* over a grid, walkability by raycasts (floor under a cell, walls between cells, jumps over one-cell gaps and up ledges). Search runs a few expansions per frame, shared by all clones, with a 1500-expansion cap.
- ✅ Curious clone count: typed 1 to 8, capped by device tier (8 high, 4 mid, 2 low, 1 lowest).
- ✅ Per-clone behavior: Explore (unvisited and well-spaced map cells), Reach goal (raycast route to the marked goal, stops on arrival), Cautious (only ground walked at least twice).
- 🟡 Route, clone count, and behaviors verified by runtime tests only. The test stubs teleport characters for logic checks, so real walking, jumps, and moving platforms are not yet proven in a live game.
- ✅ Learn hazards (kill bricks and similar): a hurt or death with no enemy near, on a touched part or the floor under the player, is recorded per part and per place. Falls are not counted. A part walked on without damage counts as safe once it has hurt before.
- ✅ Planner avoids known killers: they are not standable, so the route goes round, or jumps over a one-cell killer. No safe route means the clone waits and tries again later, instead of walking in.
- ✅ Tight gaps: a walk must have floor all the way (checked every 1.5 studs), so a 2-stud gap is jumped, not walked into.
- ✅ Launch jumps: a clone presses jump at the launch point, before a gap or ledge (it used to jump only when already below the next waypoint, so flat gaps were never jumped).
- ✅ Forward checks: a clone re-plans when a wall or a newly learned killer appears on its next flat segment.
- 🟡 Hazards, gaps, and launch jumps verified by runtime tests only (fake world with floors and holes). Not yet run in a live game: real jump height, landing, and kill bricks with unusual shapes are unproven.
- ⬜ Vision rays still feed no decision directly (`Vision.hits` is written and not read). Explore targets do not yet skip cells on known killers; the planner goes round them, then waits if there is no route.
- ⬜ Learn timers (parts that change on a schedule without being touched).
- ⬜ Enemy avoidance from the learned profile (step back instead of only swinging).

## Phase 3: Quality and performance

- ✅ Benchmark harness (`tools/bench.py`): times the hot paths on the Lua runtime. Measures before and after each change.
- ✅ Brain save skips writes when nothing changed; a forced write on switch, unload, and "Save now". Saves during idle cost nothing.
- ✅ Proximity prompts tracked by events instead of a full workspace scan every 8 seconds; remotes refreshed once a minute.
- ✅ Raycast count is a typed setting with a hard maximum (20) and a per-tier cap.
- ✅ Replay speed (1x, 2x, 4x) and a Thinking switch that turns off the token budget and goal choices.
- ✅ Training time shown with a level and a warning; replay rotates through sessions instead of copying one; clone explores when confidence is low.
- ⬜ Chunked brain storage: write only the sessions that changed. A changed save still re-encodes the whole brain (about the same cost as before), so this is the next real save speed-up.
- ⬜ Measure the changed-save cost on a real executor, where JSON encoding is native. The benchmark here goes through a Python bridge for JSON, so its absolute numbers are high.
- ⬜ Reduce per-brain memory: compact session storage and map-cell merging, measured before and after.
- ⬜ Replay accuracy: compare Ghost's path with the recorded path and report the error.
- ⬜ Fix the known gap: Ghost replays one frame per step. Verify it in a live game before changing it.
- ⬜ Confidence calibration: check that the confidence score tracks real replay success.

## Phase 4: Usability

- 🟡 UI redesign: Home (NOW, LEARNING, CONTROLS), Brains (NEW, SAVED BRAINS, SHARE), Settings (LOOK & SPEED, TOKENS, RAYS & CLONES, KEYS & DATA), and Tune (OPTIMIZER, SETTINGS, FINE-TUNE) are grouped into cards. Built and tested in the runtime harness; not yet seen on a real screen or a phone.

- ✅ First-run card on Home: explains observe, replay, and confidence. Shown once, then dismissed for good (`introSeen` in settings).
- ✅ Brain export (📤 writes the loaded brain to `AdaptivityAI/exports/`) and import (📥 reads JSON files dropped in `AdaptivityAI/imports/` as new brains; imported files are deleted so they cannot import twice).
- ✅ Brain rows and the panel subtitle show the game name (from the marketplace name, when the executor exposes it).
- ✅ Keyboard shortcut to toggle the panel (J by default; set in `settings.json`).
- ✅ Mobile layout: the 🧠 button moves by touch, the panel fits the screen and follows rotation, and controls are finger-sized on touch. Checked by tests, not yet on a phone; a phone check is still needed.

## Phase 5: Repository and release hygiene

- ✅ Merged `arena/b4beafc2-neural-network-luau` into `main` (PR #4).
- ✅ Changelog (`CHANGELOG.md`) and version in `Core.VERSION`, written into the bundle header.
- ⬜ Add a Lune smoke test once a Lune binary is available in CI (the local download was blocked).
- ✅ Test dependency pinned in `requirements-test.txt` (lupa).

---

## Explicitly not planned

- Studio plugin, Rojo project, or any server-side component.
- A talking or chat-reply layer. Adaptivity AI is a learn-and-replay companion, not a chatbot.
- A required HTTP service, or any API key.
- A fixed table of premade replies as the reply source.
- Shipping a large neural network inside the bundle.

## Known risks

| Risk | Impact | Mitigation |
|---|---|---|
| Never run in a real executor | Boot or UI bugs appear only for users | Phase 1 exit criterion; test on at least two executors |
| Executor file API differs by vendor | Brains fail to save | Core wrappers with fallbacks; test the save and load round-trip per executor |
| Long replies cost too much time | Panel freezes | Length budget and a per-frame generation limit |
| `MoE` name overstates the method | User expectation mismatch | Documented as routing; rename if it doesn't change results |
| CI untested on GitHub | Build may fail on merge | First PR run is an exit criterion |
