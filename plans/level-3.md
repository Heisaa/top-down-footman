# 3D Football Match Simulation — Level 3 Plan

## 1.7 Scenario harness

Files: `tools/scenario_harness.gd`, `tools/scenario_spec.gd`, `tools/termination.gd`, `scenarios/*.json`

### 1.7.1 Scenario definition format

Declarative JSON, one file per scenario, no code. Anything needing code is a missing predicate in the standard library (1.7.4), not a reason to make scenarios scriptable.

```json
{
  "id": "shot_12m_unmarked",
  "owner_layer": 3,
  "trials": 2000,
  "mechanics": { "default": "stub", "real": ["BALL_PHYSICS", "LOCOMOTION", "KICK"] },
  "belief_source": true,
  "ball": { "pos": [93.0, 0.11, 34.0], "jitter": [1.5, 0, 2.5] },
  "placements": [
    { "role": "shooter", "team": 0, "pos": [92.0, 0, 34.0], "jitter": [1.0, 0, 2.0],
      "facing_deg": 0, "attributes": { "finishing": 70, "composure": 70 } },
    { "role": "gk", "team": 1, "pos": [104.0, 0, 34.0], "gk": true }
  ],
  "terminate": ["GOAL", "BALL_OUT", "GK_HOLDS", { "TICK_LIMIT": 300 }],
  "outcomes": ["GOAL", "SAVED", "OFF_TARGET", "BLOCKED", "NO_SHOT"],
  "bands": { "GOAL": [0.32, 0.40], "NO_SHOT": [0.0, 0.03] }
}
```

```gdscript
class_name ScenarioSpec
var id: String
var owner_layer: int
var trials: int
var layer_modes: Dictionary          # layer_id:int -> "real"|"stub"
var ball: BallPlacement
var placements: Array[Placement]
var terminate: Array[TerminationSpec]
var outcomes: PackedStringArray
var bands: Dictionary                # outcome -> Vector2

static func load(path: String) -> ScenarioSpec
func validate() -> Array[String]     # fail loudly at load, not mid-run
```

`validate()` rejects unknown attribute names, bands on undeclared outcomes, unknown mechanic ids, pinnings that violate the mechanic dependency DAG, and `belief_source: true` on any scenario pinning a layer-5+ mechanic real (6.2 — keeps belief fitting one-directional) — cheap checks that catch the majority of scenario-authoring mistakes before 2,000 trials run.

### 1.7.2 Partial worlds via inert players

Scenarios place four players, not twenty-two. Two ways to do that, and the choice leaks into every system in the sim:

- **Variable-length player array** — every system must handle "there is no goalkeeper", "there are no defenders". Null checks and length branches everywhere, forever.
- **Fixed 22 with an `active` flag** — unplaced players exist but sit inert far off-pitch, excluded from every query.

Take the second. `PlayerState` gains `active: bool`; `WorldState` maintains `active_ids: PackedInt32Array`, rebuilt only when activity changes. All iteration goes through `active_ids`. Systems never learn that partial worlds exist, array indices stay stable, and a full match is just the case where all 22 are active. Inert players are parked at `y = -100` so any accidental interaction is obvious rather than subtle.

This needs to land in 1.1's data model, before any system iterates players directly.

### 1.7.3 Placement and deterministic jitter

```gdscript
class_name Placement
var role: String                 # label for reporting, not identity
var team: int
var pos: Vector3
var jitter: Vector3              # uniform box half-extents, per trial
var facing_deg: float
var facing_jitter_deg: float
var velocity: Vector3            # players can start already moving
var attributes: Dictionary       # sparse overrides on a neutral 50 baseline
var gk: bool
```

Jitter is essential — 2,000 trials from an identical start would measure only RNG spread inside the models, not robustness across nearby positions. Every jitter draw comes from `Stream.SCENARIO`, so it's reproducible and, critically, *independent of the model streams*: changing the kick model doesn't shift where players spawn, so scenario runs stay paired across changes exactly as full matches do (1.6).

Attributes default to a flat 50 so a scenario measures the *model*, not a particular player. Scenarios that specifically probe attribute sensitivity sweep one attribute across trials and report the response curve.

### 1.7.4 Termination predicate library

Standard predicates, composed with OR; the first to fire ends the trial and labels the outcome.

```gdscript
enum Term { GOAL, BALL_OUT, GK_HOLDS, BALL_STOPPED, POSSESSION_CHANGED,
            ENTERED_ZONE, LEFT_ZONE, TICK_LIMIT, SHOT_TAKEN, TOUCH_COUNT }
```

Every scenario must include `TICK_LIMIT` — `validate()` enforces it. A trial that can't terminate is the scenario-harness version of a deadlocked match, and with 2,000 trials it's a hang, not a slow run.

`BALL_STOPPED` needs care with a free ball: "stopped" means speed below threshold *and* no active player within reach, otherwise it fires mid-dribble.

### 1.7.5 Trial runner and outcome classification

```gdscript
class_name ScenarioRunner
func run(spec: ScenarioSpec, seed_base: int) -> ScenarioResult
func run_one(spec: ScenarioSpec, trial_seed: int) -> TrialOutcome

class_name TrialOutcome
var outcome: String
var ticks: int
var events: Array                # the trial's slice of the 1.4 event log
var seed: int

class_name ScenarioResult
var spec_id: String
var counts: Dictionary           # outcome -> int
var rates: Dictionary            # outcome -> float
var ci: Dictionary               # outcome -> Vector2, Wilson 95%
var band_status: Dictionary      # outcome -> PASS|FAIL|UNDERPOWERED
```

Trial seeds are `hash(seed_base, spec_id, trial_index)` — so adding trials to a scenario doesn't change the trials already there, and two scenarios never share a draw sequence by accident.

Outcome classification reads the event log rather than inspecting world state at termination. Same substrate as match metrics, so a conversion rate means the same thing in a scenario and in a full match.

### 1.7.6 Band assertions and statistical power

Proportions get Wilson intervals, not normal approximations — the normal approximation is visibly wrong at the low rates that matter here (corner-to-goal at 3%, red cards at 1%).

| Trials | 95% CI half-width at p≈0.32 | at p≈0.03 |
|---|---|---|
| 200 | ±6.5 pp | ±2.6 pp |
| 500 | ±4.1 pp | ±1.7 pp |
| 2,000 | ±2.0 pp | ±0.8 pp |
| 5,000 | ±1.3 pp | ±0.5 pp |

A band narrower than the CI reports `UNDERPOWERED`, never `PASS` — the harness refuses to certify what it can't resolve. `validate()` warns at authoring time when `trials` is too low for the declared band, so this is caught before the run rather than after.

### 1.7.7 Per-mechanic pinning

The mechanism that makes a scenario an isolation test rather than an integration test. Pinning is **per mechanic**, not per layer — isolating the shot model from the goalkeeper means both must be independently switchable, and they live in the same layer.

`sim/core/mechanics.gd` holds a flat registry, each entry declaring its owning layer and its hard prerequisites:

```gdscript
enum Mechanic {
  BALL_PHYSICS, LOCOMOTION, KICK, FIRST_TOUCH, DRIBBLE, HEADER, GK_HANDS,        # L3
  INTERCEPTION, TACKLE, SHIELD, GROUND_DUEL, AERIAL_DUEL, LOOSE_BALL,            # L4
  OFFSIDE, FOUL, RESTART,                                                        # L5
  OFF_BALL, ON_BALL_DECISION, GK_POSITIONING,                                    # L6
  TEAM_SHAPE, PRESS, PHASE,                                                      # L7
  SET_PIECE_CORNER, SET_PIECE_FK, SET_PIECE_THROW, SET_PIECE_PEN,                # L8
  STAMINA, MOMENTUM, SUBSTITUTION                                                # L9
}

const META := {
  Mechanic.KICK:        { layer = 3, requires = [Mechanic.BALL_PHYSICS] },
  Mechanic.FIRST_TOUCH: { layer = 3, requires = [Mechanic.BALL_PHYSICS, Mechanic.LOCOMOTION] },
  Mechanic.TACKLE:      { layer = 4, requires = [Mechanic.BALL_PHYSICS, Mechanic.LOCOMOTION] },
  Mechanic.AERIAL_DUEL: { layer = 4, requires = [Mechanic.BALL_PHYSICS, Mechanic.HEADER] },
  Mechanic.OFFSIDE:     { layer = 5, requires = [Mechanic.KICK] },
  # ...
}
```

**The `requires` DAG is the plan's dependency list made executable.** Pinning `KICK` real while `BALL_PHYSICS` is stubbed is not an experiment — a carefully modelled impulse applied to a ball that teleports measures nothing. `validate()` computes the prerequisite closure and rejects the scenario at load, so the "my change didn't work because a prerequisite was missing" failure mode is caught in milliseconds instead of after 2,000 trials and an afternoon of confusion.

**Inverted defaults for scenarios.** A scenario declares only what is *real*; everything else defaults to stub. This matters as the project grows: adding a new mechanic never silently switches on inside existing scenarios, so old isolation tests keep testing what they were written to test. Full-match runs invert it — `default: "real"` with an optional stub list.

```gdscript
class_name MechanicPinning
var default_mode: int                  # Mode.STUB for scenarios, Mode.REAL for matches
var overrides: Dictionary              # Mechanic -> Mode
func mode_of(m: int) -> int
func validate() -> Array[String]       # prerequisite-closure check

class_name MechanicSet
var ball_physics: BallPhysics          # statically typed fields, resolved once at run start
var kick: KickResolver
var first_touch: FirstTouchResolver
# ...
static func resolve(p: MechanicPinning) -> MechanicSet
```

Resolution happens once per run into statically typed fields — no dictionary lookup or Variant dispatch on the per-tick path (1.10, lever 1).

Each mechanic is a directory with a shared interface and two implementations that coexist permanently: `sim/mechanics/kick/{kick_resolver.gd, kick_stub.gd, kick_physical.gd}`. Stubs are maintained code with their own tests, not scaffolding awaiting deletion.

That's the cost, and it's real: roughly a 10–15% ongoing tax on every mechanic. What it buys is that "did my change fail, or was a prerequisite missing?" stops being answerable only by judgement.

A scenario's pinning is part of its identity — the same placements at different pinnings are two different tests, and the report labels them separately.

### 1.7.8 Starter catalogue

Thirteen scenarios, each owned by one layer. Shooting, penalty and corner bands are now anchored to published event-data aggregates; the rest remain estimates and are marked as such. Replacing an `est.` band with a measured one is always an improvement and never needs discussion.

| Scenario | Owner | Real mechanics (beyond *core*) | Primary band | Source |
|---|---|---|---|---|
| `pass_30m_ground_unpressured` | 3 | KICK, FIRST_TOUCH | completion 0.85–0.92 | est. |
| `shot_6m_close_range` | 3 | KICK | goal 0.40–0.48 | **data** |
| `shot_12m_unmarked` | 3 | KICK | goal 0.22–0.32 | **data** |
| `shot_18m_pressured` | 3 | KICK, INTERCEPTION | goal 0.03–0.06 | **data** |
| `shot_25m_long_range` | 3 | KICK | goal 0.015–0.03 | **data** |
| `first_touch_under_pressure` | 3 | KICK, FIRST_TOUCH, TACKLE | retained 0.70–0.80 | est. |
| `one_v_one_gk` | 3 | KICK, GK_HANDS, GK_POSITIONING | goal 0.30–0.38 | est. |
| `aerial_duel_back_post` | 4 | KICK, HEADER, AERIAL_DUEL | attacker wins 0.40–0.50 | part. |
| `tackle_from_behind` | 4 | DRIBBLE, TACKLE, FOUL | foul 0.15–0.25 | est. |
| `loose_ball_scramble` | 4 | LOOSE_BALL, FIRST_TOUCH | resolved <90 ticks, 0.90+ | design |
| `through_ball_channel` | 6 | KICK, FIRST_TOUCH, OFFSIDE, OFF_BALL, ON_BALL_DECISION | completion 0.50–0.62 | est. |
| `penalty` | 8 | KICK, GK_HANDS, SET_PIECE_PEN | goal 0.75–0.79 | **data** |
| `corner_inswing` | 8 | KICK, HEADER, AERIAL_DUEL, SET_PIECE_CORNER | goal 0.020–0.035 | **data** |

*core* = `BALL_PHYSICS, LOCOMOTION`, real in every scenario — nothing measures anything without them.

**Provenance.** `data` = derived from published event-data aggregates (below). `part.` = partly constrained by data. `est.` = still my estimate, and the first thing to replace when you pull the StatsBomb open dataset yourself.

**Sources for the shooting bands** — open-play conversion by distance, all shots at the 2022 World Cup (StatsBomb open data, penalties excluded):

| Distance | Shots | Actual conversion |
|---|---|---|
| 0–6 yd | 50 | 44% |
| 6–12 yd | 314 | 19% |
| 12–18 yd | 366 | 13% |
| 18–24 yd | 314 | 5% |
| 24–40 yd | 381 | 2% |

Mean shot value across the tournament was 0.107 xG. **Read the bands against this correctly:** those are *all* shots in each band, pressured and clean together. `shot_12m_unmarked` is deliberately set above its band average (0.22–0.32 against 13%) because it isolates a clean look; `shot_18m_pressured` sits below its 5% band for the same reason inverted. The distance table is the anchor — the adjustment for pressure is the estimate.

Other sourced values: penalties convert at ~0.76–0.79 across models and are the one dead-ball situation that is reliably a good chance; corners produce a goal 2–4% of the time, with inswingers at ~2.7% and outswingers ~2.2%; aerial duels are logged as matched pairs so the league-wide rate is 50% by construction, with ~60%+ marking a genuinely dominant aerial player.

The catalogue grows as layers land; it's not fixed at ten. But each new scenario declares an owner layer, or it becomes an integration test wearing a scenario's clothes.

### 1.7.9 Trial replay

Any trial is `(spec_id, trial_seed)`, so replaying one in the editor is loading the spec and re-running that seed. `--replay shot_12m_unmarked:1447` opens the viewer on that trial.

The workflow that matters: a scenario fails its band, the report lists the seeds of the ten most anomalous trials, and you watch them. Numbers say the rate is wrong; watching says *why* — the shooter is planting on the wrong foot, or the free ball is squirting past on first touch. Without this, out-of-band scenarios become guesswork.

Depends on the snapshot format from 1.5 and nothing else, so it can be built early and cheaply.

### 1.7.10 CLI and CI wiring

```
godot --headless --script tools/scenario_harness.gd -- --all --out runs/scn-<sha>/
godot --headless --script tools/scenario_harness.gd -- --id shot_12m_unmarked --trials 500
godot --headless --script tools/scenario_harness.gd -- --layer 3 --compare runs/scn-baseline/
```

`--layer N` expands to every scenario whose owner layer is N, via the registry's `layer` metadata — the tight loop while tuning. `--mechanic KICK` is the finer version: every scenario that pins `KICK` real, which is what you actually want open while editing the kick model. Full catalogue runs on every push; exit non-zero on any `FAIL`, and on `UNDERPOWERED` too, since an unresolvable band is a broken test rather than a soft warning.

`--compare` diffs against a stored run using paired trial seeds, reporting per-outcome deltas with paired CIs. This is where the 1.6 methodology pays off most: scenario trials are short, so world states stay tightly aligned between runs and pairing retains nearly its full power even for large model changes.

## Open questions raised at this level (1.7)

- ~~Attribute sweeps: separate scenario type, or a `sweep` field on the existing spec?~~ **Resolved in 6.2.2:** a `sweep` block on the existing spec, plus `fit_only: true` for specs that exist to produce fitting data rather than to assert a band.
- Where do band sources live — inline in the JSON with a citation field, or a separate `bands/` directory keyed by scenario id?

---

# Items 6 and 7 — expanded

L1 held these at L2 until items 3–5 were real, on the grounds that their open
questions have empirical answers. Items 1–5 are now real and measured, so this
expansion is written *against measurements* rather than against expectations.
Every number below that is called a starting value is exactly that: a value to
start the sweep from, with the sweep and its target named.

## What the measurements say the agents have to fix

The 500-match `gate` run at items 1–5 (`runs/reference-item5/`, seed base 1000,
`baseline` config, `conversion_inflation` 3.0) is the reference this item is
built against. Its out-of-band rows, with 95% CIs:

| Metric | Measured | Band | Owner sub-item |
|---|---|---|---|
| `possessions_per_match` | 97.1 ±0.8 | 38–54 | 6.5, 6.6, 7.6 |
| `passes_per_possession` | 2.36 ±0.03 | 3.0–4.4 | 6.3, 6.4, 7.6 |
| `passes_per_match` | 227.3 ±1.6 | 140–190 | falls out of the two above |
| `shots_per_match` | 8.84 ±0.31 | 10–16 | 6.4, 6.6, 7.4 |
| `goals_per_match` | 2.59 ±0.14 | 3.2–3.8 | 6.4, 6.6 (not the dial — 9.1 is saturated) |
| `watchdog_firings` | 0.66 ±0.07 | 0 | 6.6, 6.7 |
| `aerial_duels_per_match` | 21.5 ±3.0 | 1–20 | 6.7 (crowding), band itself is `est.` |

Two further numbers that are *in* band but are the same defect seen from a
different angle: `pass_completion` 0.741 against a scenario band of 0.85–0.92 at
the same pinning (INVARIANT 8 says read it at the layer's own pinning — the
scenario is the honest one), and the 3.10 still-frame read, which found eight to
ten players inside 15 m of the ball.

They are all one defect. Nobody moves except toward the ball, so possessions are
short and numerous, chains are two passes long, receivers arrive late, and the
watchdog fires on balls nobody is shaped to chase. **Item 6 is not a polish pass
on a working match; it is the missing half of the match.**

A note on what this predicts for the goal dial. `conversion_inflation` at 3.0
buys 2.59 goals from 8.8 shots. If item 6 and 7 together deliver the 10–16 shot
band at the low end (11) with chance quality unchanged, the same dial gives ~3.2
goals and the dial can start coming down, which is the wind-back condition
`TRADE_REGISTER.md` already records. Shots are the deliverable; goals follow.

---

## 6. Agent AI

Files: `sim/mechanics/{off_ball,on_ball_decision,gk_positioning}/`,
`sim/ai/{decision.gd,options.gd,value.gd,belief.gd,assignment.gd,claims.gd}`,
`sim/ai/tables/*.json`, `tools/{fit_beliefs.gd,fit_xt.gd}`

### 6.1 Decision architecture

#### 6.1.1 What replaces what

`sim/match/decisions.gd` is today a router *and* an intelligence — it picks chase
points, jockeying offsets and marking targets inline. STATUS records that as a
deliberate departure ("a minimal receiving/commitment behaviour lives in
`decisions.gd`; it is a router, and item 6 replaces it"). This is that
replacement, and it is a deletion as much as an addition:

| Today in `decisions.gd` | Goes to |
|---|---|
| `_receive` | `OffBallReal` — receiving is one off-ball behaviour among several (6.6.4) |
| `_pursue` | `OffBallReal` (the pursuit behaviour keeps `chase_point`) |
| `_defend` (jockey/mark/tackle-trigger) | `OffBallReal` (6.7) |
| `chase_point` | stays — it is geometry, not judgement; moves to `sim/ai/pursuit.gd` unchanged so both stub and real can call it |
| routing (gk / on-ball / off-ball / restart-taker) | stays, and becomes the whole file |

After item 6, `Decisions.update` does four things: skip a committed restart
taker, route goalkeepers to `gk_positioning`, decide whether this player is the
one on the ball, and call one of two mechanics. Target selection of any kind in
that file is a regression.

**The stub keeps working throughout** (INVARIANT 6). `OffBallStub` and
`OnBallDecisionStub` currently depend on `Decisions._receive` etc. only through
`chase_point`, so moving that to `sim/ai/pursuit.gd` is the only stub-facing
change; CI's all-stub match is the check.

#### 6.1.2 The decision record

```gdscript
class_name Decision
extends RefCounted

enum Kind { PASS, SHOOT, DRIBBLE, CLEAR, HOLD, MOVE }

var kind: int = Kind.HOLD
var target: Vector3 = Vector3.ZERO
var target_player: int = -1        # receiver, marked opponent, or -1
var score: float = 0.0             # the winning option's score, for the abort test
var runner_up: float = 0.0         # second best, for the dithering diagnostic
var decided_tick: int = -1
var commit_until: int = -1         # 6.5.1
var abort_below: float = 0.0       # score floor; below it the commitment breaks early
```

One `Decision` per player, held in `PlayerState.decision` — pure data, copied by
`copy_from`, so snapshots and replay keep working unchanged (1.1/1.5). It is
*not* a new authority: locomotion and the contact dispatcher keep reading
`intent` / `move_target` / `kick_intent` exactly as they do now. The decision
record is what those fields are derived from, and what the abort test reads.

#### 6.1.3 Scheduling and ordering

Unchanged from today: 10 Hz, `tick % 6 == pid % 6`, six groups. That gives ~3.7
players deciding per tick, and it is already what the perf arithmetic in 6.10
assumes.

Two ordering rules, both INVARIANT 2:

- Within a tick, iterate `world.active_ids` ascending. Never a dictionary, never
  a "nearest first" sort whose comparator can tie.
- Anything one player's decision writes that another player's decision *reads*
  in the same tick — channel claims (6.6.5), the press designation (6.7.3), the
  marking assignment (6.7.2) — is written to a scratch structure that is rebuilt
  on a fixed tick phase, not opportunistically. Assignment runs on
  `tick % 60 == 0` for both teams before any player decides. A claim resolved in
  arrival order is a determinism bug that only shows up under paired comparison.

#### 6.1.4 Where the intent contract can bite

A decision that sets `kick_intent` does not mean a kick happens: item 3 only
strikes the ball inside a stride window (3.4), and 6.5.2 makes that explicit as a
possible failure. So `Decision.kind == PASS` and "a `PASS` event was emitted" are
different populations, and the gap between them is a metric
(`intent_conversion`, 6.11.3), not an error.

### 6.2 Belief fitting — the pipeline that does not exist yet

`belief_source: true` is already set on seven scenarios and `validate()` already
rejects it above layer 4 (`tools/scenario_spec.gd:116`). Nothing consumes it.
This sub-item is the consumer, and it is the first thing built in item 6 because
6.3 and 6.4 both call into it.

#### 6.2.1 What is fitted

Two tables, both answering a question in microseconds that the physics layer
answers in milliseconds:

```gdscript
class_name Belief
extends RefCounted

## P(this pass is received by an intended team-mate), 0..1
static func pass_success(dist: float, angle: float, pressure: float, skill: float) -> float
## P(this shot is a goal), 0..1 — the agent's estimate, not XgSurface's geometry
static func shot_value(dist: float, angle: float, pressure: float, finishing: float) -> float
```

Note what `shot_value` is *not*: `XgSurface` (`sim/core/xg_surface.gd`) is a
geometric prior used by the stub and by the `xg_per_shot` metric. The fitted
table is what the kick model plus the keeper actually deliver, which is a
different number — measurably so, since the scenarios currently convert at
0.445 / 0.215 / 0.020 / 0.005 across the four distances. Agents must score
against the second, or they take 25 m shots at a rate the model does not repay.

#### 6.2.2 Sweeps in the scenario spec

This answers the 1.7 open question. A `sweep` block on the existing spec, not a
new scenario type:

```json
{
  "id": "pass_grid",
  "owner_layer": 3,
  "belief_source": true,
  "fit_only": true,
  "fit": { "table": "pass_success", "success": "COMPLETE",
           "pressure_axis": "marker", "pressure_field": "press_recv" },
  "mechanics": { "default": "stub", "real": ["BALL_PHYSICS", "LOCOMOTION", "KICK", "FIRST_TOUCH", "INTERCEPTION"] },
  "tunables": { "decision.pass_max": 60.0 },
  "sweep": {
    "trials_per_cell": 150,
    "actor": "passer",
    "axes": [
      { "id": "distance", "kind": "range_to",   "role": "receiver", "values": [8, 14, 20, 27, 34, 42] },
      { "id": "angle",    "kind": "bearing_to", "role": "receiver", "values": [0, 15, 30, 45] },
      { "id": "marker",   "kind": "marker_at",  "role": "receiver", "toward": "goal", "values": [1.5, 3.0, 6.0, 99.0] },
      { "id": "skill",    "kind": "attribute",  "role": "passer", "attr": "short_passing", "values": [35, 50, 65, 80] }
    ]
  },
  "terminate": [{ "TOUCH_COUNT": 2 }, "BALL_OUT", "BALL_STOPPED", { "TICK_LIMIT": 400 }],
  "outcomes": ["COMPLETE", "INCOMPLETE"]
}
```

- `range_to` / `bearing_to` place the named role at a distance/bearing from the
  actor, measured off the actor's facing. `"from": "goal"` measures from the goal
  the actor attacks instead, which is how `shot_grid` sweeps shooting positions.
  Jitter still applies inside a cell — a cell measures a neighbourhood, not a
  point (1.7.3). If the actor itself moves, the ball moves with it.
- `marker_at` activates an extra opponent at that distance from the named role,
  `99.0` meaning "not placed" (the unpressured corner of the grid). `toward`
  says which side: `"goal"` puts the marker goal-side of the receiver, which is
  where a marker actually stands, and — not a coincidence — out of the passing
  lane, so the *stub's* lane check does not veto the pass and turn a physics
  measurement into a decision-layer measurement.
- `attribute` overrides one attribute on the named role.
- `fit` says what to do with the results: which table, which outcome counts as
  success, and which axis is the pressure axis.
- `fit_only: true` means: excluded from `--all` band runs and from the CI band
  gate, may declare no `bands`, and is run only by the fitter. Without this flag
  the harness would fail a scenario for the crime of having no band.

`validate()` additions: axis ids unique and kinds known, `values` non-empty and
strictly ascending (they are interpolation coordinates), roles placed, the actor
not measured from itself, `trials_per_cell` × cell count under a stated ceiling
(200k) so a typo cannot launch a three-hour run, `sweep` only on `belief_source`
specs, and a `fit_only` spec without a `fit` block rejected — it would produce
data nothing consumes.

Two scenarios ship with this: `scenarios/pass_grid.json` (6 × 4 × 4 × 4 = 384
cells) and `scenarios/shot_grid.json` (distance 6–32 m in 8 steps × 4 bearings ×
3 markers × 3 `finishing` values = 288 cells). The ten existing band scenarios
are unchanged and stay band tests.

**Bearings are absolute, and the grid has to fit on the pitch.** The model has no
left-right asymmetry, so sweeping signed bearings would spend half the trials
re-measuring the mirror image; the agent takes `abs(bearing)`. And a 45 m pass at
60° off a passer standing on the halfway line lands 5 m outside the touchline —
the placement clamp would quietly make the cell measure a different geometry than
its label claims. The distance and bearing ranges above are the largest that fit
with jitter.

**Two things the fitting scenarios need from the layers below.** The stub decision
layer has to actually attempt the action being measured, so `pass_grid` raises
`decision.pass_max` and `shot_grid` raises `decision.shoot_range` and zeroes
`decision.shoot_min_angle` (a new config key — the angle gate was a literal in
the stub, and a scenario measuring the shot model cannot have the decision layer
silently veto half its cells). And `PASS` / `SHOT` events now carry `press` (on
the striker) and `press_recv` (on the intended receiver), because the pressure a
cell actually produced is not otherwise recoverable from the log.

**Cost, measured.** 384 × 150 = 57.6k pass trials and 288 × 150 = 43.2k shot
trials. The first full fit took **996 s + 680 s = 28 minutes on four cores**
(~66 core-milliseconds per trial). That is a coffee, not an overnight run, and it
is why refitting on every item-3 change is realistic rather than aspirational —
but it is also why the CI staleness check warns rather than fails.

#### 6.2.3 Table format, interpolation and staleness

`tools/fit_beliefs.gd` writes `sim/ai/tables/pass_success.json` and
`shot_value.json`:

```json
{
  "table": "pass_success",
  "spec": "pass_grid",
  "git_sha": "4b02e46c94",
  "source_fingerprint": "1f3a...",
  "seed_base": 7000,
  "trials_per_cell": 150,
  "axes": [ {"id": "distance", "kind": "range_to", "values": [8,14,20,27,34,42]},
            {"id": "marker", "kind": "marker_at", "values": [1.5,3.0,6.0,99.0],
             "measured": [0.89,0.69,0.19,0.0], "lookup": "measured"}, ... ],
  "cells": [0.94, 0.93, ...],
  "cell_n": [150, 150, ...],
  "cell_half": [0.04, 0.04, ...],
  "flagged": 0
}
```

Flat `cells` in row-major axis order (last axis fastest), multilinear
interpolation between cell centres, clamped at the ends (no extrapolation — a
60 m pass reads the 42 m value, which is conservative in the right direction).

**The pressure axis is stored twice.** The sweep sets a marker *distance*; the
agent holds a *pressure* (4.7's field, 0–1) at decision time. So the fitter
records the pressure each marker distance actually produced and the table
interpolates against that, which means the axis descends — 1.5 m of marker is
0.89 of pressure, no marker at all is 0.0 — and the interpolator brackets a
monotonic axis in either direction rather than assuming ascending. Wilson CIs are computed at
fit time and a cell whose half-width exceeds 0.08 is written but flagged; the
fitter exits non-zero if more than 5% of cells are flagged, because a table
fitted from noise is worse than a hand-written constant.

**Staleness is a CI check, not a convention.** `tools/ci.gd` gains
`_check_belief_tables()`, and `tools/belief_sources.gd` owns what a fit depends
on: the ball, kick, first-touch, locomotion, interception and GK-hands mechanics,
the shared primitives (`reach`, `strike_window`, `pressure`), the stub decision
layer that acts in every fitting scenario, the `ball.* kick.* loco.* strike.*
contest.* decision.*` config defaults, and the scenario's **own** grid spec —
per-spec, so editing one grid does not mark the other table stale. CI also checks
the table's shape against the sweep that claims to have produced it (axis ids,
value counts, cell count), which is a **failure** rather than a warning: a table
interpolating confidently against the wrong coordinates is worse than a missing
one. The fingerprint mismatch itself is a **warn**. Warn rather than fail: a
15-minute regeneration inside a commit hook is how people start committing with
`--no-verify`. The `gate` batch runner escalates the same check to a **failure**,
because publishing a reference run fitted against a superseded physics layer is
exactly the silent rot INVARIANT 9 exists to prevent.

#### 6.2.4 Deliberate imperfection

The table is the truth; the agent gets a corrupted read (L2 6.2, and it is what
makes weak players play like weak players rather than like slow ones):

```
est = clamp(table + N(0, sigma), 0, 1)
sigma_pass = 0.16 * (1 - decisions01) * (1 + 0.5 * pressure)
sigma_shot = 0.14 * (1 - composure01) * (1 + 0.5 * pressure)
```

Drawn from `Stream.DECISION`, once per option per decision tick. At `decisions`
50 that is ±0.08 on a 0.9 pass — enough to occasionally prefer the wrong option,
not enough to make play random. `decisions` and `composure` already declare
`ON_BALL_DECISION` as a consumer (INVARIANT 12 is satisfied without a registry
edit).

### 6.3 Option enumeration

#### 6.3.1 The set

Fixed shape, evaluated in this order, ~14 options typical:

| Option | Count | Generated when |
|---|---|---|
| `PASS` to team-mate | ≤ 6 | team-mate active, 4–45 m, lane pre-filter passes |
| `PASS` into space | ≤ 2 | a claimed run (6.6.5) exists; target is the run's arrival point |
| `DRIBBLE` | 3 | always: toward goal, and ±55° away from the nearest pressure vector |
| `SHOOT` | 1 | inside 30 m **and** `Pitch.goal_angle > 0.08` |
| `CLEAR` | 1 | own third, `pressure > 0.45` |
| `HOLD` | 1 | always — the baseline every other option must beat |

Six team-mate passes, not ten: rank candidates by a cheap key (progress toward
goal + openness − distance, the stub's existing key) and evaluate the top six
properly. The cut is a real behaviour choice, not only a cost one — it is what
stops a centre-back's option set being dominated by nine sideways passes.

#### 6.3.2 Pre-filters

Run before any table lookup, cheapest first:

1. Distance gate (squared compare).
2. Lane cone — the existing `_lane_clear` from the stub, promoted to
   `sim/ai/options.gd` and shared.
3. `Reach` gate: skip a pass whose target an opponent reaches more than 0.35 s
   before the intended receiver. This is the one that uses the factored envelope
   and it is the one that makes the cost arithmetic work.

`opt.option_prefilter` (already present and off, `sim/core/sim_config.gd:167`)
gates a *harder* version: drop any option whose cheap key is below 60% of the
best. Ships off, adopted only through a neutrality test (INVARIANT 10).

#### 6.3.3 Cost

Per decision: ~14 options, each 1 table lookup (~8 flops of interpolation) and
2–4 `Reach` point tests at ~0.1 µs. Call it ~1.5 µs per option, ~21 µs per
decision, 158k decisions → **3.3 s per match**. That is over the 4.8 s whole-match
budget on its own, and 6.10 is where that is confronted honestly.

### 6.4 Scoring and the value grid

#### 6.4.1 The score

```
V_own  = xt(cell_of(target), attacking_dir)
V_here = xt(cell_of(ball), attacking_dir)
score  = p * V_own - (1 - p) * lambda_turnover * xt_opp(cell_of(target))
```

where `xt_opp(c)` is the grid read in the opponent's attacking direction — a
turnover 20 m from your own goal hands the opponent a high-value cell, which is
what makes a centre-back conservative with no "be conservative" rule anywhere.

`lambda_turnover = 1.0 * (1.30 - 0.60 * aggression01) * momentum_mult`.
`momentum_mult` is 1.0 until item 9 lands MOMENTUM; the hook exists now so 9.7
does not have to reach into item 6 later (the 7.9 contract, applied in reverse).

`HOLD` scores `V_here` minus a small decay so that holding is never free, and
`DRIBBLE` scores the carry target's value times a retention probability from
`close_control` and pressure.

#### 6.4.2 Grid resolution and generation

16 × 10 cells over 105 × 68 m (6.6 m × 6.8 m), stored in attack-normalised
coordinates so one table serves both teams. `tools/fit_xt.gd` reads a batch run's
event logs:

- Every `POSSESSION_START` is a sample, labelled by its cell.
- The sample's value is 1 if that team scores before the possession ends, else 0.
- Mirror-symmetrise across the halfway line's z axis (football is left-right
  symmetric at this fidelity; it halves the variance for free).
- Smooth with a 3 × 3 Gaussian, sigma 1 cell.

The 500-match reference gives ~48.5k possessions over 160 cells — ~300 samples
per cell before mirroring, ~600 after, against a base rate of ~0.027. Per-cell
half-width ~1.3 pp. Coarse, and adequate for ranking options; it is not adequate
to resolve two adjacent cells, which is exactly why the grid is 16 × 10 and not
32 × 20.

#### 6.4.3 Seeding, freezing, refitting

1. Ship `sim/ai/tables/xt_seed.json` — a hand-entered real-football xT surface at
   the same resolution. Used until the first refit, and kept forever as the
   fallback when `--xt seed` is passed.

   **Amended once the first fit existed.** The seed is what item 6 is *built*
   against, and the item-5 refit is a measurement rather than an input. The
   fitted grid values the goal mouth at 0.190 against the seed's 0.252 and values
   wide attacking-mid cells *higher* than the seed, because this simulation
   converts the box badly (gap 2). Scoring against it would push the agent toward
   wide progression at exactly the moment item 6 exists to create shots — the
   deficit would be self-reinforcing rather than self-correcting. Using a fixed
   external prior is also the strongest possible form of INVARIANT 9: nothing
   moves while item 6 is tuned. The first genuine convergence test therefore
   happens at the item-6 boundary, between two *fitted* grids, which is what
   step 4's "max change < 5%" was always about.
2. Freeze for the duration of an item's work. `sim/ai/value.gd` loads one file,
   named in the config (`ai.xt_table`), recorded in the run manifest next to
   `config_hash`. A run whose manifest does not name its grid is not a reference.
3. Refit once at each item boundary, from that item's own `reference` batch.
4. `tools/fit_xt.gd --compare a.json b.json` reports max and mean absolute cell
   change. Stop when max change < 5%.

CI checks the grid's shape, that its cells are probabilities, and the
attack-normalised frame (a grid read in the wrong direction returns plausible
numbers while the agent attacks its own goal). Staleness is checked against the
**pinning** the grid was fitted at, not the config hash: freezing the grid for
the duration of an item's work means a grid fitted from an older config is the
normal state between boundaries, and a check that fires for a whole item is a
check that gets ignored. A grid fitted from matches played by a different set of
real mechanics is the case that means "the boundary has moved".

The manifest entry is the part that is easy to skip and expensive to skip: two
runs with different grids are not comparable, and nothing else in the system
would notice.

### 6.5 Commitment, timing and looking up

#### 6.5.1 Windows

Starting values, all in ticks at 60 Hz, all in `ai.commit.*` config keys so a
sweep is a config sweep:

| Decision | Window | Abort when |
|---|---|---|
| `PASS` | 36 (0.60 s) | lane blocked, or score < 55% of the score at commit |
| `SHOOT` | 24 (0.40 s) | a defender enters the strike cone within 1.5 m |
| `DRIBBLE` | 30 (0.50 s) | pressure rises above 0.75 |
| `CLEAR` | 18 (0.30 s) | never (a clearance that dithers is a turnover) |
| `HOLD` | 12 (0.20 s) | any option beats it by 20% |
| off-ball run | 72 (1.20 s) | the claimed channel is taken, or the ball leaves the third |
| marking assignment | 60 (1.00 s) | recomputed wholesale on the assignment tick |
| pursuit (existing) | 45 (0.75 s) | unchanged from today's `pursue_until` |

The dithering diagnostic: `Decision.runner_up` is logged whenever a decision is
replaced before its window expires. If the mean gap between winner and runner-up
at abort time is under ~5%, the windows are too short and the sweep target is
that number, not a visual impression.

#### 6.5.2 Execution over ticks, and passes that never happen

Committing to a pass sets `kick_intent` and moves the player onto the ball;
item 3 strikes it when a stride window opens. If the window never opens before
`commit_until`, the pass does not happen. Emit `INTENT_ABANDONED` with
`{kind, reason: "no_strike_window" | "aborted" | "dispossessed"}` — the event log
is the only place this is visible, and without it "shots per match fell" has no
attributable cause.

Add `INTENT_ABANDONED` to the 1.4 schema alongside `RESUME`. New metric
`intent_conversion` = executed / committed, diagnostic, no band at first — it is
a *cause* metric, and its band is whatever the tuned model settles at.

#### 6.5.3 Scan delay

A player who has just touched the ball carries a stale belief for
`ai.scan_delay_ticks` (starting value 18 = 0.30 s), scaled by
`1.4 - 0.8 * anticipation01`. During that window the belief is not refreshed and
the options are scored against the world as it was — which is where "no time to
look up under pressure" comes from without a pressure special case.

### 6.6 Off-ball attacking movement

#### 6.6.1 Candidate positions

Not a behaviour tree — a scored set, same as on-ball. Eight candidates per
player per decision tick:

| Candidate | Offset from current |
|---|---|
| hold shape | the 7.1 formation field position |
| run in behind | 12 m upfield of the last defender, in the player's channel |
| run into channel | between the last two defenders, ±1 channel |
| check to feet | 6 m toward the carrier |
| hold width | to the touchline-side edge of the player's channel |
| underlap / overlap | ahead of the carrier, inside / outside |
| support behind | 8 m behind the carrier (the safe outlet) |
| drop into space | away from the nearest marker, into the largest local gap |

#### 6.6.2 Scoring

Each candidate is scored as the value of the *team's* option set if the player
were there:

```
score = w_recv * p_receive * xt(cell) + w_pull * defender_displacement + w_shape * shape_fit
```

- `p_receive` from `Belief.pass_success` for the pass the carrier would have to
  play, so runs are only attractive if they are findable — this is what stops
  strikers running permanently offside-adjacent into unplayable positions.
- `defender_displacement` is the L2 promise made concrete: the estimated metres
  the nearest marker must move to follow, so a decoy run scores without a
  reception. Estimated from the marking assignment (6.7.2), not simulated.
- `shape_fit` is item 7's term (7.6), weight 0 until `TEAM_SHAPE` is real. Item 6
  is built and tuned with `w_shape = 0`, which is deliberate: it is the honest
  demonstration of what off-ball scoring alone does, and it is the measurement
  item 7 is judged against.

**There is no turnover term here, and that is deliberate — measured, not
assumed.** 6.4.1 defines an option's value *with* one, which reads as a
contradiction with the formula above, so it was tried: `score_option` in place of
`p_receive * xt(cell)`, 120 paired matches (`runs/item6-step4c` ->
`runs/item6-step4d`). Nothing moved outside its CI except `watchdog_firings`,
which rose. The reason is a magnitude argument that holds for any plausible
grid: for the cells an attacking runner offers, `xt_opp` is 26x below `xt` at
x = 95 m and 63x below it in the goal mouth, so at lambda ~ 1.0 the penalty is
~0.002 against a reward of 0.05-0.19 and cannot reorder candidates. Turnover cost
discriminates in the **carrier's** option set (6.3), where a square ball across
the defensive third and a through ball differ in `xt_opp` by an order of
magnitude. It does not discriminate between two runs by the same player, which
is what this formula ranks.

#### 6.6.3 Offside awareness

An option whose arrival point is beyond the last defender at the estimated strike
time scores zero rather than negative — the player simply does not choose it.
Offside is real (item 5), so agents that ignore it will feed the referee: the
`offsides_per_match` band (0–4, currently 0.68) is the check that this term is
neither missing nor over-tuned.

#### 6.6.4 Receiving is an off-ball behaviour

`Decisions._receive` moves here as the ninth candidate, with one change: it wins
by a large margin when `ctx.pending_pass` names this player, rather than being a
router branch. That makes the receiving run *scored*, so a receiver who can see
the pass will not arrive is free to abandon it — the "receiver meets the ball a
metre off-line" failure in STATUS gap 1, which is the largest single contributor
to `pass_completion` 0.741.

The specific fix that failed before (per-tick recomputation of the interception
point) is not re-attempted. The lead estimate is recomputed on the decision tick
only, and the *commitment* is what carries it between ticks (6.5.1) — the
instability came from re-deriving an estimate at 60 Hz, not from the estimate
being wrong at 10 Hz.

#### 6.6.5 Channel claims

Pitch split into 5 vertical channels × 3 thirds = 15 zones. `sim/ai/claims.gd`
holds `PackedInt32Array(15)`, rebuilt on the assignment tick (`tick % 60 == 0`),
filled by iterating players in ascending id and taking the first unclaimed zone
their best candidate falls in. A player whose zone is claimed re-scores without
its candidates in that zone.

Ascending id is not "fair" — the lowest-numbered striker wins ties forever — and
that is the correct trade: it is deterministic, it is one line, and full
multi-agent coordination is explicitly out of scope. If it reads badly, the fix
is a per-zone role affinity in the score, not a dynamic priority.

### 6.7 Off-ball defensive movement

#### 6.7.1 The three jobs

Every defending player is doing one of: pressing the carrier, marking an
opponent, or holding a cover position. Not a mode enum — the outcome of scoring
the same candidate set as 6.6 with defensive terms. But the *assignment* of who
marks whom is a separate, coordinated computation, because scoring it per player
produces two defenders on one striker.

**The defensive term, written down.** This plan asked for "defensive terms"
without defining them, which is a hole at exactly the point where the whole
defensive half of item 6 is decided. Filled in from 6.7.3's instruction that
cover positions cut the carrier's best options "informed by the same 6.4 values
the carrier is using":

```
score(candidate) = w_deny * SUM over the carrier's options o of
                       threat[o] * cover(candidate, carrier, o)
                 - travel_cost
cover(c, from, to) = max( exp(-lane(c, from->to)^2 / sigma^2),
                          exp(-dist(c, to)^2   / sigma^2) )
threat[o]          = Belief.pass_success(carrier -> o) * xt(o's cell)
```

Two properties make this the right shape rather than one of several:

- **Marking and cover-shadowing are the same computation.** Standing next to your
  man and standing in the lane to him are the two terms of `cover`; which one
  dominates depends on where you are, not on a mode you switched into. 6.7.1's
  three jobs then fall out of scoring, which is what "not a mode enum" asked for.
- **Only the designated presser values the carrier itself.** The press bonus is
  added for one player per team per 6.7.3. Without that restriction every
  defender's best candidate is the ball, which is precisely the failure 3.10
  photographed.

`threat` is computed once per decision period for the whole team, not per
candidate: per candidate it would be ~4.7M belief lookups a match against 6.10.2's
2 s budget for all of off-ball, and the pass from the carrier to a team-mate does
not depend on where a defender is considering standing.

#### 6.7.2 Marking assignment

Greedy, deterministic, every 60 ticks (1 s):

```gdscript
class_name Assignment
static func rebuild(s: WorldState, team: int) -> PackedInt32Array   # defender id -> opponent id, -1 = free
```

Build all (defender, attacker) pairs with a cost of
`Reach.time_to_point_cached(defender, attacker_position) + role_penalty`, sort by
cost then by defender id then attacker id, and take pairs greedily. 11 × 11 = 121
pairs, sorted once per second per team: negligible against 6.3's cost. A full
Hungarian solve is not worth it at this size and would need a tie-break policy of
its own.

`role_penalty` is what keeps a centre-back from being assigned to a winger
40 m away: `+2.0 s` per role mismatch step, from the 7.7 role table (0 until
item 7, and the assignment is correspondingly cruder — expected and acceptable).

`marking` and `anticipation` scale the tightness of the held position and the
reaction lag to the marked player's movement; both already declare `OFF_BALL` as
a consumer.

#### 6.7.3 Press trigger and designation

Trigger score on the carrier, evaluated by the defending team's players:

```
trigger = w_d * (1 - dist_to_carrier / press_distance)
        + w_o * facing_own_goal(carrier)
        + w_c * lanes_covered_by_teammates
```

`press_distance` is a 7.9 knob (5–25 m, item 9 owns the value; 12 m until then).
Above threshold, **one** presser is designated: lowest `Reach` time to the
carrier, ties by ascending id. Everyone else on that team takes a cover-shadow
position on the carrier's best remaining option — scored with the same 6.4 values
the carrier is using, which is the cheap way to get coordinated pressing without
a team-level planner.

`work_rate` scales press participation, `aggression` scales the trigger
threshold. **Registry edit required:** `A.WORK_RATE` and `A.AGGRESSION` gain
`Mechanics.M.PRESS` as a consumer when item 7 lands; until then `OFF_BALL`
carries the press and no edit is needed. CI checks both directions, so this is
caught rather than remembered.

#### 6.7.4 The crowding target

The 3.10 read found 8–10 players within 15 m of the ball. Add a diagnostic metric
`players_within_15m` (mean over live ticks) to the registry now, so it is
measured on the item-5 reference before item 6 changes anything. Target after
item 6: ≤ 7. After item 7: 5–6. This is the single number that says whether the
"22 players chasing the ball" failure has been fixed, and it costs one loop per
tick to compute.

**Corrected once it was measured.** The mean is *not* 8–10 — on the item-5
reference it is ~4.4, and the count reaches 8 in only ~6% of live ticks. A mean
over 54,000 ticks and an impression from stills are different statistics, so the
registry carries **both**: `players_within_15m` and `crowded_tick_share` (the
share of live ticks at 8 or more). The pair is the honest instrument; the mean
alone would have quietly contradicted 3.10 with no way to tell which reading was
wrong.

This changes what the off-ball work is aiming at. Below the 5–6 band, the
instruction is not "spread out" but "be in the right places" — the crowding is
episodic, concentrated in the moments the stills caught, and 6.6/6.7 are judged
on the peak share as much as on the mean.

### 6.8 Goalkeeper positioning

#### 6.8.1 Position

On the bisector of the angle subtended by the posts from the ball, at depth
`d = clamp(0.16 * dist_to_ball, 0.4, 5.5)` m off the line, scaled by
`gk_positioning01`. Lateral clamp to the six-yard box width plus 2 m.

#### 6.8.2 Sweeping

A `Reach` comparison, and the only interesting parameter is the margin demanded:

```
sweep if  t_gk + margin < t_attacker
margin = 0.15 + 0.35 * (1 - anticipation01)
```

A keeper at `anticipation` 30 demands a 0.4 s margin and is regularly beaten to a
through ball; at 80, 0.22 s and is occasionally caught out of goal. Both are
football, and both come from one line.

#### 6.8.3 Distribution

Scored with 6.4, over three options (fast throw ≤ 25 m, roll ≤ 15 m, long kick),
with a `directness` knob weight (7.9) added to the long option. This is where
9.4's directness bias enters at the start of a possession, which matters more
than it sounds: at 97 possessions per match the keeper starts a lot of them.

#### 6.8.4 The scenario that is already failing

`one_v_one_gk` measures 0.200 against a band of 0.30–0.38 — the keeper is too
strong one-on-one, at a pinning where `GK_POSITIONING` is *stubbed*. Real
positioning must not make it worse. This scenario is the acceptance test for
6.8, and if the real keeper positions better than the stub without the band
moving toward 0.30, the shot model is what is wrong, not the keeper (INVARIANT 8
— it is measured at its own pinning, and the pinning includes `KICK`).

### 6.9 Perception and belief

```gdscript
class_name Perception
static func believed_position(ctx: SimContext, observer_id: int, target_id: int) -> Vector3
static func believed_velocity(ctx: SimContext, observer_id: int, target_id: int) -> Vector3
```

*(Corrected from the signature this plan first carried,
`believed_position(observer, target, tick)`, which cannot be implemented: the
draw needs `Stream.BELIEF` and the once-per-tick cache needs somewhere to live,
and both must hang off the context rather than a static — two matches in one
process must not be able to disturb each other. The cache is per (observer,
target) pair on `SimContext`, and it is scratch, never snapshotted: a rewind
re-observes rather than remembering what it used to believe.)*

Error model, refreshed once per decision tick per observer, drawn from a **new**
`Stream.BELIEF`:

```
sigma = (0.35 + 0.06 * d) * fov_mult * (1.6 - 0.6 * anticipation01)
fov_mult = 1.0 inside +-100 deg of facing, 2.2 outside
sigma capped at 4.0 m
```

Velocity is believed with the same relative error, which is what produces the
mis-hit through ball to a runner who has already turned.

**Two new RNG streams** (`BELIEF`, `OFF_BALL`), `STREAM_COUNT` 15 → 17.
INVARIANT 3: belief error and option noise are different subsystems and must not
share a generator, or adding a candidate position to 6.6 reshuffles every
perception draw in the match. Appending to the enum leaves existing stream seeds
unchanged (`_mix(seed, i)` is per-index), so the item-5 reference stays
reproducible — verify that with `Divergence.compare` on the first commit that
adds them, as a check that the claim is true rather than plausible.

Cost: 22 observers × 21 targets × 10 Hz would be 3.4M draws per match. Do not do
that. Refresh only the targets a player actually scores against — the ~6 pass
candidates, the marked opponent, the carrier — which is ~8 per decision, 1.3M
draws, ~0.4 s per match. Still real money, and it is in the 6.10 table.

### 6.10 Performance — the honest arithmetic

#### 6.10.1 The budget is already gone

L2 6.10 works against 4.8 s per match (150× realtime, 1.10). The item-5 gate run
says where the tree actually is: `runs/reference-item5/manifest.json` records
5,038 s of wall clock for 500 matches on 4 workers — **~40 core-seconds per
match, ~18× realtime**, event logging included. STATUS's 31× is the unlogged
single-process profile number; both are true and neither is 150×.

So item 6's costs cannot be measured against 4.8 s, and pretending otherwise
would make every estimate below meaningless. Two honest options:

- **(a)** Treat 150× as the standing target, accept that items 1–5 already miss
  it by ~8×, and schedule an optimisation item before item 6. Cost: weeks, and
  the levers left (1.10 lever 2, packed player scratch) are worth maybe 1.5×, not
  8×.
- **(b)** Hold item 6 to a *relative* budget — it may not more than double
  per-match cost — and record the absolute miss as a known gap.

**Take (b), and record it.** The reason is that 150× was chosen so a 500-match
gate batch lands in ~10 minutes; the actual constraint is that gate batches stay
usable during tuning. At 40 core-s/match a gate run is 84 minutes on 4 cores. At
double, ~3 hours, which is an overnight or a lunch — tolerable, and item 7's
tuning happens mostly on `smoke` (120 matches, ~20 min) and scenarios anyway.
This is a plan correction upward: L1's 150× stops being a gate and becomes an
aspiration with a named owner. It goes in `plans/STATUS.md` gap 3 and in the
trade register.

#### 6.10.2 Estimated cost of item 6

| Component | Per match | Notes |
|---|---|---|
| Option scoring (6.3.3) | ~3.3 s | 158k decisions × ~21 µs |
| Belief refresh (6.9) | ~0.4 s | 1.3M draws |
| Off-ball candidates (6.6) | ~2.0 s | 8 candidates, cheaper each than an on-ball option |
| Marking assignment (6.7.2) | ~0.1 s | 121 pairs × 2 teams × 720 s |
| Value grid lookups | ~0.2 s | array index, per cell (6.4.1 scores cells, not interpolated points) |
| **Total** | **~6.0 s** | against ~40 s today → **+15%** |

The relative budget is comfortable. The absolute one is not, and the difference
between those two sentences is the whole content of 6.10.1.

#### 6.10.3 Measurement gates

Per-match ms is recorded by CI on every commit (already true). Item 6 adds a
hard gate to the batch runner: if per-match cost rises more than **50%** above
the value recorded in `runs/reference-item5/manifest.json`, the `gate` tier
refuses to run without `--allow-slow`. A three-hour batch that was supposed to
take 90 minutes should be a decision, not a surprise.

The reserve levers stay as they are (`opt.decision_lod`, `opt.option_prefilter`,
`opt.option_cap`, `opt.quantise_positions` — all present and off). Item 6 must
*wire* them: the branches have to exist in the new decision loop from the first
commit, which is the whole point of shipping them disabled (INVARIANT 10).

### 6.11 Build order, scenarios and exit criteria

#### 6.11.1 Order

L2 6.11 fixes the mechanic order (`OFF_BALL → ON_BALL_DECISION → GK_POSITIONING`).
The infrastructure comes before all three:

1. **6.2 belief pipeline** — sweep spec, `pass_grid`, `shot_grid`,
   `tools/fit_beliefs.gd`, tables, CI staleness check. Nothing below can be
   tuned without it. *Checkpoint: `Belief.pass_success(30, 0, 0, 50)` within
   0.03 of the measured `pass_30m_ground_unpressured` rate.* **Built.** The
   fitted table reads 0.679 against the scenario's 0.710 — 0.031 apart, a
   whisker outside the checkpoint, and explained: the grid pins `INTERCEPTION`
   real and the band scenario does not. Close enough to trust; the gap is
   itself a measurement rather than an error.
2. **6.4 value grid** — `xt_seed.json`, `sim/ai/value.gd`, `tools/fit_xt.gd`,
   manifest wiring. *Checkpoint: refit from `runs/reference-item5/` and compare
   to seed; expect large differences in the final third and note them.*
3. **6.9 perception + 6.1 records** — streams, `Decision`, the router shrink.
   *Checkpoint: `Divergence.compare` proves the stream additions are
   reference-neutral.*
4. **`OFF_BALL` real** (6.6, 6.7) with `w_shape = 0`. *Checkpoint: the first
   honest read on `players_within_15m`, `possessions_per_match` and
   `pass_completion` — this is where the biggest single movement should be.*
   **Built, and it was.** Shots +1.13 and goals +0.63 with `xg_per_shot`
   unmoved; `pass_completion` -0.066, `possessions_per_match` +29 and
   `crowded_tick_share` +0.048, i.e. chances bought and paid for in possession
   structure. Measured over 120 paired matches, `runs/base-hdrfix` ->
   `runs/item6-step4c`; the full read is in STATUS.
5. **`ON_BALL_DECISION` real** (6.3, 6.4, 6.5). *Checkpoint: `shots_per_match`
   and `passes_per_possession`.*
6. **`GK_POSITIONING` real** (6.8). *Checkpoint: `one_v_one_gk` moves toward its
   band rather than away.*
7. **Move `through_ball_channel` out of `scenarios/pending/`** — it pins
   `OFF_BALL` and `ON_BALL_DECISION` real, and it is the acceptance test for
   items 6.5 and 6.6 together. Band: completion 0.50–0.62.

Steps 4–6 each get a `smoke` batch (120 matches, ~20 min) and a scenario run;
only step 6 justifies a `gate`.

#### 6.11.2 New scenarios

| Scenario | Owner | Real mechanics | Band | Purpose |
|---|---|---|---|---|
| `pass_grid` | 3 | KICK, FIRST_TOUCH, INTERCEPTION | — (`fit_only`) | belief fitting |
| `shot_grid` | 3 | KICK, GK_HANDS | — (`fit_only`) | belief fitting |
| `through_ball_channel` | 6 | + OFF_BALL, ON_BALL_DECISION | completion 0.50–0.62 | from the pending set |
| `press_trap` | 6 | + OFF_BALL | turnover in 5 s 0.25–0.40 | 6.7.3 acceptance, `est.` |
| `receive_under_pressure_10m` | 6 | + OFF_BALL, FIRST_TOUCH | retained 0.70–0.80 | isolates 6.6.4 from 6.3 |

`press_trap` and `receive_under_pressure_10m` are new and their bands are
estimates — marked `est.` in the catalogue, and the first thing to replace with
event-data-derived numbers.

#### 6.11.3 Metrics added

`players_within_15m` (diagnostic, target ≤ 7 after item 6), `crowded_tick_share`
(diagnostic, band `est.`, added alongside it for the reason in 6.7.4),
`intent_conversion` (diagnostic, no band initially), `possession_to_shot_rate`
(= 7.10's `r`, diagnostic until item 7 gives it a band).

The first three of those are in and measured on the item-5 reference.
`intent_conversion` cannot be: it is the gap between `Decision.kind == PASS` and
a `PASS` event, and no decisions are recorded until `ON_BALL_DECISION` is real.
It arrives with step 5.

#### 6.11.4 Exit criteria

1. `OFF_BALL`, `ON_BALL_DECISION`, `GK_POSITIONING` all have real
   implementations, `has_real: true`, and all three stubs still pass CI's
   all-stub match.
2. `watchdog_firings` = 0 over a `gate` batch. Not "low" — 5.10 says zero, and
   the remaining firings were explicitly attributed to missing off-ball work.
3. `possessions_per_match` under 70 and `passes_per_possession` above 2.9,
   moving toward the 7.10 bands without being tuned into them — item 7 owns the
   last stretch, and hitting the band here by tuning item 6 would be tuning the
   wrong layer.
4. `pass_completion` ≥ 0.80 in a full match, and `pass_30m_ground_unpressured`
   back inside 0.85–0.92 at its own pinning.
5. `shots_per_match` ≥ 10 with `xg_per_shot` still inside 0.08–0.14 — shots that
   arrive by lowering the shot threshold are not the deliverable.
6. Belief tables regenerate from a clean checkout in under 20 minutes, and CI
   warns when they are stale.
7. Per-match cost within 50% of the item-5 reference.
8. A full match watched end to end (3.10's instrument): players move without the
   ball, the crowd around the ball is gone, and the free-ball read is repeated
   as 3.10 asks.

### Open questions raised at this level (item 6)

- Does `defender_displacement` (6.6.2) need the marking assignment to be
  *stable* across ticks to be meaningful? If assignments churn every second the
  decoy term is noise, and the fix is a hysteresis on assignment rather than a
  longer window.
- Is one presser enough at 12 m trigger distance, or does a second "cover
  presser" fall out naturally from cover-shadow scoring? Watch before adding.
- `shot_value` is fitted with `GK_POSITIONING` stubbed (it must be — INVARIANT 9
  caps belief sources at layer 4, and the keeper is layer 6). So the table is
  systematically optimistic once real positioning lands. Refit at the item
  boundary and measure the size of the shift; if it is large, the layer cap needs
  a documented exception rather than a quiet workaround.

---

## 7. Team shape & phases of play

Files: `sim/mechanics/{team_shape,press,phase}/`,
`sim/tactics/{formation.gd,roles.gd,knobs.gd,identity.gd}`

Item 7 adds no new behaviour. It adds a *term* to scoring item 6 already does
(7.6), a classifier that switches which parameters that term uses (7.3), and the
knob registry item 9 writes to (7.9). If item 7 needs new behaviour code,
something in item 6 was built too narrowly.

### 7.1 Formation as a soft positional field

#### 7.1.1 The field

```gdscript
class_name Formation
static func home_position(role_idx: int, team: int, ball: Vector3, phase: int, k: TeamKnobs) -> Vector3
static func zone_radius(role_idx: int, phase: int) -> float
```

Replaces the current `Formation.SLOTS` lookup (`sim/match/formation.gd`), which
stays as the *base* the field deforms:

```
base   = SLOTS[role]                                    # the 4-4-2 anchor, unchanged
x      = own_goal_x + line_height + base_depth[role] * compactness / 30.0
z      = HALF_WIDTH + (base.z - HALF_WIDTH) * width / 46.0
shift  = ball_shift(ball, role, k)
home   = clamp_to_pitch(Vector3(x, 0, z) + shift)
```

`ball_shift` is the whole trick and it is two numbers: lateral
`0.55 * (ball.z - HALF_WIDTH) * lateral_gain[role]` and longitudinal
`0.30 * (ball.x - HALF_LENGTH) * long_gain[role]`. A back four shuffles across as
the ball moves wide because the whole line's home positions shift, not because
anything shuffles. `lateral_gain` runs 0.85 for defenders down to 0.35 for
forwards — defenders stay compact as a unit, forwards hold width.

The `kickoff_position` helper stays as it is; it is choreography, not shape.

#### 7.1.2 Zone radius

`zone_radius(role, phase)` is not a leash. It is the distance at which
`w_shape` (7.6) reaches its maximum for that role — 8 m for a holding
midfielder, 22 m for a full-back in the final third. Expressing discipline as a
radius rather than a clamp is what keeps the "robotic players returning to slots"
failure out: a player 30 m from home is *paying* for it in score, not being
teleported back.

### 7.2 Team scalars

```gdscript
class_name TeamKnobs
extends RefCounted

var line_height: PackedFloat32Array      # per phase, 25..60 m
var compactness: PackedFloat32Array      # per phase, 25..45 m
var width: PackedFloat32Array            # per phase, 35..60 m
var directness: float                    # 0..1
var progression_threshold: float         # 0..1
var press_trigger_distance: float        # 5..25 m
var transition_window_ticks: int         # 180..480 (3..8 s)
var role_discipline: PackedFloat32Array  # per role, 0..1
var restart_urgency: float               # 0.2..1.0
```

Held per team in `WorldState`, read-only during a tick. Two `TeamKnobs`, both
built from the same code path — INVARIANT-adjacent, and the 7.8 reason: if home
advantage appears in a symmetric fixture, it is a bug, and that diagnosis only
works because there is no second code path to blame.

### 7.3 Phase detection

```gdscript
enum Phase { BUILD_UP, PROGRESSION, FINAL_THIRD, ATTACK_TRANSITION, DEFEND_TRANSITION, SET_PIECE }

class_name PhaseDetector
static func classify(s: WorldState, team: int, k: TeamKnobs) -> int
```

Deterministic, from possession (`Possession.team_in_possession`, already exists),
ball x in attack-normalised coordinates, and ticks since the last possession
change:

| Condition (evaluated in order) | Phase |
|---|---|
| `play_state != LIVE` | `SET_PIECE` |
| possession changed within `transition_window_ticks` and we won it | `ATTACK_TRANSITION` |
| possession changed within `transition_window_ticks` and we lost it | `DEFEND_TRANSITION` |
| in possession, ball in own third | `BUILD_UP` |
| in possession, ball in final third | `FINAL_THIRD` |
| in possession, otherwise | `PROGRESSION` |
| not in possession | mirror of the opponent's phase |

Hysteresis on the thirds: 4 m of overlap, so a ball on the boundary does not
flicker the whole team's shape at 10 Hz. The transition window is a knob
(180–480 ticks, starting value 300 = 5 s) and 7.10 says why it is one of the most
consequential numbers in the tuning surface.

`PHASE` is a mechanic in the registry (layer 7, requires `OFF_BALL`) with a stub
that returns `PROGRESSION` always — which is exactly the current behaviour, so
the stub is honest.

### 7.4 Phase-specific targets

One table, no code:

| Phase | line_height | compactness | width | Notes |
|---|---|---|---|---|
| `BUILD_UP` | 32 | 40 | 55 | wide and deep |
| `PROGRESSION` | 40 | 34 | 46 | narrows |
| `FINAL_THIRD` | 52 | 30 | 50 | line up, runners committed |
| `ATTACK_TRANSITION` | 46 | 38 | 52 | stretch immediately |
| `DEFEND_TRANSITION` | 30 | 26 | 38 | collapse hard, drop |
| `SET_PIECE` | — | — | — | item 8 owns the arrangement |

Starting values, all inside the 7.9 ranges, all owned by item 9 from the moment
`STAMINA`/`MOMENTUM` land. Transitions between phase targets are rate-limited
(max 8 m/s of home-position movement) so a phase flip is a shift, not a
teleport — the visual difference is large and the cost is one clamp.

### 7.5 Press coordination

The mechanism is 6.7.3; item 7 supplies the coordination and the knob.

- `press_trigger_distance` from `TeamKnobs`, per phase multiplier
  (`DEFEND_TRANSITION` × 1.4 — counter-press hard, `BUILD_UP` × 0.7).
- One presser, designated as in 6.7.3.
- The nearest two team-mates take cover-shadow positions on the carrier's two
  best options; the rest hold shape. That cap is deliberate: it is the
  difference between a press and the crowding the 3.10 read found.

*Band: `ppda` in a range consistent with the declared press intensity.* Add
`ppda` (opponent passes per defensive action in the opponent's two-thirds) to the
metrics registry as a `preserved` metric, band 8–16 for a high press and 16–28
for a low block — which means the band is a function of the identity preset, the
first metric in the registry whose band depends on configuration. That is worth
saying out loud, because the registry has no such concept today and 7.8 requires
it.

### 7.6 Reconciling shape with opportunity

The L1 open question ("the shape-versus-opportunity weighting curve"), answered
concretely so it can be swept:

```
d        = distance from player to ball
w_shape  = role_discipline[role] * smoothstep(D_near, D_far, d) * phase_mult[phase]
D_near   = 10 m      # inside this, opportunity is everything
D_far    = 32 m      # beyond this, shape is everything
```

`phase_mult`: `BUILD_UP` 1.0, `PROGRESSION` 0.85, `FINAL_THIRD` 0.60,
`ATTACK_TRANSITION` 0.50, `DEFEND_TRANSITION` 1.15.

Then 6.6.2's off-ball score becomes
`(1 - w_shape) * opportunity_terms + w_shape * shape_fit`, where `shape_fit` is
`1 - clamp(dist_to_home / zone_radius, 0, 1)`.

Why smoothstep and not linear: the failure mode at the near end is a player who
starts drifting home while still relevant to the ball, and smoothstep's flat
foot at `D_near` is exactly the "ignore shape entirely when close" behaviour that
prevents it. Why 10 and 32: 10 m is roughly the radius inside which a player can
affect the next contact, and 32 m is a third of the pitch — beyond that a player
who abandons shape is not helping.

**Calibration protocol.** Sweep `D_far` over {24, 28, 32, 36, 40} and
`role_discipline` over {0.4, 0.6, 0.8} at 120 matches each, and read three
numbers: `players_within_15m` (target 5–6), `passes_per_possession` (target
toward 3.7), and `possessions_per_match` (target toward 45). Not a visual
judgement — the visual check (a watched match) is the *veto*, applied after the
numbers pick two or three candidates.

### 7.7 Roles

A role is a weight bundle over item 6's scoring terms plus a formation offset.
No role has behaviour code.

```gdscript
class_name Roles
enum R { GK, CB, FB, DM, CM, AM, W, ST }

const WEIGHTS := {
  # role: { w_recv, w_pull, discipline, lateral_gain, long_gain, press_share, mark_priority }
}
```

The 4-4-2 in `Formation.SLOTS` maps to `[GK, FB, CB, CB, FB, W, CM, CM, W, ST, ST]`.
Specialist variants (inverted full-back, target man) are the same eight roles with
different weights, and are deferred until the base set reads correctly — a rule
worth keeping because the temptation to add a role instead of fixing a weight is
strong and the cost is permanent.

### 7.8 Team identity presets

```json
{ "id": "high_press_direct", "knobs": { "line_height": [...], "press_trigger_distance": 18.0, "directness": 0.72 } }
```

Three ship: `high_press_direct`, `low_block_counter`, `possession_patient`, in
`configs/identities/`. A match config names one per team. Both teams run
identical code; **all asymmetry is parameters** (L2 7.8), and the check is a CI
test: run a symmetric fixture (identical presets, mirrored formation) at 40
matches and assert home and away metrics agree within CI. That test failing is
the 4.8 home-advantage bug, and it is cheap enough to run on every commit that
touches `sim/tactics/`.

### 7.9 Knob registry — the contract with item 9

```gdscript
class_name Knobs
const REGISTRY := {
  "line_height":            { "range": [25.0, 60.0], "per_phase": true,  "owner": "9.5" },
  "compactness":            { "range": [25.0, 45.0], "per_phase": true,  "owner": "9.5" },
  "width":                  { "range": [35.0, 60.0], "per_phase": true,  "owner": "9.5" },
  "directness":             { "range": [0.0, 1.0],   "per_phase": false, "owner": "9.4" },
  "progression_threshold":  { "range": [0.0, 1.0],   "per_phase": false, "owner": "9.4" },
  "press_trigger_distance": { "range": [5.0, 25.0],  "per_phase": false, "owner": "9.4" },
  "transition_window":      { "range": [3.0, 8.0],   "per_phase": false, "owner": "9.4" },
  "role_discipline":        { "range": [0.0, 1.0],   "per_role": true,   "owner": "7"   },
  "restart_urgency":        { "range": [0.2, 1.0],   "per_phase": false, "owner": "9.3" },
}
```

Made executable, like the mechanic DAG: `TeamKnobs.validate()` rejects an
out-of-range value at load, and CI asserts that every key item 9's configs write
exists in `REGISTRY`. L2 7.9's rule — "anything item 9 needs that isn't here is a
gap in item 7, not a reason for item 9 to reach inside item 6" — only holds if
reaching inside is *detectable*, so the CI check is the rule.

### 7.10 Calibration and exit criteria

#### 7.10.1 The bands this item establishes

From 7.10's derivation, and these are the first *valid* bands for possession
shape (2.9 marked the stub reference invalid, and 6.11 is where they become
meaningful):

| Metric | Band | Currently (item-5 gate) |
|---|---|---|
| `possessions_per_match` | 38–54 (target ~45) | 97.1 |
| `possession_seconds` | 12–15 | 9.33 |
| `possession_to_shot_rate` (`r`) | 0.26–0.33 | 0.091 |
| `passes_per_possession` | 3.0–4.4 (target ~3.7) | 2.36 |
| `passes_per_match` | 140–190 (target ~165) | 227.3 |
| `field_tilt` (stronger side) | 0.52–0.58 | not measured |
| `players_within_15m` | 5–6 | not measured |
| `ppda` | identity-dependent (7.5) | not measured |

`field_tilt` and `ppda` are new registry entries; `possession_to_shot_rate` and
`players_within_15m` arrive with item 6 (6.11.3).

The arithmetic that ties them together, worth restating because it constrains
what can be tuned independently: `passes_per_possession ≈ 12.7 × r` at the
current budget. Chain length and shot rate are **not** independent knobs. If a
sweep raises chains without raising `r`, either possessions fell or the budget
moved, and one of the two is a bug.

#### 7.10.2 Order

1. `PHASE` real (7.3) with shape still stubbed — phase is observable in the log
   and costs nothing to validate on its own. *Checkpoint: phase distribution over
   a match is plausible (transitions ~15–25% of live ticks) and does not flicker
   (no more than ~2 changes per possession).*
2. `TEAM_SHAPE` real (7.1, 7.2, 7.4, 7.6) with `w_shape` wired into 6.6.2.
   *Checkpoint: the 7.6 sweep, then a watched match.*
3. `PRESS` real (7.5). *Checkpoint: `ppda` responds to `press_trigger_distance` in
   the expected direction — if it does not, the trigger is not doing what it
   claims.*
4. Roles and identities (7.7, 7.8), then the symmetry CI test.
5. `gate` batch, freeze `runs/reference-item7/`, refit the xT grid (6.4.3 step 3)
   and check convergence against the item-6 grid.

#### 7.10.3 Exit criteria

1. `TEAM_SHAPE`, `PRESS`, `PHASE` real, stubs intact, all-stub match still green.
2. Every possession-structure metric in 7.10.1 inside its band on a `gate` batch,
   or named in STATUS with a reason.
3. The symmetric-fixture test passes (no home advantage from code).
4. `players_within_15m` in 5–6 — the 3.10 crowding read, closed.
5. `shots_per_match` inside 10–16 **at a conversion dial below 3.0**. This is the
   wind-back the trade register asks for: every 1.0× of chance density items 6
   and 7 deliver comes straight off the dial, and item 7 is where that is
   collected.
6. A watched match reads as end-to-end rather than as sped-up football, and the
   free-ball read from 3.10 is repeated a third time with real off-ball movement,
   as that section asks.

### Open questions raised at this level (item 7)

- `ppda`'s band depends on the identity preset (7.5). Does the metrics registry
  grow a notion of conditional bands, or does `ppda` stay diagnostic and the
  identity presets get their own assertion file? Prefer the second until a second
  such metric appears.
- Does `DEFEND_TRANSITION` need its own press knob, or is the 1.4 multiplier
  enough? Counter-pressing is where 9.4's chance density is won, so this may
  deserve promotion to a real knob rather than a constant.
- Item 9 owns knob *values* but is planned before items 6–7 are built (L1). Its
  values were derived against a match that had no shape at all. Expect the 9.1
  budget to need re-deriving once 7.10.1's numbers are real, and treat the
  current values as starting points rather than as a contract.
