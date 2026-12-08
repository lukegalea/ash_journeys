defmodule AshJourneys.Publish do
  @moduledoc """
  Publishing an approved run further: recording its evidence, and archiving its
  figures, after `AshJourneys.Approval.approve/4` has approved it.

  `approve/4` is `AshJourneys.Approval.approve/4` and then, for every run the
  approval accepted:

    * the configured evidence sink records the run (`AshJourneys.EvidenceSink`),
      an approved run and a kept run alike, with the manifest the approval
      accepted, the journey's IR, the run's outcome, and what
      `AshJourneys.RunEvidence.classify/1` says of it;
    * an approved run's declared figures are archived by the configured figure
      store (`AshJourneys.FigureStore`), reading each figure's bytes from the
      approved directory, never from the run's candidate directory, so a store
      hashes exactly what the lock records. A kept run archives nothing: the
      approved run's figures are already in the store.

  The sink is `opts[:sink]`, else `config :ash_journeys, evidence_sink:`; the
  store is `opts[:figure_store]`, else `config :ash_journeys, figure_store:`.
  This package ships directory-backed implementations of both
  (`AshJourneys.EvidenceSink.Directory`, `AshJourneys.FigureStore.Directory`).
  With neither configured, `approve/4` is a pure passthrough: it returns the
  approval's report and writes nothing more, so a deployment that records
  nowhere changes nothing.

  A sink that already holds a run answers `{:error, {:already_recorded, _}}`;
  `approve/4` counts that as recorded, so approving an unchanged run again
  passes. Any other recording failure cannot roll the approval back: the
  published files and the lock stay written, and `approve/4` answers
  `{:error, %{report: report, problems: problems}}`, one problem per failure,
  each naming the journey, the locale and the reason. Running again is safe.

  `AshJourneys.RunStore` is not used here. Keeping every run, approved or not,
  is the runner's or CI's job (`c:AshJourneys.RunStore.put/2`); approval
  handles only the runs it accepted.
  """

  alias AshJourneys.{Approval, Lock, Manifest, RunEvidence}
  alias AshJourneys.Manifest.{Figure, Step}

  @doc """
  Approves run `run_id` as `AshJourneys.Approval.approve/4` does, under the
  project root `root` against the journeys `declared`, and then records it.
  `opts[:sink]` and `opts[:figure_store]` name the implementations to use;
  without them the `config :ash_journeys, evidence_sink:` and `figure_store:`
  keys are used; without those, nothing is recorded. The other opts are the
  approval's.
  """
  @spec approve(Path.t(), String.t(), Lock.declared(), keyword()) ::
          {:ok, map()}
          | {:error, [String.t()]}
          | {:error, %{report: map(), problems: [String.t()]}}
  def approve(root, run_id, declared, opts \\ []) do
    with {:ok, report} <- Approval.approve(root, run_id, declared, opts) do
      record(root, report, declared, opts)
    end
  end

  # Neither configured: a pure passthrough, and the report is exactly the
  # approval's.
  defp record(root, report, declared, opts) do
    sink = sink(opts)
    store = store(opts)

    if sink == nil and store == nil do
      {:ok, report}
    else
      {results, problems} =
        Enum.map_reduce(report.results, [], fn result, problems ->
          {result, problems} = sink_record(result, declared, sink, problems)
          archive(root, result, store, problems)
        end)

      report = %{report | results: results}

      case problems do
        [] -> {:ok, report}
        problems -> {:error, %{report: report, problems: Enum.reverse(problems)}}
      end
    end
  end

  defp sink(opts),
    do:
      Keyword.get_lazy(opts, :sink, fn -> Application.get_env(:ash_journeys, :evidence_sink) end)

  defp store(opts),
    do:
      Keyword.get_lazy(opts, :figure_store, fn ->
        Application.get_env(:ash_journeys, :figure_store)
      end)

  # The sink records every accepted run, approved or kept.
  defp sink_record(result, declared, sink, problems) do
    if sink do
      manifest = result.manifest

      opts = [
        journey: result.journey,
        locale: result.locale,
        outcome: result.outcome,
        evidence: RunEvidence.classify(manifest)
      ]

      case sink.record(manifest, Map.fetch!(declared, result.journey).ir, opts) do
        :ok ->
          {Map.put(result, :evidence, :recorded), problems}

        # A run the sink already holds is recorded: approving an unchanged run
        # again must pass.
        {:error, {:already_recorded, _info}} ->
          {Map.put(result, :evidence, :recorded), problems}

        {:error, reason} ->
          problem =
            "journey #{result.journey} (#{result.locale}): the evidence sink did not record " <>
              "the run (#{inspect(reason)})"

          {Map.put(result, :evidence, {:error, reason}), [problem | problems]}
      end
    else
      {result, problems}
    end
  end

  # The store archives an approved run's figures, from the approved directory:
  # the bytes it hashes are the bytes the lock just recorded.
  defp archive(root, result, store, problems) do
    cond do
      store == nil ->
        {result, problems}

      result.outcome == :kept ->
        {Map.put(result, :figure_refs, %{}), problems}

      true ->
        dir = Lock.approved_dir(root, result.locale, result.journey)

        {refs, problems} =
          figures(result.manifest)
          |> Enum.map_reduce(problems, fn {step, figure}, problems ->
            meta = %{
              journey: result.journey,
              locale: result.locale,
              run: result.manifest.run_id,
              step: step.name,
              figure: figure.name
            }

            case store.put(File.read!(Path.join(dir, figure.file)), meta) do
              {:ok, ref} ->
                {{Manifest.figure_key(step, figure), {:ok, ref}}, problems}

              {:error, reason} ->
                problem =
                  "journey #{result.journey} (#{result.locale}): the figure store did not " <>
                    "archive #{Manifest.figure_key(step, figure)} (#{inspect(reason)})"

                {{Manifest.figure_key(step, figure), {:error, reason}}, [problem | problems]}
            end
          end)

        {Map.put(result, :figure_refs, Map.new(refs)), problems}
    end
  end

  # Every figure the manifest records, with its step.
  defp figures(manifest) do
    for %Step{figures: figures} = step <- manifest.steps, %Figure{} = figure <- figures do
      {step, figure}
    end
  end
end
