defmodule Mix.Tasks.AshJourneysTasksTest do
  # The tasks read the working directory and the application environment.
  use ExUnit.Case, async: false

  alias AshJourneys.{Lock, Raster}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"

  setup context do
    root = Runs.root(context)
    previous = Application.get_env(:ash_journeys, :journeys)
    Application.put_env(:ash_journeys, :journeys, [AshJourneys.Test.Offboarding])
    Application.put_env(:ash_journeys, :ci_job, "Journeys")
    Runs.fake_gh!(root, Map.merge(Runs.github(1), Runs.github(2)))
    Mix.shell(Mix.Shell.Process)
    cwd = File.cwd!()
    File.cd!(root)

    on_exit(fn ->
      File.cd!(cwd)
      Mix.shell(Mix.Shell.IO)
      Application.delete_env(:ash_journeys, :ci_job)

      if previous,
        do: Application.put_env(:ash_journeys, :journeys, previous),
        else: Application.delete_env(:ash_journeys, :journeys)
    end)

    %{root: root, declared: Runs.declared()}
  end

  defp output do
    receive do
      {:mix_shell, :info, [message]} -> message
    after
      0 -> flunk("the task printed nothing")
    end
  end

  test "approve publishes a run, lock reports it current and --check passes", %{
    root: root,
    declared: declared
  } do
    Runs.write!(root, declared, "ci-1", @journey, "en")

    Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
    message = output()
    assert message =~ "pinned chromium 141.0.7390.37 in the lock"

    assert message =~
             ~s(from "Journeys" \(job 12 of CI run 1\): success on attempt 1, tree #{Runs.tree()})

    assert File.exists?(Path.join(root, "priv/journeys/en/#{@journey}/manifest.json"))

    assert {:ok, %{journeys: %{@journey => %{"en" => %{ci: ci}}}}} = Lock.read(root)

    assert ci == %AshJourneys.CiJob{
             run_id: 1,
             job: "Journeys",
             job_id: 12,
             conclusion: "success",
             attempt: 1,
             tree: Runs.tree()
           }

    Mix.Task.rerun("ash_journeys.lock", ["--check"])
    message = output()
    assert message =~ "current     #{@journey} en"
    assert message =~ "unapproved  #{@journey} fr"
    assert message =~ "unapproved  remove_a_person en"
  end

  test "lock --check fails when a declaration is newer than its approved run, and plain lock does not",
       %{root: root, declared: declared} do
    Runs.write!(root, declared, "ci-1", @journey, "en")
    Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
    _ = output()

    {:ok, lock} = Lock.read(root)
    stale = put_in(lock.journeys[@journey]["en"].hash, String.duplicate("b", 64))
    Lock.write!(stale, root)

    Mix.Task.rerun("ash_journeys.lock", [])

    assert output() =~
             "stale       #{@journey} en: stale; the approved run proves bbbbbbbbbbbb"

    assert_raise Mix.Error, ~r/1 journey\(s\) are not proven by their approved run/, fn ->
      Mix.Task.rerun("ash_journeys.lock", ["--check"])
    end
  end

  test "lock --check passes with nothing approved, and stops on a lock that does not read", %{
    root: root
  } do
    Mix.Task.rerun("ash_journeys.lock", ["--check"])
    assert output() =~ "ash_journeys.lock: 2 journey(s) declared"

    File.mkdir_p!(Path.dirname(Lock.path(root)))
    File.write!(Lock.path(root), "{")

    assert_raise Mix.Error, ~r/the lock does not read/, fn ->
      Mix.Task.rerun("ash_journeys.lock", ["--check"])
    end
  end

  test "a mixed walk passes lock --check: browser journeys and one proved outside the walk", %{
    root: root,
    declared: declared
  } do
    Application.put_env(:ash_journeys, :outside_the_ci_walk, ["remove_a_person"])
    on_exit(fn -> Application.delete_env(:ash_journeys, :outside_the_ci_walk) end)

    Runs.write!(root, declared, "ci-1", @journey, "en")
    Runs.write!(root, declared, "ci-1", @journey, "fr")
    Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
    _ = output()

    Runs.write!(root, declared, "ci-2", "remove_a_person", "en",
      edit: fn manifest ->
        %{
          manifest
          | browser: %{manifest.browser | name: "phoenix_live_view_test", version: "1.0.0"}
        }
      end
    )

    Mix.Task.rerun("ash_journeys.approve", ["ci-2"])
    _ = output()

    Mix.Task.rerun("ash_journeys.lock", ["--check"])
    message = output()
    assert message =~ "current     remove_a_person en"
    assert message =~ "current     #{@journey} en"
    assert message =~ "current     #{@journey} fr"
  end

  test "approve refuses a run with every reason and writes nothing", %{
    root: root,
    declared: declared
  } do
    Runs.write!(root, declared, "ci-1", @journey, "en",
      edit: &%{&1 | status: :failed, retries: 1}
    )

    error = assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.approve", ["ci-1"]) end
    assert error.message =~ "run ci-1 is not approvable"
    assert error.message =~ "  #{@journey}/en: the run failed"
    assert error.message =~ "  #{@journey}/en: the run needed 1 retry"
    refute File.exists?(Lock.path(root))
  end

  test "impact prints the comparison and fails a run approve would refuse", %{
    root: root,
    declared: declared
  } do
    Runs.write!(root, declared, "ci-1", @journey, "en")
    Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
    _ = output()

    rasters = %{
      Runs.rasters(declared, @journey)
      | "find_the_person.people" => Runs.raster(40, 30, [], <<0, 0, 0, 255>>)
    }

    Runs.write!(root, declared, "ci-2", @journey, "en", rasters: rasters)
    Mix.Task.rerun("ash_journeys.impact", ["ci-2"])
    message = output()
    assert message =~ "#{@journey} en: approvable"

    assert message =~
             "find_the_person.people: changed (1200 px, channel delta up to 60 in 40x30 at 0,0)"

    assert message =~
             "side by side: tmp/journeys/impact/ci-2/#{@journey}/en/find_the_person.people.png"

    assert {:ok, %Raster{}} =
             Raster.decode(
               File.read!("tmp/journeys/impact/ci-2/#{@journey}/en/find_the_person.people.png")
             )

    Runs.write!(root, declared, "ci-3", @journey, "en",
      edit: &Runs.step(&1, "deactivate", fn s -> %{s | attempts: 2} end)
    )

    assert_raise Mix.Error, ~r/run ci-3 is not approvable/, fn ->
      Mix.Task.rerun("ash_journeys.impact", ["ci-3"])
    end

    assert output() =~ "refused: #{@journey}/en: step deactivate took 2 attempts"
  end

  test "the tasks refuse bad arguments" do
    assert_raise Mix.Error, ~r/usage: mix ash_journeys.approve <run-id>/, fn ->
      Mix.Task.rerun("ash_journeys.approve", [])
    end

    assert_raise Mix.Error, ~r/usage: mix ash_journeys.impact <run-id>/, fn ->
      Mix.Task.rerun("ash_journeys.impact", ["a", "b"])
    end

    assert_raise Mix.Error, ~r/usage: mix ash_journeys.lock/, fn ->
      Mix.Task.rerun("ash_journeys.lock", ["--fix"])
    end
  end

  describe "approve looks up the run's CI job" do
    test "and refuses a run whose job was run again, writing nothing", %{
      root: root,
      declared: declared
    } do
      Runs.fake_gh!(root, Runs.github(3, %{"run_attempt" => 2}))
      Runs.write!(root, declared, "ci-3", @journey, "en")

      error = assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.approve", ["ci-3"]) end
      assert error.message =~ "run ci-3 is not approvable"

      assert error.message =~
               ~s(the CI job "Journeys" \(job 12 of CI run 3\) concluded on attempt 2; ) <>
                 "only a job that passed on its first attempt is approvable"

      refute File.exists?(Lock.path(root))
    end

    test "and refuses a run whose job cannot be read", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-4", @journey, "en")

      error = assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.approve", ["ci-4"]) end
      assert error.message =~ "gh api repos/{owner}/{repo}/actions/runs/4 exited 1"
      refute File.exists?(Lock.path(root))
    end

    test "and refuses a run that is not from CI", %{root: root, declared: declared} do
      Runs.write!(root, declared, "local-abc", @journey, "en")

      error =
        assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.approve", ["local-abc"]) end

      assert error.message =~ "run local-abc is not a CI run"
      refute File.exists?(Lock.path(root))
    end

    test "and stops when no CI job is configured", %{root: root, declared: declared} do
      Application.delete_env(:ash_journeys, :ci_job)
      Runs.write!(root, declared, "ci-1", @journey, "en")

      assert_raise Mix.Error, ~r/name the CI job that walks the journeys/, fn ->
        Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
      end

      refute File.exists?(Lock.path(root))
    end
  end

  test "lock reports a run approved before the lock recorded its CI job as unrecorded, and --check passes",
       %{root: root, declared: declared} do
    Runs.write!(root, declared, "ci-1", @journey, "en")
    Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
    _ = output()
    Runs.downgrade_lock!(root)

    Mix.Task.rerun("ash_journeys.lock", ["--check"])
    message = output()
    assert message =~ "unrecorded  #{@journey} en: CI provenance unrecorded"
    refute message =~ "current"
  end

  describe "with an evidence sink and a figure store configured" do
    setup %{root: root} do
      Application.put_env(:ash_journeys, :evidence_sink, AshJourneys.EvidenceSink.Directory)
      Application.put_env(:ash_journeys, :figure_store, AshJourneys.FigureStore.Directory)
      Application.put_env(:ash_journeys, :evidence_root, Path.join(root, "evidence"))

      on_exit(fn ->
        Application.delete_env(:ash_journeys, :evidence_sink)
        Application.delete_env(:ash_journeys, :figure_store)
        Application.delete_env(:ash_journeys, :evidence_root)
      end)

      :ok
    end

    # A run that captured evidence, from a known clean tree: the directory sink
    # records it (`AshJourneys.RunEvidence.classify/1`).
    defp capturing do
      fn manifest ->
        %{
          manifest
          | capture: ~w(a11y url),
            tree: %{commit: Runs.commit(), id: Runs.tree(), clean: true}
        }
      end
    end

    test "approve records the run, archives its figures, and rerunning passes", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en", edit: capturing())

      Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
      message = output()
      assert message =~ "  approved #{@journey} en"
      assert message =~ "    evidence: recorded"
      assert message =~ ~r"    deactivate\.deactivated: [0-9a-f]{64}"
      assert message =~ ~r"    find_the_person\.people: [0-9a-f]{64}"

      assert {:ok, %{journeys: %{@journey => %{"en" => entry}}}} = Lock.read(root)

      evidence_dir = Path.join([root, "evidence", "runs", @journey, "en", entry.manifest_sha256])
      assert File.exists?(Path.join(evidence_dir, "manifest.json"))
      assert File.exists?(Path.join(evidence_dir, "evidence.json"))

      published = Path.join(root, "priv/journeys/en/#{@journey}/deactivate.deactivated.png")

      stored =
        Path.join([
          root,
          "evidence",
          "figures",
          entry.figures["deactivate.deactivated"].file_sha256
        ])

      assert File.read!(stored) == File.read!(published)

      # The same run again: kept, and the sink already holds it, so it still
      # passes. A kept run archives no figures: no figure line carries a digest.
      Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
      message = output()
      assert message =~ "  kept #{@journey} en"
      assert message =~ "    evidence: recorded"
      refute message =~ ~r"deactivate\.deactivated: [0-9a-f]{64}"
    end

    test "rerunning a recorded run whose evidence.json was lost completes the record", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en", edit: capturing())
      Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
      output()

      assert {:ok, %{journeys: %{@journey => %{"en" => entry}}}} = Lock.read(root)

      evidence_dir = Path.join([root, "evidence", "runs", @journey, "en", entry.manifest_sha256])
      File.rm!(Path.join(evidence_dir, "evidence.json"))

      Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
      message = output()
      assert message =~ "  kept #{@journey} en"
      assert message =~ "    evidence: recorded"

      assert %{"outcome" => "kept"} =
               evidence_dir |> Path.join("evidence.json") |> File.read!() |> Jason.decode!()
    end

    test "a recording failure fails the task after the approval, which stays in place", %{
      root: root,
      declared: declared
    } do
      Application.put_env(:ash_journeys, :evidence_sink, Mix.Tasks.AshJourneysTasksTest.DownSink)
      Runs.write!(root, declared, "ci-1", @journey, "en", edit: capturing())

      error = assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.approve", ["ci-1"]) end
      assert error.message =~ "run ci-1 is approved, but recording its evidence failed"
      assert error.message =~ "journey #{@journey} (en): the evidence sink did not record"
      assert File.exists?(Path.join(root, "priv/journeys/en/#{@journey}/manifest.json"))
    end
  end
end

defmodule Mix.Tasks.AshJourneysTasksTest.DownSink do
  @moduledoc false
  @behaviour AshJourneys.EvidenceSink

  @impl true
  def record(_manifest, _ir, _opts), do: {:error, {:sink_down, "cannot write"}}
end
