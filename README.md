# AdaptivityAI (Neural-Network-LUAU)

A self-learning Roblox companion for **executors**. It observes you, learns
patterns per place, and replays what it learned once confidence is high enough.

- **Executor-only.** No Studio, no server scripts, no RemoteEvents.
- **Offline.** No HTTP calls, no API keys, nothing leaves the machine.
- **Per-place memory** saved as JSON through the executor file API.

## What the brain learns

While observing, the brain records what you do and what it changes. Each action (a GUI button press, a key press, or a jump) opens a 0.6-second watch that records what it did:

- **stats** that changed, from `leaderstats` (for example `Coins +5`)
- **health** change
- panels that **opened** or **closed**, and text that **changed** (for example `Gold: 10` → `Gold: 20`)
- **remotes** that fired (only when the executor supports `hookfunction`)
- how far **you moved** during that time

Replay presses the same button again by its path, through `firesignal` on its click events, or a real mouse click if `firesignal` is missing. Keys replay through `VirtualInputManager`, but only in lend mode, since they move your real character. Buttons in our own panel and this script's hotkeys are never learned.

Touching world parts is learned too (see below). Moving platforms are learned from their samples: speed and direction. Replay walks ahead of a moving platform so you arrive where it will be. Not learned yet: timers.

## Touching world parts

While observing, every world part the character touches is recorded by its path (for example `Workspace/Coins/Coin1`) with its position. The same 0.6-second watch then records what touching it did:

- **gone**: the part disappeared (a pickup)
- **transparency** or **canCollide** changed (a door or a hidden part)
- **moved**: the part moved, in studs (a moving door or platform)
- the stats and panels that changed in the same window

Replay walks the character to the part's current position, or to where it was if the part is gone, so the game's own `Touched` event fires. Your own body is never learned. A part touched again within 1.5 seconds is not learned twice.

## Combat

- **Swings:** every swing of your equipped tool is recorded with the nearest enemy (a Model with a Humanoid that is not a player). The effect window records how much that enemy's health dropped and whether it died.
- **Damage taken:** each health drop is recorded with its size and how near the nearest enemy was. Damage is learned, never replayed.
- **Replay (lend mode only):** the brain walks to the nearest living enemy within 15 studs, and swings the equipped tool only when one is in reach. Reach is at least 8 studs, and grows to the farthest distance the brain has seen that enemy hurt it from. Ghost mode never swings, because swings use the real tool.
- **Enemy behavior:** every second the brain checks how each nearby enemy moves. Coming closer or backing off is recorded as a `foe` action, and the approach and retreat speeds are kept per brain.
- **Cooldowns:** the gap between a tool's effective uses is learned per brain. Replay skips a use that would happen while the tool is still cooling down.
- Other players' characters are never treated as enemies.

## Training time (read this first)

The AI copies what you recorded. It gets better the longer you train:

- **Under 2 minutes:** it is just started. It copies what it saw, and a single session is copied exactly. The app warns you.
- **2 to 10 minutes:** it is learning. With the Standard and Effective optimizers, each loop of a replay uses the next recorded session, so it does not copy one recording forever. Mixture of experts picks one expert's session by goal instead.
- **10 minutes or more:** a solid base. Keep recording for more variety.

The Home tab shows your total recorded time and this level. If confidence is still too low, **Clone (curious)** does not refuse: it explores the known map on its own while you train. Ghost and Lend still wait for confidence, so they never copy a recording the brain is not sure of.

## Speed, thinking, and raycasts (Settings tab)

- **🧠 Thinking (on by default):** the token budget that limits recording and saving, and the goal choices (which expert the Mixture of experts picks). Turn it **off** for faster play with no waiting and no deciding: recording is not budgeted, the goal stays "explore", and replay plays the plain standard session.
- **⏩ Replay speed:** 1x, 2x, or 4x. Scales how fast a replay plays back, including cooldowns.
- **👁 Raycasts:** how many rays vision uses. Type a number from 1 to 20 (the hard maximum), or use the + and − buttons. A slower device is capped by its perf tier: 20 rays on fast devices, 12 on mid, 6 on low, 3 on the lowest. The Settings page shows the cap your device allows.

## Route markers and curious clones (Home and Settings)

- **📍 Route marker (Home):** one button, three presses. Stand at the start and press it to set the **start**. Walk to the end and press it again to set the **goal**. A third press clears the route. The route is saved with the brain, for this place only.
- **🫥 Curious clones (Settings):** how many clones run at once, typed from 1 to 8 or set with + and −. Your device caps it: 8 on fast devices, 4 on mid, 2 on low, 1 on the lowest.
- **Each clone has its own behavior** (tap its button to change it):
  - **Explore:** wanders to places it has not visited, or that are well spaced from others.
  - **Reach goal:** plans a route to the marked goal and stops when it arrives. With no goal marked it explores and tells you.
  - **Cautious:** explores only ground the player has walked on at least twice.
- **Pathfinding uses raycasts:** a clone checks the floor under each grid cell, walls between cells, and whether a jump clears a one-cell gap or a ledge. It plans a few steps per frame, shared by all clones, so it does not freeze the game. If no route is found, the clone tries to walk straight at its target and keeps trying.
- Clones spawn at the marked start, spread a little apart. Low confidence no longer blocks exploring: clones wander the known map and learn from it.

## Hazards and tight gaps

- **Kill bricks and hurting parts are learned, not guessed.** If health drops while the player is on or just touched a part, with no enemy near, the part is recorded as a hazard. A death on such a part counts for more. Falls after a long drop are not counted.
- **A known killer is not walked on.** The clone routes round it, or jumps over it if it is one cell wide. If there is no safe route at all, the clone waits and tries again later instead of walking in.
- **A part is only called safe after it has hurt and the player walked over it several times unharmed.** Until then the clone treats a known killer as unsafe.
- **Tight gaps are checked along the whole walk,** so a 2-stud gap is jumped, not walked into.
- **Jumps are pressed at the launch point,** just before a gap or ledge.

Known limits: the planner cannot see moving platforms, timed obstacles, locked doors, or doors that open. Vision rays do not yet change decisions directly. Those are still open in the roadmap.

## Speed and lag

- Proximity prompts are tracked by events when they appear and disappear, instead of a full workspace scan every few seconds.
- RemoteEvents are refreshed once a minute.
- The enemy list is cached and rebuilt only when the world changes or every half second.
- A brain is written only when something changed (or every 5 minutes as a safety net). Idle brains cost nothing to save. "Save now" always writes.
- Labels on the panel are updated only when their text changes.

## Brains

Every game can have **many brains**. Each brain is one saved memory, and every brain is kept until you delete it.

- **🎛 Tune tab (per brain):** pick an optimizer (Standard, Effective params, Mixture of experts, Compact memory), set learning rate, min confidence, max sessions, replay budget, map-cell cap, and min visits. **Fine-tune** cleans the active brain with those values. Each brain keeps its own settings.
- **🧠 Brains tab:** lists every saved brain with its game name, sessions, actions, confidence, and date. This game's brains are listed first. Tap **Load** to switch, **New brain** to start a fresh one for the current game, **Delete** (tap twice) to remove one.
- **Nothing loads automatically.** On startup you pick a brain. Learning, Clone, and Ghost/Lend only run while a brain is loaded.
- **Switching saves** the brain you leave, so no memory is lost.
- **Older single-file brains** (`brain_<placeId>.json`) are imported once as separate brains. The old files are left untouched.

Files (offline, in your executor workspace):

```
AdaptivityAI/settings.json      theme, token cap, keybinds
AdaptivityAI/index.json         brain list (what the Brains tab shows)
AdaptivityAI/brains/<id>.json   one brain's full memory
```

## Layout

```
src/main.client.lua        entry point: heartbeat loop + init
src/modules/core.lua       shared state, tokens, executor file wrappers (leaf)
src/modules/perf.lua       measured FPS -> quality tier, frame budget, spatial hash
src/modules/learning.lua   quadratic reinforce / confidence / spatial math
src/modules/brain.lua      per-place persistence, confidence recalculation, mental map
src/modules/observer.lua   learns movement, sprints, jumps, keys, and GUI button presses with their effects
src/modules/insight.lua    macros (action bigrams), novelty anomalies, urgency, goals
src/modules/clone.lua      curious clones: explore, or reach the marked goal; learns crowd movement
src/modules/route.lua      route markers and the raycast A* pathfinder
src/modules/ghost.lua      confidence-gated replay: ghost body or Lend (your character)
src/modules/sense.lua      raycast vision, workspace scanner, trigger learner
src/modules/theme.lua      light / dark palettes
src/modules/ui.lua         tabbed panel: Home, Brains, Tune, Settings (draggable, resizable)
src/modules/optimize.lua   optimizers: Standard, Effective params, Mixture of experts, Compact memory
src/modules/commands.lua   hotkeys, /adapt chat commands, GUI-press learning
```

## Build

```bash
python tools/bundle.py          # writes dist/AdaptAI.lua (single file, loadstring-ready)
python tools/bundle.py --check  # fails if dist/AdaptAI.lua is stale
python tools/verify_loadstring.py  # fails if the bundle needs require() or script.Parent
python tools/bundle.py --check  # fails if the bundle is stale
python -m unittest discover -s tests -v   # bundler tests + Lua runtime tests
```

The runtime tests run the bundled script in a real Lua runtime with Roblox APIs
stubbed (`tests/runtime/`). They need `pip install lupa` and are skipped without it.

Run it in your executor with:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/TheStrongestOfTomorrow/Neural-Network-LUAU/main/dist/AdaptAI.lua"))()
```

Or paste the contents of `dist/AdaptAI.lua`. Edit `src/` only; the bundle is generated and CI publishes it as the `AdaptAI` artifact.

Note: the `HttpGet` line only downloads the file. Once it runs, the script is offline and makes no HTTP requests. The URL points at `main`.

## Controls

| Key / command | Action |
|---|---|
| `G` | Observer on/off |
| `H` | Ghost replay on/off |
| `K` | Curious clone on/off |
| `F` | Reclaim control |
| `J` | Show/hide panel |
| `/adapt observe\|stop\|clone\|ghost\|lend\|reclaim\|pause\|save\|tokens\|scan\|triggers\|status\|help` | Chat commands |

## Gates

- Clone and Ghost/Lend need confidence of at least 25% for the place (learned from recorded sessions).
- Remote and prompt triggers only replay at 40% trigger confidence.
- Optional per-frame work is skipped when the frame budget (2 ms) is spent.

## Status

Phase 1 (learning core + brain manager) is modular and tested. The talking/chat layer is the next phase.
The `ChatMind/` folder and `ChatMind (1).lua` are older, unused scripts kept for reference. The ChatMind talking-bot modules have been replaced by the Adaptivity modules.
