defmodule AshJourneys.PublishTest do
  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Json, Lock, Manifest, Publish, Run, RunEvidence}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"

  # The stubs answer through `send/2`: `Publish.approve/4` runs in the test
  # process, so every call arrives as a message and the tests share no state.
  defmodule RecordingSink do
    @moduledoc false
    @behaviour AshJourneys.EvidenceSink

    @impl true
    def record(manifest, ir, opts) do
      send(self(), {:record, manifest, ir, opts})
      :ok
    end
  end

  defmodule RecordingStore do
    @moduledoc false
    @behaviour AshJourneys.FigureStore

    @impl true
    def put(bytes, meta) do
      send(self(), {:put, bytes, meta})
      {:ok, AshJourneys.Json.sha256(bytes)}
    end

    @impl true
    def fetch(_ref), do: {:error, :not_found}
  end

  defmodule RefusingSink do
    @moduledoc false
    @behaviour AshJourneys.EvidenceSink

    @impl true
    def record(_manifest, _ir, _opts), do: {:error, {:sink_down, "cannot write"}}
  end

  defmodule AlreadyRecordedSink do
    @moduledoc false
    @behaviour AshJourneys.EvidenceSink

    @impl true
    def record(_manifest, _ir, _opts), do: {:error, {:already_recorded, :recorded_before}}
  end

  setup context do
    unconfigured()
    on_exit(&unconfigured/0)

    %{root: Runs.root(context), declared: Runs.declared()}
  end

  # Neither a sink another test left nor one left for the next.
  defp unconfigured do
    for key <- [:evidence_sink, :figure_store, :evidence_root],
        do: Application.delete_env(:ash_journeys, key)
  end

  test "records each accepted run with the sink and archives each approved figure", %{
    root: root,
    declared: declared
  } do
    Runs.write!(root, declared, "ci-1", @journey, "en")

    assert {:ok, report} =
             Publish.approve(root, "ci-1", declared,
               ci: Runs.ci(),
               sink: RecordingSink,
               figure_store: RecordingStore
             )

    assert [%{outcome: :approved, evidence: :recorded, figure_refs: refs}] = report.results
    manifest = hd(report.results).manifest

    # The sink saw the candidate manifest and the journey's IR, once. It reads
    # the journey and locale from the manifest, so the opts carry only the
    # outcome and the classification.
    assert_received {:record, ^manifest, ir, opts}
    assert ir == declared[@journey].ir
    assert Keyword.fetch!(opts, :outcome) == :approved
    assert Keyword.fetch!(opts, :evidence) == RunEvidence.classify(manifest)
    refute_received {:record, _, _, _}

    # The store saw one put per declared figure, named by its step and figure,
    # with the bytes that were published, and answered their digests.
    by_key =
      for step <- manifest.steps, figure <- step.figures, into: %{} do
        {Manifest.figure_key(step, figure), figure.file_sha256}
      end

    puts =
      for _key <- Map.keys(by_key) do
        assert_received {:put, bytes, meta}
        {bytes, meta}
      end

    assert Enum.map(puts, fn {_bytes, meta} -> {meta.step, meta.figure} end) |> Enum.sort() ==
             for(step <- manifest.steps, figure <- step.figures, do: {step.name, figure.name})
             |> Enum.sort()

    assert Enum.sort(Map.new(refs, fn {key, {:ok, ref}} -> {key, ref} end)) ==
             Enum.sort(by_key)

    approved = Lock.approved_dir(root, "en", @journey)

    for {bytes, meta} <- puts do
      assert meta.journey == @journey
      assert meta.locale == "en"
      assert meta.run == manifest.run_id

      step = Enum.find(manifest.steps, &(&1.name == meta.step))
      figure = Enum.find(step.figures, &(&1.name == meta.figure))

      assert bytes == File.read!(Path.join(approved, figure.file))
      assert Json.sha256(bytes) == by_key[Manifest.figure_key(step, figure)]
    end
  end

  test "a kept run records evidence, archives nothing, and touches no approved file", %{
    root: root,
    declared: declared
  } do
    Application.put_env(:ash_journeys, :evidence_sink, RecordingSink)
    Application.put_env(:ash_journeys, :figure_store, RecordingStore)

    Runs.write!(root, declared, "ci-1", @journey, "en")
    assert {:ok, _} = Publish.approve(root, "ci-1", declared, ci: Runs.ci())
    drain()

    approved = Lock.approved_dir(root, "en", @journey)
    lock_bytes = File.read!(Lock.path(root))

    published =
      for file <- File.ls!(approved) do
        {file, File.read!(Path.join(approved, file))}
      end

    Runs.write!(root, declared, "ci-2", @journey, "en",
      edit: &%{&1 | commit: "fedcba9876543210fedcba9876543210fedcba98"}
    )

    assert {:ok, %{results: [%{outcome: :kept, evidence: :recorded, figure_refs: refs}]}} =
             Publish.approve(root, "ci-2", declared, ci: Runs.ci())

    assert refs == %{}

    # The sink saw exactly the re-shot manifest, and the store was never called.
    assert_received {:record, manifest, _ir, _opts}
    assert manifest.run_id == "ci-2"
    refute_received {:record, _, _, _}
    refute_received {:put, _, _}

    # The approved files are what they were.
    for {file, bytes} <- published do
      assert File.read!(Path.join(approved, file)) == bytes
    end

    assert File.read!(Lock.path(root)) == lock_bytes
  end

  test "with neither sink nor store configured it is a passthrough, and writes nothing more",
       context do
    %{root: root, declared: declared} = context
    root2 = Runs.root(context)

    Runs.write!(root, declared, "ci-1", @journey, "en")
    Runs.write!(root2, declared, "ci-1", @journey, "en")

    assert {:ok, publish_report} = Publish.approve(root, "ci-1", declared, ci: Runs.ci())
    assert {:ok, approval_report} = Approval.approve(root2, "ci-1", declared, ci: Runs.ci())

    normalize = fn root, report ->
      Map.update!(report, :results, fn results ->
        Enum.map(results, &Map.update!(&1, :dir, fn dir -> Path.relative_to(dir, root) end))
      end)
    end

    assert normalize.(root, publish_report) == normalize.(root2, approval_report)
    assert [%{manifest: %Manifest{}, dir: dir}] = publish_report.results
    assert dir == Run.candidate_dir(root, "ci-1", @journey, "en")
    refute Map.has_key?(hd(publish_report.results), :evidence)
    refute Map.has_key?(hd(publish_report.results), :figure_refs)

    refute File.exists?(Path.join(root, "priv/journeys/evidence"))
    refute File.exists?(Path.join(root2, "priv/journeys/evidence"))
  end

  test "a sink that refuses fails after the approval, which stays in place", %{
    root: root,
    declared: declared
  } do
    Application.put_env(:ash_journeys, :evidence_sink, RefusingSink)
    Application.put_env(:ash_journeys, :figure_store, RecordingStore)

    Runs.write!(root, declared, "ci-1", @journey, "en")

    assert {:error, %{report: report, problems: problems}} =
             Publish.approve(root, "ci-1", declared, ci: Runs.ci())

    assert [
             %{
               outcome: :approved,
               evidence: {:error, {:sink_down, "cannot write"}},
               figure_refs: refs
             }
           ] =
             report.results

    assert refs != %{}
    assert [problem] = problems
    assert problem =~ "journey #{@journey} (en)"
    assert problem =~ "the evidence sink did not record the run"
    assert problem =~ "cannot write"

    # The approval itself is done: published files, lock, hashes.
    assert File.exists?(Path.join(root, "priv/journeys/en/#{@journey}/manifest.json"))
    lock = Runs.assert_lock_is_exact!(root)
    assert lock.journeys[@journey]["en"].run == "ci-1"
  end

  test "a sink that already holds the run counts as recorded", %{
    root: root,
    declared: declared
  } do
    Application.put_env(:ash_journeys, :evidence_sink, AlreadyRecordedSink)

    Runs.write!(root, declared, "ci-1", @journey, "en")

    assert {:ok, %{results: [%{evidence: :recorded}]}} =
             Publish.approve(root, "ci-1", declared, ci: Runs.ci())
  end

  defp drain do
    receive do
      {:record, _, _, _} -> drain()
      {:put, _, _} -> drain()
    after
      0 -> :ok
    end
  end
end
