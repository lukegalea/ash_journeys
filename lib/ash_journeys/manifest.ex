defmodule AshJourneys.Manifest do
  @moduledoc """
  The run manifest: what one run of one journey in one locale recorded.

  A runner builds it and writes it with `write!/2` as `manifest.json` beside the
  run's figures, in `tmp/journeys/runs/<run-id>/<journey>/<locale>/`
  (`AshJourneys.Run`). `mix ash_journeys.approve` reads it back with `read/1` and
  publishes it unchanged, so the approved copy is the record of what was shot.

  The run:

    * `run_id`, `commit`: the run and the commit it ran.
    * `journey`, `version`, `declaration_hash`: the journey's id, its declared
      version and its IR hash (`AshJourneys.Ir.hash/1`) when it ran.
    * `locale`: the locale it ran in.
    * `environment`: `:test` (the seeded world), `:staging` or `:operated`. An
      `:operated` run records no figures: figures come only from a seeded world.
    * `browser`: `%{name:, version:, executable:}`. Figures are approved from one
      pinned build, named by `name` and `version`.
    * `framing`: the profile the browser contexts used (viewport, scale, motion,
      colour scheme, time zone), as JSON data with string keys.
    * `retries`: how many retries the run needed in all. Only `0` is a pass.
    * `texts`: every text a page of the run shows, as the run resolved it in its
      locale (`AshJourneys.L10n.texts/3`): the title, goal, outcome and narration
      as translated, and each `ui/1` label as the surface rendered it. A
      projection shows a journey's text only while it still resolves to these.
    * `status`: `:passed`, `:failed` or `:errored`.
    * `steps`: one `AshJourneys.Manifest.Step` per declared step, in order.
    * `started_at`, `finished_at`: when the run began and finished, as UTC
      `DateTime`s, or `nil`. Written only when set, so a manifest without them
      reads and writes as it did before they existed. On a run in a seeded world
      they are optional, the runner's clock, and informational. An `:operated` run
      must record them, and is dated by the deployment it ran against: the host
      sets them from its own clock before it judges the run
      (`AshJourneys.Approval.steps_problems/4`).

  What a run that captures evidence adds (all optional, and written only when
  set, so a manifest without them reads and writes as it did before they
  existed):

    * `capture`: what the run captured of each step, a sorted list of
      `capture_kinds/0`. Its presence says the run captured: in such a run, a
      step without one of those keys was not captured (it was skipped), and a
      value that could not be taken is recorded as unmeasured
      (`AshJourneys.Manifest.Measurement`), never left out or left empty.
    * `tree`: the source tree the run ran from, `%{commit:, id:, clean:}`: the
      full SHA of the commit checked out, the SHA of its git tree object, and
      whether the checkout had no change to a tracked or unignored file. Each is
      `nil` when the runner could not tell. Only a run from a known, clean tree
      is evidence (`AshJourneys.RunEvidence`).
    * `stack`: the stack (region) of the deployment the run ran against, as the
      host names it.
    * `har`: the run's requests as a redacted HAR file beside the manifest,
      `%{file:, sha256:}`: its file name and the SHA-256 of its bytes. A runner
      writes it only when asked to.

  A step adds `snapshot`, `interactions`, `expectations` and `audit`, and a
  figure adds `a11y` (`AshJourneys.Manifest.Step`, `AshJourneys.Manifest.Figure`).
  An `:operated` run captures none of them, as it records no figures: a
  deployment's pages show its people's data.

  ## Reading

  `read/1` and `from_json/1` check every field and return every problem with its
  path (`"manifest.steps[2].figures[0].file_sha256: missing"`). Unknown keys are
  problems too, so a runner that writes a field this format does not have is caught
  instead of ignored. A manifest that does not read is never approvable: a reader
  has no default to fall back on.
  """

  alias AshJourneys.Json
  alias AshJourneys.Manifest.{Figure, Measurement, Step}

  @format 2
  @file_name "manifest.json"
  @environments [:test, :staging, :operated]
  @statuses [:passed, :failed, :errored]
  @capture_kinds ~w(a11y audit data_model expectations interactions url)
  @expectation_types ~w(expect shows task text row request)

  defstruct [
    :run_id,
    :commit,
    :journey,
    :version,
    :declaration_hash,
    :locale,
    :environment,
    :browser,
    :status,
    :started_at,
    :finished_at,
    :capture,
    :tree,
    :stack,
    :har,
    format: @format,
    framing: %{},
    retries: 0,
    texts: %{},
    steps: []
  ]

  @type environment :: :test | :staging | :operated
  @type status :: :passed | :failed | :errored
  @type browser :: %{name: String.t(), version: String.t(), executable: String.t()}

  @type t :: %__MODULE__{
          format: pos_integer(),
          run_id: String.t(),
          commit: String.t(),
          journey: String.t(),
          version: pos_integer(),
          declaration_hash: String.t(),
          locale: String.t(),
          environment: environment(),
          browser: browser(),
          framing: map(),
          retries: non_neg_integer(),
          texts: %{String.t() => String.t()},
          status: status(),
          steps: [Step.t()],
          started_at: DateTime.t() | nil,
          finished_at: DateTime.t() | nil,
          capture: [String.t()] | nil,
          tree: tree() | nil,
          stack: String.t() | nil,
          har: %{file: String.t(), sha256: String.t()} | nil
        }

  @typedoc "The source tree a run ran from (see the moduledoc)."
  @type tree :: %{commit: String.t() | nil, id: String.t() | nil, clean: boolean() | nil}

  @doc "The manifest format version, bumped on any change to its shape."
  @spec format() :: pos_integer()
  def format, do: @format

  @doc "The manifest's file name in its run directory."
  @spec file_name() :: String.t()
  def file_name, do: @file_name

  @doc "What a run that captures evidence may capture of each step (`capture`)."
  @spec capture_kinds() :: [String.t()]
  def capture_kinds, do: @capture_kinds

  @doc "The environment classes a manifest may record."
  @spec environments() :: [environment()]
  def environments, do: @environments

  @doc "The manifest as JSON data."
  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{} = manifest) do
    %{
      "format" => manifest.format,
      "run_id" => manifest.run_id,
      "commit" => manifest.commit,
      "journey" => manifest.journey,
      "version" => manifest.version,
      "declaration_hash" => manifest.declaration_hash,
      "locale" => manifest.locale,
      "environment" => string(manifest.environment),
      "browser" => stringify(manifest.browser),
      "framing" => stringify(manifest.framing),
      "retries" => manifest.retries,
      "texts" => manifest.texts,
      "status" => string(manifest.status),
      "steps" => Enum.map(manifest.steps, &step_json/1)
    }
    |> put_time("started_at", manifest.started_at)
    |> put_time("finished_at", manifest.finished_at)
    |> put_set("capture", manifest.capture)
    |> put_set("tree", stringify(manifest.tree))
    |> put_set("stack", manifest.stack)
    |> put_set("har", stringify(manifest.har))
  end

  defp put_set(json, _key, nil), do: json
  defp put_set(json, key, value), do: Map.put(json, key, value)

  defp put_time(json, _key, nil), do: json
  defp put_time(json, key, %DateTime{} = time), do: Map.put(json, key, DateTime.to_iso8601(time))

  defp step_json(%Step{} = step) do
    step
    |> step_fields()
    |> then(&if(step.bound == %{}, do: &1, else: Map.put(&1, "bound", step.bound)))
    |> then(&if(step.tasks == [], do: &1, else: Map.put(&1, "tasks", stringify(step.tasks))))
    |> then(&if(step.shown == [], do: &1, else: Map.put(&1, "shown", step.shown)))
    |> then(
      &if(step.tour_checked == nil, do: &1, else: Map.put(&1, "tour_checked", step.tour_checked))
    )
    |> put_set("snapshot", step.snapshot)
    |> put_set("interactions", step.interactions)
    |> put_set("expectations", step.expectations)
    |> put_set("audit", step.audit)
    |> then(&if(step.awaits == [], do: &1, else: Map.put(&1, "awaits", step.awaits)))
    |> then(&if(step.requests == [], do: &1, else: Map.put(&1, "requests", step.requests)))
    |> then(&if(step.retries == [], do: &1, else: Map.put(&1, "retries", step.retries)))
    |> put_set("failure", step.failure)
  end

  defp step_fields(%Step{} = step) do
    %{
      "name" => step.name,
      "actor" => step.actor,
      "label" => step.label,
      "status" => string(step.status),
      "attempts" => step.attempts,
      "cursor" => stringify(step.cursor),
      "correlation_id" => step.correlation_id,
      "span_ids" => step.span_ids,
      "figures" => Enum.map(step.figures, &figure_json/1),
      "error" => step.error
    }
  end

  defp figure_json(%Figure{} = figure) do
    figure
    |> figure_fields()
    |> put_set("a11y", figure.a11y)
  end

  defp figure_fields(%Figure{} = figure) do
    %{
      "name" => figure.name,
      "file" => figure.file,
      "file_sha256" => figure.file_sha256,
      "raster_sha256" => figure.raster_sha256,
      "width" => figure.width,
      "height" => figure.height,
      "settled" => figure.settled,
      "highlight" => stringify(figure.highlight)
    }
  end

  defp string(nil), do: nil
  defp string(atom) when is_atom(atom), do: Atom.to_string(atom)

  defp stringify(nil), do: nil

  defp stringify(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), stringify(v)} end)

  defp stringify(list) when is_list(list), do: Enum.map(list, &stringify/1)
  defp stringify(value) when is_atom(value) and not is_boolean(value), do: Atom.to_string(value)
  defp stringify(value), do: value

  @doc "The manifest's bytes as written: pretty JSON with sorted keys."
  @spec encode(t()) :: String.t()
  def encode(%__MODULE__{} = manifest), do: manifest |> to_json() |> Json.encode!()

  @doc "Writes `manifest.json` into `dir`, creating it. Returns the file's path."
  @spec write!(t(), Path.t()) :: Path.t()
  def write!(%__MODULE__{} = manifest, dir) do
    path = Path.join(dir, @file_name)
    File.mkdir_p!(dir)
    File.write!(path, encode(manifest))
    path
  end

  @doc "Reads and checks a manifest file. A missing file is a problem like any other."
  @spec read(Path.t()) :: {:ok, t()} | {:error, [String.t()]}
  def read(path) do
    case File.read(path) do
      {:ok, bytes} -> decode(bytes)
      {:error, :enoent} -> {:error, ["#{path}: no manifest"]}
      {:error, reason} -> {:error, ["#{path}: cannot be read (#{:file.format_error(reason)})"]}
    end
  end

  @doc "Decodes and checks manifest bytes."
  @spec decode(binary()) :: {:ok, t()} | {:error, [String.t()]}
  def decode(bytes) do
    with {:ok, map} <- Json.decode_object(bytes, "manifest"), do: from_json(map)
  end

  @known ~w(format run_id commit journey version declaration_hash locale environment browser
            framing retries texts status steps started_at finished_at capture tree stack har)

  @doc "Checks JSON data and builds the manifest it describes."
  @spec from_json(term()) :: {:ok, t()} | {:error, [String.t()]}
  def from_json(map) when is_map(map) do
    path = "manifest"

    case Json.field(map, "format", path, Json.check(&(&1 == @format), "#{@format}")) do
      {_, [_ | _] = problems} -> {:error, problems}
      {_format, []} -> fields(map, path)
    end
  end

  def from_json(_other), do: {:error, ["manifest: expected a JSON object"]}

  defp fields(map, path) do
    reads = [
      run_id: Json.field(map, "run_id", path, Json.string()),
      commit: Json.field(map, "commit", path, Json.string()),
      journey: Json.field(map, "journey", path, Json.string()),
      version: Json.field(map, "version", path, Json.integer(1)),
      declaration_hash: Json.field(map, "declaration_hash", path, Json.digest()),
      locale: Json.field(map, "locale", path, Json.string()),
      environment: Json.field(map, "environment", path, Json.enum(@environments)),
      browser: Json.field(map, "browser", path, Json.object(&browser/2)),
      framing:
        Json.field(map, "framing", path, Json.object(fn framing, _path -> {framing, []} end)),
      retries: Json.field(map, "retries", path, Json.integer(0)),
      texts: Json.field(map, "texts", path, Json.object(&texts/2)),
      status: Json.field(map, "status", path, Json.enum(@statuses)),
      steps: Json.field(map, "steps", path, Json.list(Json.object(&step/2))),
      started_at: optional(map, "started_at", nil, &time/2, path),
      finished_at: optional(map, "finished_at", nil, &time/2, path),
      capture: optional(map, "capture", nil, &capture/2, path),
      tree: optional(map, "tree", nil, Json.object(&tree/2), path),
      stack: optional(map, "stack", nil, Json.string(), path),
      har: optional(map, "har", nil, Json.object(&har/2), path)
    ]

    problems =
      Json.unknown_keys(map, @known, path) ++ Enum.flat_map(reads, fn {_, {_, p}} -> p end)

    manifest = struct(__MODULE__, Enum.map(reads, fn {key, {value, _}} -> {key, value} end))

    problems =
      problems ++
        figures_outside_a_seeded_world(manifest) ++
        captured_outside_a_seeded_world(manifest) ++
        clock_problems(map, manifest) ++
        undated_operated_run(manifest)

    if problems == [], do: {:ok, manifest}, else: {:error, problems}
  end

  defp figures_outside_a_seeded_world(%__MODULE__{environment: :operated, steps: steps})
       when is_list(steps) do
    if Enum.any?(steps, &match?(%Step{figures: [_ | _]}, &1)),
      do: ["manifest: an :operated run records no figures; figures come only from a seeded world"],
      else: []
  end

  defp figures_outside_a_seeded_world(_manifest), do: []

  defp undated_operated_run(%__MODULE__{
         environment: :operated,
         started_at: nil,
         finished_at: nil
       }),
       do: [
         "manifest: an :operated run records started_at and finished_at; it is dated by its " <>
           "deployment's clock"
       ]

  defp undated_operated_run(_manifest), do: []

  # An operated run's pages show a deployment's people's data: like a figure, a
  # snapshot of them comes only from a seeded world.
  defp captured_outside_a_seeded_world(%__MODULE__{environment: :operated} = manifest) do
    captured? =
      manifest.capture != nil or
        Enum.any?(List.wrap(manifest.steps), fn
          %Step{} = step -> step.snapshot != nil or step.audit != nil
          _unread -> false
        end)

    if captured?,
      do: [
        "manifest: an :operated run captures no snapshot; snapshots come only from a seeded world"
      ],
      else: []
  end

  defp captured_outside_a_seeded_world(_manifest), do: []

  defp capture(value, path) when is_list(value) do
    problems =
      for kind <- value,
          kind not in @capture_kinds,
          do: "#{path}: #{inspect(kind)} is not one of #{Enum.join(@capture_kinds, ", ")}"

    problems =
      problems ++
        if(value == Enum.sort(Enum.uniq(value)),
          do: [],
          else: ["#{path}: expected a sorted list without repeats"]
        )

    {if(problems == [], do: value), problems}
  end

  defp capture(value, path), do: {nil, ["#{path}: expected a list, got #{inspect(value)}"]}

  defp tree(map, path) do
    record(map, path, %{}, ~w(commit id clean),
      commit: Json.nullable(Json.check(&full_sha?/1, "a full lowercase hex SHA")),
      id: Json.nullable(Json.check(&full_sha?/1, "a full lowercase hex SHA")),
      clean: Json.nullable(Json.boolean())
    )
  end

  @doc "Whether `value` is a full lowercase hex SHA (SHA-1 or SHA-256, as git writes)."
  @spec full_sha?(term()) :: boolean()
  def full_sha?(value), do: is_binary(value) and value =~ ~r/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/

  # The clock is written whole or not at all, and a run finishes after it starts.
  defp clock_problems(map, manifest) do
    case {Map.has_key?(map, "started_at"), Map.has_key?(map, "finished_at"), manifest} do
      {true, false, _} ->
        ["manifest.finished_at: missing; a run records when it finished with when it started"]

      {false, true, _} ->
        ["manifest.started_at: missing; a run records when it started with when it finished"]

      {_, _, %{started_at: %DateTime{} = started, finished_at: %DateTime{} = finished}} ->
        if DateTime.compare(finished, started) == :lt,
          do: [
            "manifest.finished_at: #{DateTime.to_iso8601(finished)} is before started_at " <>
              DateTime.to_iso8601(started)
          ],
          else: []

      _other ->
        []
    end
  end

  # An ISO 8601 date and time with its offset, read as UTC.
  defp time(value, path) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _offset} ->
        {time, []}

      {:error, reason} ->
        {nil,
         [
           "#{path}: expected an ISO 8601 date and time with an offset, got #{inspect(value)} (#{reason})"
         ]}
    end
  end

  defp time(value, path),
    do:
      {nil, ["#{path}: expected an ISO 8601 date and time with an offset, got #{inspect(value)}"]}

  defp texts(map, path) do
    problems =
      for {key, value} <- Enum.sort(map),
          not is_binary(value),
          do: "#{path}.#{key}: expected a string, got #{inspect(value)}"

    {if(problems == [], do: map), problems}
  end

  defp browser(map, path) do
    record(map, path, %{}, ~w(name version executable),
      name: Json.string(),
      version: Json.string(),
      executable: Json.string()
    )
  end

  @optional_step_keys ~w(bound tasks shown tour_checked snapshot interactions expectations audit
                         awaits requests retries failure)

  # `bound`, `tasks`, `shown` and `tour_checked` are optional: a step that binds
  # nothing, expects no task, or expects nothing shown, and a run that does not
  # check tours, do not record them.
  defp step(map, path) do
    {bound, bound_problems} =
      optional(map, "bound", %{}, Json.object(&bound/2), path)

    {tasks, task_problems} =
      optional(map, "tasks", [], Json.list(Json.object(&task/2)), path)

    {shown, shown_problems} =
      optional(map, "shown", [], Json.list(Json.object(&shown/2)), path)

    {tour_checked, tour_problems} =
      optional(map, "tour_checked", nil, Json.boolean(), path)

    {snapshot, snapshot_problems} = optional(map, "snapshot", nil, Json.object(&snapshot/2), path)

    {interactions, interaction_problems} =
      optional(map, "interactions", nil, Json.list(Json.object(&interaction/2)), path)

    {expectations, expectation_problems} =
      optional(map, "expectations", nil, Json.list(Json.object(&expectation/2)), path)

    {audit, audit_problems} = optional(map, "audit", nil, Json.list(Json.object(&audit/2)), path)

    {awaits, await_problems} =
      optional(map, "awaits", [], Json.list(Json.object(&await/2)), path)

    {requests, request_problems} =
      optional(map, "requests", [], Json.list(Json.object(&request/2)), path)

    {retries, retry_problems} =
      optional(map, "retries", [], Json.list(Json.object(&retry/2)), path)

    {failure, failure_problems} = optional(map, "failure", nil, Json.object(&failure/2), path)

    failure_problems =
      if failure != nil and map["status"] in ["passed", "skipped"],
        do: failure_problems ++ ["#{path}.failure: recorded for a step that #{map["status"]}"],
        else: failure_problems

    optional_problems =
      await_problems ++
        retry_problems ++
        failure_problems ++
        request_problems ++
        bound_problems ++
        task_problems ++
        shown_problems ++
        tour_problems ++
        snapshot_problems ++ interaction_problems ++ expectation_problems ++ audit_problems

    captured = %{
      snapshot: snapshot,
      interactions: interactions,
      expectations: expectations,
      audit: audit
    }

    case step_record(Map.drop(map, @optional_step_keys), path) do
      {%Step{} = step, []} when optional_problems == [] ->
        {struct!(
           step,
           Map.merge(captured, %{
             bound: bound,
             tasks: tasks,
             shown: shown,
             tour_checked: tour_checked,
             awaits: awaits,
             requests: requests,
             retries: retries,
             failure: failure
           })
         ), []}

      {_step, problems} ->
        {nil, problems ++ optional_problems}
    end
  end

  defp snapshot(map, path) do
    reads = [
      {"url", :url},
      {"a11y", :text},
      {"data_model", :data_model}
    ]

    problems = Json.unknown_keys(map, Enum.map(reads, &elem(&1, 0)), path)

    {value, problems} =
      Enum.reduce(reads, {%{}, problems}, fn {key, kind}, {acc, problems} ->
        case Map.fetch(map, key) do
          {:ok, value} ->
            {read, p} = Measurement.read(kind, value, "#{path}.#{key}")
            {Map.put(acc, key, read), problems ++ p}

          :error ->
            {acc, problems}
        end
      end)

    {if(problems == [], do: value), problems}
  end

  @interaction_targets ~w(id form table anchor act)
  @effect_kinds ~w(state revealed landed restored)

  defp interaction(map, path) do
    plain(map, path, ~w(node type surface status record effect) ++ @interaction_targets,
      required: %{
        "node" => Json.integer(0),
        "type" => Json.string(),
        "status" => Json.check(&(&1 in ~w(performed failed)), "performed or failed")
      },
      optional:
        ["surface", "record" | @interaction_targets]
        |> Map.new(&{&1, Json.string()})
        |> Map.put("effect", Json.object(&effect/2))
    )
  end

  # What an interaction through an anchor changed: the state it read before and
  # after (each as the runner recorded it, a string), at `path` when it is one.
  defp effect(map, path) do
    text = Json.check(&is_binary/1, "a string")

    plain(map, path, ~w(kind path before after),
      required: %{
        "kind" => Json.check(&(&1 in @effect_kinds), Enum.join(@effect_kinds, ", ")),
        "after" => text
      },
      optional: %{"path" => Json.string(), "before" => text}
    )
  end

  @doc "The IR node types a step's `expectations` record."
  @spec expectation_types() :: [String.t()]
  def expectation_types, do: @expectation_types

  # An `await` as the run measured it (`AshJourneys.Probe.await/7`).
  defp await(map, path) do
    plain(map, path, ~w(node kind binding app status within waited_ms attempts stalled_at reason),
      required: %{
        "node" => Json.integer(0),
        "kind" => Json.string(),
        "binding" => Json.string(),
        "app" => Json.string(),
        "status" => Json.check(&(&1 in ~w(visible timeout error)), "visible, timeout or error"),
        "within" => Json.integer(1),
        "waited_ms" => Json.integer(0),
        "attempts" => Json.integer(1)
      },
      optional: %{"stalled_at" => Json.string(), "reason" => Json.string()}
    )
  end

  # A retry the runner made inside the step: a navigation made again after a
  # network error, or a page reloaded because its app's boot gate did not fire.
  defp retry(map, path) do
    {retry, problems} =
      plain(map, path, ~w(kind app reason),
        required: %{
          "kind" =>
            Json.check(&(&1 in Step.retry_kinds()), Enum.join(Step.retry_kinds(), " or ")),
          "app" => Json.string(),
          "reason" => Json.string()
        },
        optional: %{}
      )

    case retry && Measurement.secrets(retry["reason"]) do
      kinds when kinds in [nil, []] ->
        {retry, problems}

      kinds ->
        {nil, ["#{path}.reason: holds a token-shaped value (#{Enum.join(kinds, ", ")})"]}
    end
  end

  # What a step that did not pass showed when it stopped: a screenshot written
  # beside the manifest, the whole page's accessibility snapshot and its path,
  # each measured or unmeasured with its reason.
  defp failure(map, path) do
    reads = [{"screenshot", :file}, {"a11y", :text}, {"url", :url}]
    problems = Json.unknown_keys(map, Enum.map(reads, &elem(&1, 0)), path)

    {value, problems} =
      Enum.reduce(reads, {%{}, problems}, fn {key, kind}, {acc, problems} ->
        case Map.fetch(map, key) do
          {:ok, value} ->
            {read, p} = Measurement.read(kind, value, "#{path}.#{key}")
            {Map.put(acc, key, read), problems ++ p}

          :error ->
            {acc, problems ++ ["#{path}.#{key}: missing"]}
        end
      end)

    {if(problems == [], do: value), problems}
  end

  # A request the step made, as the runner captured it: from the browser's network
  # events (`"network"`) or from the page's own record of its requests (`"page"`).
  defp request(map, path) do
    plain(
      map,
      path,
      ~w(app method route operation operation_type status duration_ms source node trace_id server),
      required: %{
        "app" => Json.string(),
        "method" => Json.string(),
        "route" => Json.string(),
        "source" => Json.check(&(&1 in ~w(network page)), "network or page")
      },
      optional: %{
        "operation" => Json.string(),
        "operation_type" =>
          Json.check(&(&1 in ~w(query mutation subscription)), "query, mutation or subscription"),
        "status" => Json.integer(0),
        "duration_ms" => Json.check(&(is_number(&1) and &1 >= 0), "a non-negative number"),
        "node" => Json.integer(0),
        "trace_id" => trace_id(),
        "server" => Json.object(&server_span/2)
      }
    )
  end

  # The server's span for a request, as the runner read it from the app's spans:
  # its own trace and span ids. The runner records it only once it found the span.
  defp server_span(map, path) do
    plain(map, path, ~w(trace_id span_id),
      required: %{"trace_id" => trace_id(), "span_id" => span_id()},
      optional: %{}
    )
  end

  @trace_id ~r/\A[0-9a-f]{32}\z/
  @span_id ~r/\A[0-9a-f]{16}\z/

  defp trace_id,
    do:
      Json.check(
        &(is_binary(&1) and &1 =~ @trace_id and &1 != String.duplicate("0", 32)),
        "a W3C trace id (32 lowercase hex characters, not all zero)"
      )

  defp span_id,
    do:
      Json.check(
        &(is_binary(&1) and &1 =~ @span_id and &1 != String.duplicate("0", 16)),
        "a W3C span id (16 lowercase hex characters, not all zero)"
      )

  defp har(map, path) do
    record(map, path, %{}, ~w(file sha256),
      file: Json.check(&(is_binary(&1) and Path.basename(&1) == &1 and &1 != ""), "a file name"),
      sha256: Json.digest()
    )
  end

  defp expectation(map, path) do
    plain(map, path, ~w(node type status),
      required: %{
        "node" => Json.integer(0),
        "type" =>
          Json.check(
            &(&1 in @expectation_types),
            Enum.join(@expectation_types, ", ")
          ),
        "status" => Json.check(&(&1 in ~w(passed failed not_run)), "passed, failed or not_run")
      },
      optional: %{}
    )
  end

  # An audit entry: the row action or submit it is about, and either the audit rows
  # the host proved it by, or why it could not say.
  defp audit(map, path) do
    common = %{
      "resource" => Json.string(),
      "action" => Json.string(),
      "record" => Json.string(),
      "status" => Json.check(&(&1 in ~w(measured unmeasured)), "measured or unmeasured")
    }

    case map["status"] do
      "unmeasured" ->
        plain(map, path, ~w(resource action record status reason detail),
          required:
            Map.put(
              common,
              "reason",
              Json.check(&(&1 in Measurement.reasons()), Enum.join(Measurement.reasons(), ", "))
            ),
          optional: %{
            "detail" =>
              Json.check(
                &(is_binary(&1) and &1 != "" and Measurement.secrets(&1) == []),
                "a non-empty string holding no token-shaped value"
              )
          }
        )

      _measured ->
        plain(map, path, ~w(resource action record status rows),
          required:
            Map.put(
              common,
              "rows",
              Json.check(&non_empty_strings?/1, "a non-empty list of row ids")
            ),
          optional: %{}
        )
    end
  end

  defp non_empty_strings?(list),
    do: is_list(list) and list != [] and Enum.all?(list, &(is_binary(&1) and &1 != ""))

  # Reads a map with string keys: each required key with its reader, each optional
  # key present with its, and no other key.
  defp plain(map, path, known, required: required, optional: optional) do
    problems =
      Json.unknown_keys(map, known, path) ++
        Enum.flat_map(required, fn {key, read} -> elem(Json.field(map, key, path, read), 1) end) ++
        Enum.flat_map(optional, fn {key, read} ->
          if Map.has_key?(map, key), do: elem(read.(map[key], "#{path}.#{key}"), 1), else: []
        end)

    {if(problems == [], do: map), problems}
  end

  defp optional(map, key, default, read, path) do
    case Map.fetch(map, key) do
      {:ok, value} -> read.(value, "#{path}.#{key}")
      :error -> {default, []}
    end
  end

  defp task(map, path) do
    record(map, path, %{}, ~w(process task state subject instance),
      process: Json.string(),
      task: Json.string(),
      state: Json.enum([:waiting, :completed]),
      subject: Json.string(),
      instance: Json.string()
    )
  end

  defp shown(%{"type" => "section"} = map, path), do: shown(map, path, ~w(type section))
  defp shown(%{"type" => "field"} = map, path), do: shown(map, path, ~w(type in field))

  defp shown(map, path),
    do: {nil, ["#{path}: expected a section or a field shown, got #{inspect(map)}"]}

  defp shown(map, path, keys) do
    problems =
      Json.unknown_keys(map, keys, path) ++
        for key <- keys,
            not (is_binary(map[key]) and map[key] != ""),
            do: "#{path}.#{key}: expected a non-empty string, got #{inspect(map[key])}"

    {if(problems == [], do: map), problems}
  end

  defp bound(map, path) do
    problems =
      for {key, value} <- Enum.sort(map),
          not (is_binary(value) and value != ""),
          do: "#{path}.#{key}: expected a non-empty string, got #{inspect(value)}"

    {if(problems == [], do: map), problems}
  end

  defp step_record(map, path) do
    record(
      map,
      path,
      %Step{},
      ~w(name actor label status attempts cursor correlation_id span_ids figures error),
      name: Json.string(),
      actor: Json.string(),
      label: Json.nullable(Json.string()),
      status: Json.enum(Step.statuses()),
      attempts: Json.integer(1),
      cursor: Json.nullable(Json.object(&cursor/2)),
      correlation_id: Json.nullable(Json.string()),
      span_ids: Json.list(Json.string()),
      figures: Json.list(Json.object(&figure/2)),
      error: Json.nullable(Json.string())
    )
  end

  defp cursor(map, path) do
    with {%{from: from, to: to} = cursor, []} <-
           record(map, path, %{}, ~w(from to), from: Json.integer(0), to: Json.integer(0)) do
      if from <= to,
        do: {cursor, []},
        else: {nil, ["#{path}: from (#{from}) is after to (#{to})"]}
    end
  end

  defp figure(map, path) do
    {a11y, a11y_problems} =
      optional(map, "a11y", nil, &Measurement.read(:text, &1, &2), path)

    case figure_record(Map.delete(map, "a11y"), path) do
      {%Figure{} = figure, []} when a11y_problems == [] -> {%{figure | a11y: a11y}, []}
      {_figure, problems} -> {nil, problems ++ a11y_problems}
    end
  end

  defp figure_record(map, path) do
    record(
      map,
      path,
      %Figure{},
      ~w(name file file_sha256 raster_sha256 width height settled highlight),
      name: Json.string(),
      file: Json.check(&file_name?/1, "a plain file name (no directory, not hidden)"),
      file_sha256: Json.digest(),
      raster_sha256: Json.nullable(Json.digest()),
      width: Json.nullable(Json.integer(1)),
      height: Json.nullable(Json.integer(1)),
      settled: Json.boolean(),
      highlight: Json.nullable(Json.object(&bbox/2))
    )
  end

  defp bbox(map, path) do
    record(map, path, %{}, ~w(x y width height),
      x: Json.check(&is_number/1, "a number"),
      y: Json.check(&is_number/1, "a number"),
      width: Json.check(&(is_number(&1) and &1 > 0), "a number > 0"),
      height: Json.check(&(is_number(&1) and &1 > 0), "a number > 0")
    )
  end

  # Reads each `key: reader` of `map` into `into`, a struct or a map.
  defp record(map, path, into, known, readers) do
    reads =
      Enum.map(readers, fn {key, read} ->
        {key, Json.field(map, Atom.to_string(key), path, read)}
      end)

    problems =
      Json.unknown_keys(map, known, path) ++ Enum.flat_map(reads, fn {_, {_, p}} -> p end)

    value = Enum.reduce(reads, into, fn {key, {value, _}}, acc -> Map.put(acc, key, value) end)
    {if(problems == [], do: value), problems}
  end

  defp file_name?(name),
    do:
      is_binary(name) and name != "" and Path.basename(name) == name and
        not String.starts_with?(name, ".")

  @doc "The figure's key in a lock: `\"<step>.<figure>\"`."
  @spec figure_key(Step.t() | String.t(), Figure.t() | String.t()) :: String.t()
  def figure_key(%Step{name: step}, figure), do: figure_key(step, figure)
  def figure_key(step, %Figure{name: figure}), do: figure_key(step, figure)
  def figure_key(step, figure) when is_binary(step) and is_binary(figure), do: "#{step}.#{figure}"
end
