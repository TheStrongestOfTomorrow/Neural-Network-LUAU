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

## Phase 1: Observe, learn, replay (current)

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
| CI: test, build from `src/`, stale check, loadstring check, artifact | 🟡 | Committed; not yet run on GitHub |
| `tools/verify_loadstring.py` | ✅ | Fails on `require()`, `script.Parent`, or missing entry |
| Runtime tests (Lua 5.5 via lupa, Roblox stubs) | ✅ | 76+ checks passing |

### Phase 1 exit criteria

- [ ] Run `dist/AdaptAI.lua` in at least one real executor (Synapse, Wave, or Solara). Record results here.
- [ ] Confirm `loadstring` with the README URL works after the branch merges to `main`.
- [ ] Open a PR, see the GitHub Actions run pass, and merge.
- [ ] Confirm the CI artifact `AdaptAI` downloads and runs.
- [ ] Replace the README raw URL with the `main` path after merge.

---

## Phase 2: Talking layer (next build)

Goal: the brain talks back, using what it learned from chat and observed behavior.
It generates replies; it does not just look them up.

Design constraints:
- No network calls. All generation runs locally in Luau.
- Replies are long. Target 50–150 words per reply, configurable per brain.
- Every candidate the brain considers is visible in the UI. The user can read the losers too.
- The brain learns from what it sees. It should not repeat a fixed script.

Planned work:
1. ⬜ **Chat observer.** Capture in-game chat lines per brain, with a per-line token cost.
2. ⬜ **Language model core.** An n-gram model over words with back-off smoothing, updated incrementally.
   Chosen over a neural LM because it is cheap in memory and fast in Luau. Measure before adding anything bigger.
3. ⬜ **Long-reply generator.** Sampling with a length budget and a repetition penalty, so replies do not loop.
4. ⬜ **Candidate panel.** Generate N candidates per prompt (default 8). Show all of them with scores. The user picks, and the pick is learned.
5. ⬜ **Preference learning.** A chosen candidate raises its n-gram weights; a rejected one lowers them, within limits.
6. ⬜ **Context window.** Keep the last K chat lines per brain, with a hard memory cap.
7. ⬜ **Talk UI.** A Talk tab with the prompt box, candidate list, pick button, and a "why" line for each score.
8. ⬜ **Speed and memory budget.** Target: candidate generation under 50 ms on a mid-range device; under 5 MB per brain.

Open decisions (to settle before building step 2):
- Word-level or character-level n-grams. Word-level is smaller and reads better; character-level handles typos.
- Where a reply's score comes from: model probability alone, or probability plus a learned preference term.

Exit criteria:
- [ ] A brain trained on 500 chat lines produces readable 50+ word replies.
- [ ] All candidates appear in the UI with scores.
- [ ] Picking a candidate measurably changes the next set of candidates.
- [ ] Measured latency and memory are recorded here, not estimated.

---

## Phase 3: Quality and performance

- ⬜ Benchmark harness: time and memory per operation, recorded per commit, so claims about speed are measured.
- ⬜ Reduce per-brain memory: compact session storage and map-cell merging, measured before and after.
- ⬜ Replay accuracy: compare Ghost's path with the recorded path and report the error.
- ⬜ Fix the known gap: Ghost replays one frame per step. Verify it in a live game before changing it.
- ⬜ Confidence calibration: check that the confidence score tracks real replay success.

## Phase 4: Usability

- ⬜ First-run setup panel: explain what the brain is learning and why replay waits for confidence.
- ⬜ Brain import and export as a plain JSON file, so users can share brains without a server.
- ⬜ Clearer per-game brain names, taken from the game's name where the executor exposes it.
- ⬜ Keyboard shortcut to toggle the panel.
- ⬜ Mobile layout check, since many executor users play on phones.

## Phase 5: Repository and release hygiene

- ⬜ Merge `arena/b4beafc2-neural-network-luau` into `main` after Phase 1 exit criteria pass.
- ⬜ Add a changelog and version number in `src/`, written into the bundle header.
- ⬜ Add a Lune smoke test once a Lune binary is available in CI (the local download was blocked).
- ⬜ Pin the Lua runtime version used by tests so results match across machines.

---

## Explicitly not planned

- Studio plugin, Rojo project, or any server-side component.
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
