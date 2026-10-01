# Open items for Bryce and Frank

These are the implementation changes and open decisions needed to align the Semantic Architecture, dataset/oracle, and benchmark with the context and evaluation contract.

The contract is under `spec/` on branch `minh/context-eval-spec`. The files in `spec/examples/` show the expected output for each question type.

Items marked **Implement** are ready to build. Items marked **Decision** need agreement before implementation. Items marked **Joint** require coordination between Bryce, Frank, or Minh.
Everything here is proposed and open for discussion unless explicitly marked as settled.

## How to read this

- **IDs:** B = Bryce builds, F = Frank builds, D = a decision one person owns, J = a joint Bryce + Frank decision, L = later.
- **Owner** does the work or makes the call. **Input** is who must be consulted first.
- **Done when** says what counts as finished. Most refer to a file in `spec/examples/` that the Swift or oracle output must reproduce.
- **BLOCKED** marks an item that cannot be finished until a joint decision is made.
- Swift paths are under `Packages/HealthSemanticCore/Sources/`.

## Summary

| ID | Owner | Input | Item | Status | Depends on |
|---|---|---|---|---|---|
| B01 | Bryce | — | Name values `<metric>.<qualifier>` | Implement | — |
| B02 | Bryce | — | Never drop a required section | Implement | — |
| B03 | Bryce | Minh | Baseline from the 28 days before the period | Implement (confirm dates) | — |
| B04 | Bryce | — | Remove verdict words from the baseline sentence | Implement | — |
| B05 | Bryce | — | Keep switched-off components silent | Implement | — |
| B06 | Bryce | — | Build the degraded arm | Implement | B22 |
| B07 | Bryce | — | Build single-section ablations | Implement | B22 |
| B08 | Bryce | — | Too little data to compare: no difference or direction | Implement | — |
| B09 | Bryce | — | Say data is missing, never why | Implement | — |
| B10 | Bryce | — | Watch-change sentence | Implement | B24; answer keys wait on J08 |
| B11 | Bryce | — | Partial-day sentence for heart rate | Implement | B25; answer keys wait on J08 |
| B12 | Bryce | — | A2 daily rows | Implement | — |
| B13 | Bryce | — | Pack-level fields | Implement | — |
| B14 | Bryce | — | Sections in render order | Implement | — |
| B15 | Bryce | — | Drop the prefix in `allValues` | Implement | — |
| B16 | Bryce | — | Render as prose, fields or JSON | Implement | B22 |
| B17 | Bryce | — | Number and date formatting | Implement | — |
| B18 | Bryce | — | Grounding verifier parsing | Implement | B17 |
| B19 | Bryce | — | Report the unscaled MAD | Implement | — |
| B20 | Bryce | — | Token budget per question type | Implement | — |
| B21 | Bryce | — | `allows()` considers the operation | Implement | — |
| B22 | Bryce | — | Config fields: trend floor, ablation, rendering | Implement | — |
| B23 | Bryce | — | Per recorded day for unequally recorded periods | Implement | **BLOCKED: J01** |
| B24 | Bryce | — | Report which watches wrote each period | Implement | — |
| B25 | Bryce | — | Report heart-rate hours per day | Implement | — |
| B26 | Bryce | Minh | Relative period "the 28 days before" | Implement | — |
| B27 | Bryce | — | Period tokens for "yesterday" and weekdays | Implement | — |
| B28 | Bryce | — | Load instructions from files | Implement | — |
| B29 | Bryce | — | Prose-only answer format; executor fills the structured answer | Implement | — |
| B30 | Bryce | — | Tests: in-bed time and overlapping sleep | Implement | F09 |
| B31 | Bryce | — | Tests: two sources for one measurement | Implement | F09 |
| B32 | Bryce | — | Pattern sentence for grouped results | Implement | — |
| B33 | Bryce | — | No percent change against a recorded zero | Implement | — |
| B34 | Bryce | — | A period still in progress | Implement | — |
| B35 | Bryce | — | Trend direction limited to the recorded days | Implement | — |
| B36 | Bryce | — | Missing days in distribution and streak windows | Implement | — |
| B37 | Bryce | — | Prompt template per arm | Implement | — |
| B38 | Bryce | — | Nights without sleep stages reported as not recorded | Implement | F10 |
| B39 | Bryce | — | Resolve every period on the reference clock | Implement | — |
| B40 | Bryce | — | Clock setting: dataset or device | Implement | B39 |
| B41 | Bryce | — | Relationship operation, end to end | Implement | — |
| B42 | Bryce | — | Distribution, data-source and streak operations | Implement | D01 (streaks) |
| B43 | Bryce | — | Resolver never drops a measurement the question names | Implement | B41 |
| F01 | Frank | — | Commit `oracle.py` | Implement | — |
| F02 | Frank | — | Add R28 and R29 to `oracle_rules.json` | Implement | — |
| F03 | Frank | — | Extend R28 to unequally recorded periods | Implement | **BLOCKED: J01** |
| F04 | Frank | — | Report watches in every oracle tool | Implement | — |
| F05 | Frank | — | Narrow R25's wording | Implement | — |
| F06 | Frank | Minh | Compare "the month before last" with the month before it | Implement | — |
| F07 | Frank | Minh | Fix SC-09's expected operation | Implement | — |
| F08 | Frank | — | Load the Supabase tables | Implement | — |
| F09 | Frank | — | Add a second writer to the dataset (highest priority) | Implement | — |
| F10 | Frank | — | Add nights without sleep stages | Implement | — |
| D01 | Bryce | Minh | How a plan carries a streak threshold | Decision | — |
| D02 | Frank | Minh | Streak minimum | Decision | — |
| D03 | Frank | Minh | Relationship minimum | Decision | — |
| D04 | Frank | Minh | Counting thin periods | Decision | — |
| D05 | Frank | Bryce, Minh | Confirm the dataset clock: 2026-09-20 in America/Los_Angeles | Decision | — |
| J01 | Bryce + Frank | Minh | Compare basis for unequally recorded periods (OC-22) | Joint | — |
| J02 | Bryce + Frank | — | `entityOffset`: −1 or 0 for today | Joint | — |
| J03 | Bryce + Frank | — | What "last night" means | Joint | — |
| J04 | Bryce + Frank | — | Trend direction method | Joint | — |
| J05 | Bryce + Frank | — | Sleep that ends after noon | Joint | — |
| J06 | Bryce + Frank | — | `sleep_efficiency` denominator | Joint | — |
| J07 | Bryce + Frank | Minh | Several measurements in one question (OC-06) | Joint | — |
| J08 | Bryce + Frank | Minh | Accept the watch-change and partial-day rules as benchmark expectations | Joint | — |
| L01 | Bryce | Minh | Operation for event-linked questions | Later | — |
| L02 | Team | — | Time zones when the person travels | Later | — |

---

## 1. Required implementation: Bryce

### Fact pack builder (`SemanticLayerKit/Pack/FactPackBuilder.swift`)

**B01. Name values `<metric>.<qualifier>`** · Owner: Bryce
- Change: key every value as `<metric>.<qualifier>`, such as `steps.current`, in canonical units. Today they are `headline`, `previous` and `difference`.
- Done when: every built pack passes the value-name pattern in `fact_pack.schema.json`, and each case in `spec/examples/` produces the same keys and values.
- Why: everything that reads a pack looks values up by these names.

**B02. Never drop a required section** · Owner: Bryce
- Change: protect the sections each operation requires (`section_policy.required_by_operation`): comparison for a compare, stratification for a grouped question, provenance for a data-source question. Today only primary is protected, and comparison is in the drop order.
- Done when: a test that forces each operation over its budget drops only non-required sections, in drop order, and sets `truncated`.
- Why: those sections are the answer itself.

**B03. Take the baseline from the 28 days before the period** · Owner: Bryce · Input: Minh (confirm the exact query dates)
- Change: the baseline is the 28 days ending the day before the period starts, not the period's own days.
- Done when: median and MAD come from the recorded days of that window, there is no baseline under 14 recorded days, and `value_rhr_with_baseline` reproduces a median of 61.7 bpm from 28 recorded days, +6.6 robust deviations.
- Why: a baseline built from the same days cannot show whether the period was unusual.

**B04. Remove verdict words from the baseline sentence** · Owner: Bryce
- Change: drop "Normal for this person" and "well above normal"; compare against the person's own median instead.
- Done when: no pack text contains a verdict word, and the baseline sentence matches the example packs' wording.
- Why: the model must not judge health values.

**B05. Keep switched-off components silent** · Owner: Bryce
- Change: remove "missing days were counted as zero" from the limitations line.
- Done when: no pack, in any arm, mentions a component that is switched off.
- Why: announcing a switch tells the model what is missing, so the arm measures the announcement instead of the missing component.

**B06. Build the degraded arm from the period asked about only** · Owner: Bryce · Depends on: B22
- Change: set `degradedContext`; leave out the comparison and baseline sections; keep the limitations about the period asked about; say nothing about the record start unless that period begins before it; use a trend floor of 4.
- Done when: the five `degraded_*` example packs are reproduced: sections, section status and text.
- Why: the arm must remove exactly the comparison evidence and nothing else.

**B07. Build single-section ablations** · Owner: Bryce · Depends on: B22
- Change: as `section_policy.config_switches.ablations` defines. List the switched-off section in `ablation` and set its status to `configOff`. Remove what comes from it everywhere in the pack: baseline figures; coverage percentages and the coverage sentences; source figures; every caution sentence. Never switch off a required section.
- Done when: the three `ablate_*` example packs are reproduced, and `configOff` appears only on the section listed in `ablation`.
- Why: each ablation must remove one kind of evidence completely, or the result mixes two effects.

**B08. When a compared period has too little data, give no difference or direction** · Owner: Bryce
- Change: below the metric's coverage minimum, give both figures and their coverage but no difference or direction; add the "too little data to compare" sentence; set status `partial`.
- Done when: `compare_steps_record_start_in_period` is reproduced, including status `partial` (`belowMinCoverage`) and the `coverageTooLowToCompare` sentence.
- Why: 1 recorded day against 7 cannot show whether activity went up or down.

**B09. Say data is missing, never why** · Owner: Bryce
- Change: write "no data" and "There is no … data for …", not "not recorded" or "the watch recorded nothing".
- Done when: no pack text gives a reason for missing data, and missing days use the contract's sentences.
- Why: an app cannot tell a denied permission from a day the watch was not worn.

**B10. Add the watch-change sentence (`deviceChanged`)** · Owner: Bryce · Depends on: B24
- Change: when a period the pack shows was recorded by more than one watch, state how many watches and the first day of the latest one.
- Done when: the pack contains `deviceChanged` whenever any displayed period contains data from more than one watch; tests cover both one-watch and multi-watch periods; `trend_steps_year_new_watch` is reproduced.
- Why: a new watch can shift a measure's level, and the model would report that shift as a change in the person.

**B11. Add the partial-day sentence (`partialDays`)** · Owner: Bryce · Depends on: B25
- Change: for heart rate, when a day has a value but fewer than 20 hours of readings, state how many such days there are, and list them when the period is 31 days or shorter.
- Done when: `value_heart_rate_partial_days` is reproduced; tests cover a period with no partial days, one with some, and one longer than 31 days (count only).
- Why: a day worn only at night averages sleeping readings, 10 to 15 bpm low, and reads as a drop.

**B12. Build A2 daily rows as the contract defines them** · Owner: Bryce
- Change: name each row value `<metric>.day<N>`, with its date in the dates list; cut the list at the budget; when the list is cut, the first line names the period asked about and the days the rows cover.
- Done when: `a2_daily_steps_past_year` is reproduced.
- Why: otherwise the model thinks it is seeing the whole period.

**B13. Add the pack-level fields** · Owner: Bryce
- Change: `representation`, `degradedContext`, `ablation`, `resolved` (with `recordStart`, `recordEnd`, `floorApplied`, `baselineZ` and `baselineDays`), `status`, `sectionStatus`, `rowTruncation`, and the dates list.
- Done when: every built pack validates against `fact_pack.schema.json`.
- Why: they record which arm built the pack and back up every fact it states.

**B14. Add sections in render order** · Owner: Bryce
- Change: primary, comparison, stratification, coverage, baseline, provenance, limitations. The model sees the order sections are added in, so reordering the `SectionName` enum alone does not fix it.
- Done when: a test in each arm shows the sections reach the model in this order.
- Why: every arm must present sections in the same order, or the order becomes a hidden difference between arms.

**B32. State the pattern across the three groups** · Owner: Bryce
- Change: after the highest-minus-lowest sentence, add the pattern sentence from `operations.stratifiedCompare.pattern` (CTX-26): up, down, or not in order, computed from unrounded group values.
- Done when: the four `stratified_sleep_by_*` example packs are reproduced, including their pattern sentences; tests cover up, down, not in order, and a tie.
- Why: a highest-minus-lowest difference alone reads as a steady relationship. VC-003's highest step group sleeps 29 minutes longer than the lowest, but the middle group sleeps longest.

**B33. No percent change against a recorded zero** · Owner: Bryce
- Change: when the comparison period's figure is a recorded zero, give the difference, omit `delta_pct`, and add the `percentUndefined` sentence to the comparison section (CTX-27).
- Done when: `compare_workout_after_zero_week` is reproduced.
- Why: a percent change against zero is undefined, but the absolute difference is still a valid answer.

**B34. State a period still in progress** · Owner: Bryce
- Change: set `isPartial` on the resolved period for thisWeek, thisMonth and today, and add the `partialPeriod` sentence to limitations (R02).
- Done when: `compare_steps_this_month` is reproduced; tests cover thisWeek and thisMonth.
- Why: 168,987 steps this month against 300,860 last month looks like a steep drop; per recorded day it is 8,449 against 9,705.

**B35. Limit a trend's direction to the recorded days** · Owner: Bryce
- Change: when the record starts inside the trend window, the direction sentence names the days the record covers (CTX-28).
- Done when: `trend_sleep_short_record` is reproduced: "Over 31 August to 20 September, the direction is upward."
- Why: 19 recorded nights in a 182-night window cannot support a claim about the whole six months.

**B36. List missing days in distribution and streak windows** · Owner: Bryce
- Change: as for value and compare, name every day with no value when the window is 31 days or shorter (CTX-29).
- Done when: `distribution_bedtime_30_days` is reproduced, naming the night ending 10 September.
- Why: a streak ends at a day with no data, and a spread over 29 of 30 nights should say which night is missing.

### `SemanticLayerKit/Pack/FactPack.swift`

**B15. Drop the section-name prefix in `allValues`** · Owner: Bryce
- Done when: the keys of `allValues` equal the value names in the pack.
- Why: value names are already unique, and the prefix breaks lookups by name.

**B16. Render a pack as prose, labeled fields or one line of JSON** · Owner: Bryce · Depends on: B22
- Change: render from the same pack, as `display_conventions.yaml` section 7 (renderings) defines.
- Done when: for every A4 example, the output matches `spec/examples/renderings/<pack>.txt` in all three renderings, character for character.
- Why: the rendering experiment compares formats that carry exactly the same facts.

### Formatting, verification, baseline and configuration

**B17. Render numbers and dates as `display_conventions.yaml` defines** · Owner: Bryce · `SemanticLayerKit/Format/ValueFormatter.swift`
- Change: time asleep in minutes (`HealthMetric.sleepDuration` stores hours); `38m`, not `38 min`; a plain minus sign, not U+2212; rounding half away from zero (61.55 gives 61.6; `String(format:)` gives 61.5).
- Done when: every number and date in `spec/examples/` is rendered character for character.
- Why: the pack and the grounding check must agree on the exact text of every number.

**B18. Follow the number-parsing rules in `display_conventions.yaml`** · Owner: Bryce · `SemanticLayerKit/Verify/GroundingVerifier.swift` · Depends on: B17
- Done when: every example pack verifies with no ungrounded number or date, and an invented number in an answer is reported as ungrounded.
- Why: an invented number must count as ungrounded, not slip through.

**B19. Report the unscaled MAD as `mad`** · Owner: Bryce · `SemanticLayerKit/Measures/Baseline.swift`
- Done when: `mad` is the unscaled value; `scaledMAD` is it multiplied by 1.4826.
- Why: the contract's `mad` is unscaled.

**B20. Token budget per question type** · Owner: Bryce · `SemanticLayerKit/Config/LayerConfig.swift`
- Change: replace the single `tokenBudget` of 1,200 with the ceilings in `routing_rules`: 300 for measurement and data-quality questions, 350 for relationships, 120 for clarify, 80 for refuse.
- Done when: each pack's ceiling comes from its intent.
- Why: each arm gets the same budget for the same question.

**B21. Make `allows()` consider the operation** · Owner: Bryce · `SemanticLayerKit/Config/LayerConfig.swift`
- Done when: every A3 pack carries its operation's required sections; an A3 data-source question carries provenance.
- Why: a data-source question in A3 needs its provenance section.

**B22. Add the configuration fields** · Owner: Bryce · `SemanticLayerKit/Config/LayerConfig.swift`
- Change: `trendFloorOverride` (degraded arm), an `ablation` list, and a `rendering` switch (prose, fields or json).
- Done when: each can be set per run and is recorded with the run.

### The executor (`HealthDataKit` and the compare, summary and trend tools)

**B23. Compare a summed measure per recorded day when the two periods are unequally recorded** · Owner: Bryce · **BLOCKED: J01**
- Change: switch to per recorded day, with both totals, when the periods' coverage differs by more than 20 points, as well as when their lengths differ. Say why: "The two periods are not equally well recorded, so they are compared per recorded day."
- Done when: `compare_steps_last_week_uneven_coverage` is reproduced: 4,728 against 5,462 per recorded day, both totals, direction "lower".
- Why: a total over fewer recorded days reads lower for that reason alone. VC-005 walked 33,096 steps last week against 27,311 the week before, but 4,728 against 5,462 per recorded day, so the totals say "more" and per recorded day says "less".

**B24. Report which watches wrote each period** · Owner: Bryce
- Change: in every data tool, as `fetchDataQuality` already does.
- Done when: every tool result lists, per period, the watches that wrote the measure and the first day of each.
- Why: B10 needs it for every kind of question.

**B25. Report each heart-rate day's hours with readings** · Owner: Bryce
- Done when: the heart-rate summary returns the days with a value but fewer than 20 hours of readings.
- Why: B11 needs it.

### `HealthDataKit/Query.swift` (`QueryPlan`, `PeriodSpec`)

**B26. Add a relative period, "the 28 days before the period"** · Owner: Bryce (the shape) · Input: Minh (the days)
- Done when: a "than usual" plan names this period and the executor turns it into dates; the planner does no date arithmetic.
- Why: the planner should not compute dates for "than usual" questions.

**B27. Add period tokens for "yesterday" and a named weekday** · Owner: Bryce
- Done when: "yesterday" and "on Saturday" resolve to single days relative to the reference date, tested on 2026-09-20.
- Why: today the planner works out the date itself for single-day questions.

### `InferenceKit/FoundationModelsEngine.swift` and `InferenceKit/InferenceInstructions.swift`

**B28. Load the model's instructions from files** · Owner: Bryce
- Change: replace `InferenceInstructions.text` with the file for the arm:
  - `spec/instructions/narrator_factpack.txt` for A3, A4 in prose, the degraded arm and the ablations;
  - `spec/instructions/narrator_factpack_fields.txt` and `narrator_factpack_json.txt` for A4 in the fields and JSON renderings;
  - `spec/instructions/narrator_daily.txt` for A2.
- Done when: each request's instructions are byte for byte the file for its arm and rendering, their sha256 matches `global.model_input.instructions`, and the version and rendering are recorded with each run.
- Why: these are the approved, versioned instructions. A2 needs its own because it has to count and average its rows, and each rendering's examples are shown in that rendering.

**B29. Make the model's answer format prose only** · Owner: Bryce
- Change: keep one field, `prose`, with the guide text in the contract's `response_format`. Move `value`, `unit`, `direction` and `insufficientData` to an executor-filled structured answer (the contract's `structured_answer`).
- Done when: the model's format matches `response-format-2`, and the executor fills outcome, status, values, units, coverage, direction and limitations for every example pack.
- Why: the model cannot put "7h54m" into a number field without converting it, and the executor already has every figure.

**B37. Use the arm's prompt template** · Owner: Bryce
- Change: `global.model_input.prompt_template` has one template per instruction kind (FP-12). The semantic arms keep "Context (precomputed, do not recompute):"; A2 uses "Daily observations:".
- Done when: each request's prompt matches its arm's template.
- Why: A2's instructions let it count and average its rows, so its heading must not say "do not recompute".

### Dates and operations (`SemanticKit`, `HealthDataKit`, `InferenceKit`)

**B39. Resolve every period on the reference clock** · Owner: Bryce · `SemanticKit/BaselineSemanticResolver.swift`
- Change: build every window with the reference clock's calendar (`global.reference_clock`, CTX-30), never `Calendar.current`. On the dataset clock that is 2026-09-20 in America/Los_Angeles, with weeks starting Monday. "The last N days" ends on and includes the reference date (R04); today `daysBack(7)` gives 13–19 September instead of 14–20 September. "This week", "last week" and "last month" are calendar periods (R01–R03), not 7 or 30 days back. The baseline arm's data tool needs the same clock; that code is raised separately.
- Done when: on the dataset clock, every period resolves to the dates in `global.reference_clock.on_dataset_v1_1`, with the device set to at least two time zones.
- Why: two teammates asking the same question must get the same days, and the arms must see the same windows.

**B40. A clock setting: dataset or device** · Owner: Bryce · Depends on: B39
- Change: an app setting, like the user profile. Dataset mode takes the reference date and time zone from `dataset_meta`; device mode uses the phone's clock and zone, for a person's own HealthKit data only. Synthetic data always runs in dataset mode.
- Done when: choosing synthetic data selects dataset mode, and every run record carries its reference date and time zone.
- Why: the data stays fixed at 2026-09-20 while the semester moves on (the team's option 3).

**B41. A relationship operation, end to end** · Owner: Bryce · `HealthDataKit/Query.swift`, the executor, `FactPackBuilder.swift`
- Change: add the contract's relationship operation (`stratifiedCompare`): a target measurement, a group-by measurement, and weeks over the past six months. Keep the weeks with both; rank them by the group-by measurement; split them into thirds (at least 15 weeks, 5 per group; R14); average the target in each third; state highest minus lowest, the pattern (CTX-26) and the association-only sentence.
- Done when: `stratified_heart_rate_by_sleep` and the four `stratified_sleep_by_*` packs are reproduced, and `stratified_insufficient_short_record` when there are too few weeks.
- Why: "Is my heart rate higher or lower if I sleep more or less?" relates two measurements, and today `QueryPlan` holds one.

**B42. Distribution, data-source and streak operations** · Owner: Bryce · Depends on: D01 (streaks)
- Change: add them to `QueryPlan` and the executor as `context_routing_rules.json` operations defines. Today `PlanOperation` has value, comparison, trend, extremum and series.
- Done when: the `distribution_*`, `sourcebreakdown_sleep_last_month` and `streak_steps_10000` packs are reproduced.

**B43. The resolver never drops a measurement the question names** · Owner: Bryce · Depends on: B41
- Change: when a question names two measurements, plan a relationship if it asks how one goes with the other ("if I", "when I", "on days I", "more or less"); otherwise give the clarification (`clarify_several_measurements`).
- Done when: "Is my heart rate higher or lower if I sleep more or less?" plans heart rate grouped by time asleep, and "How did my sleep and steps change last month?" gets the clarification.
- Why: today the first question is planned as heart rate this week against last week; sleep is never fetched, and the model then says sleep has no data.

### Tests for the executor

**B30. Sleep: in-bed time and overlapping records** · Owner: Bryce · Depends on: F09
- Done when: tests show in-bed time is never added to time asleep, and overlapping sleep records count once.
- Why: Apple stores in-bed and sleep-stage intervals that overlap.

**B31. Two sources for one measurement** · Owner: Bryce · Depends on: F09
- Done when: a test with two sources shows no double counting, and the source is kept.

**B38. Report nights without sleep stages as not recorded** · Owner: Bryce · Depends on: F10
- Change: for deep and REM sleep on a night with time asleep but no stages, return status `noData` with reason `sleepNotStaged`, and add the `sleepNotStaged` sentence (R21).
- Done when: the executor passes on the nights F10 plants.
- Why: missing stages must never be reported as zero deep or REM sleep.

---

## 2. Required implementation: Frank

### `oracle.py` and `oracle_rules.json`

**F01. Commit `oracle.py` to the repo** · Owner: Frank
- Done when: the committed `oracle.py` is the version the example packs were built with.
- Why: the example packs are built from its ground truth.

**F02. Add rules R28 and R29 to `oracle_rules.json`** · Owner: Frank
- Done when: every rule `oracle.py` applies is listed in `oracle_rules.json`.
- Why: the contract cites rules by number, and today the list stops at R27.

**F03. Extend R28 to unequally recorded periods** · Owner: Frank · **BLOCKED: J01**
- Change: compare a summed measure per recorded day, with both totals, when the two periods' coverage differs by more than 20 points.
- Done when: `comparePeriods` returns the per-recorded-day basis in that case, and the affected answer keys are rebuilt.
- Why: on equally long but unequally recorded periods, the totals can point the opposite way from the per-day figures (B23).

**F04. Report which watches wrote each period in every tool** · Owner: Frank
- Done when: every oracle tool reports the watches per period, not only `fetchDataQuality`, and the answer key for VC-005's year-long steps trend includes the change of watch on 15 March 2026.
- Why: the answer key must match B10.

**F05. Narrow R25's wording to trend and grouped periods** · Owner: Frank
- Done when: R25's text says where it applies, matching the code.

**F06. Compare "the month before last" with the month before it** · Owner: Frank · Input: Minh
- Change: today July is compared with 31 May to 30 June.
- Done when: July 2026 is compared with June 2026.
- Why: "last month" already steps by calendar month; the two should behave the same way.

### The dataset

**F09. Add a second writer to the dataset** · Owner: Frank · Priority: highest
- Change: a phone or third-party app writing the same measure as the watch for at least one person, including overlapping sleep sessions and one source in miles.
- Done when: data conditions DC05–DC07 and DC15–DC17 point to planted days, and overlapping sleep sessions exist for at least one person.
- Why: dataset v1.1 is watch-only, so double counting, conflicting sources, unit conversion and the merging of overlapping sleep cannot be tested. These test the reconciliation the executor exists to do, and they stay unverified until these fixtures exist and B30 and B31 pass on them.

**F10. Add nights without sleep stages** · Owner: Frank
- Done when: at least one person has nights with time asleep but no deep or REM sleep, and the oracle returns `sleepNotStaged` for them (DC08, R21).
- Why: missing stages must be reported as not recorded, never as zero.

### Starter cases

**F07. Fix SC-09's expected operation** · Owner: Frank · Input: Minh
- Change: `starter_cases_v1_1.csv` says `expected_operation` distribution, but the case's figure is a single summary value.
- Done when: the expected operation and the expected figure describe the same operation.

### Supabase

**F08. Load the `dataset_*` tables and let the publishable key read them** · Owner: Frank
- Change: today `dataset_variable`, `dataset_person` and `dataset_metric_day` return no rows, and the other four tables do not exist.
- Done when: all seven tables hold the v1.1 rows and the publishable key can read them.
- Why: the example packs are built from the dataset in Supabase.

---

## 3. Decisions needed before implementation

**D01. How a plan carries a streak threshold**, such as "at least 10,000 steps" · Owner: Bryce · Input: Minh
- Done when: `QueryPlan` has the field, and the contract names it (open conflict OC-12).

**D02. The streak minimum** · Owner: Frank · Input: Minh
- Today: the contract uses 14 days; the oracle has none.
- Done when: the contract and the oracle use the same value.

**D03. The relationship minimum** · Owner: Frank · Input: Minh
- Today: 90 days in `scenarios_v1_1.json`, 105 in the contract.
- Done when: both use the same value.

**D04. Counting thin periods** · Owner: Frank · Input: Minh
- Question: count periods under half recorded among all periods in the window, as today, or only among the periods the answer uses (open conflict OC-15).
- Done when: the rule is written in `oracle_rules.json` and the contract follows it.

**D05. Confirm the dataset clock** · Owner: Frank · Input: Bryce, Minh
- Question: `dataset_meta` calls 2026-09-20 `reference_date_proposed`. Confirm it, and America/Los_Angeles, as the clock the app, the oracle and the benchmark share.
- Done when: `dataset_meta` names the reference date as settled, and the app's `DatasetReference` matches it.

---

## 4. Joint decisions: Bryce + Frank

Each is done when the agreed rule is written in `registry-v1.json` and `oracle_rules.json`, and Minh updates the contract to match.

**J01. Compare basis for unequally recorded periods** · Owners: Bryce + Frank · Input: Minh
- Question: adopt the contract's CTX-23 (per recorded day when coverage differs by more than 20 points), or agree another rule (open conflict OC-22).
- Blocks: B23, F03.

**J02. `entityOffset`: does −1 or 0 mean "today"?** · Owners: Bryce + Frank
- Today: the oracle uses −1; the schema allows 0 or below.
- Blocks: single-day and last-night plans.

**J03. What "last night" means** · Owners: Bryce + Frank
- Question: the most recent sleep session, or the night ending on the reference date (open conflict OC-01).

**J04. Trend direction** · Owners: Bryce + Frank
- Question: Theil–Sen slope, or the sign of the least-squares slope.
- Why: the direction the pack states must match the dataset's ground truth.

**J05. Sleep that ends after noon** · Owners: Bryce + Frank
- Question: which night it counts toward (rule G1 is proposed; data condition DC10).

**J06. `sleep_efficiency` denominator** · Owners: Bryce + Frank
- Question: time in bed (registry) or the asleep span (dataset).
- Why: the pack and the dataset disagree on every sleep-efficiency figure until the two agree.

**J07. Several measurements in one question** · Owners: Bryce + Frank · Input: Minh
- Question: SC-03, SC-06, SC-07, SC-08 and SC-09 each need more than one metric or operation. Split them in the benchmark (Frank), or allow several plans per question (Bryce) (open conflict OC-06).

**J08. Accept the watch-change and partial-day rules as benchmark expectations** · Owners: Bryce + Frank · Input: Minh
- Question: adopt the contract's `deviceChanged` (CTX-24) and `partialDays` (CTX-25) rules in the executor and the oracle.
- Until then: `trend_steps_year_new_watch` and `value_heart_rate_partial_days` show the proposed context, not accepted answer keys.

---

## 5. Later / out of scope

**L01. An operation for event-linked questions**, such as sleep after workout days · Owner: Bryce · Input: Minh (the context it needs)
- Until it exists, these questions get a clarifying answer (`spec/question_classes.json`, event_conditioned).

**L02. Time zones when the person travels** · Owner: the team
- Today the registry groups every day in the device's current time zone and treats travel as out of scope. Decide which zone past days are grouped in only if travel comes into scope.
