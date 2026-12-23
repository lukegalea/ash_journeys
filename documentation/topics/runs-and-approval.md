# Runs, approval and the lock

[Back to the README](../../README.md)

## The rule

**A projection may show only what a passing run of the same journey version
recorded.** A run writes candidate figures. `mix ash_journeys.approve` commits
them with their hashes to a lock file, and `mix ash_journeys.lock --check` fails
when a journey is newer than its approved run: its declaration, the browser build
the lock pins, or the text and labels it resolves to.

## Runs, approval and the lock

A runner (`ash_browser_tests`) walks a journey and writes a candidate for each
journey and locale under `tmp/journeys/runs/<run-id>/<journey>/<locale>/`: the
figures, and a run manifest (`AshJourneys.Manifest`). The manifest records the
commit, the journey's version and declaration hash, the locale, the environment
class (`:test`, `:staging` or `:operated`), the browser's name, version and
executable, the framing profile, the retries, and every text the journey's pages
show as the run resolved it in its locale (`AshJourneys.L10n.texts/3`): the
translated title, goal, outcome and narration, and each `ui/1` label. For each
step it records the
status, the persona it ran as, its attempts, its span cursor window, its
correlation id and span ids, and each figure's file hash, raster hash, settled
state and highlight box. Where the step declares them, it also records the record
each `submit … as:` bound (`bound`), each process task it found (`tasks`), and each
section and field it checked the page shows (`shown`). Approval refuses a step that
declares one of these and did not record it, so a runner that skips a check cannot
pass the step. A runner that checks tours (`AshJourneys.Tour`) inside the run also
records, for each step, whether that step's part of the tour was played on the page
and pointed at the element the step acted on (`tour_checked`). A run that does not
check tours writes no such key.

A step that did not pass records what the page showed when it stopped
(`failure`): a screenshot written beside the manifest, the whole page's
accessibility snapshot and its path, each measured or unmeasured with its reason
(`no_page` when there was no page to read), in every run. A step inside which
the runner had to try again (a navigation made again after a network error, a
page reloaded because its app did not boot) records each retry (`retries`), and
is flaky whatever its status.

Name the modules that declare journeys:

```elixir
config :ash_journeys, journeys: [MyApp.Journeys.Offboarding]
```

`AshJourneys.Lock.declared/0` reads that list outside the tasks, for a host that
checks a reference to a journey (in a control file, say).

Then:

| Task | What it does |
|---|---|
| `mix ash_journeys.impact <run-id>` | Says whether the run is approvable, with every reason it is not, and how each figure compares with the approved one. Writes each changed figure beside its approved version, with the differing pixels marked, to `tmp/journeys/impact/<run-id>/`. |
| `mix ash_journeys.approve <run-id>` | Copies the run's manifests and figures, byte for byte, to `priv/journeys/<locale>/<journey>/` and records their hashes, and the CI job the run came from, in `priv/journeys/journeys.lock.json`. |
| `mix ash_journeys.lock --check` | Fails when a journey's approved run no longer proves it (`AshJourneys.Lock.verify/6`): the declaration changed, the lock pins another build, an approved file or the lock entry is not what approval wrote, or a text or label resolves differently than the run recorded. An unapproved journey, or one whose approved run has no recorded CI job, is reported and passes, and proves nothing. Without `--check` it only reports. |
| `mix ash_journeys.drift --check` | Compares the run named by `JOURNEYS_RUN_ID` with every approved run the lock records (`AshJourneys.Drift.problems/2`): a locale the run recorded that nothing approves, an entry whose declaration the run no longer proves, a figure whose raster changed beyond the tolerance, and an approved locale the run did not record. With no difference it says so; with `--check` it fails the build on any difference, printing the host's re-approval recipe (`--recipe`). |

A run is approved only from CI. The host's workflow sets `JOURNEYS_RUN_ID` to
`ci-<CI run id>` in the job that walks the journeys and uploads `tmp/journeys/runs/`
as an artifact; you download it (`gh run download <CI run id>`) and approve
`ci-<CI run id>`. `approve` looks the job up in GitHub Actions with `gh api`, for
the repository of the current directory, by the name the host gives it:

```elixir
config :ash_journeys, ci_job: "Journeys"
```

The job must have concluded `success` on its first attempt, and the commit the
run's manifests record must have the tree the CI run tested. The run's other jobs,
and its overall conclusion, do not count: a cancelled sibling job or a cancelled run
is fine, and a job that was run again is not. The lock records, for each approved
run, the CI run id, the job's name and id, its conclusion and attempt, and that
tree (`AshJourneys.CiJob`). It records the tree because a squash merge rewrites
commits and keeps trees: compare an approved run with a branch by tree, never by
whether its commit is reachable. A lock written before it recorded the CI job
(format 1) still reads, with each of its runs "CI provenance unrecorded": reported
by `lock`, and proven nowhere, until a run from CI is approved again.

`approve` refuses the whole run, and writes nothing, when any part of it is not
approvable:

- its id is not `ci-<CI run id>`, its CI job could not be read, did not conclude
  `success`, or concluded on a later attempt than the first, or its manifests
  record a commit whose tree is not the one the CI run tested;
- a manifest is missing or does not read;
- the run failed or errored, or any step needed a retry: only a pass on the first
  attempt counts;
- a declared step was not recorded, did not pass, ran as another persona, or was
  not measured (no cursor window, or a trace expected and none recorded);
- a declared figure was not captured, was captured before the page settled, has no
  raster hash, or has a file whose bytes or pixels do not match its manifest;
- the run is of another declaration than the current one;
- a text it recorded is not what the journey resolves to now, so no page would
  name a label its figures do not show;
- in a locale other than Gettext's default locale (the one the msgids are written
  in), a prose text it recorded (title, goal, outcome, a `say` or `note`) is what
  the default locale says there, around the labels the run showed, or every `ui/1`
  label is the default locale's: a missing catalog or locale mapping would
  otherwise publish a translated page in the source language. A text the run did
  not record, or a default-locale text that does not resolve, is a refusal too;
- the run is from a browser build other than the one the lock pins. The first
  approval pins the build it ran on; moving the pin is an edit to the lock.
  The pin is the CI walk's, so a journey the host proves outside it is exempt:
  name it in `config :ash_journeys, outside_the_ci_walk:` and `approve` takes
  its run on whatever build it used, recording that build in its lock entry,
  and `lock --check` never reads it stale for the build. This is how a mixed
  walk works: journeys approved from the CI browser job beside a journey whose
  steps are hooks the browser runner has no equivalent for, proved by a
  headless walk in `mix test`.

Figures are compared by their raster: the decoded pixels as 8-bit RGBA, hashed with
their width and height (`AshJourneys.Raster`). A browser update can change a PNG's
bytes without changing its pixels. Within the lock's tolerance (at first at most 192
pixels, none off by more than 4 in any channel), a differing raster counts as
unchanged. The two bounds have separate jobs: the channel bound is what keeps any
change a reader can see out, since a layout shift, swapped text or a colour that
moved throws some antialiased pixel far past 4/255 however few pixels it covers;
the pixel count is the room the browser's own raster jitter needs, a rounded chip's
cap drawn half a shade differently per session. The tolerance only decides whether
a figure changed for review. Every hash the lock and the manifests record is exact.
When an approved run already proves the same declaration on the same build, with
every figure unchanged in that sense, `approve` keeps it as it is, so re-shooting
an unchanged journey changes no committed file.

## Evidence capture and kept runs

A runner may also capture evidence of each step, for an acceptance check that
reads runs after the fact. Every key it adds is optional, written only by a run
that captures, and absent from every manifest written before, so an approved
manifest reads, and hashes, exactly as it did.

A capturing run records `capture` (what it captured), `tree` (the full commit
SHA, the git tree SHA and whether the checkout was clean) and, when the host names
one, `stack`. Each step it ran records `snapshot` (the page's path, the
accessibility snapshot of the step's surface region, and the A2UI data model the
renderer held for it), `interactions` (each one attempted, by its index in the
step's IR `body`, with its target under the IR's own key and the record it acted
on), `expectations` (each `expect`, `shows` and `task` node: passed, failed or not
run) and `audit` (the audit rows the host proved each action by). Each figure
records `a11y`, the accessibility snapshot of its frame.

Every captured value is an `AshJourneys.Manifest.Measurement`: measured, or
unmeasured with a reason. Absent, unmeasured and empty are never confused:
`Measurement.presence/1` tells them apart. A measured value is redacted of
token-shaped values before it is written, and is at most `Measurement.max_bytes/0`
bytes; a larger one is unmeasured (`too_large`), never cut. A manifest with a
measured value over the bound, or with a token-shaped value left in one, does not
read. An `:operated` run captures nothing.

`AshJourneys.RunEvidence.classify/1` says whether a run is evidence and why not:
only a first attempt (no retry, no step with more than one attempt or a retry
inside it) from a known, clean tree that captured is. A step that passed on a
later attempt, or after a retry inside it, is `:flaky`, with its attempt and its
retries, and is never in `evidence_steps/1`. A host keeps every run,
evidence or not, in an `AshJourneys.RunStore`: one record per run id, journey,
locale and attempt, a second refused, the manifest and figures stored as
immutable versions and read back by digest. Approval for documentation is not
changed by any of this; the runner or CI feeds the store
(`c:AshJourneys.RunStore.put/2`), approval never does.

### Recording evidence and figures

`mix ash_journeys.approve` can also record what it approved. Configure the sink
and the store a host implements:

```elixir
config :ash_journeys, evidence_sink: MyApp.Evidence,
                      figure_store: MyApp.Figures
```

`AshJourneys.Publish` then runs after every approval. The sink records each run
the approval accepted, approved or kept, with the manifest it accepted, the
journey's IR, the run's outcome and `AshJourneys.RunEvidence.classify/1`'s
verdict. The store archives each approved run's figures, reading their bytes
from `priv/journeys/`, never from the run's candidate directory, so it hashes
exactly what the lock records. A kept run records evidence but archives
nothing: the approved run's figures are already in the store. A sink that
already holds a run answers `{:error, {:already_recorded, _}}`, which counts as
recorded, so approving an unchanged run again passes; sinks and stores must be
idempotent, and never rewrite stored bytes. Never record evidence from a run
approval did not accept, and never archive figures from anything but the
approved directory. When recording fails, the approval is not rolled back: the
task fails, the published files and the lock stay, and running it again is safe.

This package ships directory-backed defaults,
`AshJourneys.EvidenceSink.Directory` and `AshJourneys.FigureStore.Directory`.
Both write under `config :ash_journeys, evidence_root:` (by default
`priv/journeys/evidence/`): the sink at
`runs/<journey>/<locale>/<manifest sha256>/`, holding the manifest's exact
bytes beside an `evidence.json` that records `RunEvidence.classify/1`'s
verdict, the run's outcome and the manifest format; the store at
`figures/<file sha256>`. The sink records the verdict whatever it is: a run
that is not evidence is recorded too, with `evidence?: false` and its reasons
in `evidence.json` — kept for diagnosis, and a consumer reads only what is
marked `evidence?: true` as evidence. Already-recorded runs and figures are
never written again. Without the sink and the store configured, approval
records nothing, exactly as before.

## Operated runs

An `:operated` run walks a journey against a deployment we operate, as it runs,
instead of a seeded world. The deployment, not the runner, decides whether it
counts: a runner against a live deployment cannot read that deployment's spans, and
nothing it reports changes a verdict.

The runner records the manifest and no figures (`AshJourneys.Manifest` refuses an
`:operated` manifest with figures). The correlation ids and span ids it records are
diagnosis. Its `started_at` and `finished_at` are informational on any run.

The host proves the run from what the deployment recorded itself, and then judges
it with `AshJourneys.Approval.steps_problems/4`:

```elixir
manifest = %{manifest | started_at: began_at, finished_at: finished_at}

Approval.steps_problems(manifest, ir, :none,
  proof: [{"find_the_person", "corr-a"}, {"deactivate", "corr-b"}]
)
```

What the host must prove, and what the check refuses without it:

- the run's clock: `started_at` and `finished_at` from the deployment's own clock,
  with the run finishing after it starts;
- each step that expects a trace: a proof entry `{step, correlation_id}` naming the
  correlation id the deployment found for it, for example from the audit rows the
  step's persona wrote in the run's tenant between start and finish, for the action
  and record the step names. A traced step with no proof entry is not measured;
- the proof names only steps the run recorded, each once, in the order the run
  recorded them, and no two steps share a correlation id.

Every other step check holds as for any run: each declared step recorded in order,
as its persona, and passed on its first attempt. No step is asked for a cursor
window, which is over the run's own spans: a runner against a deployment reads
none. A step that expects a process task (`expect task:`) is measured by the
`tasks` the manifest records, and a runner against a deployment records none, so
the host records what the deployment found before it judges the run. A proof is
taken only for an `:operated` run, and an `:operated` run is judged only with one:
without `proof:`, each step that expects a trace is unmeasured. An `:operated`
manifest without `started_at` and `finished_at` does not read. Finding the audit rows, and deciding what a
passing operated run is evidence of, are the host's.
