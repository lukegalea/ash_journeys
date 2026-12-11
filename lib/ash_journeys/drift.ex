defmodule AshJourneys.Drift do
  @moduledoc """
  Every way one recorded run differs from what the lock approves.

  A host that walks its journeys in CI and approves each passing run
  (`mix ash_journeys.approve`) can fail its build the moment a newer run would
  change what is approved. `problems/2` compares the run's candidates with the
  lock's entries, one line per difference:

    * a candidate whose declaration the lock does not approve — the run recorded
      a journey or locale the lock has no entry for;
    * an entry whose declaration hash the run no longer records;
    * a figure whose raster changed beyond the lock's tolerance
      (`AshJourneys.Approval.compare/3`), a figure the run captured that the
      entry does not approve, and an approved figure the run did not capture;
    * an approved journey and locale the run did not record ("approved, but it
      did not run").

  A candidate whose manifest does not read is a problem too, as is a lock or a
  run that cannot be read at all: a gate cannot pass what it could not check.

  A journey a host proves outside the CI browser walk
  (`config :ash_journeys, outside_the_ci_walk:`,
  `AshJourneys.Lock.outside_the_ci_walk?/1`) is expected to be missing from a
  run of the walk, so its approved locales are never reported as not run; a
  candidate of such a journey in the run is compared like any other.

  `mix ash_journeys.drift --check` fails a build with the list. The recipe that
  re-approves names the artifact and the approve task, and stays with the host:
  the task takes it as `--recipe`.
  """

  alias AshJourneys.{Approval, Lock, Manifest, Run}

  @doc """
    Every way the run `run_id`, under the project root `root`, differs from the
    approved runs the lock records. `[]` when the run matches every approved run.
    Each line is prefixed with its journey and locale; the rest of the wording is
    the package's, and a host keeps its own recipe line
    (`mix ash_journeys.drift`).
    
    ## An outside-the-CI-walk journey is this check's blind spot, on purpose

    A journey in `config :ash_journeys, outside_the_ci_walk:` is skipped here when
    the run does not record it — a browser artifact never will, and "approved, but
    it did not run" would make the task permanently red for a journey whose steps
    the browser runner cannot perform. The flip side is deliberate: this task never
    judges that journey's approved figures against a fresh headless artifact, so a
    host that wants its raster drift judged must run its own comparison against a
    headless run. A host whose journeys declare no figures (as one does) has
    nothing to judge and loses nothing.
  """
  @spec problems(Path.t(), String.t()) :: [String.t()]
  def problems(root, run_id) do
    with {:ok, lock} <- Lock.read(root),
         {:ok, candidates} <- Run.load(root, run_id) do
      Enum.sort(
        Enum.flat_map(candidates, &candidate_problems(root, &1, lock)) ++
          not_run_problems(lock, candidates)
      )
    else
      {:error, problems} -> problems
    end
  end

  # A candidate the run recorded: compared with the entry the lock names for it,
  # or reported as proving something nothing approves.
  defp candidate_problems(root, %{journey: journey, locale: locale} = candidate, lock) do
    case candidate do
      %{problems: [], manifest: %Manifest{} = manifest} ->
        case get_in(lock.journeys, [journey, locale]) do
          nil ->
            ["#{journey}/#{locale}: the run recorded it, and the lock approves nothing for it"]

          entry ->
            declaration_problems(journey, locale, manifest, entry) ++
              figure_problems(root, candidate, lock)
        end

      %{problems: problems} ->
        Enum.map(problems, &"#{journey}/#{locale}: #{&1}")
    end
  end

  defp declaration_problems(journey, locale, manifest, %{hash: approved})
       when approved != manifest.declaration_hash do
    [
      "#{journey}/#{locale}: its declaration changed: the approved run proves " <>
        "#{short(approved)}, this one proves #{short(manifest.declaration_hash)}"
    ]
  end

  defp declaration_problems(_journey, _locale, _manifest, _entry), do: []

  defp figure_problems(root, candidate, lock) do
    prefix = "#{candidate.journey}/#{candidate.locale}"

    for {key, comparison} <- Approval.compare(root, candidate, lock),
        problem = figure_problem(prefix, key, comparison),
        problem != [],
        do: problem
  end

  defp figure_problem(prefix, key, {:changed, %{} = diff}),
    do: "#{prefix}: the approved figure for #{key} changed: #{describe(diff)}"

  defp figure_problem(prefix, key, {:changed, reason}),
    do: "#{prefix}: the approved figure for #{key} changed: #{reason}"

  defp figure_problem(prefix, key, :removed),
    do: "#{prefix}: the approved figure for #{key} is missing from the run"

  defp figure_problem(prefix, key, :added),
    do: "#{prefix}: the run captured figure #{key}, which the lock does not approve"

  defp figure_problem(_prefix, _key, _unchanged), do: []

  # An approved journey and locale the run never recorded. A journey proved
  # outside the CI walk never runs in this transport, so it is expected to be
  # missing.
  defp not_run_problems(lock, candidates) do
    ran = MapSet.new(candidates, &{&1.journey, &1.locale})

    for {journey, locales} <- Enum.sort(lock.journeys),
        {locale, _entry} <- Enum.sort(locales),
        not Lock.outside_the_ci_walk?(journey),
        {journey, locale} not in ran do
      "#{journey}/#{locale}: approved, but it did not run"
    end
  end

  defp describe(%{size: {{width1, height1}, {width2, height2}}}),
    do: "#{width1}x#{height1} became #{width2}x#{height2}"

  defp describe(%{pixels: pixels, max_delta: delta, bbox: box}) do
    where =
      if box,
        do: " in #{box.width}x#{box.height} at #{box.x},#{box.y}",
        else: ""

    "#{pixels} px differ, channel delta up to #{delta}#{where}"
  end

  defp short(hash), do: binary_part(hash, 0, min(12, byte_size(hash)))
end
