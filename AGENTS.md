# AGENTS.md

Read this file first. It is the handoff point for every agent that works on this repo.

## Mandatory rules

1. **Update this file before you finish.** Every work session must update the
   sections "Current state", "Next tasks", and append a "Handoff log" entry.
   A session that leaves this file stale is not finished.
2. **Substance over size.** Do not pad code or docs to reach a line count. Judge
   work by behavior: tests that prove it, benchmarks that measure it, and what
   a player can now do.
3. **Verify before you claim.** Before saying something works, run the checks in
   "How to verify". Say what you did not verify (for example: "not run in a live game").
4. **Research before guessing Roblox behavior.** Use web search for API details and
   performance guidance, and record the sources in "Research log".
5. **Keep the constraints from README.md.** Executor only (no Studio, no server scripts,
   no RemoteEvents). Offline: no HTTP calls, no API keys, nothing leaves the machine.
6. **Rebuild the bundle after any change in `src/`** (`python tools/bundle.py`) and commit
   `dist/AdaptAI.lua` with it. CI (`.github/workflows/build.yml`) fails when the committed bundle is stale.

## How to verify

```bash
python -m pip install lupa                       # once: Lua runtime for the runtime tests
python -m unittest discover -s tests -v          # unit + runtime tests
python tools/bundle.py                           # rebuild dist/AdaptAI.lua from src/
python tools/bundle.py --check                   # fails if the committed bundle is stale
python tools/verify_loadstring.py dist/AdaptAI.lua
python tools/bench.py                            # timings of hot paths (Lua runtime, not Luau)
```

Real Luau (optional, runs `tests/luau/*.lua` and the type checker). The Luau release
binaries are not on the sandbox allowlist, so build from the source tarball:
`curl -sSL https://codeload.github.com/luau-lang/luau/tar.gz/refs/tags/0.751 | tar xz`, then
`cd luau-0.751 && make -j4 luau luau-analyze` (needs g++ and make). Then
`LUAU_BIN=/path/to/luau python -m unittest tests/test_luau_vm.py`, and
`luau-analyze --mode=nonstrict src/modules/x.lua`. The analyzer does not know Roblox globals,
so ignore `Unknown global` lines. Only `observer.lua` hits "Type inference failed" (not a bug
found; the analyzer gives up on it).

The runtime tests run the real bundle inside Lua 5.5 (lupa) against simulated
Roblox objects in `tests/runtime/stubs.lua`. They do not prove behavior in a live
game or a real executor. Only the user's testing can do that.

## Architecture

- `src/main.client.lua`: entry. Sets up services, the main heartbeat loop.
- `src/modules/core.lua`: shared state, tokens, executor wrappers, world and GUI paths,
  enemy cache, `pressButton`, `pressKey`, `guiSnapshot`, `guiDiff`, `statSnapshot`.
- `src/modules/observer.lua`: learning. Movement, jumps, keys, GUI presses, touches,
  attacks, damage taken, enemy behavior, moving platforms, learned cooldowns. Every
  action opens a 0.6 s effect watch that records what it did.
- `src/modules/ghost.lua`: replay. Ghost mode (a clone walks the recording) and lend
  mode (the real character replays it). Keys, swings, and clicks replay only in lend mode.
- `src/modules/brain.lua`: brains (one per game, many per game), saving, tuning, fine-tune.
  Per-brain tables: `cooldowns`, `platforms`, `foes`.
- `src/modules/optimize.lua`: optimizers (Standard, Effective params, Mixture of experts,
  Compact memory). The MoE has four experts: movement, interact, explore, combat.
- `src/modules/insight.lua`: goals and anomalies. `learning.lua`: pure math.
- `src/modules/ui.lua`, `theme.lua`, `commands.lua`, `sense.lua`, `clone.lua`, `perf.lua`.
- `tools/bundle.py` builds `dist/AdaptAI.lua`. `tools/verify_loadstring.py` checks it.
  `tools/bench.py` times the hot paths.
- `tests/runtime/*.lua`: scenarios (GUI, world touches, combat, advanced platforms/cooldowns/enemies, benchmarks). `tests/runtime/stubs.lua`: the simulated Roblox.

## Current state

- Branch `arena/553ba54a-neural-network-luau`. PR #6 and PR #7 (route markers, raycast pathfinding) are merged into `main`.
- Latest build (after PR #7): hazards and gaps.
  - `src/modules/hazard.lua` (new): per-place evidence per part (`pl.hazards`: hurt, dead, safe, lastDmg).
    Verdicts: deadly (hurt or death, not overruled by 3 safe walks per hurt), safe (2+ safe walks, no hurt),
    nil. Memory capped at 300 parts. Safe walks count only for parts already in memory.
  - `src/modules/observer.lua`: `onHurt` records a hurt when no enemy is near and it was not a fall; `onDeath`
    (Humanoid.Died) records a death; a touch with no damage records a safe walk. Suspect part: recent touch
    (2 s), else the floor under the player. Falls: a landing after 1 s or more in the air is skipped (`afterFall`).
  - `src/modules/route.lua`: `worldEnv.ground` returns nil for deadly parts; `floorAlong` checks floor every
    1.5 studs on walk edges (tight gaps); a jump is launched from the node before it (`launch`), not when already
    below. Planner never walks straight at the target when there is no route.
  - `src/modules/clone.lua`: launch jumps at 2.5 studs, forward check every 0.25 s on flat segments (wall or
    new killer => replan), waits 3 s after no route.
  - Tests: `tests/runtime/hazard_scenarios.lua` (20 groups: evidence rules, memory cap, planner on maps with
    killers, gaps, safe parts, clone in a fake world with gap/killer/wide strip, observer hurt/death/fall/safe).
    14 test groups pass.
  - Fixed while testing: `newData()` now includes `route` and `hazards` (brains made by `Brain.create` skipped
    `normalize`). Harness rewrites `+=` on call expressions wrongly: use a local. Fake raycast must only treat
    straight-down rays as floor probes.
  - Not verified in a live game. Not done: `Vision.hits` still unread; explore targets do not skip cells on killers.
- This session: route markers, raycast pathfinding, clone count, per-clone behavior (see below).
  - `src/modules/route.lua` (new): route markers (`Route.mark`: one button, start then goal, then
    clear, saved per place in `pl.route`). A* pathfinder on a grid of 4-stud cells; walkability
    from `Route.worldEnv` (raycasts: floor under a cell, walls at knee and body height, jump arc
    for climbs up to 7 studs, flat leaps up to 9 studs, drops up to 12). Resumable search with a
    per-frame budget; 1500-expansion cap; arrival within one cell, exact goal appended.
  - `src/modules/clone.lua`: several clones at once (`Core.Settings.clones`, 1-8, capped by tier:
    8/8/4/2/1 for tiers 1-5). Each slot has a behavior (`explore`, `reach`, `cautious`). One
    planner budget (`PLAN_EXPANSIONS = 4`) shared round-robin. Removed `PathfindingService`.
    Spawns at the marked start, spread 2.5 studs apart. Low confidence explores instead of refusing.
  - `src/modules/ui.lua`: 📍 route button (Home), clone count box with +/- (Settings), one
    behavior button per clone in use (tap cycles explore, reach, cautious).
  - `src/modules/core.lua` / `brain.lua`: `clones`, `cloneBehaviors` settings (saved and loaded);
    `pl.route` per place.
  - Tests: `tests/runtime/route_scenarios.lua` (53 checks: planner on grids, raycast
    planner with a fake wall, marker presses and save round-trip, clone spawn, reach arrival,
    behavior changes, caps, settings round-trip, UI rows built). 13 test groups pass.
  - Stub changes: `CFrame.new(Vector3)` accepted; `Humanoid:MoveTo` and `PivotTo` teleport the
    root (a logic stand-in, not physics). Found and fixed while testing: the arrival radius
    (2.5 studs) was smaller than the cell-center offset (2.83 studs to the goal), so searches
    never arrived.
  - Not verified: real walking, jumps, walls, and moving platforms in a live game. The planner
    cannot see kill bricks, timed or moving obstacles, locked doors, or doors that open.
- Latest batch (this session): brain save skips unchanged brains (`Brain.touch`, `Brain.rev`,
  forced writes on switch/unload/"Save now", 5-minute safety save); per-session summary cache;
  training level and warnings (`Brain.training`: short under 2 min, learning under 10 min,
  trained after); replay rotates through sessions on loop; loop restart clears cooldown times
  (bug fix, tested); replay speed 1x/2x/4x; Thinking switch (token budget and goal choices off);
  raycasts as a typed setting (1-20, capped per perf tier); clone explores when confidence is
  low (Ghost and Lend still gated); scanner tracks prompts by events; label updates only on change.
- Implemented and covered by runtime tests: GUI press learning and replay by path; key
  learning (lend-only replay); every action's effect (stats, health, GUI, remotes,
  movement, part state); touch learning (pickups, doors) with walk-to replay;
  combat (swings, enemy health and kills, damage taken, lend-only swing replay);
  moving platforms (speed and direction from samples, replay leads the platform);
  learned cooldowns (gap between effective uses; replay skips a use still cooling down);
  enemy behavior (approach/retreat profile, transitions recorded as `foe` actions,
  engagement range learned from damage, swing reach from that range).
- Performance: the enemy list is cached (rebuilt on a 0.5 s timer or when the world changes),
  and behavior scans run once a second, not every frame.
- Not verified in a live game or a real executor. Nothing here has been run in Roblox.

### Session: branch arena/55167b9a (movable button, touch fit, Luau VM, lint)

- The 🧠 button (shown when the panel is closed) is draggable with mouse and touch. A tap still
  opens the panel; a drag past 8 px moves it. Its spot is kept across rebuilds (`UI.miniPos`).
  Release is read from the whole screen, so a drag that ends off the button still stops.
- The panel keeps its position across theme rebuilds (`UI.framePos`) and is fitted to the
  screen on open (`UI.fit`). Minimum width is 280 px on touch, 380 px with a mouse.
- `/adapt layout` resets the button and panel positions (`UI.resetLayout`).
- New pure module `src/modules/layout.lua` (clamp, fit, tap vs drag). Tests: `tests/luau/layout_test.lua`
  (real Luau VM) and `tests/runtime/layout_scenarios.lua`.
- Luau analyzer cleanup: removed an unused import and constants, made `Observer.start` return
  `true` on success (it returned nothing before; callers ignore it), and renamed shadowed locals.
- Not done: enemy learning (still held until the user reports on testing), a full touch layout
  redesign (button sizes are unchanged), and any change to Tune advice.
- Handoff: the real Luau VM is the tool for checking pure logic. The runtime harness still uses
  lupa (Lua 5.4 semantics), so Luau-only syntax such as `+=` is transpiled there.

### Session: branch arena/e1d1892f (touch sizes, reset in Settings)

- On touch devices the close button (34 px), tab bar (34 px), and resize grip (28 px) are larger,
  and the page area moves down to match. Mouse sizes are unchanged. Constants are at the top of `UI.build`.
- Settings has a "🧭 Reset window positions" button (same as `/adapt layout`).
- Real Luau VM: `tests/luau/layout_test.lua` passes (built from the codeload tarball, see "How to verify").
- Analyzer over all of `src/`: no warnings except the known `observer.lua` type-inference limit.
- Still open: enemy learning (held until the user reports testing), a full UI redesign, and the
  token design question for ghost replay (see the handoff from the earlier session).

### Session: branch arena/faeecf0c (screen changes)

- The panel and the 🧠 button are re-fitted when the screen size changes (phone rotation, window
  resize): `UI.fit` and new `UI.fitMini`, hooked to `CurrentCamera:GetPropertyChangedSignal("ViewportSize")`.
  The hook is wrapped in pcall, so a missing signal in a test environment does not break the UI.
- Test: `tests/runtime/layout_scenarios.lua` checks that an off-screen button is pulled back.
- Still open: enemy learning (held until the user reports testing), full UI redesign, the ghost-replay
  token question, and the lend failure cause (needs the user's toast or log text).

### Decisions (user, this branch)

- **Ghost replay does not spend tokens.** Replay is not learning, so it stays free. The token bar
  drains only for recording, crowd tracking, and saves. Not a bug; do not change it.
- **Enemy learning** stays on hold until the user reports on testing.
- **Lend failure:** still open until the user sends the toast or log text from a failing run.
- Removed dead code: `Hazard.isDeadly` and `Logic.simulate` (the latter fired learned remotes
  and prompts with no caller). Hazard memory is already capped (`Hazard.CAP`, weakest dropped).

### Session: branch arena/e6efe24c (Phase 4 usability)

- Brain export: `Brain.export(id)` writes the brain to `AdaptivityAI/exports/<id>.json`.
- Brain import: `Brain.importText` / `Brain.importFolder` make NEW brains from JSON in
  `AdaptivityAI/imports/`. Imported files are deleted; broken files are kept and counted as skipped.
- First-run card on Home, shown once (`Core.Settings.introSeen`, saved in settings.json).
- Game name shown on brain rows (already there); test dependency pinned in `requirements-test.txt`.
- Test: `tests/runtime/share_scenarios.lua`.
- Held, not started: enemy learning (until the user reports testing). Lend failure: open, needs the
  user's toast or log text. Ghost replay stays free of tokens (decided).
- Not done: phone check of the touch layout, UI redesign, and Phase 3 measurement items that need a
  live executor (chunked saves, replay accuracy, confidence calibration).

### Session: branch arena/813a2c2e (UI cards)

- Home and Brains pages use titled cards (`card()` in ui.lua). Control names and bindings are unchanged.
- Settings and Tune pages were NOT restyled in this pass.
- Still open, and NOT doable in this sandbox (need a live executor or a real game): Phase 2 items
  marked 🟡, Phase 3 measurements (changed-save cost, replay accuracy, confidence calibration,
  the Ghost one-frame-per-step gap), and Lune (no binary).
- Still open, code work: learn timers; Vision.hits feeding decisions; chunked brain storage;
  per-brain memory reduction; enemy avoidance from the learned profile (treated as enemy-learning work,
  held with it).
- Held by the user: enemy learning. Open: the lend failure.

## Next tasks (in order)

Held by the user (do not start): enemy learning and enemy avoidance (both use the enemy profile),
and the lend failure (needs the user's toast or log text).

1. **Live test on a real executor** (needs the user): run `dist/AdaptAI.lua` on a real game. Check
   routes, gaps, launch jumps, hazards, token drain, the panel on a phone, and the redesigned
   cards. Report what breaks, then update ROADMAP 🟡 items to ✅ or fix them.
2. **Vision rays into decisions:** `Vision.hits` is still written and never read. Feed it to the
   planner or explore so rays change choices. Explore already skips known killers (done). Needs a test.
3. **Chunked brain storage:** store sessions in chunk files and rewrite only the chunks that changed.
   Changed saves still cost the same (about 16 ms at 10 sessions, 78 ms at 50 in the Lua runtime).
   Measure with `tools/bench.py` ("brain save, changed") before and after; compare relative changes only.
4. **Learn timers:** parts that change on a schedule without being touched.
5. **Parts that move on their own:** platform learning samples touched parts only. Extend it to
   parts near the player that the brain has seen before.
6. **Per-brain memory reduction:** compact session storage and map-cell merging, measured before and after.
7. **Replay accuracy and confidence calibration:** need real replay data from a live run (item 1).
8. **Lune smoke test:** needs a Lune binary in CI (not available here).

## Handoff log

Append one entry per session. Newest last.


- **Session: world, combat, platforms, cooldowns, enemy behavior, benchmarks.**
  Branch `arena/3260e0b1-neural-network-luau`, PR #6. Work: see "Current state".
  Verified: runtime tests (brain lifecycle, tuning, GUI, world touches, combat,
  platforms/cooldowns/enemy behavior, legacy import) pass;
  `tools/bench.py` runs. Not verified: live game, real executor, the enemy-avoidance idea
  (not built yet). Known limitation: the benchmark numbers are from the Lua runtime here.
- **Session: handoff check (same branch).** Pushed `0267ea8` to PR #6. CI "Build AdaptAI" passed
  on that commit. Tooling note: `gh pr edit` fails with a GraphQL error about deprecated Projects
  (classic); update PR title and body with `gh api -X PATCH repos/<owner>/<repo>/pulls/<n>` instead.
  Next agent: start at "Next tasks" item 1.
- **Session: training, thinking, speed, raycasts, lag.** Branch and PR #6 as above.
  Verified: 12 runtime test groups pass (new: `training_scenarios.lua`, 50+ checks), bundle
  check and loadstring check pass. Stubs gained: `Clone`, `CFrame` arithmetic, `FocusLost`,
  `DescendantAdded/Removing` firing through `__fireDescendant`. Not verified: live game, real
  executor, the text box on a phone. Known limit: the training warning thresholds (2 and 10 min)
  are judgment calls, not measured against real play.
  Next agent: start at "Next tasks" item 1.

- **Session: route markers, raycast pathfinding, clone count and behaviors.**
  Branch `arena/553ba54a-neural-network-luau` from `main` at `3d53d30` (PR #6 was merged).
  Work: see "Current state". Verified: `python -m unittest discover -s tests` (13 groups, new
  `route_scenarios.lua`), `tools/bundle.py` and `verify_loadstring.py` pass. Not verified: a live
  game or executor. The runtime tests use stubs that teleport characters, so walking, jumps,
  and physics are not proven.
  Roblox API used: `workspace:Raycast`, `RaycastParams` (Exclude filter), `Humanoid:MoveTo`,
  `Humanoid.Jump`, `Model:PivotTo`. Not re-checked against the docs in this session (no web
  search done); check them first if something breaks in a live game.
  Decision: `PathfindingService` removed from clones in favor of the raycast planner, so the
  same planner runs everywhere and can be tested offline. Clones explore below the confidence
  gate now; Ghost and Lend stay gated.
  Next agent: start at "Next tasks" item 1.

- **Session: hazards, tight gaps, launch jumps.** Branch `arena/553ba54a-neural-network-luau`. PR #7 merged
  first (route markers and raycast pathfinding, merge commit `4f25a1e`). Then this build, on the same branch.
  Verified: 14 runtime test groups pass (new `hazard_scenarios.lua`, 20 groups of checks), bundle and loadstring
  checks pass. Not verified: live game. The fake world has floors and holes and no real jumps; real jump
  height and landing are unproven. Known gaps: `Vision.hits` unread by decisions; explore picks can target
  cells on a known killer (the planner then waits).
  Next agent: start at "Next tasks" item 1.

### Session: branch arena/984bfea2 (token drain, lend, explore-killer fix)

- Branch was behind PR #8. Merged `origin/main` into it (AGENTS.md conflict resolved to main's list).
- **Token drain (idle clones):** a curious clone now records a sample only after moving 1.5 studs
  (`MOVE_MIN` in clone.lua). A standing clone spends one sample, not one every 0.15 s. Test 6a in
  hazard_scenarios.lua. This drain existed in every version since `0267ea8`, not a regression.
- **Explore skips known killers:** `pickTarget` ranks cells, then checks the top 6 with
  `Hazard.deadlyAt` (one raycast each). Test 6b.
- **Ghost replay does not spend tokens, by design** (same in every version). Left unchanged. Open
  question for the user: should replay drain the bar? That is a design change, not a bug fix.
- **Lend:** the code path looks correct, and the tests pass. The one silent failure was no character,
  which now shows a toast. Root cause of the user's lend failure is NOT confirmed. Ask the user what
  the toast or log says during a failing lend.
- Runtime tests need `lupa` (`pip install lupa`). Without it, 10 tests skip silently.
- Enemy learning is still not started (waiting on the user's test report).

### Session: branch arena/4f9077b4 (Settings and Tune restyle)

- Settings is grouped into LOOK & SPEED, TOKENS, RAYS & CLONES, and KEYS & DATA cards.
  Tune is grouped into OPTIMIZER, SETTINGS, and FINE-TUNE cards. Every control name and binding is unchanged.
- Home, Brains, Settings, and Tune now all use the `card()` helper. The UI redesign is built and tested in
  the runtime harness only; it has not been seen on a real screen or phone.
- The Next tasks list above was rewritten to match what is actually done and held.
- Not done: live-executor items (need the user), the chunked-save refactor, timers, and Vision.hits.

## Research log

- Roblox performance guidance: avoid `workspace:GetDescendants()` every frame; cache results and
  update on `DescendantAdded`; throttle heavy loops. Sources:
  https://rotalent.io/blog/roblox-game-optimization-deep-dive ,
  https://skills-hub.ai/skills/roblox-skills-roblox-performance ,
  https://devforum.roblox.com/t/assistance-in-understanding-a-microprofiler-dump/518224/12
- `BasePart.AssemblyLinearVelocity` is read-only and not replicated, and `GetVelocityAtPosition`
  gives the velocity at a point. Platform speed here comes from position samples over time, so it
  does not depend on those fields. Source:
  https://create.roblox.com/docs/reference/engine/classes/BasePart
