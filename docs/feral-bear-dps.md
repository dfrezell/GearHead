# GearHead Feral Bear DPS calculations

GearHead values offensive stats in **expected character damage per second**. The equipped loadout provides the baseline. A candidate changes the character's stats, which change damage per event, event frequency, or both. The addon compares the two loadouts under the same encounter and rotation assumptions.

The first profile is a level 60 Dire Bear attacking from the front, with separate same-level and raid-boss targets. The API reference is the [Forever UI source at build 1.60.1.71139](https://github.com/Ketho/wow-ui-source-forever/tree/d9c22e32cb240afb82bb2ecefbb78ef935333f59). Blizzard's published mechanics and exported spell records establish inputs where available. Simulator-derived values are provisional until compared with Forever combat logs. The synthetic example below establishes expected arithmetic for tests.

## Stat inventory

Hit and crit gear can contribute to melee, ranged, and spell channels. Keep the channels distinct internally because character modifiers and ability attack tables can differ. Represent combat probabilities as fractions and display them as percentages. A one-percentage-point change is `0.01` in a formula. [Blizzard's Forever combat overview](https://worldofwarcraft.blizzard.com/en-us/news/24303313/world-of-warcraft-forever-deep-dive-panel-recap) · [Forever character sheet stats](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_UIPanels_Game/Camelot/PaperDollFrameConstants.lua#L35)

| Input | Feral Bear DPS relationship | Extension to other builds |
| --- | --- | --- |
| Strength | Working conversion is 2 melee AP per effective point. Apply any separate AP modifier at its actual calculation stage. | Class and form define attribute-to-AP conversions. |
| Agility | Converts to melee crit at the current level. Armor and dodge enter survival and may affect Rage through supported mechanics. | Cat and some other builds gain AP from Agility. Ranged AP can use a separate conversion. |
| Melee AP, Feral AP, ranged AP | Effective Bear melee AP increases paw damage and AP-scaled abilities. Verified Feral-only AP enters the form's AP pool once. Ranged AP applies to eligible ranged actions. | Abilities select melee AP, ranged AP, or another source. |
| Weapon damage, speed, DPS, and flat bonuses | Equipped weapon DPS feeds the Bear paw. Keep flat weapon damage, temporary enchants, and added damage by school as distinct inputs. | Other profiles can use weapon damage range, hand or ranged weapon, normalization, off-hand penalties, ammo, and wand damage. |
| Hit percent or rating | Reduces miss on the applicable table up to the cap for that attack and target. | Melee specials, dual-wield white swings, ranged attacks, and spells can have different caps. |
| Crit percent or rating and crit damage | Crit chance raises the frequency of crits. Crit damage changes the damage they deal. Crits can also change Rage or proc frequency. | Each attack or tick has its own eligibility, modifiers, and multiplier. |
| Expertise percent or rating | Reduces eligible enemy dodges and parries. A frontal Bear attack can benefit from both reductions. | Position and ability rules determine which outcomes are possible. |
| Feral Combat skill or weapon skill | Form skill and target Defense inform the attack table, including glances. | Other builds select skill by hand, weapon, or attack. |
| Haste and attack speed | Changes swing frequency and can change Rage income and proc frequency. | Use melee, ranged, or spell haste as appropriate to each event. |
| Armor penetration | Adds damage to armor-sensitive attacks by reducing applicable target armor. Value depends on the target and armor debuffs. | Reuse the physical mitigation model. |
| Spell power, school-specific damage, spell penetration or piercing, bonus healing | Can affect eligible spell damage such as self-cast Thorns. Use the character's spell damage attributable to any healing bonus once. | Casters and hybrids supply school coefficients, eligibility, and resistance rules. |
| Intellect, Spirit, mana, MP5, Rage, and resource effects | Rage can change Bear action frequency. Mana and related stats can matter when a profile includes shifting or mana-limited casting. | Use the active spec's resource budgets and stat conversions. |
| Stamina, health, armor, Defense, avoidance, block, resistances, and absorbs | Zero direct DPS in the first model. A supported damage or Rage mechanic can give a defensive stat an indirect DPS effect. | Supports reactive abilities and explicit conversions such as damage that scales with health. |
| Procs, on-use effects, enchants, idols, set bonuses, racials, and damage against specific targets | Apply the actual effect to eligible events at its trigger rate or uptime. Account for conditional bonuses and equipped set thresholds. | The same representation can handle extra attacks, damage, pets, summons, and temporary stat buffs. |
| Movement speed and encounter uptime | Affects DPS when the encounter model includes time out of melee range. | Can change active time or cast opportunities for other specs. |

For item projections, normalize gear inputs first. For example, compute the change in Agility-derived crit as `critFromAgility(newEffectiveAgility) − critFromAgility(oldEffectiveAgility)`. Use the analogous conversion for Strength-derived AP. An equipped AP snapshot already reflects active effects, so add only the projected AP delta to it. Use the Forever API to validate rating conversion and `C_Item.GetItemStats` output units. As a level-60 cross-check, WoWSims documents 10 hit, 14 crit, 10 haste, and 10 expertise rating per percentage point. [Forever conversion APIs](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_APIDocumentationGenerated/PlayerScriptDocumentation.lua#L221) · [WoWSims Druid stat conversions](https://github.com/wowsims/forever/blob/master/sim/druid/druid.go#L204) · [WoWSims rating conversions](https://github.com/wowsims/forever/pull/571)

## Weapon damage and ability scaling

Use effective Bear melee AP and the unhasted paw period `T₀`. For a weapon with base damage endpoints `min` and `max`, the starting equations are

```text
weapon DPS            = (min + max) / (2 × weapon speed)
average raw paw hit  ≈ T₀ × (weapon DPS + effective AP / 14) + flat paw damage
swings per second     = (1 + melee haste) / T₀
```

Blizzard confirms that equipped weapon DPS carries into Bear and Dire Bear. The character sheet uses 14 AP per raw weapon DPS, and WoWSims models a 2.5-second base paw period with damage-range rounding. This gives **+1 weapon DPS ≈ +14 AP for raw paw damage**. A direct AP coefficient such as Swipe's changes that equivalence for the full rotation. `UnitDamage` is useful for validating the equipped projection. Its reported damage must be treated as a derived value when comparing with a formula that already includes weapon DPS and AP. [Blizzard's Druid deep dive](https://worldofwarcraft.blizzard.com/en-gb/news/24301515/world-of-warcraft-forever-class-deep-dives-hunter-and-druid) · [Forever character sheet AP](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_UIPanels_Game/Camelot/PaperDollFrameStats.lua#L372) · [WoWSims paw model](https://github.com/wowsims/forever/blob/master/sim/druid/forms.go#L79)

| Damage event | Raw damage and frequency inputs |
| --- | --- |
| White swing | Average raw paw hit. Takes an available swing unless Maul replaces it. |
| Maul rank 7 | Paw hit + 128. Uses the next swing and spends Rage. |
| Primal Bite rank 3 | Paw hit + 77. Requires the talent and is limited by cooldown, global cooldown, and Rage. |
| Swipe rank 5 | `83 + 0.03 × AP` per eligible target, up to three. Evaluate each target independently when their armor or outcomes differ. |
| Lacerate direct hit | WoWSims' log-based model uses `0.10 × paw hit × stack count`, including the new successful application, up to five stacks. |
| Lacerate bleed rank 5 | Client records show 15 base damage per stack every 3 seconds and allow ticks to crit. WoWSims models zero direct AP scaling for the tick. Hit and expertise can still change tick DPS through successful applications and refreshes. |
| Self-cast Thorns | `base + 0.06 × caster spell power` per eligible trigger, followed by Nature damage rules. Trigger rate depends on the encounter. |

Spell ranks set the base amounts. Apply talent changes to stats, damage, cost, timing, or eligibility as appropriate. For example, Savage Fury modifies eligible attacks' damage, Ferocity reduces eligible Rage costs, and Natural Instinct modifies eligible abilities' crit damage bonus. Apply bleed-dependent modifiers only to supported events while their conditions hold. [Forever Feral spell records](https://github.com/wowsims/gamedata/blob/main/spells/druid/feral-combat.txt) · [Blizzard's Swipe and Thorns tuning notes](https://us.forums.blizzard.com/en/wow/t/wow-forever-beta-development-notes-%E2%80%93-updated-november-2/2360696) · [WoWSims Lacerate model](https://github.com/wowsims/forever/blob/master/sim/druid/lacerate.go)

## Attack outcomes and mitigation

Expected damage per attempt is `Σ(probability of outcome × damage on that outcome)`. Miss, dodge, and parry deal zero. Glances deal a fraction of a normal hit. A blocked hit deals damage after block. A crit multiplies the damage by the event's crit multiplier. If outcomes can overlap, model the combined outcomes explicitly so their probabilities sum to one.

### Hit, expertise, and skill

```text
miss  = max(0, base miss for the attack and target − effective hit)
dodge = max(0, target dodge − applicable expertise)
parry = max(0, target parry − applicable expertise), if parry is possible
```

For normal Feral Combat skill, use **5% melee hit for an equal-level target and 8% for a +3 boss** as working inputs. WoWSims' target formula gives those values. The local UI contains an unused `9.0` entry and delegates displayed caps to localized tooltip text. Confirm the live tooltip and observed miss rates before calibrating the boss profile. A swap from 7.5% to 9.5% hit gains only 0.5 percentage points of usable hit under the proposed boss cap. The equal-level profile is already capped. [Forever hit tooltip implementation](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_UIPanels_Game/Camelot/PaperDollFrameStats.lua#L454) · [WoWSims target attack table](https://github.com/wowsims/forever/blob/master/sim/core/target.go#L517)

While both dodge and parry are eligible and remain above zero, +1 percentage point of expertise can remove up to 2 percentage points of avoided attacks. After the dodge threshold, expertise still removes eligible parries, up to the parry threshold. Behind the target, the model includes only the outcomes that can occur from that position. Ask `GetGlancingBlowChance` and `GetGlancingBlowPenalty` for the form's Feral Combat skill and target Defense. Track the effects of skill separately from ordinary hit and expertise so a cap calculation can account for them once. [Blizzard's expertise overview](https://worldofwarcraft.blizzard.com/en-us/news/24303313/world-of-warcraft-forever-deep-dive-panel-recap) · [Forever Skills panel](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_UIPanels_Game/Camelot/SkillsFrame.lua#L267)

### White swing and Maul crit models

The following equations omit block, as does the synthetic fixture. Let `L` be `1 − miss − dodge − parry`, `g` be glance chance per attempt, `G` be the damage multiplier on a glance, and `K` be the crit damage multiplier for the event.

```text
white crit per attempt = clamp(adjusted crit chance, 0, L − g)
white outcome factor   = L − g × (1 − G) + white crit per attempt × (K − 1)

Maul outcome factor    = L × [1 + crit chance on eligible hits × (K − 1)]
```

The Maul formula uses the separate crit roll modeled by WoWSims. The white table can cap crit when misses, avoidance, and glances occupy enough of the table. Compare Maul and white swing logs with both `crits / attempts` and `crits / landed attacks`. Treat glances as landed and report them separately. A Maul-specific crit chance modifier requires evidence beyond a difference between the two observed rates. Natural Instinct is a modifier to the crit **damage bonus** for eligible abilities. For example, increasing a 100% crit damage bonus by 20% yields a 2.20 multiplier. [WoWSims melee outcome rules](https://github.com/wowsims/forever/blob/master/sim/core/spell_outcome.go#L301) · [Forever Maul and Natural Instinct records](https://github.com/wowsims/gamedata/blob/main/spells/druid/feral-combat.txt#L1227)

For armor-sensitive damage, use `raw damage × outcome factor × (1 − armor reduction)`. For confirmed flat penetration, start with `max(0, target armor after applicable debuffs − flat penetration)`. The Forever UI calls `C_PaperDollInfo.GetArmorEffectiveness(armor, attackerLevel)`. Bleeds and magical damage use their own mitigation rules. [Forever armor-effectiveness implementation](https://github.com/Ketho/wow-ui-source-forever/blob/d9c22e32cb240afb82bb2ecefbb78ef935333f59/Interface/AddOns/Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua#L2392)

## Rotation and item weights

```text
swing DPS = swings per second × [(1 − Maul fraction) × expected white damage
                                + Maul fraction × expected Maul damage]

total DPS = swing DPS
          + Σ (other ability attempts/s × expected damage/attempt)
          + Σ (ticks/s × expected damage/tick)
          + Σ (procs/s × expected damage/proc)
```

The first test uses a fixed Maul fraction to isolate damage math. A rotation model can later choose Maul frequency from available Rage, ability priorities, and swing opportunities. Rage-generating swings, their crits, incoming attacks, costs, and refunds belong in that calculation. Include any Rage forgone when Maul replaces a white swing. Keep threat as a separate output if it is modeled. [Blizzard's Bear Rage tuning notes](https://us.forums.blizzard.com/en/wow/t/wow-forever-beta-development-notes-%E2%80%93-updated-november-2/2360696) · [WoWSims Maul replacement](https://github.com/wowsims/forever/blob/master/sim/druid/maul.go#L96)

For a stat weight, add one defined amount to the equipped loadout and divide the change in DPS by that amount. For a hit or crit weight, label the step as either one rating point or one percentage point. For the actual verdict, evaluate the full candidate loadout to account for caps and interactions. With a positive baseline DPS, the slider input is `100 × (candidate DPS − equipped DPS) / equipped DPS`. The [addon architecture](addon-architecture.md) defines the other slider input and the test plan.

## Synthetic swing example

Use a 45 DPS weapon, 700 AP, a 2.5-second paw swing, zero haste and flat bonus damage, and a Maul fraction of 0.25. Set miss to 8%, dodge to 6.5%, parry to 14%, block to zero, glance to 40% at 65% damage, adjusted crit to 20% on each table before the applicable roll, and armor damage reduction to 30%. Both crit multipliers are 2.0. These are fixture inputs and do not establish an actual boss attack table.

```text
raw paw hit    = 2.5 × (45 + 700/14)                           = 237.50000
expected white = 237.5 × 0.70 × (0.715 − 0.40×0.35 + 0.20)    = 128.84375
expected Maul  = (237.5 + 128) × 0.70 × 0.715 × 1.20          = 219.51930
swing DPS      = (0.75×128.84375 + 0.25×219.51930) / 2.5       = 60.605055
```

Each row applies one change to the same fixture. The Maul fraction stays fixed.

| Input change | Swing DPS gained |
| --- | ---: |
| +1 weapon DPS | 0.557025 |
| +10 effective Strength, yielding +20 AP | 0.795750 |
| +1 percentage point of hit, with room below cap | 0.805770 |
| +1 percentage point of expertise, with dodge and parry remaining | 1.611540 |
| +1 percentage point of crit | 0.681683 |
| +1 percentage point of melee haste | 0.606051 |

The same engine can calculate full rotation weights when supplied with more events and their rates. The swing fixture gives a hand-checkable baseline for testing that engine before combat logs arrive.
