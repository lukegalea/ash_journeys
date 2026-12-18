defmodule AshJourneys.ApprovalTest do
  use ExUnit.Case, async: true

  alias AshJourneys.{Approval, Ir, Json, Lock, Manifest, Raster, Run}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"
  @people "find_the_person.people"
  @row "deactivate.deactivated"

  setup context do
    %{root: Runs.root(context), declared: Runs.declared()}
  end

  defp refused(root, declared, run_id) do
    assert {:error, problems} = Approval.approve(root, run_id, declared, ci: Runs.ci())
    refute File.exists?(Lock.path(root)), "a refused run wrote the lock"
    refute File.exists?(Path.join(root, "priv/journeys/en")), "a refused run published figures"
    problems
  end

  defp refuses(%{root: root, declared: declared}, edit, expected) do
    Runs.write!(root, declared, "ci-1", @journey, "en", edit: edit)
    problems = refused(root, declared, "ci-1")

    assert Enum.any?(problems, &(&1 =~ expected)),
           "expected #{inspect(expected)} in #{inspect(problems)}"

    problems
  end

  describe "a passing run" do
    test "is published byte for byte and the lock records its exact hashes", %{
      root: root,
      declared: declared
    } do
      dir = Runs.write!(root, declared, "ci-1", @journey, "en")
      Runs.write!(root, declared, "ci-1", @journey, "fr")

      assert {:ok, report} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      assert report.pinned == %{name: "chromium", version: "141.0.7390.37"}

      assert [%{locale: "en", outcome: :approved}, %{locale: "fr", outcome: :approved}] =
               report.results

      assert [{@row, :added}, {@people, :added}] = hd(report.results).figures |> Enum.sort()

      approved = Lock.approved_dir(root, "en", @journey)

      assert File.read!(Path.join(approved, "manifest.json")) ==
               File.read!(Path.join(dir, "manifest.json"))

      assert File.read!(Path.join(approved, @people <> ".png")) ==
               File.read!(Path.join(dir, @people <> ".png"))

      lock = Runs.assert_lock_is_exact!(root)
      assert lock.browser == %{name: "chromium", version: "141.0.7390.37"}
      assert lock.tolerance == Lock.default_tolerance()

      entry = lock.journeys[@journey]["en"]
      assert entry.run == "ci-1"
      assert entry.hash == declared[@journey].hash
      assert entry.environment == :test
      assert Map.keys(entry.figures) |> Enum.sort() == [@row, @people]
    end

    test "re-shot with identical rasters is kept, and no committed file changes", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      lock_bytes = File.read!(Lock.path(root))

      Runs.write!(root, declared, "ci-2", @journey, "en",
        edit: &%{&1 | commit: "fedcba9876543210fedcba9876543210fedcba98"}
      )

      assert {:ok, %{results: [%{outcome: :kept, figures: figures}]}} =
               Approval.approve(root, "ci-2", declared, ci: Runs.ci())

      assert Enum.all?(figures, &match?({_, :unchanged}, &1))
      assert File.read!(Lock.path(root)) == lock_bytes
    end

    test "re-shot with a corner wobble inside the tolerance is kept, with the approved run's exact hashes",
         %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      before = File.read!(Path.join(Lock.approved_dir(root, "en", @journey), @people <> ".png"))

      wobble = Runs.raster(40, 30, for(x <- 0..10, do: {x, 29, <<23, 40, 60, 255>>}))
      rasters = %{Runs.rasters(declared, @journey) | @people => wobble}
      Runs.write!(root, declared, "ci-2", @journey, "en", rasters: rasters)

      assert {:ok, %{results: [%{outcome: :kept, figures: figures}]}} =
               Approval.approve(root, "ci-2", declared, ci: Runs.ci())

      assert Enum.any?(
               figures,
               &match?({@people, {:within_tolerance, %{pixels: 11, max_delta: 3}}}, &1)
             )

      # The approved run stays whole: its file and its exact hash, never the wobbled one's.
      lock = Runs.assert_lock_is_exact!(root)
      assert lock.journeys[@journey]["en"].run == "ci-1"

      assert File.read!(Path.join(Lock.approved_dir(root, "en", @journey), @people <> ".png")) ==
               before

      refute lock.journeys[@journey]["en"].figures[@people].raster_sha256 == Raster.hash(wobble)
    end

    test "re-shot with a change beyond the tolerance replaces the approved run", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      changed =
        Runs.raster(40, 30, for(x <- 0..39, y <- 0..4, do: {x, y, <<21, 40, 60, 255>>}))

      rasters = %{Runs.rasters(declared, @journey) | @people => changed}
      Runs.write!(root, declared, "ci-2", @journey, "en", rasters: rasters)

      assert {:ok, %{results: [%{outcome: :approved, figures: figures}]}} =
               Approval.approve(root, "ci-2", declared, ci: Runs.ci())

      assert Enum.any?(figures, &match?({@people, {:changed, %{pixels: 200, max_delta: 1}}}, &1))
      assert {@row, :unchanged} in figures

      lock = Runs.assert_lock_is_exact!(root)
      assert lock.journeys[@journey]["en"].run == "ci-2"
      assert lock.journeys[@journey]["en"].figures[@people].raster_sha256 == Raster.hash(changed)
    end

    test "a new declaration replaces its approved run even when every figure is alike", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      changed = changed_declaration(declared)
      Runs.write!(root, changed, "ci-2", @journey, "en")

      assert {:ok, %{results: [%{outcome: :approved, figures: figures}]}} =
               Approval.approve(root, "ci-2", changed, ci: Runs.ci())

      assert Enum.all?(figures, &match?({_, :unchanged}, &1))

      assert Runs.assert_lock_is_exact!(root).journeys[@journey]["en"].hash ==
               changed[@journey].hash
    end
  end

  describe "with tours: true, a run that checks tours" do
    defp checked(manifest, names) do
      Enum.reduce(names, manifest, fn name, manifest ->
        Runs.step(manifest, name, &%{&1 | tour_checked: true})
      end)
    end

    test "is refused unless every step of the main persona on a surface checked its tour", %{
      root: root,
      declared: declared
    } do
      # The leaver's steps are not the main persona's; one of the admin's is unchecked.
      Runs.write!(root, declared, "ci-1", @journey, "en", edit: &checked(&1, ["find_the_person"]))

      assert {:error, problems} =
               Approval.approve(root, "ci-1", declared, ci: Runs.ci(), tours: true)

      assert problems == [
               "#{@journey}/en: step deactivate: the run did not check its tour of surface " <>
                 "people (tour_checked is nil); run it with the tours checked"
             ]

      refute File.exists?(Lock.path(root))
    end

    test "is approved when every one of them did", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en",
        edit: &checked(&1, ["find_the_person", "deactivate"])
      )

      assert {:ok, _report} =
               Approval.approve(root, "ci-1", declared, ci: Runs.ci(), tours: true)
    end

    test "is not asked of a run without the option", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      assert {:ok, _report} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
    end

    test "replaces an approved run that did not check them, even with the same figures", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      dir =
        Runs.write!(root, declared, "ci-2", @journey, "en",
          edit: &checked(&1, ["find_the_person", "deactivate"])
        )

      assert {:ok, %{results: [%{outcome: :approved, figures: figures}]}} =
               Approval.approve(root, "ci-2", declared, ci: Runs.ci(), tours: true)

      assert Enum.all?(figures, &match?({_, :unchanged}, &1))

      approved = Lock.approved_dir(root, "en", @journey)

      assert File.read!(Path.join(approved, "manifest.json")) ==
               File.read!(Path.join(dir, "manifest.json"))

      assert Runs.assert_lock_is_exact!(root).journeys[@journey]["en"].run == "ci-2"
    end

    test "keeps an approved run that checked them, when nothing else changed", %{
      root: root,
      declared: declared
    } do
      checked = &checked(&1, ["find_the_person", "deactivate"])
      Runs.write!(root, declared, "ci-1", @journey, "en", edit: checked)
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci(), tours: true)
      lock_bytes = File.read!(Lock.path(root))

      Runs.write!(root, declared, "ci-2", @journey, "en",
        edit: &checked.(%{&1 | commit: "fedcba9876543210fedcba9876543210fedcba98"})
      )

      assert {:ok, %{results: [%{outcome: :kept}]}} =
               Approval.approve(root, "ci-2", declared, ci: Runs.ci(), tours: true)

      assert File.read!(Lock.path(root)) == lock_bytes
    end

    test "without the option, an approved run that did not check them is kept as before", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      Runs.write!(root, declared, "ci-2", @journey, "en",
        edit: &checked(&1, ["find_the_person", "deactivate"])
      )

      assert {:ok, %{results: [%{outcome: :kept}]}} =
               Approval.approve(root, "ci-2", declared, ci: Runs.ci())
    end
  end

  describe "approve refuses, and writes nothing, for" do
    test "a failing run", context do
      refuses(context, &%{&1 | status: :failed}, "the run failed")
    end

    test "an errored run", context do
      refuses(context, &%{&1 | status: :errored}, "the run errored")
    end

    test "a run that needed a retry", context do
      refuses(
        context,
        &%{&1 | retries: 1},
        "the run needed 1 retry; only a pass on the first attempt is approvable"
      )
    end

    test "a step that passed on its second attempt", context do
      refuses(
        context,
        &Runs.step(&1, "deactivate", fn step -> %{step | attempts: 2} end),
        "step deactivate took 2 attempts"
      )
    end

    test "a step that passed after the runner retried a navigation inside it", context do
      retry = %{"kind" => "navigation", "app" => "main", "reason" => "net::ERR_EMPTY_RESPONSE"}
      boot = %{"kind" => "boot", "app" => "main", "reason" => "the app did not boot"}

      refuses(
        context,
        &Runs.step(&1, "deactivate", fn step -> %{step | retries: [retry, retry, boot]} end),
        "step deactivate retried 1 boot and 2 navigations inside the step (flaky); only a " <>
          "pass with no retry is approvable"
      )
    end

    test "a run from a browser build other than the pinned one", %{root: root, declared: declared} do
      Lock.write!(%Lock{browser: %{name: "chromium", version: "140.0.7339.207"}}, root)
      Runs.write!(root, declared, "ci-1", @journey, "en")
      assert {:error, problems} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      assert Enum.any?(
               problems,
               &(&1 =~
                   "the run is from chromium 141.0.7390.37, but the lock pins chromium 140.0.7339.207")
             )

      assert {:ok, %Lock{journeys: journeys}} = Lock.read(root)
      assert journeys == %{}
    end

    test "a run of a declaration other than the current one", %{root: root, declared: declared} do
      Runs.write!(root, changed_declaration(declared), "ci-1", @journey, "en")
      problems = refused(root, declared, "ci-1")
      assert Enum.any?(problems, &(&1 =~ "the run proves declaration")), inspect(problems)
    end

    test "a run that names another version", context do
      refuses(
        context,
        &%{&1 | version: 2},
        "the run is of version 2, but the journey is at version 1"
      )
    end

    test "a locale the journey does not declare", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "de")
      problems = refused(root, declared, "ci-1")

      assert "#{@journey}/de: the journey is not declared in locale de (it declares en, fr)" in problems
    end

    test "a journey no configured module declares", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      problems = refused(root, Map.delete(declared, @journey), "ci-1")
      assert "#{@journey}/en: no configured module declares journey #{@journey}" in problems
    end

    test "a failed, errored or skipped step", context do
      for status <- [:failed, :errored, :skipped] do
        refuses(
          context,
          &Runs.step(&1, "deactivate", fn step -> %{step | status: status, error: "boom"} end),
          "step deactivate #{status}: boom"
        )
      end
    end

    test "a missing step", context do
      refuses(
        context,
        &%{&1 | steps: Enum.reject(&1.steps, fn s -> s.name == "deactivate" end)},
        "step deactivate was not recorded"
      )
    end

    test "a step the journey does not declare", context do
      extra = %Manifest.Step{
        name: "bonus",
        actor: "admin",
        status: :passed,
        cursor: %{from: 0, to: 0}
      }

      refuses(context, &%{&1 | steps: &1.steps ++ [extra]}, "step bonus is not declared")
    end

    test "steps out of order", context do
      refuses(context, &%{&1 | steps: Enum.reverse(&1.steps)}, "not in the declared order")
    end

    test "a step run as another persona", context do
      refuses(
        context,
        &Runs.step(&1, "deactivate", fn step -> %{step | actor: "leaver"} end),
        "step deactivate ran as leaver, but the declaration says admin"
      )
    end

    test "an unmeasured step: no cursor window", context do
      refuses(
        context,
        &Runs.step(&1, "leaver_is_signed_in", fn step -> %{step | cursor: nil} end),
        "step leaver_is_signed_in recorded no cursor window"
      )
    end

    test "an unmeasured step: a trace expected but none recorded", context do
      for edit <- [&%{&1 | correlation_id: nil}, &%{&1 | span_ids: []}] do
        refuses(
          context,
          &Runs.step(&1, "deactivate", edit),
          "step deactivate expects a trace but recorded no correlation id"
        )
      end
    end

    test "an unsettled figure", context do
      refuses(
        context,
        &Runs.figure(&1, "find_the_person", "people", fn f -> %{f | settled: false} end),
        "figure people was captured before the page settled"
      )
    end

    test "an unmeasured figure: no raster hash", context do
      refuses(
        context,
        &Runs.figure(&1, "find_the_person", "people", fn f -> %{f | raster_sha256: nil} end),
        "figure people has no raster hash, so it was not measured"
      )
    end

    test "a declared figure not captured, or one captured that is not declared", context do
      refuses(
        context,
        &Runs.step(&1, "deactivate", fn s -> %{s | figures: []} end),
        "step deactivate did not capture figure deactivated"
      )

      refuses(
        context,
        &Runs.figure(&1, "deactivate", "deactivated", fn f -> %{f | name: "other"} end),
        "captured figure other, which it does not declare"
      )
    end

    test "a figure captured twice", context do
      refuses(
        context,
        &Runs.step(&1, "deactivate", fn s -> %{s | figures: s.figures ++ s.figures} end),
        "captured figure deactivated twice"
      )
    end

    test "a highlight declared but not recorded, or recorded but not declared", context do
      refuses(
        context,
        &Runs.figure(&1, "find_the_person", "people", fn f -> %{f | highlight: nil} end),
        "figure people declares a highlight but recorded no highlight box"
      )

      refuses(
        context,
        &Runs.figure(&1, "deactivate", "deactivated", fn f ->
          %{f | highlight: %{x: 0, y: 0, width: 1, height: 1}}
        end),
        "figure deactivated recorded a highlight box but declares no highlight"
      )
    end

    test "a figure whose file is missing", %{root: root, declared: declared} do
      dir = Runs.write!(root, declared, "ci-1", @journey, "en")
      File.rm!(Path.join(dir, @people <> ".png"))
      problems = refused(root, declared, "ci-1")

      assert Enum.any?(problems, &(&1 =~ "figure people file #{@people}.png cannot be read")),
             inspect(problems)
    end

    test "a figure whose bytes, pixels or size are not what the manifest says", context do
      other = Runs.raster(40, 30, [{0, 0, <<0, 0, 0, 255>>}])

      refuses(
        context,
        &Runs.figure(&1, "find_the_person", "people", fn f ->
          %{f | file_sha256: Json.sha256("x")}
        end),
        "has its file's sha256"
      )

      refuses(
        context,
        &Runs.figure(&1, "find_the_person", "people", fn f ->
          %{f | raster_sha256: Raster.hash(other)}
        end),
        "has raster hash"
      )

      refuses(
        context,
        &Runs.figure(&1, "find_the_person", "people", fn f -> %{f | width: 41} end),
        "is 40x30, but the manifest says 41x30"
      )
    end

    test "a figure file that is not a PNG", %{root: root, declared: declared} do
      dir = Runs.write!(root, declared, "ci-1", @journey, "en")
      path = Path.join(dir, "manifest.json")
      {:ok, manifest} = Manifest.read(path)
      File.write!(Path.join(dir, @people <> ".png"), "not a png")

      manifest
      |> Runs.figure("find_the_person", "people", &%{&1 | file_sha256: Json.sha256("not a png")})
      |> Manifest.write!(dir)

      problems = refused(root, declared, "ci-1")

      assert Enum.any?(problems, &(&1 =~ "figure people file does not decode: not a PNG")),
             inspect(problems)
    end

    test "a missing manifest", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      dir = Runs.write!(root, declared, "ci-1", @journey, "fr")
      File.rm!(Path.join(dir, "manifest.json"))

      problems = refused(root, declared, "ci-1")

      assert Enum.any?(problems, &(&1 =~ "#{@journey}/fr:" and &1 =~ "no manifest")),
             inspect(problems)
    end

    test "a journey directory with no locale under it", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      File.mkdir_p!(Path.join(Run.dir(root, "ci-1"), "remove_a_person"))
      problems = refused(root, declared, "ci-1")

      assert Enum.any?(problems, &(&1 =~ "remove_a_person/(none):" and &1 =~ "no manifest")),
             inspect(problems)
    end

    test "a malformed manifest", %{root: root, declared: declared} do
      dir = Runs.write!(root, declared, "ci-1", @journey, "en")
      File.write!(Path.join(dir, "manifest.json"), ~s({"format": 2, "status": "passed"}))
      problems = refused(root, declared, "ci-1")
      assert "#{@journey}/en: manifest.steps: missing" in problems

      File.write!(Path.join(dir, "manifest.json"), "{")
      assert [problem] = refused(root, declared, "ci-1")
      assert problem =~ "#{@journey}/en: manifest: not JSON"
    end

    test "a manifest filed under another run, journey or locale", context do
      refuses(
        context,
        &%{&1 | run_id: "ci-100"},
        ~s(manifest.run_id is "ci-100", but it was found under "ci-1")
      )

      refuses(
        context,
        &%{&1 | locale: "fr"},
        ~s(manifest.locale is "fr", but it was found under "en")
      )
    end

    test "a run that mixes browser builds", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")

      Runs.write!(root, declared, "ci-1", @journey, "fr",
        edit: &%{&1 | browser: %{&1.browser | version: "151.0.7922.108"}}
      )

      problems = refused(root, declared, "ci-1")
      assert Enum.any?(problems, &(&1 =~ "the run mixes browser builds")), inspect(problems)
    end

    test "a whole run when only one of its candidates is bad", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      Runs.write!(root, declared, "ci-1", @journey, "fr", edit: &%{&1 | status: :failed})
      assert [problem] = refused(root, declared, "ci-1")
      assert problem == "#{@journey}/fr: the run failed"
    end

    test "a run that does not exist, is empty or is not a run id", %{
      root: root,
      declared: declared
    } do
      assert ["no run r9" <> _] = refused(root, declared, "r9")
      File.mkdir_p!(Run.dir(root, "r9"))
      assert ["run r9 holds no journeys"] = refused(root, declared, "r9")
      assert [~s("../r9" is not a run id)] = refused(root, declared, "../r9")
    end

    test "any run while the lock does not read", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      File.mkdir_p!(Path.dirname(Lock.path(root)))

      File.write!(
        Lock.path(root),
        ~s({"format": 1, "browser": null, "tolerance": {"pixels": 32}, "journeys": {}})
      )

      assert {:error, problems} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      assert Enum.any?(problems, &(&1 =~ "tolerance.channel_delta: missing"))
    end

    test "every problem at once", context do
      problems =
        refuses(
          context,
          fn manifest ->
            manifest
            |> Map.put(:retries, 2)
            |> Runs.step("deactivate", &%{&1 | attempts: 3, status: :failed})
            |> Runs.figure("find_the_person", "people", &%{&1 | settled: false})
          end,
          "the run needed 2 retries"
        )

      assert length(problems) >= 4
    end
  end

  describe "the run's CI job" do
    test "is looked up once, by CI run id and the run's commit, and recorded in the lock", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-41", @journey, "en")
      Runs.write!(root, declared, "ci-41", @journey, "fr")
      test = self()

      lookup = fn run_id, commit ->
        send(test, {:looked_up, run_id, commit})
        Runs.ci(job: "Journeys (advisory)", job_id: 99).(run_id, commit)
      end

      assert {:ok, report} = Approval.approve(root, "ci-41", declared, ci: lookup)
      assert_received {:looked_up, 41, commit}
      refute_received {:looked_up, _, _}
      assert commit == Runs.commit()

      job = %AshJourneys.CiJob{
        run_id: 41,
        job: "Journeys (advisory)",
        job_id: 99,
        conclusion: "success",
        attempt: 1,
        tree: Runs.tree()
      }

      assert report.ci == job
      {:ok, lock} = Lock.read(root)
      assert lock.journeys[@journey]["en"].ci == job
      assert lock.journeys[@journey]["fr"].ci == job
    end

    test "that concluded anything but success refuses the run", context do
      for conclusion <- ["failure", "cancelled", "timed_out", "skipped", "neutral", "unknown"] do
        root = Runs.root(%{test: "#{context.test} #{conclusion}"})
        Runs.write!(root, context.declared, "ci-1", @journey, "en")

        assert {:error, [problem]} =
                 Approval.approve(root, "ci-1", context.declared,
                   ci: Runs.ci(conclusion: conclusion)
                 )

        assert problem ==
                 ~s(the CI job "Journeys" \(job 7 of CI run 1\) concluded #{conclusion}; ) <>
                   "only a job that concluded success is approvable"

        refute File.exists?(Lock.path(root))
      end
    end

    test "that was run again refuses the run, even when it passed", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")

      assert {:error, [problem]} =
               Approval.approve(root, "ci-1", declared, ci: Runs.ci(attempt: 2))

      assert problem =~ "concluded on attempt 2; only a job that passed on its first attempt"
      refute File.exists?(Lock.path(root))
    end

    test "that could not be looked up refuses the run with the lookup's reasons", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      errored = fn _run_id, _commit -> {:error, ["gh api … exited 1: HTTP 404"]} end

      assert {:error, ["gh api … exited 1: HTTP 404"]} =
               Approval.approve(root, "ci-1", declared, ci: errored)

      refute File.exists?(Lock.path(root))
    end

    test "that the lookup answers with something other than a job refuses the run", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")

      for answer <- [{:ok, %{conclusion: "success"}}, {:error, []}, :ok, nil] do
        assert {:error, [problem]} =
                 Approval.approve(root, "ci-1", declared, ci: fn _, _ -> answer end)

        assert problem =~ "the CI lookup answered"
      end

      refute File.exists?(Lock.path(root))
    end

    test "of another CI run refuses the run", %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      other = fn _run_id, commit -> Runs.ci(run_id: 2).(2, commit) end

      assert {:error, [problem]} = Approval.approve(root, "ci-1", declared, ci: other)
      assert problem =~ "is of CI run 2, not of run ci-1"
    end

    test "is required: a run with no lookup, or not from CI, is refused", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      Runs.write!(root, declared, "local-0123456789ab", @journey, "en")

      assert {:error, [problem]} = Approval.approve(root, "ci-1", declared)
      assert problem =~ "no CI lookup was given"

      assert {:error, [problem]} =
               Approval.approve(root, "local-0123456789ab", declared, ci: Runs.ci())

      assert problem =~ "run local-0123456789ab is not a CI run"
      refute File.exists?(Lock.path(root))
    end

    test "tests one commit: a run whose manifests record two is refused", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en")

      Runs.write!(root, declared, "ci-1", @journey, "fr",
        edit: &%{&1 | commit: String.duplicate("e", 40)}
      )

      assert {:error, [problem]} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      assert problem =~ "the run's manifests record 2 commits"
    end

    test "joins the run's other problems, so every reason is given at once", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", @journey, "en", edit: &%{&1 | status: :failed})

      assert {:error, problems} =
               Approval.approve(root, "ci-1", declared, ci: Runs.ci(attempt: 3))

      assert Enum.any?(problems, &(&1 =~ "concluded on attempt 3"))
      assert Enum.any?(problems, &(&1 == "#{@journey}/en: the run failed"))
    end

    test "of an approved run the lock does not record means a re-shot run is approved, not kept",
         %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", @journey, "en")
      {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      approved = Lock.approved_dir(root, "en", @journey)
      manifest = File.read!(Path.join(approved, "manifest.json"))
      Runs.downgrade_lock!(root)
      assert {:ok, %{journeys: %{@journey => %{"en" => %{ci: nil}}}}} = Lock.read(root)

      assert {:ok, %{results: [%{outcome: :approved}]}} =
               Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      assert File.read!(Path.join(approved, "manifest.json")) == manifest
      {:ok, lock} = Lock.read(root)
      assert %AshJourneys.CiJob{run_id: 1, attempt: 1} = lock.journeys[@journey]["en"].ci
      assert lock.journeys[@journey]["en"].hash == declared[@journey].hash
    end
  end

  describe "steps_problems/3, for a caller with a manifest and no directory" do
    setup %{declared: declared} do
      ir = declared[@journey].ir
      rasters = Runs.rasters(declared, @journey)
      %{ir: ir, manifest: Runs.manifest(declared, "ci-1", @journey, "en", rasters)}
    end

    test "a measured run has none, without reading a file", %{ir: ir, manifest: manifest} do
      assert Approval.steps_problems(manifest, ir, :recorded) == []
      assert Approval.steps_problems(manifest, ir, :none) == []
    end

    test "a run that recorded no steps, or not every declared one", %{ir: ir, manifest: m} do
      declared = Enum.map(ir["steps"], & &1["name"])

      for figures <- [:recorded, :none] do
        problems = Approval.steps_problems(%{m | steps: []}, ir, figures)
        assert problems == Enum.map(declared, &"step #{&1} was not recorded")

        missing = %{m | steps: Enum.reject(m.steps, &(&1.name == "deactivate"))}

        assert Approval.steps_problems(missing, ir, figures) == [
                 "step deactivate was not recorded"
               ]
      end
    end

    test "unmeasured steps: no cursor window, no trace, another persona, a retry", %{
      ir: ir,
      manifest: manifest
    } do
      unmeasured =
        Runs.step(manifest, "deactivate", fn step ->
          %{step | cursor: nil, correlation_id: nil, span_ids: [], actor: "leaver", attempts: 2}
        end)

      for figures <- [:recorded, :none] do
        problems = Approval.steps_problems(unmeasured, ir, figures)

        for expected <- [
              "recorded no cursor window",
              "expects a trace but recorded no correlation id",
              "ran as leaver",
              "took 2 attempts"
            ],
            do: assert(Enum.any?(problems, &(&1 =~ "step deactivate " <> expected)))
      end
    end

    test ":recorded checks what the manifest records of each figure; :none checks none", %{
      ir: ir,
      manifest: manifest
    } do
      unsettled =
        Runs.figure(manifest, "find_the_person", "people", &%{&1 | settled: false})

      assert ["step find_the_person figure people was captured before the page settled"] =
               Approval.steps_problems(unsettled, ir, :recorded)

      no_figures = %{manifest | steps: Enum.map(manifest.steps, &%{&1 | figures: []})}
      assert Approval.steps_problems(no_figures, ir, :none) == []

      problems = Approval.steps_problems(no_figures, ir, :recorded)
      assert problems != []
      assert Enum.all?(problems, &(&1 =~ "did not capture figure"))
    end
  end

  describe "steps_problems/4: an :operated run proven by its deployment" do
    setup %{declared: declared} do
      ir = declared[@journey].ir
      rasters = Runs.rasters(declared, @journey)
      ran = Runs.manifest(declared, "operated-1", @journey, "en", rasters)

      # As a runner against a deployment records it: no figures, and no trace or
      # span window it could read. The host dates it by its own clock.
      operated = %{
        ran
        | environment: :operated,
          started_at: ~U[2026-12-02 09:00:00Z],
          finished_at: ~U[2026-12-02 09:04:00Z],
          steps:
            Enum.map(
              ran.steps,
              &%{&1 | figures: [], cursor: nil, correlation_id: nil, span_ids: []}
            )
      }

      %{ir: ir, ran: ran, operated: operated, proof: [{"deactivate", "host-corr-1"}]}
    end

    defp proven(manifest, ir, proof),
      do: Approval.steps_problems(manifest, ir, :none, proof: proof)

    test "a traced step is measured by the host's proof alone", %{ir: ir} = ctx do
      assert proven(ctx.operated, ir, ctx.proof) == []

      # What the runner says of the trace is diagnosis: neither needed nor read.
      said =
        Runs.step(ctx.operated, "deactivate", &%{&1 | correlation_id: "client", span_ids: ["s"]})

      assert proven(said, ir, ctx.proof) == []

      # Untraced steps may be proven too.
      assert proven(ctx.operated, ir, [{"find_the_person", "host-0"} | ctx.proof]) == []
    end

    test "a traced step with no proof entry is not measured, whatever the runner recorded",
         %{ir: ir} = ctx do
      claimed =
        Runs.step(ctx.operated, "deactivate", &%{&1 | correlation_id: "client", span_ids: ["s"]})

      for manifest <- [ctx.operated, claimed], proof <- [[], [{"find_the_person", "host-0"}]] do
        assert proven(manifest, ir, proof) == [
                 "step deactivate expects a trace but its deployment proved no correlation id " <>
                   "for it, so it was not measured"
               ]
      end
    end

    test "a run with no clock, half a clock, or a clock that runs backwards", %{ir: ir} = ctx do
      assert proven(%{ctx.operated | started_at: nil, finished_at: nil}, ir, ctx.proof) == [
               "the run records no started_at; an :operated run is dated by its deployment's clock",
               "the run records no finished_at; an :operated run is dated by its deployment's clock"
             ]

      assert proven(%{ctx.operated | finished_at: nil}, ir, ctx.proof) == [
               "the run records no finished_at; an :operated run is dated by its deployment's clock"
             ]

      backwards = %{ctx.operated | finished_at: ~U[2026-12-02 08:59:59Z]}

      assert proven(backwards, ir, ctx.proof) == [
               "the run finished at 2026-12-02T08:59:59Z, before it started at 2026-12-02T09:00:00Z"
             ]
    end

    test "a run that recorded figures", %{ir: ir} = ctx do
      with_figures = %{ctx.ran | environment: :operated, started_at: ctx.operated.started_at}
      with_figures = %{with_figures | finished_at: ctx.operated.finished_at}

      assert proven(with_figures, ir, ctx.proof) == [
               "an :operated run records no figures; figures come only from a seeded world"
             ]
    end

    test "a proof of a step the run did not record", %{ir: ir} = ctx do
      assert proven(ctx.operated, ir, [{"wave_goodbye", "host-9"} | ctx.proof]) == [
               "the host proves step wave_goodbye, which the run did not record"
             ]

      skipped = %{
        ctx.operated
        | steps: Enum.reject(ctx.operated.steps, &(&1.name == "deactivate"))
      }

      assert proven(skipped, ir, ctx.proof) == [
               "the host proves step deactivate, which the run did not record",
               "step deactivate was not recorded"
             ]
    end

    test "a proof out of order, twice for a step, or one correlation id for two steps",
         %{ir: ir} = ctx do
      assert proven(ctx.operated, ir, [{"deactivate", "h-2"}, {"find_the_person", "h-1"}]) == [
               "the host proves steps in the order deactivate, find_the_person, but the run " <>
                 "recorded them as find_the_person, deactivate"
             ]

      assert proven(ctx.operated, ir, [{"deactivate", "h-1"}, {"deactivate", "h-2"}]) == [
               "the host proves step deactivate more than once; a step is proven by one correlation id"
             ]

      assert proven(ctx.operated, ir, [{"find_the_person", "h-1"}, {"deactivate", "h-1"}]) == [
               "steps find_the_person, deactivate are proven by one correlation id h-1; " <>
                 "each step is proven by its own"
             ]
    end

    test "a proof that is not one proves nothing", %{ir: ir} = ctx do
      for proof <- [nil, "host-corr-1", %{"deactivate" => "host-corr-1"}] do
        assert [problem] = proven(ctx.operated, ir, proof)
        assert problem =~ "not a list of {step, correlation id}, so it proves nothing"
      end

      for entry <- [{"deactivate", ""}, {"deactivate", nil}, {"", "h"}, {"deactivate"}, "x"] do
        assert [problem] = proven(ctx.operated, ir, [entry])
        assert problem =~ "not {step, correlation id} as two non-empty strings"
      end
    end

    test "the other step checks still hold", %{ir: ir} = ctx do
      unmeasured =
        Runs.step(ctx.operated, "deactivate", &%{&1 | actor: "leaver", attempts: 2})

      problems = proven(unmeasured, ir, ctx.proof)

      for expected <- ["ran as leaver", "took 2 attempts"],
          do: assert(Enum.any?(problems, &(&1 =~ "step deactivate " <> expected)))

      failed = Runs.step(ctx.operated, "deactivate", &%{&1 | status: :failed, error: "gone"})
      assert "step deactivate failed: gone" in proven(failed, ir, ctx.proof)
    end

    test "no step is asked for a cursor window, which is over spans the runner cannot read",
         %{ir: ir} = ctx do
      assert Enum.all?(ctx.operated.steps, &(&1.cursor == nil))
      assert proven(ctx.operated, ir, ctx.proof) == []

      # A window the runner recorded anyway is neither needed nor read.
      windowed = Runs.step(ctx.operated, "deactivate", &%{&1 | cursor: %{from: 0, to: 3}})
      assert proven(windowed, ir, ctx.proof) == []

      # Without a proof, a step with no window is unmeasured, as before.
      unwindowed = Runs.step(ctx.ran, "deactivate", &%{&1 | cursor: nil})

      assert "step deactivate recorded no cursor window, so its assertions were not measured" in Approval.steps_problems(
               unwindowed,
               ir,
               :recorded
             )
    end

    test "a proof is taken only for an :operated run", %{ir: ir} = ctx do
      for environment <- [:test, :staging] do
        assert Approval.steps_problems(%{ctx.ran | environment: environment}, ir, :recorded,
                 proof: ctx.proof
               ) == [
                 "a host proof is taken only for an :operated run; a #{environment} run is " <>
                   "measured by the trace it recorded"
               ]
      end
    end

    test "without a proof, its traced steps are unmeasured, whatever the runner recorded",
         %{ir: ir} = ctx do
      claimed =
        Runs.step(ctx.operated, "deactivate", &%{&1 | correlation_id: "client", span_ids: ["s"]})

      for manifest <- [ctx.operated, claimed] do
        assert Approval.steps_problems(manifest, ir, :none) == proven(manifest, ir, [])

        assert Approval.steps_problems(manifest, ir, :none) == [
                 "step deactivate expects a trace but its deployment proved no correlation id " <>
                   "for it, so it was not measured"
               ]
      end

      undated = %{claimed | started_at: nil, finished_at: nil}

      assert "the run records no started_at; an :operated run is dated by its deployment's clock" in Approval.steps_problems(
               undated,
               ir,
               :none
             )
    end
  end

  # The same journey with one changed word: a new declaration hash.
  defp changed_declaration(declared) do
    ir = Map.put(declared[@journey].ir, "title", "Revoke the access of a leaver")
    assert Ir.hash(ir) != declared[@journey].hash
    %{declared | @journey => %{declared[@journey] | ir: ir, hash: Ir.hash(ir)}}
  end
end
