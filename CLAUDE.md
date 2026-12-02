# GearHead

A World of Warcraft Forever addon (`## Interface: 16001`) that compares gear by modeled DPS and survival. The first profile is a level 60 Dire Bear. Start with [README.md](README.md) for commands and the model, [docs/calibration.md](docs/calibration.md) for what has been verified, and [docs/addon-architecture.md](docs/addon-architecture.md) and [docs/feral-bear-dps.md](docs/feral-bear-dps.md) for the design.

## Run the tests

```bash
export PATH="$PATH:/c/Users/Drew/AppData/Local/Programs/LuaJIT/bin"
luajit tests/run.lua          # calculation suite + client integration (mock WoW API); exits non-zero on failure
luajit tests/run.lua -v       # with debug traces
```

Run the tests after every change. In game, `/gearhead test` runs the same calculation suite.

## Architecture rules

- **Lua 5.1 (LuaJIT) only.** WoW runs Lua 5.1. Use no `goto`, integer division, or 5.2+ library functions. Use `unpack`, not `table.unpack`, unless it is guarded.
- **Pure calculation modules** (`Core`, `Combat`, `Profiles/*`, `Loadout`, `Compare`, `Talents`, `Fixtures`, `TestSuite`) never call the WoW API. They take plain tables, so `tests/run.lua` and `/gearhead test` run identical code.
- **`Client.lua` is the only WoW API adapter.** Every call goes through `call()`/`num()`, so a missing, failing, or restricted ("secret") value becomes **unavailable, never zero**.
- **`Tooltip.lua`** adds the comparison to item tooltips through `TooltipDataProcessor`. It uses `Client.buildReport` with `Client.cachedSnapshot()`; events in `Client.SNAPSHOT_EVENTS` and the refresh events invalidate the cache. Hook errors are logged, never raised.
- **`Commands.lua`** formats output. Every command's output goes to the copyable window (`Window.lua`) with one summary line in chat; use `say`/`raw` and `Commands.summary`, not `print`.
- File order lives in `GearHead/GearHead.toc`, and the test runner reads it from there. Add new pure files before `Client.lua`. A new WoW-only file also goes in `CLIENT_ONLY` in `tests/run.lua`.

## Model conventions

- Probabilities are fractions (1% = 0.01). Display with `ns.util.fmtPct`.
- Gear changes are projected as deltas onto the effective (sheet) stats (`Loadout.project`). Prefer client-derived conversions (`snap.conversions`, with `snap.conversionSource`) over profile constants.
- Talent ranks are read from the trait config by spell name (`Client.readTalents`). Profile `assumed` ranks apply only when the client cannot be read, and `/gearhead status` marks them.
- Talent effects live in `profile.talents[key].effect`, and `Talents.withRank` applies them. The talent text source is `data/druid.json`; `tests/data_spec.lua` checks that names and max ranks match. Talents without a modeled effect go in `profile.talentNotes` with the reason.
- `GearHead/Fixtures.lua` pins the docs' worked example with **no talents**. Never change fixture values to follow a calibration; calibrate `Profiles/FeralBear.lua` instead.
- Anything not modeled is listed (`unsupported` → "partial" status), never silently dropped.

## Calibration workflow

1. The user supplies `/gearhead dump`, `/gearhead item all`, in-game swaps, or advanced combat logs (`samples/`, git-ignored).
2. Analyze logs with `luajit tools/analyze-log.lua <log>`. `baseAmount` is raw damage before crit, glance, and armor. Match abilities to white swings by logged AP.
3. Record each finding in `docs/calibration.md` (source, prediction, observation, result), and update the audit table.
4. Add measured in-game numbers as regression tests (see "Dire Bear armor: Walnut's in-game removals" in `TestSuite.lua`).

## Reference sources

- Forever UI source: `C:\Code\github.com\Ketho\wow-ui-source-forever` (build 1.60.1.71139). Check API names and signatures in `Blizzard_APIDocumentationGenerated`, and the character-sheet formulas in `Blizzard_UIPanels_Game/Camelot/PaperDollFrame*.lua`.
- The addon is linked into the client with `tools/link-addon.ps1`, so `/reload` picks up repo edits.
