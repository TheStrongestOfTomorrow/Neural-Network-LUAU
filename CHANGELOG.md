# Changelog

Newest first. Version numbers come from `Core.VERSION` in `src/modules/core.lua`, and
the bundle header shows the same version.

## 1.0 (unreleased, `main`)

- Hazards: clones learn what hurts them (kill bricks, spikes) from raycasts and avoid it.
- Route markers (start, goal, clear on one 📍 button), clone count 1 to 8 capped by device tier,
  and behaviors Explore, Reach goal, Cautious.
- Touch and mobile: the 🧠 button moves with a finger or mouse (tap opens the panel), the panel
  fits the screen and follows rotation, and controls are finger-sized on touch devices.
- `/adapt layout` and Settings › "Reset window positions" move the button and panel back.
- Token fix: a standing curious clone no longer spends tokens; clone recording only when it moves.
- Explore no longer picks cells with a known killer underfoot.
- Lend shows a message when the character is not loaded.
- Removed dead code (`Hazard.isDeadly`, `Logic.simulate`).
- Brain export to `AdaptivityAI/exports/` and import from `AdaptivityAI/imports/` as new brains.
- First-run card on Home (shown once).
- Test dependency pinned in `requirements-test.txt`.
- UI: Home, Brains, Settings, and Tune pages grouped into titled cards.
