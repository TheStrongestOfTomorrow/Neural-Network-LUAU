# AdaptivityAI (Neural-Network-LUAU)

A self-learning Roblox companion for **executors**. It observes you, learns
patterns per place, and replays what it learned once confidence is high enough.

- **Executor-only.** No Studio, no server scripts, no RemoteEvents.
- **Offline.** No HTTP calls, no API keys, nothing leaves the machine.
- **Per-place memory** saved as JSON through the executor file API.

## Layout

```
src/main.client.lua        entry point: heartbeat loop + init
src/modules/core.lua       shared state, tokens, executor file wrappers (leaf)
src/modules/perf.lua       measured FPS -> quality tier, frame budget, spatial hash
src/modules/learning.lua   quadratic reinforce / confidence / spatial math
src/modules/brain.lua      per-place persistence, confidence recalculation, mental map
src/modules/observer.lua   learns movement, sprints, jumps, UI clicks
src/modules/insight.lua    macros (action bigrams), novelty anomalies, urgency, goals
src/modules/clone.lua      curious clone: explores known places, learns crowd movement
src/modules/ghost.lua      confidence-gated replay: ghost body or Lend (your character)
src/modules/sense.lua      raycast vision, workspace scanner, trigger learner
src/modules/theme.lua      light / dark palettes
src/modules/ui.lua         draggable, resizable panel
src/modules/commands.lua   hotkeys, /adapt chat commands, UI-click learning
```

## Build

```bash
python tools/bundle.py          # writes executor/AdaptivityAI.lua (single file)
python tools/bundle.py --check  # fails if the bundle is stale
python -m unittest discover -s tests -v
```

Run `executor/AdaptivityAI.lua` in your executor. Edit `src/` only; the bundle is generated.

## Controls

| Key / command | Action |
|---|---|
| `G` | Observer on/off |
| `H` | Ghost replay on/off |
| `K` | Curious clone on/off |
| `F` | Reclaim control |
| `J` | Show/hide GUI |
| `/adapt observe\|stop\|clone\|ghost\|lend\|reclaim\|pause\|save\|tokens\|scan\|triggers\|status\|help` | Chat commands |

## Gates

- Clone and Ghost/Lend need confidence of at least 25% for the place (learned from recorded sessions).
- Remote and prompt triggers only replay at 40% trigger confidence.
- Optional per-frame work is skipped when the frame budget (2 ms) is spent.

## Status

Phase 1 (learning core) is modular. The talking/chat layer is the next phase.
The `ChatMind/` folder and `ChatMind (1).lua` are older, unused scripts kept for reference.
