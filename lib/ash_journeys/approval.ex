defmodule AshJourneys.Approval do
  @moduledoc """
  Publishing a run: the checks `mix ash_journeys.approve` makes, and what it writes.

  `approve/4` publishes every journey and locale of one run, or none of them. The
  run is approvable only from CI (`AshJourneys.CiJob`): its id is
  `ci-<CI run id>`, its manifests record one commit, and the CI job that walked the
  journeys concluded `success` on its first attempt, on that commit's tree.
  Cancelled sibling jobs, or a cancelled run, do not stop it. A candidate is
  approvable only when all of these hold too (`check/4`):

    * its manifest reads (`AshJourneys.Manifest.read/1`) and sits in the run,
      journey and locale directory it names;
    * it ran the current declaration: its declaration hash and version are those of
      the journey as declared now, in one of the journey's locales;
    * the run passed with no retries, and every declared step is recorded, in order,
      as the persona the declaration names, passed on its first attempt with no
      retry inside it (`AshJourneys.Manifest.Step`'s `retries`), with its cursor
      window;
    * a step that expects a trace recorded one: a correlation id and its span ids;
    * a step that submits a form `as:` a binding recorded the record it bound, and
      records no binding it does not declare;
    * a step that expects a process task (`expect task:`) recorded that task, in
      the state it expects, and records no task it does not expect;
    * a step that expects the page to show sections or fields (`expect shows:`)
      recorded each as shown, and records nothing shown it does not expect, so a
      runner that does not check them cannot pass the step;
    * every declared figure, and nothing else, was captured on a settled page, with
      its raster measured, its highlight box when it declares a highlight, and a
      file whose bytes and pixels hash to what the manifest says;
    * it ran on the browser build the lock pins (`AshJourneys.Lock`), unless the
      journey is one the host proves outside the CI walk
      (`AshJourneys.Lock.outside_the_ci_walk?/1`): its run may use another build,
      which its lock entry records;
    * the texts it recorded (`AshJourneys.Manifest`'s `texts`) are what the
      journey's text and labels resolve to now (`AshJourneys.L10n.texts/3`), so
      no page names a label its figures do not show;
    * in a locale other than the one the msgids are written in
      (`AshJourneys.L10n.source_locale/0`), its texts are in its own language: no
      prose text (title, goal, outcome, a `say` or `note`) is what the source
      language says there, around the labels the run showed, and not every `ui/1`
      label is the source language's. A text the run did not record, or a source
      text that does not resolve, leaves its language unmeasured.

  A candidate missing any of these is refused, with every reason. Nothing that was
  not measured counts as passing.

  ## What approval writes

  Each candidate's manifest and figures are copied byte for byte to
  `priv/journeys/<locale>/<journey>/`, replacing what was there, and its lock entry
  records their exact hashes and the CI job the run came from. A candidate is
  **kept** instead, leaving the approved run in place, when that run already
  proves the same declaration on the same build, the lock records the CI job it
  came from, with `tours: true` it checked its tours (`tours_problems/2`), and
  every figure's raster matches it within the lock's tolerance:
  re-shooting an unchanged journey then changes no committed file. A run that
  resolved any text differently is approved whole instead. Approval never
  mixes figures from two runs, and never records a hash its files do not have.

  Each result `approve/4` returns also carries the candidate's manifest and its
  directory in the run, so a caller can record the run further after the
  approval (`AshJourneys.Publish` does).
  """

  alias AshJourneys.{CiJob, Info, Json, L10n, Lock, Manifest, Pending, Purpose, Raster, Run}
  alias AshJourneys.Manifest.{Figure, Step}

  @typedoc "How a figure compares with the approved run's."
  @type comparison ::
          :unchanged
          | :added
          | :removed
          | {:within_tolerance, Raster.diff()}
          | {:changed, Raster.diff() | String.t()}

  @typedoc "What approval did with one candidate."
  @type result :: %{
          journey: String.t(),
          locale: String.t(),
          outcome: :approved | :kept,
          figures: [{String.t(), comparison()}],
          manifest: Manifest.t(),
          dir: Path.t()
        }

  @doc """
  Approves run `run_id` under the project root `root` against the journeys
  `declared` (`AshJourneys.Lock.declared/1`). Writes nothing unless the run's CI
  job and every candidate are approvable.

  `opts[:ci]` (required) looks up the CI job of the run (`t:AshJourneys.CiJob.lookup/0`;
  `mix ash_journeys.approve` passes `AshJourneys.CiJob.fetch/4`). It is called once,
  with the CI run id the run id names and the commit the run's manifests record.
  `opts[:manifest_opts]` are the `AshA2ui.Manifest` options the surfaces render
  with, for resolving the journeys' labels (`check/4`). `opts[:tours]` (off by
  default) requires that the run checked the journeys' tours (`check/4`).
  """
  @spec approve(Path.t(), String.t(), Lock.declared(), keyword()) ::
          {:ok,
           %{run: String.t(), ci: CiJob.t(), pinned: Lock.build() | nil, results: [result()]}}
          | {:error, [String.t()]}
  def approve(root, run_id, declared, opts \\ []) do
    with {:ok, lock} <- Lock.read(root),
         {:ok, candidates} <- Run.load(root, run_id),
         {:ok, ci} <- approvable(run_id, candidates, declared, lock, opts) do
      # The pin is the CI walk's: it is seeded only from a journey the walk
      # proves, never from one proved outside the walk — an ordering-dependent
      # headless pin would refuse every browser journey forever.
      run_build = candidates |> hd() |> Map.fetch!(:manifest) |> build()

      pin_build =
        case Enum.find(candidates, &(not Lock.outside_the_ci_walk?(&1.journey))) do
          nil -> nil
          candidate -> build(candidate.manifest)
        end

      tours? = Keyword.get(opts, :tours, false)
      results = Enum.map(candidates, &decide(root, &1, lock, run_build, declared, tours?))
      journeys = Enum.reduce(results, lock.journeys, &record(root, &1, ci, &2))
      Lock.write!(%{lock | browser: lock.browser || pin_build, journeys: journeys}, root)

      {:ok,
       %{
         run: run_id,
         ci: ci,
         pinned: if(lock.browser, do: nil, else: pin_build),
         results:
           Enum.map(
             results,
             &(Map.drop(&1, [:candidate])
               |> Map.put(:manifest, &1.candidate.manifest)
               |> Map.put(:dir, &1.candidate.dir))
           )
       }}
    end
  end

  defp approvable(run_id, candidates, declared, lock, opts) do
    builds =
      for %{manifest: %Manifest{} = manifest} <- candidates, uniq: true, do: build(manifest)

    mixed =
      if length(builds) > 1,
        do: [
          "the run mixes browser builds (#{Enum.map_join(builds, ", ", &describe/1)}); figures come from one build"
        ],
        else: []

    {ci, ci_problems} = ci_job(run_id, candidates, opts)

    case ci_problems ++ mixed ++ Enum.flat_map(candidates, &check(&1, declared, lock, opts)) do
      [] -> {:ok, ci}
      problems -> {:error, problems}
    end
  end

  # The run's CI job, and every reason it does not let the run be approved. A run
  # whose job could not be looked up is not approvable: a lookup that fails is a
  # problem, never a pass.
  defp ci_job(run_id, candidates, opts) do
    commits = for %{manifest: %Manifest{commit: commit}} <- candidates, uniq: true, do: commit

    with {:ok, lookup} <- lookup(opts),
         {:ok, ci_run} <- CiJob.run_id(run_id),
         {:ok, commit} <- one_commit(commits),
         {:ok, %CiJob{} = job} <- lookup.(ci_run, commit) do
      {job, CiJob.problems(job, run_id)}
    else
      {:error, problems} when is_list(problems) and problems != [] -> {nil, problems}
      {:error, :no_manifest} -> {nil, []}
      other -> {nil, ["the CI lookup answered #{inspect(other)}, not a CI job"]}
    end
  end

  defp lookup(opts) do
    case Keyword.fetch(opts, :ci) do
      {:ok, lookup} when is_function(lookup, 2) ->
        {:ok, lookup}

      _missing ->
        {:error, ["no CI lookup was given (opts[:ci]); a run is approved only from its CI job"]}
    end
  end

  # With no manifest that reads, the candidates' own problems say why.
  defp one_commit([]), do: {:error, :no_manifest}
  defp one_commit([commit]), do: {:ok, commit}

  defp one_commit(commits),
    do:
      {:error,
       [
         "the run's manifests record #{length(commits)} commits (#{Enum.join(commits, ", ")}); " <>
           "one CI job tests one commit"
       ]}

  defp decide(root, candidate, lock, build, declared, tours?) do
    manifest = candidate.manifest
    figures = compare(root, candidate, lock)
    approved = get_in(lock.journeys, [manifest.journey, manifest.locale])
    approved_manifest = approved && approved_manifest(root, manifest)

    kept? =
      approved != nil and approved.hash == manifest.declaration_hash and approved.browser == build and
        CiJob.problems(approved.ci, approved.run) == [] and
        same_texts?(approved_manifest, manifest) and
        checked_tours?(approved_manifest, declared[manifest.journey], tours?) and
        Enum.all?(figures, fn {_key, comparison} -> unchanged?(comparison) end)

    %{
      journey: manifest.journey,
      locale: manifest.locale,
      outcome: if(kept?, do: :kept, else: :approved),
      figures: figures,
      candidate: candidate
    }
  end

  # The approved run's manifest, or `nil` when it does not read.
  defp approved_manifest(root, manifest) do
    dir = Lock.approved_dir(root, manifest.locale, manifest.journey)

    case Manifest.read(Path.join(dir, Manifest.file_name())) do
      {:ok, approved} -> approved
      {:error, _problems} -> nil
    end
  end

  defp same_texts?(%Manifest{texts: texts}, manifest), do: texts == manifest.texts
  defp same_texts?(nil, _manifest), do: false

  # With `tours: true`, the approved run is kept only when it checked its tours too: a
  # run approved before tours were checked is replaced by one that checked them, even
  # with the same figures, or a reader's tour would rest on a run that never played it.
  defp checked_tours?(_approved, _journey, false), do: true
  defp checked_tours?(_approved, nil, true), do: false

  defp checked_tours?(%Manifest{} = approved, %{ir: ir}, true),
    do: tours_problems(approved, ir) == []

  defp unchanged?(:unchanged), do: true
  defp unchanged?({:within_tolerance, _diff}), do: true
  defp unchanged?(_comparison), do: false

  defp record(_root, %{outcome: :kept}, _ci, journeys), do: journeys

  defp record(root, %{candidate: %{manifest: manifest, dir: dir}}, ci, journeys) do
    target = Lock.approved_dir(root, manifest.locale, manifest.journey)
    File.rm_rf!(target)
    File.mkdir_p!(target)

    manifest_bytes = File.read!(Path.join(dir, Manifest.file_name()))
    File.write!(Path.join(target, Manifest.file_name()), manifest_bytes)

    figures =
      for %Step{figures: figures} = step <- manifest.steps,
          %Figure{} = figure <- figures,
          into: %{} do
        File.cp!(Path.join(dir, figure.file), Path.join(target, figure.file))

        {Manifest.figure_key(step, figure),
         Map.take(figure, [:file, :file_sha256, :raster_sha256, :width, :height])}
      end

    entry = %{
      run: manifest.run_id,
      commit: manifest.commit,
      version: manifest.version,
      hash: manifest.declaration_hash,
      environment: manifest.environment,
      browser: build(manifest),
      ci: ci,
      manifest_sha256: Json.sha256(manifest_bytes),
      figures: figures
    }

    Map.update(
      journeys,
      manifest.journey,
      %{manifest.locale => entry},
      &Map.put(&1, manifest.locale, entry)
    )
  end

  @doc "The browser build a manifest ran on: its name and version."
  @spec build(Manifest.t()) :: Lock.build()
  def build(%Manifest{browser: browser}), do: Map.take(browser, [:name, :version])

  @doc "A build as `name version`."
  @spec describe(Lock.build()) :: String.t()
  def describe(%{name: name, version: version}), do: "#{name} #{version}"

  @doc """
  Every reason candidate cannot be approved against `declared` and `lock`, each
  prefixed with its journey and locale. `[]` when it can.

  `opts[:manifest_opts]` are the `AshA2ui.Manifest` options the surfaces render
  with, for the text checks. `texts: false` leaves the text checks (the texts are
  current, and in the run's language) out, for a caller that makes its own.
  `tours: true` adds `tours_problems/2`: every step of the main persona on a surface
  must record `tour_checked: true`, for a project whose runs check tours.
  """
  @spec check(Run.candidate(), Lock.declared(), Lock.t(), keyword()) :: [String.t()]
  def check(%{journey: journey, locale: locale} = candidate, declared, lock, opts \\ []) do
    problems =
      case candidate do
        %{problems: [_ | _] = problems} ->
          problems

        %{manifest: %Manifest{} = manifest} ->
          manifest_problems(manifest, candidate.dir, declared, lock, opts)
      end

    Enum.map(problems, &"#{journey}/#{locale}: #{&1}")
  end

  @doc """
  Every reason the run `manifest`, whose figures are in `dir`, cannot be approved
  against `declared` and `lock`, unprefixed. A run of a journey whose purposes do
  not include `:docs` is never approved: its one reason is
  `AshJourneys.Purpose.refusal/1`'s. Nor is a run of a pending journey: its one
  reason is `AshJourneys.Pending.refusal/1`'s. `check/4` is this for a candidate;
  `AshJourneys.Lock.verify/6` asks it of an approved run. Options are
  `check/4`'s.
  """
  @spec manifest_problems(Manifest.t(), Path.t(), Lock.declared(), Lock.t(), keyword()) ::
          [String.t()]
  def manifest_problems(manifest, dir, declared, lock, opts) do
    case declared[manifest.journey] do
      nil ->
        ["no configured module declares journey #{manifest.journey}"]

      %{ir: ir} = journey ->
        case Purpose.refusal(ir) || Pending.refusal(ir) do
          nil -> documentation_problems(manifest, dir, journey, lock, opts)
          reason -> [reason]
        end
    end
  end

  # Why a run of a documentation journey cannot be approved.
  defp documentation_problems(manifest, dir, %{ir: ir, hash: hash} = journey, lock, opts) do
    manifest_opts = Keyword.get(opts, :manifest_opts, [])

    texts =
      if Keyword.get(opts, :texts, true) and manifest.locale in ir["locales"],
        do:
          texts_problems(manifest, journey, manifest_opts) ++
            language_problems(manifest, journey, manifest_opts),
        else: []

    run_problems(manifest, ir, hash, lock) ++
      steps_problems(manifest, ir, dir) ++
      texts ++ if(Keyword.get(opts, :tours, false), do: tours_problems(manifest, ir), else: [])
  end

  @doc """
  Every step of `ir`'s main persona (the first it declares) on a surface that
  `manifest` does not record as `tour_checked: true`, one line each: a run that
  did not check the tours a reader will be shown of it. `check/4` asks it with
  `tours: true`. `[]` when every such step was checked.
  """
  @spec tours_problems(Manifest.t(), map()) :: [String.t()]
  def tours_problems(%Manifest{steps: steps}, %{"personas" => [%{"name" => main} | _]} = ir) do
    checked = Map.new(steps, &{&1.name, &1.tour_checked})

    for %{"as" => ^main, "surface" => surface, "name" => name} <- ir["steps"],
        surface != nil,
        checked[name] != true do
      "step #{name}: the run did not check its tour of surface #{surface} " <>
        "(tour_checked is #{inspect(checked[name])}); run it with the tours checked"
    end
  end

  def tours_problems(_manifest, _ir), do: []

  @doc """
  How the texts `manifest` recorded differ from what `journey`'s text resolves to
  now in its locale (`AshJourneys.L10n.texts/3`), one line per text. `[]` when
  they are the same.
  """
  @spec texts_problems(Manifest.t(), %{module: module(), ir: map()}, keyword()) :: [String.t()]
  def texts_problems(%Manifest{texts: recorded, locale: locale}, journey, manifest_opts) do
    case L10n.texts(journey, locale, manifest_opts) do
      {:ok, ^recorded} ->
        []

      {:ok, now} ->
        for key <- Enum.sort(Enum.uniq(Map.keys(recorded) ++ Map.keys(now))),
            recorded[key] != now[key] do
          "text #{key} was #{inspect(recorded[key])} in the run, and is now #{inspect(now[key])}; " <>
            "run it again"
        end

      {:error, problems} ->
        Enum.map(problems, &("text does not resolve: " <> &1))
    end
  end

  # A run outside the source locale whose prose reads as the source language says it
  # (around the labels the run showed), or whose every ui/1 label is the source
  # language's, was not run in its locale. A text it did not record, or a source text
  # that does not resolve, is a problem: its language was not measured.
  defp language_problems(%Manifest{locale: locale, texts: recorded}, journey, manifest_opts) do
    source = L10n.source_locale()

    if Info.gettext_locale(journey.module, locale) ==
         Info.gettext_locale(journey.module, source) do
      []
    else
      with {:ok, source_texts} <- L10n.texts(journey, source, manifest_opts),
           [] <- unrecorded(source_texts, recorded),
           {:ok, prose} <- L10n.prose(journey, source, recorded) do
        same_prose =
          for {key, text} <- Enum.sort(prose), recorded[key] == text do
            "text #{key} is #{inspect(text)}, as #{source} says it; " <>
              "a run in #{locale} records its text in #{locale}"
          end

        labels = for {key, text} <- Enum.sort(source_texts), label?(key), do: {key, text}

        same_labels =
          if labels != [] and Enum.all?(labels, fn {key, text} -> recorded[key] == text end),
            do: [
              "every ui label is as #{source} labels it " <>
                "(#{Enum.map_join(labels, ", ", fn {key, text} -> "#{key} #{inspect(text)}" end)}); " <>
                "a run in #{locale} records its labels in #{locale}"
            ],
            else: []

        same_prose ++ same_labels
      else
        [_ | _] = unrecorded ->
          unrecorded

        {:error, problems} ->
          Enum.map(
            problems,
            &"its #{source} text does not resolve, so its language was not measured: #{&1}"
          )
      end
    end
  end

  defp unrecorded(source_texts, recorded) do
    for {key, _text} <- Enum.sort(source_texts), not is_binary(recorded[key]) do
      "text #{key} was not recorded, so its language was not measured"
    end
  end

  defp label?(key), do: match?([_step, "ui", _name], String.split(key, "."))

  defp run_problems(manifest, ir, hash, lock) do
    locale_problems(manifest, ir) ++
      declaration_problems(manifest, ir, hash) ++
      Enum.filter(
        [
          manifest.status != :passed && "the run #{manifest.status}",
          manifest.retries > 0 &&
            "the run needed #{manifest.retries} retr#{if manifest.retries == 1, do: "y", else: "ies"}; " <>
              "only a pass on the first attempt is approvable",
          # The pin is the CI browser walk's; a journey proved outside it
          # (`AshJourneys.Lock.outside_the_ci_walk?/1`) is approved on whatever
          # build its run used, which its entry records.
          (lock.browser != nil and build(manifest) != lock.browser and
             not Lock.outside_the_ci_walk?(manifest.journey)) &&
            "the run is from #{describe(build(manifest))}, but the lock pins #{describe(lock.browser)}"
        ],
        &is_binary/1
      )
  end

  @doc """
  Why `manifest` is not a run of the journey declared as `ir` with hash `hash`: it
  ran another declaration or version, so its steps cannot be checked against
  `ir`. `[]` when it ran this one.
  """
  @spec declaration_problems(Manifest.t(), map(), String.t()) :: [String.t()]
  def declaration_problems(manifest, ir, hash) do
    Enum.filter(
      [
        manifest.declaration_hash != hash &&
          "the run proves declaration #{short(manifest.declaration_hash)}, but the journey is now " <>
            "#{short(hash)}; run it again",
        manifest.version != ir["version"] &&
          "the run is of version #{manifest.version}, but the journey is at version #{ir["version"]}"
      ],
      &is_binary/1
    )
  end

  @doc "Why `manifest` is not in a locale the journey declared as `ir` declares. `[]` when it is."
  @spec locale_problems(Manifest.t(), map()) :: [String.t()]
  def locale_problems(manifest, ir) do
    if manifest.locale in ir["locales"],
      do: [],
      else: [
        "the journey is not declared in locale #{manifest.locale} (it declares #{Enum.join(ir["locales"], ", ")})"
      ]
  end

  @doc """
  Every reason the steps `manifest` recorded do not measure the steps `ir` declares,
  unprefixed: each declared step recorded, in order, as the persona the declaration
  names, passed on its first attempt, with its cursor window, and with a correlation
  id and span ids where it expects a trace. `[]` when every step was measured.

  `figures` says how the declared figures are checked:

    * a directory: every declared figure, and nothing else, captured on a settled
      page and measured, and its file in that directory hashing to what the manifest
      says (`manifest_problems/5` passes the run's own directory);
    * `:recorded`: the same, from what the manifest records, without reading files;
    * `:none`: not at all, for an `:operated` run, which records no figures.

  An evidence sink, which receives a manifest and no directory, checks a run with
  this before it records it.

  ## An operated run, proven by its deployment

  `opts[:proof]` is the host's proof of an `:operated` run: what the deployment the
  run drove found it recorded itself, as `[{step, correlation_id}]` in the order the
  steps ran, one entry per step it proved. A runner against a live deployment
  cannot read that deployment's spans, and nothing it reports is taken on trust, so
  with a proof:

    * a step that expects a trace is measured only by its proof entry. The
      correlation id and span ids the runner recorded are diagnosis, neither needed
      nor read;
    * no step is asked for a cursor window: the window is over the run's own
      spans, and a runner against a deployment reads none;
    * a step the proof names must be one the run recorded, once, in the order the
      run recorded them, and no two steps share a correlation id;
    * the run must record `started_at` and `finished_at`, which the host sets from
      its own clock, and no figures.

  A proof is taken only for an `:operated` run, and an `:operated` run is judged
  only with one: without `opts[:proof]`, its proof is empty, so each step that
  expects a trace is unmeasured.

  A run of a pending journey (`AshJourneys.Pending`) is never judged: its one
  problem is `AshJourneys.Pending.refusal/1`'s.
  """
  @spec steps_problems(Manifest.t(), map(), Path.t() | :recorded | :none, keyword()) ::
          [String.t()]
  def steps_problems(manifest, ir, figures, opts \\ []) do
    case {Pending.refusal(ir), Keyword.fetch(opts, :proof), manifest.environment} do
      {reason, _proof, _environment} when is_binary(reason) -> [reason]
      {nil, :error, :operated} -> proven_steps(manifest, ir, figures, [])
      {nil, :error, _environment} -> measured_steps(manifest, ir, figures, :recorded)
      {nil, {:ok, proof}, _environment} -> proven_steps(manifest, ir, figures, proof)
    end
  end

  defp proven_steps(%Manifest{environment: :operated} = manifest, ir, figures, proof) do
    case proof_shape(proof) do
      [] ->
        clock_problems(manifest) ++
          operated_figures(manifest) ++
          proof_problems(manifest, proof) ++
          measured_steps(manifest, ir, figures, Map.new(proof))

      malformed ->
        malformed
    end
  end

  defp proven_steps(%Manifest{environment: environment}, _ir, _figures, _proof),
    do: [
      "a host proof is taken only for an :operated run; a #{environment} run is measured " <>
        "by the trace it recorded"
    ]

  defp proof_shape(proof) when is_list(proof) do
    for entry <- proof, not proof_entry?(entry) do
      "the host proof has #{inspect(entry)}, not {step, correlation id} as two non-empty " <>
        "strings, so it proves nothing"
    end
  end

  defp proof_shape(proof),
    do: [
      "the host proof is #{inspect(proof)}, not a list of {step, correlation id}, so it " <>
        "proves nothing"
    ]

  defp proof_entry?({step, id}),
    do: is_binary(step) and step != "" and is_binary(id) and id != ""

  defp proof_entry?(_entry), do: false

  defp clock_problems(manifest) do
    clock =
      for {key, nil} <- [started_at: manifest.started_at, finished_at: manifest.finished_at] do
        "the run records no #{key}; an :operated run is dated by its deployment's clock"
      end

    case manifest do
      %{started_at: %DateTime{} = started, finished_at: %DateTime{} = finished} ->
        if DateTime.compare(finished, started) == :lt,
          do: [
            "the run finished at #{DateTime.to_iso8601(finished)}, before it started at " <>
              DateTime.to_iso8601(started)
          ],
          else: clock

      _manifest ->
        clock
    end
  end

  defp operated_figures(manifest) do
    if Enum.any?(manifest.steps, &(&1.figures != [])),
      do: ["an :operated run records no figures; figures come only from a seeded world"],
      else: []
  end

  # Each proven step is one the run recorded, proven once, in the order the run
  # recorded them, by a correlation id of its own.
  defp proof_problems(manifest, proof) do
    recorded = Enum.map(manifest.steps, & &1.name)
    proven = Enum.map(proof, &elem(&1, 0))

    unrecorded =
      for step <- Enum.uniq(proven), step not in recorded do
        "the host proves step #{step}, which the run did not record"
      end

    twice =
      for step <- Enum.uniq(proven -- Enum.uniq(proven)) do
        "the host proves step #{step} more than once; a step is proven by one correlation id"
      end

    in_run = Enum.uniq(Enum.filter(proven, &(&1 in recorded)))
    run_order = Enum.filter(recorded, &(&1 in in_run))

    order =
      if twice == [] and in_run != run_order,
        do: [
          "the host proves steps in the order #{Enum.join(in_run, ", ")}, but the run " <>
            "recorded them as #{Enum.join(run_order, ", ")}"
        ],
        else: []

    shared =
      proof
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.filter(fn {_id, steps} -> length(Enum.uniq(steps)) > 1 end)
      |> Enum.sort()
      |> Enum.map(fn {id, steps} ->
        "steps #{Enum.join(Enum.uniq(steps), ", ")} are proven by one correlation id " <>
          "#{id}; each step is proven by its own"
      end)

    unrecorded ++ twice ++ order ++ shared
  end

  # `trace` is `:recorded` (a trace is the correlation id and span ids the run
  # recorded) or the host's proof by step name (a trace is the host's entry).
  defp measured_steps(manifest, ir, figures, trace) do
    declared = Enum.map(ir["steps"], & &1["name"])
    recorded = Enum.map(manifest.steps, & &1.name)
    steps = Map.new(ir["steps"], &{&1["name"], &1})

    sequence =
      cond do
        recorded == declared ->
          []

        Enum.sort(recorded) == Enum.sort(declared) ->
          [
            "the steps were recorded as #{Enum.join(recorded, ", ")}, not in the declared order #{Enum.join(declared, ", ")}"
          ]

        true ->
          Enum.map(declared -- recorded, &"step #{&1} was not recorded") ++
            Enum.map(recorded -- declared, &"step #{&1} is not declared")
      end

    sequence ++
      Enum.flat_map(manifest.steps, fn step ->
        if ir_step = steps[step.name],
          do:
            Enum.map(
              step_problems(step, ir_step, figures, trace),
              &"step #{step.name} #{&1}"
            ),
          else: []
      end)
  end

  @doc """
  Every reason the recorded `step` is not a measured pass of `ir_step`, its
  declaration in the journey's IR: not passed, retried, run as another persona, no
  cursor window, an expected trace not recorded, a record a `submit … as:` binds
  not recorded (or one recorded that it does not bind), an expected process task
  not recorded in the state it expects (or one recorded that it does not expect),
  something it expects the page to show not recorded as shown (or something
  recorded that it does not expect), or a declared figure missing,
  unsettled, unmeasured or not the file it names. `figures` is a directory holding
  the step's figure files, `:recorded` or `:none`, as for `steps_problems/3`.
  Unprefixed; `[]` when it is.
  """
  @spec step_problems(Step.t(), map(), Path.t() | :recorded | :none) :: [String.t()]
  def step_problems(%Step{} = step, ir_step, figures),
    do: step_problems(step, ir_step, figures, :recorded)

  defp step_problems(step, ir_step, figures, trace) do
    traced? =
      Enum.any?(
        ir_step["body"],
        &(&1["type"] == "expect" and (&1["trace"] != [] or &1["one_correlation"]))
      )

    problems =
      [
        step.actor != ir_step["as"] &&
          "ran as #{step.actor}, but the declaration says #{ir_step["as"]}",
        step.status != :passed && "#{step.status}#{if step.error, do: ": " <> step.error}",
        step.attempts != 1 &&
          "took #{step.attempts} attempts; only a pass on the first attempt is approvable",
        step.retries != [] &&
          "retried #{retried(step.retries)} inside the step (flaky); only a pass with no " <>
            "retry is approvable",
        (step.cursor == nil and trace == :recorded) &&
          "recorded no cursor window, so its assertions were not measured",
        traced? && trace_problem(step, trace)
      ]
      |> Enum.filter(&is_binary/1)

    problems ++
      bound_problems(step, ir_step) ++
      tasks_problems(step, ir_step) ++
      shown_problems(step, ir_step) ++
      awaits_problems(step, ir_step) ++
      requests_problems(step, ir_step) ++ figures_problems(step, ir_step, figures)
  end

  defp retried(retries) do
    retries
    |> Enum.frequencies_by(& &1["kind"])
    |> Enum.sort()
    |> Enum.map_join(" and ", fn {kind, n} -> "#{n} #{kind}#{if n == 1, do: "", else: "s"}" end)
  end

  # Every `await` of the step is recorded as visible within its bound, and nothing
  # else is.
  defp awaits_problems(step, ir_step) do
    declared =
      for {%{"type" => "await"} = await, node} <- Enum.with_index(ir_step["body"]),
          do: {node, await}

    recorded = Map.new(step.awaits, &{&1["node"], &1})

    Enum.flat_map(declared, fn {node, %{"within" => within} = await} ->
      what = "awaits #{await["kind"]} #{await["binding"]}"

      case recorded[node] do
        nil ->
          ["#{what} but recorded no measurement of it, so it was not measured"]

        %{"status" => "visible", "waited_ms" => waited} when waited <= within ->
          []

        %{"status" => "visible", "waited_ms" => waited} ->
          ["#{what} within #{within} ms but it took #{waited} ms"]

        %{"status" => status} = measured ->
          ["#{what} but it ended #{status}#{stalled(measured)}"]
      end
    end) ++
      for node <- Map.keys(recorded) -- Enum.map(declared, &elem(&1, 0)),
          do: "recorded an await at node #{node}, which is not one of its awaits"
  end

  defp stalled(%{"stalled_at" => stage}), do: " (stalled at #{stage})"
  defp stalled(_measured), do: ""

  # Every request the step expects is matched by a request it recorded, and every
  # request recorded for it was answered below 400, as the manifest records the
  # browser saw it: the runner's word that the step passed is not read for it.
  defp requests_problems(step, ir_step) do
    recorded = Enum.group_by(step.requests, & &1["node"])

    for {%{"type" => "request"} = request, node} <- Enum.with_index(ir_step["body"]),
        problem <- [request_problem(describe_request(request), Map.get(recorded, node, []))],
        problem != nil,
        do: problem
  end

  defp request_problem(what, []),
    do: "expects #{what} but recorded no such request, so it was not measured"

  defp request_problem(what, requests) do
    case Enum.find(requests, &(not (is_integer(&1["status"]) and &1["status"] < 400))) do
      nil ->
        nil

      %{"status" => status} when is_integer(status) ->
        "expects #{what} but it was answered #{status}"

      _unanswered ->
        "expects #{what} but no answer to it was recorded, so it was not measured"
    end
  end

  defp describe_request(%{"protocol" => "graphql"} = request),
    do: "GraphQL #{request["operation_type"]} #{request["operation"]}"

  defp describe_request(%{"protocol" => "http"} = request),
    do: "#{request["method"]} #{request["route"]}"

  defp trace_problem(%Step{correlation_id: id, span_ids: [_ | _]}, :recorded) when id != nil,
    do: nil

  defp trace_problem(_step, :recorded),
    do: "expects a trace but recorded no correlation id and span ids, so it was not measured"

  defp trace_problem(%Step{name: name}, proof) when is_map_key(proof, name), do: nil

  defp trace_problem(_step, _proof),
    do:
      "expects a trace but its deployment proved no correlation id for it, so it was not " <>
        "measured"

  # Every record a `submit … as:` binds is recorded, and nothing else is.
  defp bound_problems(step, ir_step) do
    declared = for %{"type" => "submit", "as" => name} <- ir_step["body"], name != nil, do: name
    recorded = Map.keys(step.bound)

    Enum.map(declared -- recorded, fn name ->
      "submits a form as #{name} but recorded no record for it, so the steps after it were not measured"
    end) ++
      Enum.map(recorded -- declared, &"recorded a record for #{&1}, which it does not bind")
  end

  # Every process task the step expects is recorded as found in the state it
  # expects, and nothing else is.
  defp tasks_problems(step, ir_step) do
    declared =
      for %{"type" => "task"} = task <- ir_step["body"],
          do: {task["process"], task["task"], task["state"], task["subject"]}

    recorded =
      for task <- step.tasks,
          do: {task.process, task.task, Atom.to_string(task.state), task.subject}

    Enum.map(declared -- recorded, fn {process, task, state, subject} ->
      "expects task #{task} of #{process} #{state} for #{subject} but recorded no such " <>
        "task, so it was not measured"
    end) ++
      Enum.map(recorded -- declared, fn {process, task, state, subject} ->
        "recorded task #{task} of #{process} #{state} for #{subject}, which it does not expect"
      end)
  end

  # Everything the step's `expect shows:` names is recorded as shown, and
  # nothing else is.
  defp shown_problems(step, ir_step) do
    declared =
      for %{"type" => "shows", "shows" => shows} <- ir_step["body"], shown <- shows, do: shown

    Enum.map(declared -- step.shown, fn shown ->
      "expects the page to show #{describe_shown(shown)} but recorded no such check, so it " <>
        "was not measured"
    end) ++
      Enum.map(step.shown -- declared, fn shown ->
        "recorded that the page showed #{describe_shown(shown)}, which it does not expect"
      end)
  end

  defp describe_shown(%{"type" => "section", "section" => id}), do: "section #{id}"

  defp describe_shown(%{"type" => "field", "in" => within, "field" => name}),
    do: "field #{name} of #{within}"

  defp figures_problems(_step, _ir_step, :none), do: []

  defp figures_problems(step, ir_step, dir) do
    declared =
      for %{"type" => "figure"} = figure <- ir_step["body"],
          into: %{},
          do: {figure["name"], figure}

    recorded = Enum.map(step.figures, & &1.name)

    Enum.map(Map.keys(declared) -- recorded, &"did not capture figure #{&1}") ++
      Enum.map(recorded -- Enum.uniq(recorded), &"captured figure #{&1} twice") ++
      Enum.flat_map(step.figures, fn figure ->
        case declared[figure.name] do
          nil ->
            ["captured figure #{figure.name}, which it does not declare"]

          ir_figure ->
            Enum.map(figure_problems(figure, ir_figure, dir), &"figure #{figure.name} #{&1}")
        end
      end)
  end

  defp figure_problems(%Figure{} = figure, ir_figure, dir) do
    measured =
      [
        not figure.settled && "was captured before the page settled",
        unmeasured?(figure) && "has no raster hash, so it was not measured",
        (ir_figure["highlight"] != nil and figure.highlight == nil) &&
          "declares a highlight but recorded no highlight box",
        (ir_figure["highlight"] == nil and figure.highlight != nil) &&
          "recorded a highlight box but declares no highlight"
      ]
      |> Enum.filter(&is_binary/1)

    if dir == :recorded, do: measured, else: measured ++ file_problems(figure, dir)
  end

  defp unmeasured?(figure),
    do: Enum.any?([figure.raster_sha256, figure.width, figure.height], &is_nil/1)

  defp file_problems(figure, dir) do
    with {:ok, bytes} <- read_figure(dir, figure),
         :ok <- same(Json.sha256(bytes), figure.file_sha256, "its file's sha256"),
         {:ok, raster} <- decode(bytes) do
      if unmeasured?(figure),
        do: [],
        else:
          Enum.reject(
            [dimensions_problem(raster, figure), raster_problem(raster, figure)],
            &is_nil/1
          )
    else
      {:error, problem} -> [problem]
    end
  end

  defp read_figure(dir, figure) do
    case File.read(Path.join(dir, figure.file)) do
      {:ok, bytes} ->
        {:ok, bytes}

      {:error, reason} ->
        {:error, "file #{figure.file} cannot be read (#{:file.format_error(reason)})"}
    end
  end

  defp decode(bytes) do
    case Raster.decode(bytes) do
      {:ok, raster} -> {:ok, raster}
      {:error, reason} -> {:error, "file does not decode: #{reason}"}
    end
  end

  defp same(found, found, _what), do: :ok

  defp same(found, recorded, what),
    do: {:error, "has #{what} #{short(found)}, but the manifest says #{short(recorded)}"}

  defp dimensions_problem(%Raster{width: w, height: h}, %Figure{width: w, height: h}), do: nil

  defp dimensions_problem(raster, figure),
    do:
      "is #{raster.width}x#{raster.height}, but the manifest says #{figure.width}x#{figure.height}"

  defp raster_problem(raster, figure) do
    case Raster.hash(raster) do
      hash when hash == figure.raster_sha256 ->
        nil

      hash ->
        "has raster hash #{short(hash)}, but the manifest says #{short(figure.raster_sha256)}"
    end
  end

  @doc """
  How each figure of `candidate` compares with the approved run of its journey and
  locale under `root`: by raster hash first, then, for a differing raster, pixel by
  pixel against the lock's tolerance. A figure the approved run lacks is `:added`;
  one only the approved run has is `:removed`.
  """
  @spec compare(Path.t(), Run.candidate(), Lock.t()) :: [{String.t(), comparison()}]
  def compare(root, %{manifest: %Manifest{} = manifest, dir: dir}, lock) do
    approved = get_in(lock.journeys, [manifest.journey, manifest.locale]) || %{figures: %{}}
    approved_dir = Lock.approved_dir(root, manifest.locale, manifest.journey)

    recorded =
      for %Step{figures: figures} = step <- manifest.steps, %Figure{} = figure <- figures do
        key = Manifest.figure_key(step, figure)
        {key, comparison(approved.figures[key], figure, approved_dir, dir, lock.tolerance)}
      end

    removed =
      for key <- Map.keys(approved.figures) -- Enum.map(recorded, &elem(&1, 0)),
          do: {key, :removed}

    Enum.sort(recorded ++ removed)
  end

  defp comparison(nil, _figure, _approved_dir, _dir, _tolerance), do: :added

  defp comparison(%{raster_sha256: same}, %Figure{raster_sha256: same}, _, _, _)
       when is_binary(same), do: :unchanged

  defp comparison(approved, figure, approved_dir, dir, tolerance) do
    with {:ok, before} <- raster(approved_dir, approved.file, "the approved figure"),
         {:ok, after_} <- raster(dir, figure.file, "the candidate figure") do
      diff = Raster.diff(before, after_)
      if Raster.within?(diff, tolerance), do: {:within_tolerance, diff}, else: {:changed, diff}
    else
      {:error, reason} -> {:changed, reason}
    end
  end

  @doc "The decoded raster of `file` in `dir`, with `what` naming it in an error."
  @spec raster(Path.t(), String.t(), String.t()) :: {:ok, Raster.t()} | {:error, String.t()}
  def raster(dir, file, what) do
    with {:ok, bytes} <- File.read(Path.join(dir, file)),
         {:ok, raster} <- Raster.decode(bytes) do
      {:ok, raster}
    else
      {:error, reason} when is_atom(reason) ->
        {:error, "#{what} #{file} cannot be read (#{:file.format_error(reason)})"}

      {:error, reason} ->
        {:error, "#{what} #{file} does not decode: #{reason}"}
    end
  end

  defp short(hash) when is_binary(hash), do: binary_part(hash, 0, min(12, byte_size(hash)))
  defp short(other), do: inspect(other)
end
