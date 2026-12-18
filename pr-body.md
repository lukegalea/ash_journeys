## Why

`Journeys figures` fails on keystone PR #768 with a recurring sub-perceptual flake:
`read_the_clauses.clauses` (en and fr) differs by **81 px, channel delta ≤ 3, in the
same 31×72 box at (509,607)** on fresh CI runs — the antialiased caps of the Termination
card's amber "p. 2" pill chips. Two runs of the same commit render that chip differently,
so approving cannot settle the gate.

## What the pixels say

Comparing three CI runs' artifacts (same pinned browser, `chromium_headless_shell-1254` /
Chrome 158.0.8127.18, same framing):

- The diff is perfectly bistable: every pair of figures is either **identical** or differs
  by **exactly the same 81 pixels**, max Δ=3 (histogram 142×Δ1, 18×Δ2, 2×Δ3). Four raster
  states exist in total (en {X,W}, fr {Y,Z}); en and fr flip independently, per journey, per session.
- **Geometry is identical between states**: the arcs' equator rows (where the edge is
  vertical, most sensitive to any x shift) show zero change — a 1/64 px shift or radius
  change would move them by ~2.3/255. Per-row coverage totals differ by ≤ 3/255 of
  quantization, and the per-pixel deltas are **channel-inconsistent** (the same coverage
  rounds differently per channel) — the coverage *arithmetic* differs by ~1 ulp, not the path.
- **Nothing else changes**: hinted glyph pixels (integer-snapped on Linux), straight border
  segments, text, and every other figure of the same page (`page.png`, `overview.png` —
  byte-stable across all runs) are untouched.
- Ruled out, with the harness's own guarantees: transitions/animations (`freeze_css` +
  Playwright `animations: disabled`; Settle waits 3 stable frames), font-load races
  (`document.fonts` awaited; no glyph pixel differs), scroll phase (a probe shooting the
  section again after a 1/64 px `scrollTo` — one LayoutUnit — changes **zero** pixels), caret,
  focus, lazy images.
- Reproduction: with the **CI's own binary** on a dev box, 7 fresh walks (2- and 15-journey
  sets, 4-CPU `taskset`) all render state X deterministically; on GitHub runners the same
  binary flips ~half the figure slots between sessions — the trigger is runner-side,
  inside the browser's rasterizer, past everything the capture can freeze.

The comparator already has the right shape — `within?` requires **both** a pixel budget and
a channel budget — but the default calibrates them backwards: `channel_delta: 64` admits a
real 25% recolour of up to 32 pixels, while `pixels: 32` fails the measured 81-px Δ≤3 wobble
the moduledoc itself names ("the corner anti-aliasing wobble a long-lived page can show").

## What changes

The default an empty lock starts with is recalibrated so each bound does its own job:

- **`channel_delta: 4`** — the anti-regression bound. Any real change (a one-pixel layout
  shift, swapped text, a colour that moved) throws an antialiased pixel far past 4/255 at
  *some* pixel count; per-channel drift ≤ 4/255 is below perception everywhere.
- **`pixels: 192`** — the room the benign jitter needs (81 px measured; ~4 caps' worth).

Locks that record their own tolerance keep it; nothing reads differently for them. Tests pin
the adversarial contract against the default: the measured jitter class is within, while a
one-pixel layout shift (full-contrast edge deltas at any pixel count), a chip colour change
(Δ5 on its whole area), a 193rd pixel and a Δ5 pixel all fail.

Hosts with chip-heavy pages can raise `pixels` (or tighten `delta`) in their committed lock —
it stays the per-project config, and `approve` preserves what the lock records.

## Verification

- Package suite: 724 passed (1 property, 723 tests), `mix format --check-formatted`,
  `mix spark.formatter --check`.
- Fixtures that modeled the old default ("wobble" Δ35, "33rd pixel") were re-sized to the
  real phenomenon (Δ≤3) or the new budget (200 px @ Δ1).
