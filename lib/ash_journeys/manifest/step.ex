defmodule AshJourneys.Manifest.Step do
  @moduledoc """
  What a run recorded for one step of a journey (`AshJourneys.Manifest`).

    * `name` and `actor`: the step and the persona it ran as, both from the
      declaration, not inferred from the spans.
    * `label`: how the runner labelled the step in its output, if it did.
    * `status`: `:passed`, `:failed`, `:errored` (the step could not be run to a
      verdict) or `:skipped` (an earlier step stopped the run).
    * `attempts`: how many times the step ran. Only a first attempt is a pass for
      approval or evidence.
    * `cursor`: the span window the step's assertions read, `%{from: n, to: m}` as
      positions in the run's span stream, `[from, to)`.
    * `correlation_id` and `span_ids`: the trace the step's actions produced. On an
      `:operated` run they are diagnosis: its deployment proves the step
      (`AshJourneys.Approval.steps_problems/4`).
    * `figures`: what the step captured (`AshJourneys.Manifest.Figure`).
    * `error`: the failure, for a step that did not pass.
    * `bound`: the record each `submit … as:` of the step bound, binding name to
      the record's primary key as a string. A manifest records the key only when
      it binds something, so runs of journeys without such a submit read and
      write as they did before it existed.
    * `tasks`: each process task the step expected (`expect task:`), as the run
      found it: the process key, the task id, the state it was in (`:waiting` or
      `:completed`), the binding whose process instance it is in, and that
      instance's id as the host gave it. Recorded only when the step expects a
      task, for the same reason as `bound`.
    * `shown`: what each `expect shows:` of the step found on the page, in the
      IR's form (`%{"type" => "section", "section" => id}` and `%{"type" =>
      "field", "in" => form_or_section, "field" => name}`). A runner records an
      entry only once it has checked the page shows it, so a step that expects
      something shown and records nothing for it was not measured. Recorded only
      when the step expects something shown, for the same reason as `bound`.
    * `tour_checked`: in a run that checks tours, whether the step's part of
      its surface's tour (`AshJourneys.Tour`) was played on the page before the
      step acted, and pointed at the element the step acted on. `true` only
      when it was checked and held; `false` for a step that had no tour step to
      check, or whose check failed. `nil`, and not written, in a run that does
      not check tours, so its manifest reads and writes as it did before the
      key existed.

    * `awaits`: each `await` of the step as the run measured it
      (`AshJourneys.Probe.await/7`): `%{"node" => n, "kind", "binding", "app",
      "within", "status" => "visible" | "timeout" | "error", "waited_ms",
      "attempts"}`, with `"stalled_at"` (the last stage the probe reported) on a
      timeout and `"reason"` on an error. Recorded only when the step awaits.
    * `requests`: each request the step made to an app's declared API origins,
      as the runner captured it: `%{"app", "method", "route", "source" =>
      "network" | "page"}`, with `"operation"` and `"operation_type"` for a
      GraphQL request, `"status"` and `"duration_ms"` when they were seen, and
      `"node"`, the index in the step's IR `body` of the `expect request` it
      matched. A route names ids as `:id` and `:uuid`. `"trace_id"` is the W3C
      trace id the request carried, when the runner traced it, and `"server"`,
      `%{"trace_id", "span_id"}`, the span the app's backend recorded for it,
      when the runner read the app's spans and found one. A request with no
      `"server"` is evidence that the browser sent it, not that the server
      handled it. Recorded only when the step made such a request.
    * `retries`: each time the runner had to try again inside the step, in
      order, as `%{"kind" => "navigation" | "boot", "app" => app, "reason" =>
      reason}`: a navigation that failed on a network error and was made again
      (`"navigation"`), or a page reloaded because its app's boot gate did not
      fire (`"boot"`). A step that needed one is flaky, whatever its status:
      never evidence, never approvable (`AshJourneys.RunEvidence`). Recorded
      only when the step retried.
    * `failure`: for a step that failed or errored, what the page showed when
      it stopped, `%{"screenshot" => m, "a11y" => m, "url" => m}`, each an
      `AshJourneys.Manifest.Measurement`: a screenshot written beside the
      manifest (a `file`), the accessibility snapshot of the whole page (a
      `text` of region `"page"`) and the page's path. A value the runner could
      not take is unmeasured with its reason (`no_page` when there was no page
      to read), so a step that stopped before any page opened still records
      what it could. Recorded in any run, evidence or not, and only for a step
      that did not pass.

  A run that captures evidence (the manifest's `capture`) adds, for each step it
  ran; each is `nil`, and not written, otherwise:

    * `snapshot`: what the page showed once the step's last entry was done,
      `%{"url" => m, "a11y" => m, "data_model" => m}`, each an
      `AshJourneys.Manifest.Measurement`: the page's path, the accessibility
      snapshot of the step's surface region, and the A2UI data model the
      renderer held for that surface. A value the runner could not take is
      unmeasured, with its reason; a step that failed still records what the
      page showed when it stopped.
    * `interactions`: each interaction the step attempted, in order, as
      `%{"node" => n, "type" => kind, "surface" => surface, "status" =>
      "performed" | "failed", ...}`: `node` is its index in the step's IR `body`
      (`AshJourneys.Ir`), and its target is under the same key as in the IR
      (`"id"` for a row action, `"act"` for a pressed act, `"form"`, `"table"`,
      `"anchor"` for a step that acts through a manifest anchor), with `"record"`, the primary key of the
      record it acted on, when there is one. An interaction through an anchor
      also records its `"effect"`, `%{"kind" => kind, "path" => path, "before"
      => before, "after" => after}`: `"state"` (the data-model value at `path`
      a tab, card, sort or page changed), `"revealed"` (the values a reveal
      showed), `"landed"` (the page a primary action or a pressed act opened) or `"restored"`
      (the page and query state a history back brought back); `before` and
      `after` are what the runner read, as strings. An interaction after the
      one that failed was never attempted, and is not listed.
    * `expectations`: each `expect`, `shows`, `task`, `text`, `row` and
      `request` node of the step's IR `body`, in order, as `%{"node" => n, "type" => type, "status" => "passed"
      | "failed" | "not_run"}`.
    * `audit`: for each row action and submit an `expect audit: true` of the
      step proved, `%{"resource", "action", "record", "status" => "measured",
      "rows" => [id]}`, the audit rows the host found it by, or `"status" =>
      "unmeasured"` with a `"reason"` when the host did not say which rows.

  Only a first attempt is evidence: a step that passed with `attempts` over 1,
  or with any `retries`, is flaky (`AshJourneys.RunEvidence`).
  """

  defstruct [
    :name,
    :actor,
    :label,
    :status,
    :cursor,
    :correlation_id,
    :error,
    :tour_checked,
    :snapshot,
    :interactions,
    :expectations,
    :audit,
    :failure,
    attempts: 1,
    span_ids: [],
    figures: [],
    bound: %{},
    tasks: [],
    shown: [],
    awaits: [],
    requests: [],
    retries: []
  ]

  @type status :: :passed | :failed | :errored | :skipped

  @typedoc "A process task a step expected, as the run found it."
  @type task :: %{
          process: String.t(),
          task: String.t(),
          state: :waiting | :completed,
          subject: String.t(),
          instance: String.t()
        }

  @typedoc "Something a step found the page showing, as the IR names it."
  @type shown :: %{String.t() => String.t()}

  @type t :: %__MODULE__{
          name: String.t(),
          actor: String.t(),
          label: String.t() | nil,
          status: status(),
          attempts: pos_integer(),
          cursor: %{from: non_neg_integer(), to: non_neg_integer()} | nil,
          correlation_id: String.t() | nil,
          span_ids: [String.t()],
          figures: [AshJourneys.Manifest.Figure.t()],
          error: String.t() | nil,
          bound: %{String.t() => String.t()},
          tasks: [task()],
          shown: [shown()],
          tour_checked: boolean() | nil,
          snapshot: %{String.t() => AshJourneys.Manifest.Measurement.t()} | nil,
          interactions: [%{String.t() => term()}] | nil,
          expectations: [%{String.t() => term()}] | nil,
          audit: [%{String.t() => term()}] | nil,
          awaits: [%{String.t() => term()}],
          requests: [%{String.t() => term()}],
          retries: [%{String.t() => String.t()}],
          failure: %{String.t() => AshJourneys.Manifest.Measurement.t()} | nil
        }

  @retry_kinds ~w(navigation boot)

  @doc "The kinds of retry a step may record (`retries`)."
  @spec retry_kinds() :: [String.t()]
  def retry_kinds, do: @retry_kinds

  @doc "The step statuses a manifest may record."
  @spec statuses() :: [status()]
  def statuses, do: [:passed, :failed, :errored, :skipped]
end
