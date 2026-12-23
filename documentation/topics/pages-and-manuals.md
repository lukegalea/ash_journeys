# Pages and manuals

[Back to the README](../../README.md)

## Documentation pages and translation

Journeys' titles and narration are gettext msgids in a `journeys` domain, and the
labels `ui/1` interpolates come from the host backend's `a2ui_metadata` and
`ash_a2ui` domains (pass `gettext: MyAppWeb.Gettext` to `use AshJourneys.Journeys`).
When the host's catalogs are named differently from the journey's locales (French
filed as `fr_CA` for a journey declared in `:fr`), say which Gettext locale serves
each one with `gettext_locales: [fr: "fr_CA"]`; runs, the lock and pages keep the
journey's locale.

| Task | What it does |
|---|---|
| `mix ash_journeys.gettext.extract` | Writes every msgid the journeys and manuals say to `priv/gettext/journeys.pot`. With `--check-up-to-date` it writes nothing and fails when the file differs from what extraction would write. With `--check-translated` it writes nothing and fails when a locale a journey or manual declares (other than Gettext's default locale, the one the msgids are written in) has no translation for a msgid it says. |
| `mix ash_journeys.export` | Writes `docs/journeys/<locale>/<journey>.md` for each journey in each locale it declares, with its figures as `docs/journeys/figures/<digest>.png`. `--out`, and `--figures` with `--figures-ref`, say where. |

`export` reads only `priv/journeys/`: the lock and the approved runs, never a run in
progress. It refuses the whole export, writing nothing, when a journey is
unapproved, stale, altered since approval, or drifted: a label or translation
resolves differently than the approved run recorded, or no longer resolves. A
renamed button or a changed translation therefore needs a new run, approved,
before any page says it. Pages name each figure by the digest the lock records. A capture paints
masked regions magenta (`AshJourneys.Export.capture_mask_color/0`); published
figures show them in a neutral grey, and a figure with no masked pixel is the
approved file byte for byte.

## Manuals

A manual holds proven journeys in a chosen order under one title, as a book for
one audience. It is a projection like the pages: it says only what approved runs
prove.

```elixir
defmodule MyApp.Manuals do
  use AshJourneys.Manual

  manual :administrators do
    title "Administering people and teams"
    journeys [:revoke_a_leavers_access, :create_and_rename_a_team]
    locales [:en, :fr]
    persona :admin, "Administrator"
    persona :leaver, "The person leaving"
  end
end
```

```elixir
config :ash_journeys,
  journeys: [MyApp.Journeys.Offboarding, MyApp.Journeys.Teams],
  manuals: [MyApp.Manuals]
```

A journey names a persona (`persona :leaver, :member`) but never says how a
reader calls it, so the manual labels each persona its journeys name. When the
module compiles, the verifier checks that every journey it holds is declared by a
module in `config :ash_journeys, journeys: [...]`, that each declares every
locale the manual is made in, that every persona has exactly one label and every
label names a persona, and that the journeys share one Gettext backend.

The title, the persona labels and the manual's fixed strings
(`AshJourneys.Manual.strings/0`: the step table's column headers, a word for each
kind of note, and the proof line) are msgids in the `journeys` domain;
`mix ash_journeys.gettext.extract` collects them with the journeys' own.

`AshJourneys.Manual.content(root, declared, manual, locale)` is a manual in one
locale as plain data: its title and strings, then each journey as
`AshJourneys.Index.guide/5` gives it, with each step's persona label, a proof
line, and each figure's published bytes and raster hash
(`AshJourneys.Export.published_figure/4`, the bytes the pages publish). A
journey's text is what its approved run recorded. When any journey it holds is
unapproved, unrecorded, stale, altered or drifted in that locale, or a manual
string has no translation there, it refuses the whole manual with every reason.
There is no partial manual.

A manual has its own content hash (`hash/1`) over its declaration and the fixed
strings. The journeys keep theirs: declaring a manual changes no journey's hash
and no lock entry.

### The PDF

`mix ash_journeys.manual` renders each configured manual in each of its locales
as `priv/journeys/manuals/<manual>/<locale>.pdf`, with
[ash_paper](https://github.com/lukegalea/ash_paper). ash_paper is an optional
dependency: add it beside ash_journeys, at the ref this package's `mix.exs` pins,
and name the theme the manuals render with, a call that returns an
`AshPaper.Theme`:

```elixir
{:ash_paper, github: "lukegalea/ash_paper", ref: "<the ref ash_journeys pins>"}
```

Mix holds a project to that ref even though the dependency is optional: a project
that declares ash_paper at any other ref, or without one, gets "Dependencies have
diverged" from `mix deps.get`, including a project that has ash_journeys only in
`:test`. So a bump of ash_journeys that moves its ash_paper ref moves the
project's ref with it. A project that must keep another ash_paper declares it with
`override: true` instead. The rendering modules compile only with an ash_paper
that has figures (`AshPaper.Raster`); with an older one they are skipped, the rest
of ash_journeys compiles, and the task says it needs a newer ash_paper.

```elixir
config :ash_journeys, manual_theme: {MyApp.Paper, :theme, ["plain"]}
```

The modules that render (`AshJourneys.Manual.Paper` and its `Schema` and
`Layout`) compile only when ash_paper is present; without it the core compiles
the same (CI runs `mix compile --no-optional-deps --warnings-as-errors`), and the
task says it needs ash_paper and exits non-zero.

The PDF has the manual's title, a contents list (each journey's title and page,
also as PDF bookmarks), and a section per journey: its title, its goal, a table of
its steps (number, who, what to do, with each `ui/1` label in bold and the notes
after the narration) with each step's figures in a full-width row under it, and the
line naming the run that proves it. A figure is the approved figure as the site
publishes it (`AshJourneys.Export.published_figure/4`: masked regions painted
neutral), at the text width, never re-cropped or resized, with the step's first
`say` as its alt text. Before anything is written, each PDF must pass two checks:

1. ash_paper reads it back against the payload it rendered, and every block must
   pass, never `:failed` or `:unmeasured`. The steps must print in order, each cell
   whole: a word no line can break that runs past its column or off the page fails.
   Each figure is checked by its pixels: it is printed once, exactly one image is
   printed between its marks, and its decoded pixels hash to the published
   figure's (`AshPaper.Raster.hash/1`); an image that is no figure's fails;
2. each step cell, heading and goal, as the read-back reads it, must equal what the
   declaration resolves to now (`AshJourneys.L10n.texts/3`, the persona label and
   the notes' words, translated afresh), and each step's figures, and no others,
   must follow its row in the order the step declares them, computed without the
   payload. A step printed in the wrong row, under the wrong persona or with other
   words, or a figure under the wrong step, fails, naming the manual, locale,
   journey and step.

A figure is decoded twice, at render and at read-back, and never past
`max_figure_pixels` (`AshJourneys.Manual.Paper.limits/0`): 4,000,000 pixels, about
four times the largest approved figure so far (a 1280×800 viewport, 1,024,000
pixels). A larger figure refuses the manual, naming the journey, step and figure.
ash_paper prints 8-bit RGB or RGBA PNGs that are not interlaced, which is what a
browser writes for a screenshot.

When any manual or locale fails either check, or a journey it holds is not proven,
nothing is written.

A manual is derived, never approved: the journeys' approvals are the only human
sign-off. The task writes `priv/journeys/manuals.lock.json` (`AshJourneys.Manual.Lock`),
which records, per manual and locale, the PDF's SHA-256, its document id and page
count, the manual's hash, the layout, schema and theme hashes, ash_paper's pins
(Typst, the fonts and the kernel files), and each journey's declaration hash,
approved `manifest_sha256` and the SHA-256 of each figure's published bytes.
`mix ash_journeys.manual --check` makes every manual again and fails, naming each
difference, when a PDF's bytes or any lock field is not what it makes now: after a
journey is approved again, or the manual, the theme, the layout, the schema or
ash_paper's pins change, when a figure's published bytes are not the ones the lock
records (naming the journey, step and figure), or when a PDF or the lock was
edited by hand. An approved figure file changed on disk is refused before anything
renders, as the journey being altered (`AshJourneys.Lock.verify/6`). After `mix ash_journeys.approve`, the task lists the
manuals the approval made stale; it does not render them.

The layout and schema are ash_paper's to lock as well: add them to the host's
lists, so a change to either shows as drift in `priv/paper.lock.json`:

```elixir
config :ash_paper,
  schemas: [AshJourneys.Manual.Paper.Schema],
  layouts: [AshJourneys.Manual.Paper.Layout]
```
