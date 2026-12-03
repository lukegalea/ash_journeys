defmodule Mix.Tasks.AshJourneys.Approve do
  @shortdoc "Publishes a passing run's figures and manifests, and updates the lock"
  @moduledoc """
  `mix ash_journeys.approve <run-id>`

  Publishes run `tmp/journeys/runs/<run-id>/` (`AshJourneys.Run`): each journey and
  locale's manifest and figures go to `priv/journeys/<locale>/<journey>/`, byte for
  byte, and `priv/journeys/journeys.lock.json` records their hashes.

  A run is approved only from CI. `<run-id>` is `ci-<CI run id>`, the run as its
  artifact was downloaded (`gh run download <CI run id>`), and the task looks up,
  with `gh api`, the job that walked the journeys, named by

      config :ash_journeys, ci_job: "Journeys"

  That job must have concluded `success` on its first attempt, on the tree of the
  commit the run's manifests record (`AshJourneys.CiJob`); the lock records the
  run, the job, its conclusion and attempt, and the tree. Other jobs of the CI
  run, and its overall conclusion, do not count.

  It refuses the whole run, writing nothing, when any part of it is not approvable
  (`AshJourneys.Approval`): a run that is not from CI, a CI job that did not pass
  on its first attempt or could not be read, a manifest that is missing or does
  not read, a failing
  or errored run, any retried step, any step not passed or not measured, a figure
  that was not settled or whose bytes do not match, a run of another declaration
  than the current one, a run in a locale other than the source one whose texts are
  in the source language (naming them), or a run from a browser build other than
  the one the lock pins. The first approval into an empty lock pins the build the run used.

  A journey whose approved run already proves the same declaration, with every
  figure's raster the same within the lock's tolerance, is kept as it is.

  Review the changes first with `mix ash_journeys.impact <run-id>`.

  With `config :ash_journeys, tours: true`, a run is approved only when it checked
  the tours a reader will be shown (`AshJourneys.Approval.tours_problems/2`): every
  step of the main persona on a surface records `tour_checked: true`. Set it in a
  project whose journey runs check tours.

  When `config :ash_journeys, manuals: [...]` names manuals, it then lists each
  manual and locale whose PDF the approval made stale
  (`AshJourneys.Manual.Lock.stale/3`): it does not render them. Run
  `mix ash_journeys.manual` to make them again.
  """

  use Mix.Task

  alias AshJourneys.{Approval, CiJob}

  @impl true
  def run(args) do
    run_id =
      case OptionParser.parse(args, strict: []) do
        {[], [run_id], []} -> run_id
        _ -> Mix.raise("usage: mix ash_journeys.approve <run-id>")
      end

    declared = Mix.AshJourneys.declared!()

    job =
      case Application.get_env(:ash_journeys, :ci_job) do
        job when is_binary(job) and job != "" ->
          job

        _unset ->
          Mix.raise(
            "ash_journeys.approve: name the CI job that walks the journeys, " <>
              ~s(config :ash_journeys, ci_job: "<job name>")
          )
      end

    tours = Application.get_env(:ash_journeys, :tours, false) == true

    case Approval.approve(File.cwd!(), run_id, declared,
           ci: &CiJob.fetch(&1, &2, job),
           tours: tours
         ) do
      {:ok, report} ->
        Mix.shell().info(format(report))
        stale_manuals(File.cwd!())

      {:error, problems} ->
        Mix.AshJourneys.refuse!("ash_journeys.approve: run #{run_id} is not approvable", problems)
    end
  end

  defp stale_manuals(root) do
    manuals = Mix.AshJourneys.manuals!()

    with true <- manuals != %{},
         {:ok, lock} <- AshJourneys.Lock.read(root),
         {:ok, made} <- AshJourneys.Manual.Lock.read(root),
         [_ | _] = stale <- AshJourneys.Manual.Lock.stale(made, manuals, lock) do
      lines =
        for {id, locale, reasons} <- stale,
            do: "  manual #{id} (#{locale}): #{Enum.join(reasons, "; ")}"

      Mix.shell().info(
        Enum.join(
          ["ash_journeys.approve: these manuals are now stale; run mix ash_journeys.manual"] ++
            lines,
          "\n"
        )
      )
    else
      {:error, problems} ->
        Mix.shell().info(
          Enum.join(
            ["ash_journeys.approve: the manuals could not be compared" | problems],
            "\n  "
          )
        )

      _none ->
        :ok
    end
  end

  @doc false
  def format(report) do
    pinned =
      if report.pinned, do: ["pinned #{Approval.describe(report.pinned)} in the lock"], else: []

    lines =
      Enum.flat_map(report.results, fn result ->
        [
          "  #{result.outcome} #{result.journey} #{result.locale}"
          | Mix.AshJourneys.figure_lines(result.figures)
        ]
      end)

    ci =
      "from #{CiJob.describe(report.ci)}: #{report.ci.conclusion} on attempt " <>
        "#{report.ci.attempt}, tree #{report.ci.tree}"

    Enum.join(["ash_journeys.approve: run #{report.run}", "  " <> ci | pinned ++ lines], "\n")
  end
end
