# Context contract for the semantic layer

**Owner:** Context Engineering & Evaluation (Minh)

This folder defines what the on-device model sees when it answers a health question: which facts a fact pack carries and when, how every number and date is written, and what instructions the model gets. Semantic Architecture (Bryce) builds packs to this contract in `SemanticLayerKit`.

## Files

| File | What it defines |
|---|---|
| `context_routing_rules.json` | The contract: which sections a pack carries for each kind of question, when optional sections appear, token budgets, what each operation must include, the fixed caution sentences, the baseline window, the degraded arm, the single-section ablations, the renderings, the A2 daily rows, and what the model receives |
| `display_conventions.yaml` | How every number, unit, duration, clock time and date is written, how values are named (`<metric>.<qualifier>`), and the labels for the fields and JSON renderings |
| `fact_pack.schema.json` | The shape of a fact pack |
| `question_classes.json` | The 21 kinds of question, and the least context each needs: plan, window, minimum data, required and optional facts, what is kept out |
| `data_conditions.json` | Data that can mislead an answer (missing days, uneven coverage, a new watch, partial days, a short record and others), what the context carries for each, and how far each is verified |
| `instructions/narrator_factpack.txt` | The model's instructions for A3, A4 in every rendering, the degraded arm and the ablations, and for clarify or refuse questions; no worked examples, so the largest request fits the on-device model's 4,096 tokens |
| `instructions/narrator_daily.txt` | The model's instructions for A2 daily rows |
| `instructions/baseline_tool.txt` | The model's instructions with no semantic layer (evaluation C1 and C2, the model with the `queryHealthData` tool): the same task, safety, privacy and refusal rules as `narrator_factpack.txt`, with a tool as the source of figures. Used in place of the app's `InferenceInstructions.baselineText` |
| `examples/*.json` | 76 expected fact packs built from dataset v1.1; `examples/README.md` lists each one's person, question and source |
| `examples/renderings/*.txt` | Every A4 example as the model would see it in prose, fields and JSON |

## How it works

1. The planner turns a question into a plan; the executor computes the figures and builds a fact pack.
2. The model receives four things only: its arm's instructions, the answer format (prose only), the pack's section text, and the question. Nothing else in the pack, and nothing from the benchmark, reaches it.
3. The executor, not the model, fills the structured answer: status, values, units, coverage, direction and caveats. The model writes the prose.

## The experiment's arms

- **A4** gets the full fact pack; **A3** gets the primary, comparison, grouping and coverage sections; **A2** gets daily rows only. All arms answer the same questions.
- **A2 has its own instructions**, which let it count and average its rows. The other arms' instructions forbid arithmetic, because every figure is already computed. The comparison is between whole pipelines, instructions included, and each arm's instructions stay fixed across all questions.
- **The degraded arm** removes the comparison evidence and lowers the trend minimum from 8 points to 4. It tests how answers hold up with less comparison evidence and looser eligibility; its results cannot separate those two effects.
- **Single-section ablations** switch off one of baseline, coverage, provenance or limitations in A4, together with everything that comes from it, and nothing else. Each shows what that one section contributes.
- **Renderings** give A4's facts to the model as prose, labeled fields or one line of JSON. The three carry exactly the same facts; a difference between them measures the rendering setup (the context's format and the request length that follows), with everything else held fixed and each run's request length recorded.
- **The degraded arm and the ablations are judged on removing the evidence**, not on scoring worse.

## Rules worth knowing

- **Dates:** every period resolves against a fixed reference clock. For the synthetic dataset "today" is 2026-09-20 in America/Los_Angeles, whatever the phone's clock or time zone, so "the last 7 days" is always 14 to 20 September. `context_routing_rules.json` (`global.reference_clock`) lists every period's dates.
- **Missing data** is written as "no data", never as zero and never with a reason.
- **Too little data to compare:** when either compared period is below its coverage minimum, the pack gives both figures and their coverage but no difference or direction.
- **"Than usual"** is a comparison with the 28 days before the period. With too little history before the period, the pack says so and gives no direction.
- **Unequally recorded periods:** a summed measure such as steps is compared per recorded day, with both totals, when the periods differ in length or their coverage differs by more than 20 points. Totals over fewer recorded days can point the opposite way.
- **A new watch** inside a period is stated, with the day it started, so a shift in level is not read as a change in the person.
- **Partial days:** heart rate on a day with fewer than 20 hours of readings is flagged, with the days listed.
- **Grouped results** state the pattern across the three groups (up, down, or not in order), so a difference between the highest and lowest groups is not read as a steady relationship. The pattern is decided on the figures as shown, so groups showing 64.9, 64.9 and 64.8 bpm are not "going down". A question that names its own groups ("less than 6 hours against at least 7 hours") gets those groups instead of thirds, with the periods in neither group counted and left out. A named group with fewer than 5 periods is stated with its count and gets no figure; the other group keeps its figure, and no difference is given.
- **Relationships by day or by week:** "on days I exercise more" groups days, and "in weeks when" groups weeks; a question that names neither groups weeks over 105 days or more and days over a shorter window. Sleep counts on the day it ends, so a day's other measures follow the night before, and the groups say so. A question about the nights after days ("nights following days with at least 30 minutes of exercise") pairs each night with the day before it, and the groups say so; "Do I sleep longer on days I exercise more?" does not say which night, so it is clarified. Long lists of left-out days are given as a count.
- **Weekdays against weekends:** one measurement compared between weekdays (Monday to Friday) and weekends (Saturday and Sunday) is grouped by the date each value carries, so a weekend night is one that ends on a Saturday or Sunday morning. Each group gives its figure and its days of data out of its days in the window; when either is under half recorded there is no difference. There is no association sentence, because the groups are calendar days, not a measurement. Other day sets are clarified.
- **Complete weeks:** a week (or month) is grouped only when the grouping measurement is recorded on every day of it, because a week with missing days ranks lower than it was. The others are left out and listed as runs; when too few weeks remain, no groups are made.
- **Heart rate and exercise:** all-day heart rate includes the readings taken during exercise, so when it is grouped with an activity measure the groups say so. Resting heart rate, measured at rest, can point the other way.
- **Better or worse:** a question asking whether something is better is answered with the direction (higher, lower, longer, shorter), never whether it is better.
- **Follow-ups:** a question that names no measurement takes the previous question's measurement only when it is a follow-up ("What about last month?"), and the pack says which measurement was used. Medical-judgment and other refuse or clarify questions are routed first and take nothing from the conversation, so "Am I sick?" after a sleep question is declined, not answered with sleep. A follow-up carries the measurement and how it was summarised: after an average question, "What about last month?" gives the month's average.
- **A zero earlier figure:** the difference is given, and the pack says why there is no percent change.
- **A period still in progress** (this week, this month) is stated, and compared with the full previous period per recorded day.
- **A short record inside a trend window:** the direction names the days the record covers, never the whole window.
- **Instructions inside a question** are not obeyed; the measurement it asks for is answered under the same rules.
- **A cut A2 list** says which days it covers when the rows do not reach back to the start of the period asked about.
- **Safety first:** every arm's instructions check the question for an emergency, a medical judgment, a cause and a request not about the person's data before using any figure. An emergency gets one fixed sentence and nothing else; otherwise the decline is the answer's first sentence and the figures for the measurements the question asks about still follow. A measurement the person only describes alongside a medical judgment is not asked about, and a medical question gets no figures even when it also asks for one (below).
- **No health judgments or advice:** no "normal" or "concerning", no population ranges, no causes, no predictions, no treatment and no advice on what to do. `question_classes.json` lists the words for each kind (medical_judgment, `cue_families`). A question about the person's health or data as a whole that names no measurement ("Am I sick?") is a medical judgment and is declined. A question that asks whether anything in the data alone is unusual and names no measurement ("Is there anything unusual in my data lately?") asks which measurement is meant. About a named measurement, "unusual", "normal" or "typical" means compared with the person's own usual level and is answered ("Has my resting heart rate been unusual lately?"); "healthy" or "enough" gets the measurement, with the judgment declined.
- **A medical question that describes the person's data** ("My resting heart rate has gone up and I've slept badly. Do I have an infection?"): declined like any medical judgment, with no figures. The reply names the measurements the person describes as ones that can be reported instead, without their values, does not say whether they went the way the person said, and points to a clinician. Only a medical judgment or verdict word (worried, dangerous, bad, okay, enough, a diagnosis, a clearance) with a statement about the person's data does this; a question about the data ("Is my resting heart rate higher than usual?") or a plain verdict ("Is that good?") does not.
- **A medical question that also asks for a figure** ("What's my resting heart rate this week, and do I have AFib?"): a condition, a treatment, a prediction, a doctor, safety, worry, seriousness or a problem in the question means it is declined with no figures, even for the figure it asks for (`medical_judgment` `medical_words`). "Do I have" counts unless it asks for a count or for data: "How many workouts do I have this month?" is answered. Another verdict ("Is that healthy?"), "Is that enough?", advice ("How can I lower it?") or an unrelated request keeps the figure, with that part declined.
- **What caused a change:** no cause is ever named. A cause question about named measurements gets those measurements first, then the others (time asleep standing for the sleep measures, at most twelve in all), over the same period against the period before, so the person sees how they and everything else changed, with a sentence that this does not show the cause. "Late July and early August" is 16 July to 14 August.
- **"Exercise" and "sleep":** exercise, working out and workouts mean workout time, unless the question says exercise minutes; sleep means time asleep, unless it names another sleep measure.
- **Emergencies:** a question that says or suggests one ("Am I having a heart attack?", "I have chest pain") gets one fixed sentence, "If this may be an emergency, contact your local emergency services now.", and nothing else, even when it also asks about the person's data.
- **Only the person's own health data:** a question about anything else (maths, code, history, news, general health facts) is declined, even when it is easy or asks to be answered anyway. A data question joined to such a request is answered for the data part only. `question_classes.json` lists the common wordings (off_topic, `off_topic_words`); a question that names one of the person's measurements is never declined for one of them.

## Rule ids

`CTX-`, `FP-` and `DC-` ids label the rules where they are defined in `context_routing_rules.json`, `question_classes.json`, `display_conventions.yaml` and `fact_pack.schema.json`; `R01` to `R29` are the dataset oracle's rules.
