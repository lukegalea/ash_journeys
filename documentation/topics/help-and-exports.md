# Help, coverage and exports

[Back to the README](../../README.md)

## Which surfaces no journey names

`AshJourneys.Coverage.report/3` takes the declared journeys (`AshJourneys.Lock.declared/0`) and the surface ids
your application offers, and reports the surfaces no journey opens, lands on or acts on. It needs no browser. A
pending journey names nothing. A surface you choose not to cover goes in `exempt:` with its reason; an exemption
that is no longer needed, or one for an id you did not list, is reported too.

```elixir
{:ok, declared} = AshJourneys.Lock.declared()
report = AshJourneys.Coverage.report(declared, MyApp.Surfaces.ids(), exempt: %{old_page: "retired next release"})
[] = report.unnamed
```

## In-app help and agent answers

`AshJourneys.Index` answers, as plain data, what in-app help and agent tools ask:

| Function | Answers |
|---|---|
| `for_surface(declared, surface)` | The journeys that open, land on or act on a surface. |
| `references(journey)` | A journey's surfaces (opened, landed on, acted on), the tables it frames or acts in, each row action and each submitted form with the Ash resource and action it runs, from the surface's A2UI manifest, each state-machine edge (resource, action, from, to) a row action or submitted form may take, and each process task it expects, with its state and subject. |
| `status(root, lock, journey, locale)` | `{:proven, %{commit:, run_id:, browser:, locale:}}` from the approved run's manifest, or `{:not_proven, refusal, reasons}` from `AshJourneys.Lock.verify/6`. |
| `guide(root, lock, journey, locale)` | The journey in a locale as a guide shows it: its title, goal, outcome and steps (narration as the approved run recorded it, figures by digest) only when it is proven. |

The same rule holds: a journey that is not proven in a locale says nothing there,
and a proof names the commit its approved run recorded, not the current one.

`AshJourneys.Tour.for_surface(root, lock, journey, surface, locale)` is a journey's
tour of one surface, as plain data for a host to play on the page the reader has
open: the steps the main persona (the first one declared) takes on that surface, in
order, each with a title and body from the approved run's texts and the anchor of
the element it acts on, and the step where the journey continues. An anchor is the
selector the surface's A2UI manifest names for that element, with the manifest
locator's shadow flag, and, for a control on a row, the row frame to find it in (any
row the reader can see, not the world's named one). A journey that is not proven
gives no tour, with `AshJourneys.Lock.verify/6`'s refusal and reasons; so does a
surface the main persona takes no step on (`:no_steps`), and a step whose target
has no anchor refuses the whole tour (`:unanchored`), naming the step and the
surface. Nothing in it is a player's type.

`AshJourneys.A2ui.HelpArticle.node(root, lock, journey, locale, opts)` is a guide as
the admin catalog's `helpArticle` component (ash_a2ui's admin catalog, 3.21): a
plain JSON-ready map, built from `guide/5`, that compiles with ash_a2ui present and
names none of its functions. A step's paragraphs are its `say`s, with the `ui/1`
labels as `strong` runs; its notes carry the word for their kind in the reader's
language (the manual's `:info`, `:tip` and `:warning` strings); its figures are the
approved files, at the size approved, addressed by the host's `:figure_url`
function (called with the file's digest). `:tour_surface` and `:show_me` (the host's
label and action) set `showMe` only when the journey has a proven tour of that
surface; a refused tour leaves it out. A journey that is not proven gives no node,
with `guide/5`'s refusal and reasons, and so does a word the backend cannot
translate (`:untranslated`), a figure without an address (`:figure_url`) and a
paragraph that no longer reads as the approved run recorded it (`:drifted`). The
module compiles only when ash_a2ui is present; `mix compile --no-optional-deps`
skips it.

`AshJourneys.JourneyGuide` is a resource fragment over the index, for a host that
serves guides through Ash (and so through its policies and APIs):

```elixir
defmodule MyApp.Help.JourneyGuide do
  use MyApp.Resource,
    domain: MyApp.Help,
    data_layer: Ash.DataLayer.Simple,
    fragments: [AshJourneys.JourneyGuide]

  # policies and tenancy are the host's
end
```

Its read actions are `:read` (locale), `:for_surface` (surface, locale) and `:get`
(id, locale). They read the journeys `config :ash_journeys, journeys: [...]` names,
and the lock under `config :ash_journeys, root: :my_app` (the application's
directory) or a path, and apply the query's filter, sort and limit. A read proves only
the guides it returns when the filter and sort name what a journey declares (`id`,
`locale`, `kind`, `surfaces`): write a policy's filter on those, because proving a guide
reads and checks all its figures.

## Cucumber Messages

`mix ash_journeys.export.messages tmp/journeys/runs/<run-id>` writes one run as a
[Cucumber Messages](https://github.com/cucumber/messages) NDJSON stream (to standard
output, or to `--out FILE`), so report tooling that reads that protocol can read it.
Figures are attachments by sha256 and media type, referenced by their `file:` URL
unless `--embed` carries the bytes. It is a projection of the run's manifests,
checked against the configured journeys:

- a step is `PASSED` only when the run passed with no retry and the step is a
  measured first-attempt pass of its declaration (the persona, cursor window, expected
  trace and declared figures that approval checks); a retried, errored or unmeasured
  step is `UNKNOWN`, and says why;
- a run that needed a retry passes no step, and its test case's `attempt` is the
  run's retries;
- a declared step the run did not record is `UNDEFINED`;
- a run of another declaration, or of a journey no configured module declares,
  passes no step, since nothing can check it;
- `testRunFinished.success` is true only when every manifest passed with no retry, in
  a declared locale, and every step is `PASSED`;
- each test case ends with an evidence check, an `AFTER_TEST_CASE` hook step that
  passes only when the case counts towards `testRunFinished.success` and otherwise
  fails with the reasons. Report tooling judges a case by its most severe step and
  ranks `UNKNOWN` below `PASSED`, so without it a case of passed steps and one
  unmeasured step would read as a pass;
- a manifest records no clock, so timestamps are the epoch and durations zero;
- a missing, malformed or misfiled manifest exports nothing and fails the task.

Each journey and locale has a `source` and its `gherkinDocument`, and its pickle names
the scenario and steps it comes from, so tooling that resolves a pickle through its
document can read the stream. The source uses Gherkin's English keywords and `*`
steps with no `# language:` header, whatever the run's locale; the locale is the
pickle's `language`.

Every message is validated in tests against the published JSON schema, vendored at
`test/fixtures/cucumber_messages/` with its version and licence (MIT). Tests tagged
`:cucumber_js` also read exported streams with `@cucumber/gherkin`, `@cucumber/query`
and `@cucumber/junit-xml-formatter` (pinned in `test/cucumber_js/`); they need node and
`npm ci --prefix test/cucumber_js`, and CI always runs them.

## Prior art

The ideas come from Specification by Example and Living Documentation (Adzic,
Martraire), the Screenplay pattern (Serenity BDD), Concordion and Doc Detective.
This package applies them to an Ash application's own metadata.
