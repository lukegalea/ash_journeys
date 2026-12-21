defmodule Mix.Tasks.AshJourneys.Drift do
  @shortdoc "Lists, or fails a build on, how a run differs from the approved lock"
  @moduledoc """
  `mix ash_journeys.drift [--check] [--recipe "<line>"]`

  Compares the run named by `JOURNEYS_RUN_ID` (as its artifact was downloaded,
  e.g. `ci-<CI run id>`) with the approved runs
  `priv/journeys/journeys.lock.json` records, and prints one line per difference
  (`AshJourneys.Drift.problems/2`): a journey or locale the run recorded that the
  lock approves nothing for, an entry whose declaration the run no longer
  records, a figure whose raster changed beyond the lock's tolerance, and an
  approved journey and locale the run did not record. A journey a host proves
  outside the CI browser walk (`config :ash_journeys, outside_the_ci_walk:`) is
  expected to be missing from the run and is never reported as not run.

  With no difference it prints that the run matches every approved run.

  With `--check` it exits non-zero when there is any difference, so a host can
  fail its build on drift. The line that says how to re-approve stays with the
  host, which knows its artifact name: pass it as `--recipe`. Without one, a
  generic line naming `mix ash_journeys.approve` is printed instead. A lock or a
  run that cannot be read is itself a difference, since nothing could be
  checked.

  The run to compare is the walk's own output: a host that approves each CI run
  runs this in the same job, or on the next artifact it downloaded.
  """

  use Mix.Task

  alias AshJourneys.Drift

  @impl true
  def run(args) do
    case OptionParser.parse(args, strict: [check: :boolean, recipe: :string]) do
      {opts, argv, []} ->
        run_id = run_id(argv)

        problems = Drift.problems(File.cwd!(), run_id)
        recipe = opts[:recipe] || "approve a run that matches: mix ash_journeys.approve #{run_id}"

        Mix.shell().info(format(run_id, problems, recipe))

        if opts[:check] == true and problems != [] do
          Mix.raise(
            "ash_journeys.drift: run #{run_id} differs from the approved lock in " <>
              "#{length(problems)} way(s)"
          )
        end

      _ ->
        Mix.raise(~s(usage: mix ash_journeys.drift [--check] [--recipe "<line>"] <run-id>))
    end
  end

  defp run_id(args) do
    case List.first(args) do
      run_id when is_binary(run_id) and run_id != "" ->
        run_id

      _argv ->
        case ScopedEnv.os_env("JOURNEYS_RUN_ID") do
          run_id when is_binary(run_id) and run_id != "" ->
            run_id

          _unset ->
            Mix.raise(
              "ash_journeys.drift: give the run to compare as an argument, " <>
                "as its artifact was downloaded (ci-<CI run id>)"
            )
        end
    end
  end

  @doc false
  def format(run_id, [], _recipe) do
    "ash_journeys.drift: run #{run_id} matches every approved run"
  end

  def format(run_id, problems, recipe) do
    Enum.join(
      ["ash_journeys.drift: run #{run_id} differs from what the lock approves:"] ++
        Enum.map(problems, &("  " <> &1)) ++ [recipe],
      "\n"
    )
  end
end
