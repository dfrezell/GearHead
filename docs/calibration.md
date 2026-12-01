# GearHead calibration log

This log records each model assumption checked against Forever data: the source, the conditions, the model's prediction, what was observed, and any correction made. It follows the process in [addon-architecture.md, milestone 4](addon-architecture.md#4-calibrate-from-combat-logs). The arithmetic fixtures in `GearHead/Fixtures.lua` stay pinned to the original worked example, with no talents, and do not follow these corrections.

Reproduce the log numbers with:

```powershell
luajit tools/analyze-log.lua samples/WoWCombatLog-120126_115214.txt
```

## Audit summary (2026-12-01)

The status of every damage and health assumption before talent modeling. Details and evidence are in the findings below.

**Damage**

| Assumption | Status | Evidence |
| --- | --- | --- |
| Paw = 2.5 × (weapon DPS + AP / 14) × sheet multiplier | Confirmed | Paw check +0.2% (S2, S7) |
| Swing period 2.5 s / (1 + haste) | Confirmed | L1 bimodal gaps (Warchief's Blessing); swing check exact (S7) |
| White crit ×2.0 | Confirmed | L1 1.995 (n=145), L2 2.004 |
| Sheet multiplier ×1.10 (Naturalist 5/5) applies to all damage, including Maul's +128 | Confirmed | Permanent (present without Warchief's Blessing, S7). White damage at equal logged AP matches across L1 and L2 (±3%), so Camp Benefits adds nothing. Maul ratios fit "whole ability × 1.10" in both logs (L1 1.296 ± 0.011, L2 1.287 ± 0.013 vs 1.30; Primal Bite 1.171 ± 0.005 vs 1.171). |
| Maul = (paw + 128) × Savage Fury 1.10 × Rend and Tear 1.15 (bleeding) | Confirmed | As above; non-bleeding Maul 1.128 ± 0.026 vs 1.133 (L2). Tooltip: 154 = 128 × 1.10 Savage Fury × 1.10 Naturalist. |
| Rend and Tear: abilities only | Confirmed | White on bleeding / non-bleeding 0.987 (L1) |
| Target armor reduction (attacker level 60) | Confirmed | L1, within 0.001 on 10 of 11 armor values |
| Maul crit multiplier 1 + 1.0 × (1 + 10% × Natural Instinct rank) | Confirmed | Natural Instinct 2/2: +20% crit bonus on melee abilities = ×2.20. Observed 2.11 (L1, n=6) and 2.20 (L2, n=3); white crits stay ×2.0. Rank read from the trait config. |
| Glancing chance and penalty | Partly confirmed | The client gives 40% at 65% for a +3 boss (matches the profile). Logs cover levels 60–62 only. |
| Boss attack table (8% hit cap, 6.5% dodge, 14% parry), crit suppression | Unverified | No level 63 data; 0 misses at 7% hit vs ≤62 is consistent |
| Maul share 25%, bleed uptime 100% boss / 75% same-level | Modeling assumptions | Replaced by a Rage and rotation model later |

**Health and survival**

| Assumption | Status | Evidence |
| --- | --- | --- |
| Health = 10 × Stamina × health modifier (1.05) + Dire Bear 1240 × 1.05 | Confirmed | Bear − caster 1995 exactly (S1) |
| Heart of the Wild: Stamina × (1 + 4% per rank) in Bear | Confirmed | 397 / 331 = 1.20 (S1, S4) |
| Armor: ×4.6 on item armor, Thick Hide, and armor kits; flat libram, Agility, buffs | Confirmed | 8 in-game removals within 1.2 armor; whole sheet 8329.2 vs 8330 |
| Thick Hide only in Bear and Moonkin forms | Confirmed | Caster armor exact without it (S4) |
| Player dodge from the sheet; attacker miss = 5% + 0.04% × (Defense − attacker skill) | Confirmed | L1 vs levels 59–60: dodge 17–18% vs 16.85%, miss 8.1–8.2% vs 6.7–6.9% (n=379, within noise) |
| **Attacker crits and crushing blows** | **Was missing; now modeled** | L1: mobs crit 2.9–4.7% (sheet formula 3.1–3.3%). Survival now uses the sheet's crit (5% + 0.04% per skill gap) and crushing (15% vs a +3 boss) formulas. |
| No in-combat regen | Confirmed | 0.00/s (S2) |

**Talents** (text from `data/druid.json`)

| Assumption | Status | Evidence |
| --- | --- | --- |
| Nature's Reach 2/2 (+4% hit) applies to melee | Confirmed | Sheet hit 7% = gear 3% (Mask 2%, Beads 1%) + 4% exactly |
| Crit talents: Sharpened Claws +6%, Nature's Majesty +4%, Leader of the Pack +3% | Consistent | Sheet crit 22.7% = gear 1% + Agility 7.8% + talents 13% + 0.9% other (base) |
| Feral Swiftness +4% dodge | Consistent | Sheet dodge 16.85% = gear 2.5% + Agility/Defense 9.5% + 4% + 0.8% other (base) |
| Predatory Strikes +150% of level AP | Confirmed | Bear − caster AP 270 = Dire Bear 180 + 90 |
| Primal Bite bonus | Resolved | `druid.json` shows the talent's rank 1 ability (+42). The trained rank 3 is +77, and the in-game tooltip shows **84 = 77 × 1.10 (Naturalist)**, so the game applies Naturalist to the flat bonus. That matches the logs: `baseAmount` already includes all damage multipliers and only crit, glance, and armor are separable; Primal Bite measured +143 over same-AP white on bleeding targets vs 77 × 1.10 × 1.15 + 0.15 × paw ≈ +149 predicted (L1). |
| Lacerate (rank 5) | Confirmed | Tooltip 90 = 75 × 1.10 Naturalist × 1.10 Genesis (rank 1 in `druid.json` is 20). **Ticks** every 3 s = floor(15 × stacks × 1.10 × 1.10 × 1.15 Rend and Tear) = 20, 41, 62, 83, 104 for 1–5 stacks: exact in L2 (n=37), within 2% in L1 (n=228). Rend and Tear applies to Lacerate's own ticks. **Initial hit** ≈ 0.10 × white raw × stacks after the application (max 5) × 1.15 once the target bleeds: L1 0.115–0.118 per stack (n=236), L2 0.095 on a fresh target and 0.104–0.113 after. Savage Fury does not apply. Not in the swing model yet (rotation phase). |
| Health modifier 1.05 | Read live (`GetUnitMaxHealthModifier`) | Source not identified (possibly racial) |

## Sources

| ID | Source | Conditions |
| --- | --- | --- |
| S1 | `/gearhead dump`, 2026-12-01, Walnut (level 60 Druid), in Dire Bear Form and in caster form | Same gear and buffs in both forms. Warchief's Blessing was active (+15% melee haste). |
| T1 | In-game tooltips, 2026-12-01 | **Dire Bear Form:** +180 AP, +360% armor contribution from items, +1240 health. **Thick Hide 3/3:** +3 base armor per level, and +2.0 base armor per Defense above 5 × level; form multipliers apply to this armor. **Savage Fury 2/2:** +10% Maul damage. **Predatory Strikes:** +150% of level as AP in Cat, Bear, and Dire Bear. **Rend and Tear 5/5:** +15% damage against bleeding targets. |
| L1 | `samples/WoWCombatLog-120126_115214.txt`, Upper Blackrock Spire, 11:52–12:50, build 1.60.1 | Advanced combat logging, five-player group, multi-target pulls, targets level 54–62. Group buffs changed during the run. Mostly Swipe; about 20 Mauls. Bleeds on targets came from Deep Wound (a warrior), Lacerate, Rend, and Garrote. |
| S2 | `/gearhead dump`, 2026-12-01, Walnut in Dire Bear Form | Same gear as S1. Buffs: Mark of the Wild (+385 armor, +16 attributes, +27 resistances) and Warchief's Blessing (+300 health, +15% haste, +10 mana per 5 s). AP 716, armor 8330, all resistances 35 except Holy (27 from Mark of the Wild + 8 from elsewhere). |

### S1 snapshot

| Value | Dire Bear | Caster |
| --- | ---: | ---: |
| Strength / Agility | 201 / 156 | 201 / 156 |
| Stamina | 397 | 331 |
| AP (`UnitAttackPower`) | 828 | 558 |
| Max health | 7154 | 5159 |
| Armor | 8580 | 2438 |
| Crit | 22.70% | 5.00% |
| Hit / expertise / haste | 7.00% / 3.10% / 15.00% | same |
| Dodge | 16.85% | — |
| Weapon DPS | 51.4 | 51.4 |
| Rating per 1% (hit / crit / haste / expertise) | 10 / 14 / 10 / 10 | — |

## Findings

| Assumption | Prediction | Observation | Result |
| --- | --- | --- | --- |
| Unhasted paw period `T0 = 2.5 s` and `swings/s = (1 + haste) / T0` | 2.50 s unhasted, 2.17 s at +15% | L1: swing gaps are bimodal, with 221 near 2.17 s and 224 near 2.50 s. The fast mode ends at 12:22:17, when Warchief's Blessing is removed. | **Confirmed.** S1's 15% haste comes from Warchief's Blessing. |
| White crit multiplier `K = 2.0` | 2.0 | L1: crit damage / normal = 1.995 (n=145) | **Confirmed.** |
| Armor reduction `armor / (armor + 400 + 85 × 60)` for a level 60 attacker | Formula | L1: matches the logged target armor to 0.001 on 10 of 11 armor values | **Confirmed** as the fallback when `GetArmorEffectiveness` is unavailable. |
| Glancing chance rises with target level | Same-level 10%, boss +3 40% | L1: 14.5% vs level 60 (n=186), 21% vs 61, 34% vs 62, none vs lower levels | Consistent. The client supplies the glancing chance and penalty in game. |
| Hit cap: 7% hit vs level 60–62 | No misses | L1: 0 misses in 540 white attempts | Consistent. |
| Bear AP = caster AP + form bonus | +180 (Dire Bear) + 90 (Predatory Strikes 1.5 × 60) = +270 | S1: 828 − 558 = 270 | **Confirmed.** Flat, so it doesn't affect gear deltas. |
| Rend and Tear applies to white swings | — | L1: white base damage on bleeding / non-bleeding targets at the same AP = 0.987 (n=53) | **Abilities only**; white swings are unchanged. |
| Maul = (paw + 128) × Savage Fury × Rend and Tear | ×1.265 on bleeding targets (1.10 × 1.15), ×1.10 otherwise | L1: Maul base / (same-AP white + 128) = 1.307 bleeding (n=17), 1.213 not bleeding (n=3) | **Adopted:** `maulBonus = 128` with talent multipliers read from the trait config. Rend and Tear is weighted by encounter bleed uptime (boss 100%, same-level 75%, the share of white hits on bleeding targets in L1). |
| Primal Bite = (paw + 77) × Rend and Tear | ×1.15 bleeding, ×1.00 not | L1: 1.176 bleeding (n=113), 1.037 not bleeding (n=16) | Consistent. Not used by the first build; recorded for milestone 3. |
| Remaining ability residual | — | Every ability ratio sits 2–4% above its talent prediction. S2: `UnitDamage` reports a ×1.10 all-damage multiplier, which also scales the flat bonus. That predicts +2.7% for Maul and +1.8% for Primal Bite. | **Explained.** The model applies the sheet multiplier to all damage. L2 shows the multiplier is absent when Camp Benefits and Warchief's Blessing are removed, so it is probably a buff. |
| Swipe = 83 + 0.03 × AP | — | L1: base ≈ 99 + 0.055 × logged AP (n=791) | Not used by the first build. Revisit in milestone 3 with Rend and Tear and the all-damage multiplier separated out. |
| Paw hit = 2.5 × (weapon DPS + AP / 14) × sheet multiplier | S2: 2.5 × (51.4 + 716/14) × 1.10 = 282.0 | S2: `UnitDamage` average is 281.4 (+0.2%). The swing period is 2.174 s on both the model and the sheet. | **Confirmed.** Equipped weapon DPS counts in full, and AP adds 1 DPS per 14. |
| Dire Bear item armor | ×4.6 on item armor and Thick Hide base armor (T1) | S2 breakdown: 4.6 × (tooltip items 1246 + Thick Hide 266) + Agility 312 = 7267 vs sheet 8330, leaving +1063. Mark of the Wild adds 385 flat armor (not multiplied, since Dire Bear multiplies item armor only), so **+678 is unexplained**. Applying the same breakdown to S1: caster leaves 614, Bear leaves 1313. If the gear is unchanged, a single flat buff amount can't fit both. Solving the S1 pair gives about 194 more *multiplied* armor than the tooltips show (enchants or armor kits?) and about 420 flat. | **Open.** ×4.6 is kept, and the armor check now subtracts known buff armor. Your gear has 245 armor from enchants (three Rugged Armor Kits at +40 each, plus a +125 libram). In S1 caster form, 1246 tooltip + 245 enchants + 266 Thick Hide + 312 Agility + 385 Mark of the Wild = 2454 vs 2438 on the sheet. That fits only if `GetItemStats` **excludes** enchants. GearHead now adds enchant armor with ×4.6. For S2 this predicts 8779 vs the sheet's 8330, which would leave about 125 of the tooltip armor as unmultiplied green bonus armor (−449 / 3.6). The Feralheart Pauldrons' +50 bonus is part of that. `/gearhead item 3` shows how bonus armor is reported. The prediction check measures it directly: equip a compared armor piece in Dire Bear and the armor line should change by 4.6 × that piece's tooltip armor. |
| Thick Hide and Defense | +180 base armor at 60, +2.0 per Defense above 300, ×4.6 in Dire Bear | T1 | **Adopted.** Defense rating is now projected into armor (×9.2 per Defense point in Dire Bear at 3/3), 0.04% dodge per point above 5 × level, and attacker miss (5% − (5 × attacker level − Defense) × 0.04%), using the character sheet formulas. Defense and dodge rating need the client's rating conversions; without them the stat is reported as not modeled. |
| Bear Stamina multiplier | 1.0 | S1: 397 / 331 = 1.20. In-game: Heart of the Wild 5/5 tooltip says "+20% health". The 1995 health gap = 1.05 × (66 × 10 + 1240) only fits if it works through Stamina. | **Resolved:** 1 + 4% × Heart of the Wild rank, read from the trait config, in Bear forms. |
| Bear health | +66 Stamina × 10 × 1.05 + 1240 × 1.05 | S1: +1995. S2: `GetUnitMaxHealthModifier` = 1.05. 1.05 × (660 + 1240) = 1995. | **Explained.** The 1.05 health modifier applies to the Dire Bear bonus too. Health per Stamina = 10.5. |
| Which events crit with melee crit | — | L1: Lacerate ticks crit at 29.4% (direct hits 25.8%), close to the white rate; Thorns 0/480 and Frenzied Regeneration 0/26 never crit | Intellect and spell crit have no effect on modeled Bear events. |
| Spirit health regen | Out of combat only (character sheet) | S2: 0.00/s in combat, 9.38/s out of combat | **Confirmed.** No in-combat regen. HP5 items add X/5 per second. |
| Defense rating | — | S2: `GetCombatRatingBonusForCombatRatingValue` gives 1.0 rating per Defense point | Defense rating converts 1:1 to Defense skill. |
| Agility to crit and dodge, Strength to AP | 20 per 1%, 2 AP | S1: caster crit 5.0% is lower than the 20-per-1% guess implies | The client now uses `GetCritChanceFromStat`, `GetDodgeChanceFromAttribute`, and `GetAttackPowerForStat`. |

### S3: `/gearhead dump` and `/gearhead item`, 2026-12-01

- **Enchant text** is "Enchanted: Stamina +5 and Armor +40" (stat name first). The parser now reads both orders.
- **Bonus armor** is folded into `GetItemStats`: the Feralheart Pauldrons report `RESISTANCE0_NAME = 186`, while the tooltip shows "136 Armor" and "+50 Armor" as separate lines. GearHead splits base and bonus from those lines.
- **Set bonuses** (Feralheart Raiment 6/8) are listed as active "Set:" lines and are already in the snapshot. Only swaps that change the piece count are flagged.
- **`UnitArmor`** in Dire Bear: baseline 3206 + bonus 5124 = effective 8330. *Correction (S4):* this "bonus" is not the form bonus, since caster form reports a bonus of 1358 with no form active. It is not used to derive the multiplier.
- **Baseline 3206** vs 1246 items + 245 enchants + 266 Thick Hide + 312 Agility + 385 Gift of the Wild = 2454, which leaves **752** from buffs in this snapshot that the model doesn't know (Camp Benefits, Poised, Magical Awareness?). Flat buffs cancel out of gear comparisons.

### S4: caster and Dire Bear dumps back to back, 2026-12-01

Same gear and buffs (Gift of the Wild, Warchief's Blessing, Camp Benefits, Poised, Magical Awareness, and Veteran Adventurer's Loyal Companion in caster form). Base item armor is 1146 after splitting out 100 of bonus armor; enchants add 245.

| Form | Model | Sheet | Difference |
| --- | --- | ---: | ---: |
| Caster | 1146 items + 245 enchants + 100 bonus + 312 Agility + 385 Gift of the Wild = **2188** | 2188 | **0** (with no Thick Hide) |
| Dire Bear | 4.6 × (1146 items + 266 Thick Hide + 245 enchants) + 100 bonus + 312 Agility + 385 = **8419** | 8330 | −89 (1.1%) |

- **Thick Hide applies only in Bear, Dire Bear, and Moonkin forms.** The caster check comes out −266 (exactly Thick Hide) until it is excluded. **Adopted.**
- **`GetItemStats` excludes enchants**, and **Gift of the Wild gives 385 armor**. Both are confirmed by the exact caster fit. Today's other buffs add no armor.
- **Dire Bear multiplies base item armor, armor enchants, and Thick Hide by 4.6; bonus armor, Agility armor, and buff armor are flat.** Every other split misses by 400–870. The −89 most likely sits in the Thick Hide term (about 19 base armor). That term changes only with Defense, so gear comparisons are unaffected except for Defense rating.
- Bear − caster: Stamina 397 / 331 = 1.20 and AP 784 − 514 = 270 again. Max health 7154 − 5159 = 1995 = 1.05 × (66 × 10 + 1240).
- The paw check compares against the Bear paw only. In caster form the sheet shows the halberd (3.13 s at +15% haste), so the check is now skipped outside Bear.

### S5: `/gearhead item all`, 2026-12-01

- Totals: 1146 base, 100 bonus (Pauldrons +50, Stoneskin Gargoyle Cape +50), and 245 enchant armor. These match S4.
- **Ouroboros Ring** has only a "+100 Armor" line, with no base line. It is currently counted as base (multiplied). The Dire Bear fit needs about **125** of the 1757 armor (items, enchants, Thick Hide) to be unmultiplied: (8330 − 697 − 1757) / 3.6 = 1632 multiplied. Treating the ring as multiplied leaves 100 unmultiplied (−89, the current model). Treating all "+N Armor" lines as unmultiplied leaves 200 (+271). Neither fits exactly. A ring swap in Dire Bear decides it: the armor change should be 100 (flat) or 460 (×4.6).
- **Percentage equip lines are stats**, not effects: "Improves your chance to hit by 2.0%", "…critical strike by 1.0%", "Increases your chance to Dodge an attack by 1.0%", and "Reduces chance to be Dodged or Parried by X%" (expertise). The sheet's 3.10% expertise is exactly Adaptive Combat Assistant 1.1% plus Tuskblade Halberd 2.0%. These are now read into hit, crit, dodge, and expertise. **S7 (in-game debug):** `GetItemStats` already reports each of these lines as a rating (for example, hit rating for the Mask's 2.0%), so GearHead treats the line as covered and counts the rating once.
- Still not modeled: Crusader (proc), on-use trinkets (Lucky Shovelnose Tuft, Adaptive Combat Assistant's shield), and Idol of Brutality (Maul/Swipe Rage cost; Rage is not modeled).

### S6: in-game removals in Dire Bear, 2026-12-01 (sheet 8330)

| Removed | Sheet drop | Model | Conclusion |
| --- | ---: | --- | --- |
| Ouroboros Ring ("+100 Armor" only) | 460 | 100 × 4.6 = 460 | "+N Armor" lines are item armor, multiplied |
| Ezra's Seal of Authenticity (+3 Defense) | 28 | 3 × 2.0 × 4.6 = 27.6 | Thick Hide Defense armor is multiplied |
| Feralheart Pauldrons (136 + 50 armor, +8 Agi, +5 Def) | 918 | 186 × 4.6 + 16 + 46 = 917.6 | The white "+50 Armor" is multiplied |
| Feralheart Legguards (160 armor, +9 Agi, +9 Def, +125 libram) | 962 | 736 + 18 + 82.8 + **125 flat** = 961.8 | The libram (enchant 1504) is flat |
| Warbear Harness (158 armor, +18 Agi, Rugged Armor Kit +40) | 947 | (158 + 40) × 4.6 + 36 = 946.8 | The kit (enchant 8490) is multiplied (flat would give 802.8) |
| Feralheart Grips (108 armor, +7 Agi, +7 Def, kit +40) | 760 | (108 + 40) × 4.6 + 14 + 64.4 = 759.2 | Kit multiplied (flat: 615.2) |
| Feralheart Treads (127 armor, +7 Agi, +3 Def, kit +40) | 811 | (127 + 40) × 4.6 + 14 + 27.6 = 809.8 | Kit multiplied (flat: 665.8) |
| Leg enchant libram → Rugged Armor Kit | Bear +59 (8360 → 8419); caster −85 (2218 → 2133) | Bear −125 + 40 × 4.6 = +59; caster −125 + 40 = −85 | Exact in both forms. Both sheets were 30 higher than earlier dumps (a flat +30 in both forms, from an unidentified buff), which cancels in the swap. |

Whole sheet: 4.6 × (1246 item armor + 266 Thick Hide + 120 Rugged Armor Kits) + 125 libram + 312 Agility + 385 Gift of the Wild = **8329.2** vs 8330. That requires the kits (enchant 8490) to be multiplied, unlike the libram.

**Adopted:** the whole `GetItemStats` armor (including "+N Armor" lines) is multiplied, and armor enchants are classified by ID (8490 multiplied, 1504 flat, others assumed flat and flagged). The S3–S5 split of "bonus armor" was wrong and is removed. These removals are a regression test (`Dire Bear armor: Walnut's in-game removals`).

### L2: single-target elite, `samples/maul_combat_log.txt`, 2026-12-01

Eastern Plaguelands, one level 61 elite, about 1.5 minutes. Buffs: Blessing of Kings, Gift of the Wild, Leader of the Pack. Camp Benefits and Warchief's Blessing were removed; the swing gap is 2.50 s (no haste). There were 19 white swings and 20 Mauls (16 on a bleeding target). Crusader procs raised the logged AP from 1546 to 1766 on some swings.

- `baseAmount` is raw damage before crit and glance, so all white swings serve as the baseline (only one was a normal hit). The analyzer now uses all Bear white swings, matched by logged AP.
- **Maul on bleeding targets: 1.263 ± 0.017** × (white + 128) (n=11 AP-matched), against **1.265 predicted from talents alone** (Savage Fury 1.10 × Rend and Tear 1.15).
- In L1 (UBRS), the same method gives **1.299 ± 0.011** for Maul (n=18) and **1.171 ± 0.005** for Primal Bite (n=121). Both match the prediction with a ×1.10 multiplier applied to the whole ability, flat bonus included.
- **Conclusion:** Maul = (paw + 128) × N × Savage Fury × Rend and Tear (bleed uptime), where N is the sheet's all-damage multiplier. N was 1.10 in UBRS and in the dumps, but about 1.00 in this fight, so it most likely comes from a buff that was dropped here (Camp Benefits, Warchief's Blessing, or Poised), not from a talent. The model reads N live from `UnitDamage` and applies it to the whole Maul, so it matches both logs. **Maul formula: resolved.**

## Open questions

1. **Armor: resolved** (S6). New armor enchants need one swap each to classify.
2. **Source of the ×1.10 sheet damage multiplier.** Poised only affects energy, and S7 shows ×1.10 with no Warchief's Blessing (swing 2.500 s). Remaining candidates: Camp Benefits, or something permanent. `/gearhead status` now lists buffs; compare the multiplier with and without Camp Benefits.
3. **Bear Stamina multiplier: resolved** (Heart of the Wild, 4% per rank).
