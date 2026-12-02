# GearHead

GearHead is a World of Warcraft Forever addon that compares gear by modeled **DPS** and **survival**, not by a fixed stat weight list. It projects a candidate item onto your equipped character, runs both loadouts through the same combat model, and reports the change in each metric and a weighted verdict.

The first profile is a **level 60 Dire Bear** attacking a single target from the front. This prototype calculates white swing and Maul damage with a fixed Maul share. The design lives in two docs:

- [docs/addon-architecture.md](docs/addon-architecture.md) covers modules, data flow, client integration, milestones, and acceptance tests.
- [docs/feral-bear-dps.md](docs/feral-bear-dps.md) covers the formulas, ability data, and the synthetic worked example.

API usage follows the Forever UI source at build 1.60.1.71139 ([Ketho/wow-ui-source-forever](https://github.com/Ketho/wow-ui-source-forever)).

> **Status: prototype (v0.1.0).** This version covers Milestone 1, the shared calculations with tests, and Milestone 2, the client adapter and slash commands. Many rule values are provisional until they are checked against Forever combat logs, so most results carry an **estimated** status.

## Install

Clone the repo, then link the addon folder into your Forever client:

```powershell
.\tools\link-addon.ps1            # creates _forever_\Interface\AddOns\GearHead -> <repo>\GearHead
.\tools\link-addon.ps1 -Remove    # removes the link (not the repo files)
```

The script creates a directory junction, which needs no admin rights, so in-game `/reload` picks up repo edits. If WoW is installed somewhere else, pass `-WowRoot`. You can also copy the `GearHead/` folder into `Interface\AddOns` yourself.

## Commands

| Command | What it does |
| --- | --- |
| `/gearhead test` | Runs the synthetic reference cases in game. Prints pass/fail, and for each failure the expected and actual values. Works on any character. |
| `/gearhead status` | Shows the client build, level/class, form, spec group and talent config, encounter, Maul share, DPS/survival split, glancing source, and any **unavailable** inputs. |
| `/gearhead compare <item>` | Compares an item against the equipped slot(s). Accepts a shift-clicked link, `item:12345`, or a bare item ID. Waits for item data before calculating. Rings and trinkets with both slots filled show both options. |
| `/gearhead profile <same-level\|boss>` | Sets the encounter for later comparisons. Default `boss`. |
| `/gearhead split <0-100>` | Sets the DPS share of the combined score. Survival gets the rest. Default 50. |
| `/gearhead item <slot, link, or all>` | `all` lists every equipped slot on one line each: base + bonus armor, the enchant and what was read from it, set pieces, and anything not modeled, with totals and a list of flagged items. A slot or link shows how GearHead reads one item in the copyable window: the raw `GetItemStats` keys, the modeled stats, the enchant and how it was counted, and every tooltip line with its type and color. Slots: 1 head, 3 shoulders, 5 chest, 7 legs, 8 feet, 10 hands, 11–12 rings, 13–14 trinkets, 15 back, 16 weapon. |
| `/gearhead weights` | Shows DPS and survival gains from perturbing the equipped loadout by one step of each stat. |
| `/gearhead talents` | Shows what each modeled talent adds to DPS and survival: the value of your current ranks and per point, and what one more point would add. Lists taken talents the model does not quantify yet (Rage and rotation talents), and splits your sheet's hit, crit, and dodge into gear, Agility/Defense, talents, and other. |
| `/gearhead magic <school> <0-100>` / `off` | Sets the share of incoming damage that is magic of one school (fire, nature, frost, shadow, arcane, holy), so resistance gear counts for that fight. Default off (physical only). |
| `/gearhead tooltip <on\|off>` | Turns the item tooltip comparison on or off (default on). The setting is saved. |
| `/gearhead dump` | Shows the character snapshot: effective stats, regen, resistances, conversions and their sources, the armor breakdown, buffs, talents, the paw check, and equipped links. |
| `/gearhead debug <on\|off>` | Toggles debug tracing. The setting is saved. Debug lines appear in the window of the command that produced them. |
| `/gearhead log [clear]` | Shows the last 500 debug lines (or clears them). |

**Output.** Every command opens its output in a copyable window: click **Select all**, then press Ctrl+C. Chat gets one summary line, such as `status: Bear (form 8) | paw check ok | 0 unavailable inputs`. Add `chat` to the end of any command (for example `/gearhead status chat`) to print the full output to chat instead. When equipping a compared item triggers a refresh, the prediction check and the refreshed comparison share one window.

Settings persist in the `GearHeadDB` saved variable.

### Reading a comparison

```text
GearHead: Swing DPS estimate
  Encounter: Raid boss (+3), lvl 63, front | Maul 25% of swings | split 50% DPS / 50% survival
[Spiked Helm] vs Head: [Old Helm]
  DPS       51.59 -> 52.27   +0.68 (+1.31%)
  Survival  7.01s -> 7.12s   +0.11s (+1.58%)
  Landed-hit EHP  8410 -> 8543   +133
  Score +1.447 -> UPGRADE   [partial (unmodeled effects)]
  Not modeled: + Equip: Thorns-like effect.
```

- **Score** is `share × DPS% + (1 − share) × survival%`. A score within 1e-6 of zero is a **tie**.
- **Survival** is a steady-pressure estimate: max health divided by the incoming effective DPS. The encounter's incoming DPS only scales the seconds. The percentage change does not depend on it.
- **Landed-hit EHP** is max health / (1 − armor reduction). It measures resistance to burst from fully landed physical hits.
- **Status** shows how much to trust the result:

| Status | Meaning |
| --- | --- |
| `complete` | Every input is known and no provisional rule was used. Only synthetic fixtures reach this today. |
| `estimated` | The result depends on provisional rules (see below). |
| `partial` | The swap changes something the model doesn't handle, such as equip/use/proc effects, set bonuses, unknown stat keys, or not being in Bear form. Only the known stat contribution is scored. |
| `pending` | Item data hasn't loaded yet. No verdict. |
| `unavailable` | A required input is missing or restricted. Missing data is never treated as zero. |

### Item tooltips

Hovering an equippable item in your bags or bank, or a chat link, adds the comparison to its tooltip. Rings and trinkets with both slots filled show one block per slot, and a two-hander is compared against main hand + off hand.

```text
GearHead: Raid boss (+3), 50% DPS / 50% survival
vs Ring A (Finger 1)                      +1.53%
  DPS +2.89%, survival +0.16%
  +40 Armor                               +1.17%
  -8 Stamina                              -1.07%
  +12 Strength                            +0.77%
  +10 Hit rating                          +0.67%
  stat interactions (caps, armor curve)   -0.01%
  1 effect not modeled (partial)
vs Ring B (Finger 2)                      +2.20%
  ...
```

- The option line is the **score** change: `share × DPS% + (1 − share) × survival%` (the same as `/gearhead compare`). The encounter and split follow `/gearhead profile` and `/gearhead split`.
- Each stat line is what that stat of the swap (new item minus the item it replaces) adds to the score when it is applied alone. Lost stats are negative.
- **Stat interactions** is the part of the score that only the combination explains, such as hit or expertise caps, crit room, and the armor curve. It is shown when it is at least 0.01%.
- Green means better, red means worse, and grey means no change (under 0.005%).
- `loading...` means item data is not cached yet. The tooltip redraws when it arrives.
- An item you already wear shows nothing, and other classes see nothing. Outside Bear form the comparison uses your current form's stats and says so.
- The character snapshot is cached between hovers and refreshed when gear, form, talents, buffs, or stats change, or after 5 seconds.

## Model (prototype)

These are the formulas from [feral-bear-dps.md](docs/feral-bear-dps.md):

```text
paw hit       = T0 × (weapon DPS + AP / 14)                 T0 = 2.5 s
swings/s      = (1 + haste) / T0
white factor  = L − g(1 − G) + min(crit, L − g)(K − 1)      L = 1 − miss − dodge − parry
Maul factor   = L × [1 + crit(K − 1)]
Maul damage   = (paw hit + 128) × (1 + Savage Fury) × (1 + Rend and Tear × bleed uptime)
swing DPS     = swings/s × [(1 − f)·white + f·Maul] × (1 − target armor DR) × sheet damage multiplier
incoming miss = 5% − (5 × attacker level − Defense) × 0.04%
incoming      = raw × [(1 − m)(1 − armor DR)(1 − (dodge + incoming miss)) + m(1 − resist DR)]
resist DR     = 0.75 × resistance / (5 × attacker level), capped at 75%      m = /gearhead magic share
survival (s)  = max health / (incoming − in-combat health regen)
mob attacks   = one roll: miss, dodge, crit (×2, 5% + 0.04% × skill gap), crushing (×1.5, 15% vs +3 boss), normal
```

Talent ranks (Savage Fury, Rend and Tear, Thick Hide, Predatory Strikes) are read from the active trait config by spell name. If the client can't provide them, the profile's assumed ranks are used and `/gearhead status` marks them `(assumed)`. Rend and Tear applies to abilities only. The log shows white swings are unchanged on bleeding targets.

A gear change is projected as a **delta** onto the equipped effective stats. Everything the candidate displaces is subtracted, and the candidate's stats are added. A two-hander replaces both hands, and an off-hand with a two-hander equipped also removes the two-hander.

Conversions come from the client when it provides them. `/gearhead dump` shows each value and its source:

| Conversion | Client source | Fallback |
| --- | --- | --- |
| Rating per 1% (hit, crit, haste, expertise, dodge) | `GetCombatRatingBonusForCombatRatingValue` | 10 / 14 / 10 / 10 / none |
| Defense rating per Defense point | `GetCombatRatingBonusForCombatRatingValue` | none |
| Strength and Agility to AP | `GetAttackPowerForStat` | 2 / 0 |
| Agility to crit and dodge | `GetCritChanceFromStat`, `GetDodgeChanceFromAttribute` | 20 per 1% |
| Health per Stamina | 10 × `GetUnitMaxHealthModifier` | 10 |
| Bear Stamina multiplier | Heart of the Wild rank × 4% from the trait config (5/5 = ×1.2), Bear forms only | 1.2 (assumed 5/5) |
| Item armor multiplier | Dire Bear tooltip: +360% (×4.6) in form 8 | 1 |
| Item armor including white "+N Armor" lines | `GetItemStats` total (186 for the Pauldrons' "136 Armor" + "+50 Armor"), all ×4.6 in Dire Bear (measured) | — |
| Armor enchants | By enchant ID: Rugged Armor Kit (8490) ×4.6 like item armor; libram +125 (1504) flat (both measured). Other armor enchants are assumed flat and flagged. | flat |
| Armor per Defense above 5 × level | Thick Hide rank × 2/3 × form multiplier (9.2 at 3/3 in Dire Bear; 0 outside Bear and Moonkin) | 0 |

**Equip lines** that are plain percentages (hit, crit, dodge, and "Reduces chance to be Dodged or Parried", which is expertise) are read as stats. Other equip, use, and proc effects are listed as not modeled.

**Set bonuses** that are already active are part of your stats. A swap within the same set keeps the piece count, so it is not flagged. A swap that changes how many pieces you wear is marked partial, with a note such as "Feralheart Raiment pieces 6 -> 5".

**Enchants** are read from the item's tooltip line of type `ItemEnchantmentPermanent`. Both word orders are understood ("+40 Armor" and Forever's "Enchanted: Stamina +5 and Armor +40"), and their stats are parsed: +X Armor, Stamina, Strength, Agility, Attack Power, Health, Defense, ratings, and +X% Dodge. GearHead compares `GetItemStats` with and without the enchant to see whether the enchant is already counted, so it is never added twice. A swap that replaces an enchanted item counts the lost enchant and says so in a note.

A stat with no conversion, such as Defense rating when the client gives no rating conversion, is listed as not modeled and the result is marked partial. It is never treated as zero.

**Calibration** against real data is recorded in [docs/calibration.md](docs/calibration.md). A UBRS combat log and the in-game tooltips have confirmed:
- the 2.5 s paw period and haste formula
- the 2.0 crit multiplier and the armor formula
- the Bear AP bonus (+180 + 90)
- Maul as (paw + 128) × Savage Fury × Rend and Tear

Thick Hide's armor counts only in Bear, Dire Bear, and Moonkin forms. `/gearhead dump` breaks down your armor (form × (items + Thick Hide) + Agility) and shows what remains unexplained.

**Provisional values** (in [GearHead/Profiles/FeralBear.lua](GearHead/Profiles/FeralBear.lua)):

- Fixed Maul fraction of 25%. (Maul crits use ×2.2 with Natural Instinct 2/2, read from your talents.)
- Target bleed uptime for Rend and Tear: 100% on a boss, 75% same-level (from the log).
- Encounter tables: same-level at 5% miss / 5% dodge / 5% parry, and boss at 8% / 6.5% / 14%. The client replaces glancing chance and penalty when `GetGlancingBlowChance/Penalty` are available, assuming Feral skill = level × 5.

**Paw check:** `/gearhead status` and `/gearhead dump` compare the model's average paw hit with the character sheet (`UnitDamage`), and the model's swing period with `UnitAttackSpeed`. A difference over 5% is flagged `MISMATCH`, which means the profile's weapon/AP treatment does not match this client.

### How the stats work

- **The attack table** is one roll. Misses, dodges, parries, and glancing blows take their share first, and crits can only replace what's left of the hits. In the doc's example, 8% + 6.5% + 14% + 40% = 68.5% leaves room for at most 31.5% white crit, so crit beyond that is wasted on white swings. The tests check this ("White crit room"). Hit and expertise move miss, dodge, and parry off the table, which gives crit more room. **Maul** and other specials roll twice instead: first whether they land (they can't glance), then a separate crit roll on the hits, so the white crit limit doesn't apply to them. The model uses exact fractions, so it doesn't matter whether the game's table has 100 or 10,000 slots.
- **Diminishing returns.** Ratings convert linearly at a given level; nothing shrinks the % per point. What changes is each point's value:
  - Hit and expertise are linear until their caps, then worth nothing.
  - Crit is linear until the white crit limit, then helps only Maul.
  - Armor's damage reduction per point shrinks, but the effective health it adds per point stays constant.
  - Each 1% of dodge is worth *more* as total avoidance rises, because survival scales with 1 / (1 − avoidance).
  
  GearHead evaluates the whole loadout, so all of these effects are included automatically.
- **Spirit** regenerates health only out of combat (the Forever character sheet says "while not in combat"). It has no survival value unless something allows in-combat regen. GearHead reads both values from `GetHealthRegen()`, so if a talent or effect enables in-combat regen, it shows up in `/gearhead dump` and counts automatically.
- **HP5** ("Restores X health per 5 sec") is treated as working in combat. It adds X/5 health per second, which offsets incoming damage in the survival estimate. Because regen subtracts a fixed amount, the encounter's incoming DPS now slightly affects survival percentages.
- **Intellect** adds mana and **spell** crit. **Melee** crit applies to white swings, Maul, Swipe, Lacerate (including its ticks: 27.6% in the UBRS log), and Primal Bite. Thorns and Frenzied Regeneration never crit (0 of 480 and 0 of 26 in the log), so Intellect has no Bear damage or survival effect in this model.
- **Spell damage** affects Thorns (planned for milestone 3) and caster-form spells. It has no effect in the current swing model.
- **Resistance** matters only when you set a magic share with `/gearhead magic`, since physical damage ignores it. The formula is the classic-era average; Forever's exact rule is not yet confirmed.

**Not yet modeled:** Swipe, Lacerate, Primal Bite, Thorns, the Rage budget, procs/on-use, set bonuses, multiple targets, and tooltip integration. These are milestones 3–4 in the architecture doc.

## Testing

The calculation modules are plain Lua with no WoW API calls, so the in-game `/gearhead test` and the standalone runner execute the same code.

```powershell
winget install DEVCOM.LuaJIT   # once; LuaJIT matches WoW's Lua 5.1 semantics
luajit tests/run.lua            # add -v for per-case debug output
```

The runner exits non-zero on any failure and has two parts:

1. **Calculation suite** ([GearHead/TestSuite.lua](GearHead/TestSuite.lua)): every row of the doc's *First build acceptance tests* table. This includes reference swing DPS `60.605055`, survival `11.25 s`, the realistic upgrade (`61.162080`, `+0.919107%`, `+2%`, score `+1.459553`), the hit cap and expertise thresholds, the white crit room, outcome bounds, Maul fraction endpoints, ratio endpoints, unavailable baselines, and pending/unsupported gear. It also covers the six single-input weights from the synthetic example, slot resolution, and grip changes. Failures are tagged with the stage that differs: projection, outcomes, frequency, scoring, slots, or requests.
2. **Client integration** ([tests/client_spec.lua](tests/client_spec.lua)): loads every addon file in TOC order against a mock WoW API ([tests/wow_mock.lua](tests/wow_mock.lua)) with deferred item loading. It covers slash commands, async compare, dropping superseded requests (both by cancel and by late response), dual-slot options, unmodeled effects, missing and restricted (secret) API values, caster-form warnings, setting validation, re-running after an equipment change, and error handling.

### Combat log analysis

Enable advanced combat logging in game (`/combatlog`, with the advanced logging option turned on), then run:

```powershell
luajit tools/analyze-log.lua <WoWCombatLog.txt> [player name prefix]
```

With no name, the analyzer uses the logging player. It reports:
- the white attack table per target level
- swing gaps and haste regimes
- raw paw hits (`baseAmount`) against logged AP, restricted to Bear form
- observed armor reduction against the formula
- crit and glance damage
- per-ability totals
- white damage on bleeding vs non-bleeding targets (Rend and Tear check)
- Maul and Primal Bite against same-AP white hits plus their rank bonus, split by target bleed and compared with the talent prediction

Record conclusions in [docs/calibration.md](docs/calibration.md).

### In-game checklist

After `/reload` on a level 60 Druid in Dire Bear Form:

1. Run `/gearhead test`. All cases should pass.
2. Run `/gearhead status` and check the build, form 8, and talent config. **Unavailable inputs** should be `none`, and the **paw check** and **swing check** should show no `MISMATCH`.
3. Run `/gearhead compare` with a stat-only armor piece, then with a weapon that has a different DPS.
4. Equip the item and compare the character sheet (AP, crit, max health, armor) with the projection from `/gearhead debug on` plus `/gearhead dump` (copy the window text to share it).
5. Change form or spec and confirm the last comparison re-runs, then switch `/gearhead profile same-level` and `/gearhead split 70` and compare again.
6. Hover a ring or trinket in your bags: the tooltip should show one block per equipped slot, with the same scores as `/gearhead compare`.

## Debugging

- `/gearhead debug on` traces item requests, superseded or dropped requests, equip lines matched to item stats, and test case passes.
- `/gearhead dump` shows exactly what the model sees. A missing value is listed with its reason, such as an API that is not available, failed, or returned a restricted value. It also lists the `UnitArmor` parts and your active buffs, which explain any armor the breakdown leaves unexplained.
- **Prediction check:** after you `/gearhead compare` an item and then equip it, GearHead prints the predicted vs actual AP, armor, max health, crit, dodge, hit, expertise, Defense, and weapon DPS. This measures conversions such as the ×4.6 Dire Bear armor directly. Buffs that change in between also show up as differences.
- Command errors are caught, summarized in chat, and passed to the error handler with a stack, so **BugGrabber/BugSack** captures them.
- The tooltip scan flags `Equip:`, `Use:`, and `Chance on hit:` lines unless `GetItemStats` already returned the same number for a supported stat. Run `/gearhead debug on` to see which lines were matched.

## Layout

```text
GearHead/
  GearHead.toc            manifest (Interface 16001), file order, SavedVariables
  Core.lua                namespace, utilities, logging, request tracker, settings defaults
  Combat.lua              attack table, white/Maul factors, swing DPS, armor, survival   (pure)
  Profiles/FeralBear.lua  Bear rules, conversions, encounters, provisional list          (pure)
  Loadout.lua             stat-key normalization, slot resolution, gear delta, projection (pure)
  Compare.lua             evaluation, deltas, score, verdict/status, per-stat breakdown, stat weights (pure)
  Talents.lua             talent contributions (remove/add ranks) and sheet accounting  (pure)
  Fixtures.lua            synthetic snapshot, encounter, items, expected weights         (pure)
  TestSuite.lua           shared test cases and runner                                   (pure)
  Client.lua              WoW API adapter: snapshot, item loading, events, async compare
  Tooltip.lua             item tooltip comparison (TooltipDataProcessor post-call)
  Window.lua              copyable output window (/gearhead dump)
  Commands.lua            /gearhead commands and output formatting
tests/
  run.lua                 standalone runner (calculation suite + client spec)
  client_spec.lua         client integration tests
  wow_mock.lua            mock WoW API
tools/
  link-addon.ps1          junction into the Forever AddOns folder
  analyze-log.lua         combat log analyzer for calibration
docs/                     design documents and calibration log
data/druid.json           Forever Druid talent tree (names, ranks, text); checked by tests/data_spec.lua
samples/                  local combat logs for calibration (git-ignored)
```

## Roadmap

1. ~~Shared calculations with tests~~
2. ~~Client adapter, slash commands, and in-game comparison~~ (in-game validation in progress)
3. Full Bear rotation: Swipe, Lacerate, Primal Bite, Thorns, the Rage budget, multi-target, and tooltip output
4. Calibration from combat logs
