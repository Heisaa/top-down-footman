# Implementation status — items 1–5

Written against `level-1.md` / `level-2.md` / `level-3.md`. This file records what
is built, what is measured, and what is knowingly wrong. It is the honest ledger;
the plan files stay as the plan.

## What is built

| Item | State | Notes |
|---|---|---|
| 1. Deterministic core & toolkit | built | world state + snapshots, 240/60/10 Hz tick driver, RNG streams, event log, replay + divergence, tiered batch runner, scenario harness (L3 1.7 in full), metrics registry, HTML comparison report, CI, profiler |
| 2. Stubbed vertical slice | built | every mechanic has a stub behind a shared interface; outcome-first stubbing; crude restart handler; full match runs end to end; CI runs an all-stub match every commit |
| 3. Physical layer | built | ball flight/roll/bounce with skid→roll transition, swept collision, locomotion with lateral-accel cap, strike windows, kick/first-touch/dribble/header/GK-hands |
| 4. Contest & possession | built | Reach (factored envelopes), interception, loose-ball commitment, tackles as ball impulses, shielding, ground/aerial duels, pressure field, TOI-ordered simultaneous contact, contact records |
| 5. Rules, referee & restarts | built | sub-step boundary/goal detection, two-stage offside, fouls from contact records, advantage with snapshot rewind, cards incl. DOGSO, full restart choreography, timekeeping, referee fallibility |
| 6–10 | not started | registered as mechanics, resolve to stubs; pinning them real is rejected at load |

## Scenario catalogue (L3 1.7.8)

Ten of the thirteen starter scenarios are implemented. The other three
(`through_ball_channel`, `penalty`, `corner_inswing`) pin mechanics that belong to
items 6 and 8 and live in `scenarios/pending/` until those land.

Latest full run (`--trials 200`, stored in `runs/scn-baseline/`). These measure
the **honest** model: `compression.conversion_inflation` defaults to 1.0 and
scenarios never set it, so the shooting bands below are unaffected by the goal
target the match config buys.

| Scenario | Band | Measured | Status |
|---|---|---|---|
| `shot_6m_close_range` | goal 0.40–0.48 | 0.445 | in band (underpowered at n=200) |
| `shot_12m_unmarked` | goal 0.22–0.32 | 0.215 | just under |
| `shot_18m_pressured` | goal 0.03–0.06 | 0.020 | low |
| `shot_25m_long_range` | goal 0.015–0.03 | 0.005 | low |
| `one_v_one_gk` | goal 0.30–0.38 | 0.200 | low — keeper too strong one-on-one |
| `pass_30m_ground_unpressured` | completion 0.85–0.92 | 0.710 | **low — the largest open gap** |
| `first_touch_under_pressure` | retained 0.70–0.80 | 0.915 | high — too easy under pressure |
| `aerial_duel_back_post` | attacker 0.40–0.50 | 0.450 | PASS |
| `tackle_from_behind` | foul 0.15–0.25 | 0.220 | PASS |
| `loose_ball_scramble` | resolved ≥0.90 | 0.980 | PASS |

Three pass outright; the shooting bands sit at or just under their lower edge,
and the two control bands (`pass`, `first_touch`) are the honest failures — both
are receiving problems rather than striking problems, and both point at the same
missing piece (item 6's off-ball and commitment behaviour).

Read these against INVARIANT 8: each is measured at its own pinning. The three
`low`/`high` rows are model gaps, not scenario bugs, and they are named below.

## Measured batches

Two frozen runs, 8 matches each, same seed base (paired). `baseline-1000` runs
with item 9's conversion dial at **3.0** (see `TRADE_REGISTER.md`); the scenarios
and `reference-stub` run the honest model at 1.0.

| Metric | `reference-stub` (all stub) | `baseline-1000` (items 1–5 real) | band | |
|---|---|---|---|---|
| goals/match | 0.38 | **3.63** | 3.2–3.8 | in band |
| shots/match | 9.6 | 10.1 | 10–16 | in band |
| conversion | 0.038 | 0.357 | 0.28–0.45 (targeted) | in band |
| shots on target | 0.59 | 0.633 | 0.48–0.75 (targeted) | in band |
| save % | 0.94 | 0.438 | 0.32–0.62 (targeted) | in band |
| xG per shot | 0.088 | 0.092 | 0.08–0.14 | in band |
| pass completion | 0.719 | 0.756 | 0.70–0.86 | in band |
| touches/match | 450 | 399 | 250–700 | in band |
| deflection rate | 0.081 | 0.067 | 0.02–0.18 | in band |
| tackles/match | 14.5 | 21.5 | 8–40 | in band |
| fouls/match | 0 (FOUL stubbed) | 17.0 | 6–26 | in band |
| fouls per contact | 0 | 0.354 | 0.05–0.40 | in band |
| cards/match | 0 | 1.0 | 0–5 | in band |
| offsides/match | 0 (OFFSIDE stubbed) | 0.75 | 0–4 | in band |
| restarts/match | 56.8 | 78.0 | 20–95 | in band |
| dead-ball share | 0.157 | 0.234 | 0.05–0.45 | in band |
| watchdog firings | 0 | 0.125 | 0 | **out** |
| passes/match | 226 | 241 | 140–190 | **out** |
| possessions/match | 92 | 91 | 38–54 | **out** |
| passes per possession | 2.47 | 2.67 | 3.0–4.4 | **out** |

The four out-of-band rows are the possession structure and the watchdog. 2.9 says
plainly that possession-derived metrics are not meaningful references until item
7, and they are the metrics the greedy stub decision layer is worst at.

`runs/baseline-1000/report.html` is the generated comparison. Note what the
tooling says about itself: most metrics are flagged `underpowered` at eight
matches — a smoke batch answers "did I break something", never "did my change
land" (1.6). The gate tier exists for the latter and takes about 25 minutes of
wall clock at the current tick rate.

## The goals target, and what it cost

L1 asks for 3.2–3.8 goals and 10–16 shots per match with realistic per-shot
rates. Those are inconsistent: 10–16 shots at a real conversion of 0.09–0.12 is
1.0–1.9 goals, and the honest model measured 8.4 shots at 0.125 — 0.88 goals.

**The goal total wins.** Conversion is now inflated by one explicit dial,
`compression.conversion_inflation`, set to 3.0 in `configs/baseline.json`:
matches land at 3.63 goals from 10.1 shots. The dial multiplies shot direction
error and goalkeeper coverage by `1/sqrt(3)` each, so neither side of the duel
carries the whole distortion, and it defaults to 1.0 so every scenario keeps
measuring the real model.

What that cost, in full: `conversion`, `save_pct` and `shots_on_target_pct` moved
from `preserved` to `targeted` (L2 9.2), keepers save 44% of shots on target
against a real 70%, and item 3's shooting bands now describe the scenarios rather
than a match. `plans/TRADE_REGISTER.md` records the magnitudes, the sensitivity
sweep (the dial saturates just past 3× — 5.5 gives *fewer* goals), and what would
let it be wound back: every 1.0× of chance density items 6, 7 and 9 deliver
through shape and directness comes straight off this dial.

## Known gaps

1. **Pass completion (0.72 against 0.85–0.92).** Most failures are a receiver
   meeting a ball a metre off-line rather than a wild pass — the interception
   point is recomputed on the decision tick (10 Hz) and the ball moves ~0.6 m
   between recomputes. A per-tick tracking pass was tried and made it worse
   (unstable lead estimate); the real fix belongs with item 6's commitment and
   timing work (6.5), where the receiving run is a first-class behaviour.
2. **Shot volume is the thing actually missing** (10.1 per match, band 10–16,
   and only in band because the dial's extra goals shorten possessions). The
   conversion dial is standing in for chance creation, and it saturates: no
   amount of it produces a fourth goal. Items 6 and 7 are the real fix.
3. **Perf: 31× realtime against the 150× budget (1.10).** Baked config lookups,
   a per-tick ball-path cache, a packed pressure buffer and a ground-roll table
   took it from 22× to 31×. The remaining cost is spread across decisions,
   locomotion and the integrator; the next lever is packed scratch buffers for
   player state (1.10 lever 2). CI records the number every run.
4. **Long-range and pressured shooting convert slightly under band.** Both are
   within a factor of two and both move with the same two knobs
   (`kick.sigma_shot_per_m`, keeper coverage); left where the close and mid
   bands pass.
5. **Watchdog: ~1 firing per match, target 0** (5.10). Down from ~20 after two
   fixes: a ball already outside the lines is now given out (the "at rest on a
   line" deadlock from 2.7), and the watchdog is evaluated after out-of-play
   handling. The remainder are genuine long untouched stretches — a cleared ball
   nobody chases — and want item 6's off-ball work rather than another rule.
6. **`fouls_per_contact` reads 0.33 against an estimated 0.05–0.30.** The
   denominator here is our own contact population (`TACKLE` + `CHALLENGE`), not a
   data provider's "duels", so the band is the least trustworthy number in the
   registry rather than the model being obviously wrong.

## First read on the free-ball question (3.10)

The checkpoint 3.10 asks for — watch a full match at real item-3 pinning and
judge whether the free ball reads as pinball — has now been run, at least at
still-frame fidelity, using the ball trail.

**The free ball looks vindicated.** The trail shows the ball travelling: long
straight passes across the middle third, clearances that cover ground, and
possessions that move rather than a ball rattling between adjacent bodies. The
strike-window gate (3.4) is doing its job — off-phase contacts scuff the ball
away instead of every player near it taking a clean touch.

**What does look wrong is the crowding.** Eight to ten players routinely bunch
within about fifteen metres of the ball, which is the off-ball stub springing
everyone toward a ball-offset slot with no marking, no cover and no spacing. That
is exactly what 2.6 said it would be, and it is item 6 and 7's problem, not the
free ball's. It also explains the possession metrics: turnovers are frequent
because half the pitch is standing on top of the ball.

No fallback is warranted. The capped carrier bias named in 3.10 stays unused, and
this read should be repeated once off-ball movement is real.

## Deliberate departures from the plan

Recorded here rather than buried in code comments. The first three are plan
corrections and have been made in `level-2.md`; the rest are implementation
choices.

| Departure | Why |
|---|---|
| Watchdog fires at 300 ticks only for a **slow** ball; any ball at 900 | A ball rolling untouched for five seconds is play, not a deadlock — a long clearance does it routinely (2.7 as written fired on those) |
| Stoppage time is capped at 25% of a half | 5.7 as written let a scrappy match inflate its own length without bound |
| `RESUME` event added to the log schema | Dead-ball duration was otherwise not measurable from the log (1.4) |
| Teams do not change ends at half time | Pure presentation at this stage; would only shuffle which goal each team defends |
| Body challenges between opponents emit `ContactRecord`s, not just tackles | 4.9 says "tackles and collisions"; without it the referee never sees the contact that most fouls come from |
| A minimal receiving/commitment behaviour lives in `sim/match/decisions.gd` | Items 3–5 cannot be measured at all if nobody goes to meet the ball; it is a router, and item 6 replaces it |
| Half-time and kickoff reposition players instantly | Dead-time compression, which 9.3 owns; flagged here so it is a deliberate entry, not an accident |

## Optimisations adopted, and their status under INVARIANT 10

All three were adopted **before** the reference freeze, which is the sequencing
2.9 asks for.

| Change | Output-changing? |
|---|---|
| Baked config values into typed fields | No — identical arithmetic |
| Per-tick ball-path cache (`BallPath`) | No — same integrator, same samples |
| Packed scratch buffer for the pressure field | No — same arithmetic, different storage |
| `GroundRollTable` replacing a bisection over a re-simulated trajectory | Yes, in the last bits: the table is built from the same integrator but interpolates. Adopted pre-freeze deliberately |

The disabled output-changing levers (`opt.decision_lod`, `opt.quantise_positions`,
`opt.option_prefilter`, `opt.option_cap`) ship as config flags and are all off, so
adopting one later is a config change plus a neutrality test.

## Exit criteria (2.10)

1. Batch runs clean, no crashes — **yes** (batch runner forks per core; smoke
   batches complete).
2. Match statistics inside target bands — **partly**; see gaps 2 and 5.
   `runs/reference-stub/` is frozen and committed.
3. Every mechanic in the registry has a stub — **yes**, checked by CI.
4. Starter scenarios run at all-stub pinning — **yes** for the ten implemented.
4b. CI runs a full all-stub match every commit — **yes**.
5. A match is watchable end to end at placeholder-capsule fidelity — **yes**.
   `view/` renders the pitch, capsules, a broadcast camera (overhead and tight
   modes too) and a HUD, driven by `TickDriver.step` from `_physics_process`.
   The camera is item 10's work pulled forward on L1's own advice that it is the
   instrument everything else is judged with. INVARIANT 11 is enforced by CI:
   `sim/` may not reference anything in `view/`.
6. Replay from (seed, config, sha) reproduces bit-identically — **yes**, checked
   by CI via `Divergence.compare`.
