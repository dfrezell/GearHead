# GearHead addon architecture and implementation plan

The first GearHead build should make one real comparison on a level 60 Dire Bear in World of Warcraft Forever. It should also run a deterministic synthetic comparison through the same scoring code. That gives us a way to test item handling and game integration now, and a baseline for validating combat mechanics when logs arrive. The [Feral Bear DPS calculations](feral-bear-dps.md) define the formulas, ability data, and working assumptions.

## First playable build

Use a single front-facing target and provide two selectable profiles for same-level and raid-boss comparisons. Start with passive-stat armor and weapons. The first build calculates white swing and Maul DPS with a fixed Maul fraction of 25% as a provisional default. Use a physical damage profile and maximum health for a basic survival estimate. Label the result **Swing DPS estimate** and show the encounter assumptions with the result.

Use a slash command as the first in-game entry point. It exercises item loading, equipment selection, projection, scoring, and results without requiring tooltip integration for the first test.

| Entry point | Behavior |
| --- | --- |
| `/gearhead test` | Run the synthetic reference cases and print pass or fail with expected and actual values on failure. This works without a particular character or loadout. |
| `/gearhead status` | Show the detected client build, form, active talent config, selected encounter, Maul fraction, DPS/survival split, and any unavailable inputs. |
| `/gearhead compare <item link>` | Compare the linked item to the appropriate equipped slot. For two valid occupied slots, show both replacement options. Wait for item data before calculating. |
| `/gearhead profile <same-level\|boss>` | Set the encounter for subsequent comparisons. |
| `/gearhead split <dps percent>` | Accept 0 through 100 for the DPS share and use the remainder for survival. Start at 50/50 as a Bear profile default. |

Show equipped and candidate DPS and survival estimates, signed deltas, and an upgrade, downgrade, or tie for a complete comparison. Include an estimated or partial status when the comparison depends on provisional rules or omits a detected effect. The first game tests can use a passive-stat armor piece and a weapon whose passive stats and damage are supported. A swap that changes an unsupported proc or set bonus can still show the known stat contribution as a partial result. A missing item or slot input keeps the comparison pending or unavailable. Preserve a grip change as one atomic swap when all displaced slots can be resolved.

## Modules and data flow

Use plain Lua modules loaded in a defined order by the addon manifest. The calculation code takes tables of values and can run in the addon or in a standalone Lua test runner. A small client adapter owns WoW API calls, item loading, event handling, and any conversion lookups that need character state. Class profiles supply rules and coefficients to the shared calculation code.

```mermaid
flowchart LR
    Client[Forever client adapter] --> Base[Equipped snapshot and candidate item]
    Base --> Gear[Loadout projection]
    Rules[Class and encounter profiles] --> Gear
    Rules --> Model[DPS and survival calculations]
    Gear --> Model
    Fixtures[Synthetic fixtures] --> Gear
    Model --> Compare[Weights and comparison]
    Compare --> Output[Slash command results]
```

The proposed layout gives each part one reason to change.

| Path | Responsibility |
| --- | --- |
| `GearHead/GearHead.toc` | Declare addon metadata, file order, and saved preferences. Confirm the Forever interface version in the client when packaging the prototype. |
| `GearHead/Client.lua` | Read the active spec group and trait ranks, equipment, form, raw and effective stats, and item data. Resolve slots and assemble conversion inputs. |
| `GearHead/Loadout.lua` | Apply the actual gear delta, including displaced items. Produce equipped and projected stat snapshots and a list of unsupported effects. |
| `GearHead/Combat.lua` | Calculate attack outcomes, event damage, swing rates, mitigation, and the survival estimate from ordinary Lua values. |
| `GearHead/Profiles/FeralBear.lua` | Supply the known and provisional Forever rules for Bear. Include ability coefficients, applicable talent rules, encounter defaults, and the fixed Maul fraction. |
| `GearHead/Compare.lua` | Evaluate equipped and candidate scenarios, derive stat weights, normalize percentage changes, and classify the result. |
| `GearHead/Commands.lua` | Register commands, validate inputs, and format results. Add hover output after the command workflow passes in-game tests. |
| `GearHead/Fixtures.lua` and `tests/run.lua` | Share reference cases between `/gearhead test` and the standalone test runner. Fixtures supply fake item and player values through the same projection and scoring interfaces. |

### Calculation inputs and outputs

**Character snapshot.** Capture client build, level, form, active trait config and ranks, equipped item links, derived melee AP, raw and effective attributes, channel-specific hit and crit, haste, expertise, Feral Combat skill, maximum health, armor, and dodge. Capture them together so the candidate and equipped evaluations use the same context.

**Candidate and loadout projection.** Represent equipment by slot and complete item link. Subtract everything displaced by the candidate before adding its effects. Start from effective equipped stats and project only the gear change. For example, convert the difference in effective Strength into an AP delta and add that to the snapshot's AP. Apply only the change in any talent-dependent multiplier or conversion. Validate these projections by comparing the prediction with an actual equip and rereading character stats.

**Encounter and class rules.** Supply target level and position, base miss and avoidance, glancing parameters, armor reduction or the inputs to derive it, incoming attack assumptions, Maul share, and ruleset version. Give abilities a rank or spell ID, attack outcome model, damage school, coefficients, and event frequency. Keep special modifiers attached to the abilities and stats they affect. Another class can supply a different weapon model, actions, and resource rules while using the same comparison and scoring code.

**Result.** Carry baseline and candidate raw values, signed deltas, percentage changes, modeled components, rating units, and completeness status. Keep the unrounded values for the verdict and round only for display. Treat a score within `1e-6` percentage points of zero as a tie for the deterministic first model. If a required weighted metric has a zero or unavailable baseline, show the available component results and mark the combined score unavailable. A 100/0 split only requires DPS, and a 0/100 split only requires survival.

### Forever client integration

1. On login, read class, form, active spec group and trait config, equipped items, and effective stats. Refresh the snapshot on supported equipment, talent, stat, and shapeshift changes. Recheck the class, form, and gear immediately before a comparison. The local reference uses `C_SpecializationInfo.GetActiveSpecGroup`, `C_SpecializationInfo.GetCombatConfigIDForSpecGroup`, and `C_Traits` to expose the active build. [Forever class talent UI](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_PlayerSpells/Camelot/ClassTalents/Blizzard_ClassTalentsFrame.lua#L111)
2. Use `GetInventoryItemLink` and `C_Item` for equipped and candidate data. Verify actual stat keys, weapon information, and asynchronous result behavior in Forever. A pending item request can finish after gear or profile changes. Recheck the active request and current snapshot before displaying the comparison. [Forever equipment UI](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua#L2172) · [Forever item APIs](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_APIDocumentationGenerated/ItemDocumentation.lua#L1004)
3. Confirm supported API calls from an ordinary addon. If a requested value is missing or restricted, report that input as unavailable. Check `GetArmorEffectiveness` on the projected armor and attacker level before using it as an input. The first build needs an equipped snapshot and item data. Offline combat logs provide a separate validation input. [Forever armor API call](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua#L2392) · [Forever combat log API restrictions](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_APIDocumentationGenerated/CombatLogDocumentation.lua#L130)

## Survival and combined score

Start with no external healing and one steady stream of avoidable physical damage. Let `incoming raw DPS` be fixed for the comparison. Use the attacker's level and the loadout's projected armor to determine mitigation. Use the encounter's applicable avoidance probability after projecting the candidate's supported stats.

```text
incoming effective DPS = incoming raw DPS × (1 − armor reduction)
                                          × (1 − applicable avoidance)

survival seconds estimate = maximum health / incoming effective DPS
landed-hit effective health = maximum health / (1 − armor reduction)
```

Display the survival time as a steady-pressure estimate. Landed-hit effective health is a separate readout for fully landed physical burst. It helps explain a case where greater dodge improves average survival while the bear has less health available to absorb consecutive hits. Incoming critical hits, crushing blows, magic damage, absorbs, and self-healing need explicit encounter rules when added. Thick Hide's Defense-to-Armor conversion belongs in gear projection once it has been validated for the active talent and form. [Blizzard's Forever Druid deep dive](https://worldofwarcraft.blizzard.com/en-gb/news/24301515/world-of-warcraft-forever-class-deep-dives-hunter-and-druid)

```text
dps change (%)      = 100 × (candidate DPS / equipped DPS − 1)
survival change (%) = 100 × (candidate survival / equipped survival − 1)
score               = dps share × dps change + (1 − dps share) × survival change
```

A 50/50 split values a 1% DPS gain and a 1% survival gain equally. GearHead measures an individual stat weight by perturbing the equipped loadout by a stated amount and calculating the resulting difference. It uses a full gear replacement for the actual verdict, including capped stats. The same stat may change both components through separate supported mechanics.

## Implementation milestones

### 1. Test the shared calculations

Implement the stat and equipment inputs, Bear swing and Maul outcome models, fixed-frequency calculation, simple survival estimate, and comparison score. Encode the worked example as a fixture. Run the same fixtures from a standalone Lua process and from the addon command. Give each failure enough output to identify whether stat projection, attack outcomes, frequency, or scoring differs.

### 2. Test a real item in Forever

Add the manifest, client adapter, and slash commands. Confirm that the build loads, detects Dire Bear, and completes a pending item request. Test a stat-only armor swap and a weapon swap that changes weapon DPS. Check candidate predictions against the actual equipped character sheet for supported AP, weapon damage, crit, max health, and armor. Swap specialization or form and recheck the reported context. The first playable build is complete when the tests below pass.

### 3. Add the rest of the Bear rotation

Add Swipe and Primal Bite as direct events, Lacerate as an application plus independently ticking stacks, and Thorns as an encounter-triggered effect. Validate the active rank and relevant talent effects. Add a Rage budget with explicit resources gained, spent, refunded, and forgone, then derive ability frequencies from a stated priority. Expand to dungeon packs by evaluating each target's outcomes and uptime before summing damage. Add the item-tooltip presentation after the command workflow is reliable.

### 4. Calibrate from combat logs

Keep the original arithmetic fixtures. Add small, reproducible samples from the user's logs as they arrive. For each assumption, record the build and hotfix context, test conditions, source, model prediction, observed result, and any correction. A calibrated single-target profile should precede claims about whole-rotation or multi-target accuracy.

## First build acceptance tests

Run the calculations with a numeric tolerance of `1e-6` where exact decimal representation is unavailable. The synthetic survival fixture uses 4,500 max health and 400 effective incoming DPS. Combine it with the [synthetic swing fixture](feral-bear-dps.md#synthetic-swing-example) for the following tests.

| Case | Expected result |
| --- | --- |
| Reference DPS and survival | Swing DPS `60.605055`. Survival `11.25` seconds. |
| Realistic synthetic upgrade | +1 weapon DPS and +90 max health yield `61.162080` swing DPS and `11.475` seconds. Relative changes are `+0.919107%` DPS and `+2%` survival. The 50/50 score is `+1.459553` points. |
| Identical loadouts | Every delta is zero and the verdict is a tie. |
| Hit cap boundary | At 7.5% hit, adding 2 percentage points uses 0.5 against the working 8% boss cap and zero against the 5% equal-level cap. |
| Expertise thresholds | At 6% expertise against a target with 6.5% dodge and 14% parry, adding 1 percentage point removes 0.5 points of dodge and 1 point of parry. |
| White crit room | In the swing fixture, white crit can occupy at most `0.315` of attempts. Additional crit can still affect an eligible Maul roll. |
| Attack outcome bounds | Outcome probabilities remain in `[0, 1]` and sum to one, including when avoidance leaves little room for glances or crits. |
| Maul replacement | At a Maul fraction of zero, there are only white swings. At one, Maul uses every swing. Total scheduled swings are identical. |
| Ratio endpoints | The score equals the DPS percentage change at 100% DPS and the survival percentage change at 0% DPS. |
| Unavailable baseline | At 50/50, an unavailable survival baseline leaves the combined score unavailable. At 100% DPS, a valid DPS baseline is sufficient. |
| Pending or unsupported gear | Never interpret missing data as zero. A known incomplete comparison reports its coverage. A late item response cannot display results for a superseded request. |
| In-game comparison | Compare a supported item, equip it manually, and verify projected supported stats against the character sheet. The result updates after changing equipment, form, or spec. |

## Combat log validation cases

Capture a set of runs with the same character level, form, build, target level and type, position, buffs, and debuffs. Record the before and after item links and character sheet values. Include duration and per-event attempts, normal hits, crits, misses, dodges, parries, glances, and blocks where applicable. Distinguish Maul replacements from white swings and capture Rage changes if the recording supports them.

| Question | Controlled comparison | What to compare |
| --- | --- | --- |
| How do weapon DPS and AP feed the paw? | Swap one input at a time or record all changed stats so the model can account for them. | Normal hit distribution, swing interval, and average raw hit after accounting for known mitigation. |
| Where are the hit and expertise breakpoints? | Compare same-level and boss-equivalent front-facing targets with gear near the proposed caps. | Miss, dodge, and parry rates per attempt. Include sample counts and uncertainty before treating a low observed miss rate as a cap. |
| Why does Maul show a higher crit rate? | Keep talents, position, and target constant across two crit levels, then vary relevant talents separately. | White and Maul crits per attempt and per landed attack, glance fraction, crit damage multiplier, and how each rate responds to added crit. |
| How do Lacerate, Swipe, and Rage change the weights? | Log cast and tick outcomes at known stacks, target counts, and AP. Capture comparatively low and high Rage pressure. | AP coefficients, stack and tick rules, available Rage, and ability attempts per second. |

The first build can be tested before any logs are available. The log cases determine which provisional profile inputs can be promoted to measured values and which need more testing.
