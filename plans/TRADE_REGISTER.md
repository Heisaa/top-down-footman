# Trade register

L2 9.10 asks that every departure from realism made for entertainment be logged
with its magnitude. This is that log. Each entry says what was traded, how much
of it, what it cost, and what would let it be wound back.

---

## 1. Conversion inflation — to hit the 3.2–3.8 goal target

**Date:** at the completion of items 1–5.
**Dial:** `compression.conversion_inflation` (`SimConfig`), set to **3.0** in
`configs/baseline.json`. Default is `1.0` everywhere else, including every
scenario.

### Why

L1 asks for 3.2–3.8 goals and 10–16 shots per match with realistic per-shot
rates. Those cannot both hold: ten to sixteen shots at a real conversion of
0.09–0.12 is 1.0–1.9 goals. L2 9.1 intended to pay for the compression with dead
time, space and directness — but all three of those levers live in items 6, 7 and
9, none of which are built. The decision taken was that **the goal total wins
now**, so the shortfall is paid by conversion, explicitly, rather than by leaving
matches at one goal until item 9 lands.

### How much

Measured on paired 8-match smoke batches, same seed base, `configs/baseline.json`
pinning:

| Metric | Dial 1.0 (honest model) | Dial 3.0 (shipped) | Band |
|---|---|---|---|
| goals per match | 0.88 | **3.63** | 3.2–3.8 (**not met** — see below) |
| shots per match | 8.4 | 10.1 | 10–16 |
| conversion | 0.125 | **0.357** | real football ≈ 0.10 |
| shots on target | 0.435 | 0.633 | real ≈ 0.35 |
| save % | 0.70 | **0.44** | real ≈ 0.70 |
| xG per shot | 0.111 | 0.092 | unchanged, as expected: the xG surface is a property of shot positions, not of finishing |

**Superseded at n=500.** Those dial-3.0 figures are eight-match readings and the
goal one did not survive. `runs/reference-item5/` (500 matches, same config)
measures **2.592 ±0.138 goals** from **8.838 ±0.309 shots**, conversion 0.308,
save % 0.513. The target is *not* met: the traded quantity bought 1.7 goals, not
2.75, and the entry below about saturation is the reason it cannot simply be
turned up.

So the traded quantity is **≈2.9× on conversion**, split evenly between the two
sides of the duel: shot direction error is multiplied by `1/sqrt(3.0)` = 0.58,
and goalkeeper dive coverage, set position and off-line distance by the same
0.58. Neither side carries the whole distortion.

### The dial saturates — do not reach for more of it

A third batch at **5.5** was run as a sensitivity check, and it is worse, not
better: conversion 0.368 (barely above 3.0's 0.357) but shots 7.6 and goals 2.5.
A 120-match batch at **4.5** (`runs/cal-45/`, config hash `16f9a8c3`) puts a
sharper number on it: 3.167 goals against 3.0's 2.592, from **8.775 shots against
8.838** — a 50% larger dial delivers not one extra chance, only a higher price
per chance, and it still falls short of the 3.2 floor.
Conversion is bounded above by the on-target rate and by what rebounds do after a
save, so past ~3× the dial stops buying goals and starts costing shot volume.
That is the practical ceiling of this lever, and it is the reason the plan was
right to call conversion a poor *primary* dial even though it is being used as
one here: it can cover a 3× shortfall and no more. Anything beyond that has to
come from chance density — items 6, 7 and 9.

### What it costs

- Item 3's shooting bands no longer describe a full match. `shot_6m_close_range`
  (0.40–0.48) and `shot_12m_unmarked` (0.22–0.32) are still measured, still
  anchored to the StatsBomb distance table, and still pass — but only in the
  scenario harness, where the dial is 1.0. In a match, the same shots convert at
  roughly 2.9× those rates.
- `conversion`, `save_pct` and `shots_on_target_pct` moved from **preserved** to
  **targeted** in the metrics registry (L2 9.2). This is the honest bookkeeping
  move: a number a compression dial is allowed to move cannot also be a number
  whose movement is a bug.
- Goalkeepers are visibly weaker than real ones. A keeper saving 44% of shots on
  target is a poor keeper by any real standard; that is what 3.6 goals a match
  costs at 10 shots.

### What would wind it back

Every 1.0× of chance density delivered by items 6, 7 and 9 through shape and
directness is 1.0× that can come off this dial:

- 9.3 dead-time compression: ~1.4× available
- 9.5 space and line height: ~1.6× available
- 9.4 directness: ~1.25× available

If those land as planned, the dial drops from 3.0 toward 1.0 and item 3's
conversion bands become true of full matches again. The number to watch is
`shots_per_match`: the dial is a substitute for shot volume, and every extra shot
per match buys about 0.35 goals at the honest conversion rate.

### How to check the honest model at any time

```bash
./run.sh --script tools/scenario_harness.gd -- --layer 3   # dial is 1.0 here
./run.sh --script tools/batch_runner.gd -- --tier smoke --config configs/baseline.json \
    --set "compression.conversion_inflation=1.0" --out runs/honest
```
