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

- Branch `arena/3260e0b1-neural-network-luau`, PR #6 open against `main` (not merged).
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

## Next tasks (in order)

1. **Changed brain saves still cost the same** (about 16 ms at 10 sessions, 78 ms at 50 sessions
   of 200 actions in the Lua runtime, same as before). Only unchanged saves got cheaper. Next:
   store sessions in chunk files and rewrite only the chunks that changed. Measure with
   `tools/bench.py` ("brain save, changed") before and after. Note: the bench's JSON goes through
   a Python bridge, so absolute numbers are high; compare relative changes only.
2. **Enemy avoidance:** use the learned `foes` profile to step back when an enemy with a
   high learned approach speed is close, instead of only swinging. Needs a test.
3. **Live testing on the user's side:** run `dist/AdaptAI.lua` in an executor on a real game
   and report what breaks. Fix what they report, then update ROADMAP.
4. **Parts that move on their own:** platform learning samples touched parts only. Extend it
   to parts near the player that the brain has seen before.
5. Phase 3 and later items in ROADMAP.md (usability, repo hygiene).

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
- **Session: PR #6 merged; first real test report.** PR #6 merged into `main` (merge commit
  with head `1ea3c4d`). `main` now serves the same `dist/AdaptAI.lua` as the branch, so the
  README loadstring URL gets the new build. User test in Tower of Hell (an obby, observe only):
  the AI tried both sides to get up rather than copying one side, but fell. Tokens went 500 to 0,
  and the overall, movement, and UI bars filled. Likely cause of the token drain (from code,
  not measured): movement is sampled every 0.15 s and each sample costs 0.4 tokens, against 0.8
  regen per second, so steady movement drains the budget in a few minutes. Recording stops at 0.
  Next agent: confirm the drain with a timed run, then decide between a larger default cap,
  lower sample rate while moving, or Thinking off for training. Start at "Next tasks" item 1.
