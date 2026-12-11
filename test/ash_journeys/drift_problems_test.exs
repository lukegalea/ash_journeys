defmodule AshJourneys.DriftProblemsTest do
  @moduledoc """
  `AshJourneys.Drift.problems/2`: the ways a newer run differs from what the
  lock approves. One case reads `config :ash_journeys, outside_the_ci_walk:`, so
  this module runs alone.
  """

  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Drift, Lock}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"

  setup context do
    root = Runs.root(context)
    declared = Runs.declared()

    # The lock approves every fixture journey and locale from one run.
    Runs.write!(root, declared, "ci-1", @journey, "en")
    Runs.write!(root, declared, "ci-1", @journey, "fr")
    Runs.write!(root, declared, "ci-1", "remove_a_person", "en")
    assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

    %{root: root, declared: declared}
  end

  test "a re-shot run with the same declaration and figures matches every approved run", %{
    root: root,
    declared: declared
  } do
    for {journey, locale} <- [{@journey, "en"}, {@journey, "fr"}, {"remove_a_person", "en"}],
        do: Runs.write!(root, declared, "ci-2", journey, locale)

    assert Drift.problems(root, "ci-2") == []
  end

  test "a figure whose raster changed within the lock's tolerance is still no drift", %{
    root: root,
    declared: declared
  } do
    # One pixel differs, and by no more than the tolerance's channel delta:
    # approve would keep the run, so it is no drift.
    wobble = Runs.raster(40, 30, [{0, 0, <<40, 60, 80, 255>>}])

    Runs.write!(root, declared, "ci-2", @journey, "en",
      rasters: Runs.rasters(declared, @journey, wobble)
    )

    assert Drift.problems(root, "ci-2") == [
             "remove_a_person/en: approved, but it did not run",
             "#{@journey}/fr: approved, but it did not run"
           ]
  end

  test "a run that proves another declaration than the approved one", %{
    root: root,
    declared: declared
  } do
    changed = String.duplicate("b", 64)

    Runs.write!(root, declared, "ci-2", @journey, "en", edit: &%{&1 | declaration_hash: changed})

    Runs.write!(root, declared, "ci-2", @journey, "fr")
    Runs.write!(root, declared, "ci-2", "remove_a_person", "en")

    assert [problem] = Drift.problems(root, "ci-2")

    assert problem ==
             "#{@journey}/en: its declaration changed: the approved run proves " <>
               "#{binary_part(declared[@journey].hash, 0, 12)}, this one proves bbbbbbbbbbbb"
  end

  test "a figure whose raster changed beyond the lock's tolerance", %{
    root: root,
    declared: declared
  } do
    repainted = Runs.raster(40, 30, [], <<200, 0, 200, 255>>)

    Runs.write!(root, declared, "ci-2", @journey, "en",
      rasters: Runs.rasters(declared, @journey, repainted)
    )

    problems = Drift.problems(root, "ci-2")
    keys = Runs.figure_keys(declared, @journey)

    assert length(problems) == length(keys) + 2

    for key <- keys do
      assert ("#{@journey}/en: the approved figure for #{key} changed: 1200 px differ, " <>
                "channel delta up to 180 in 40x30 at 0,0") in problems
    end

    assert "remove_a_person/en: approved, but it did not run" in problems
    assert "#{@journey}/fr: approved, but it did not run" in problems
  end

  test "a figure the run captured that nothing approves, and one only the approved run has", %{
    root: root,
    declared: declared
  } do
    key = hd(Runs.figure_keys(declared, @journey))
    [step, figure] = String.split(key, ".")

    Runs.write!(root, declared, "ci-2", @journey, "en",
      edit: fn manifest ->
        Runs.figure(manifest, step, figure, fn fig -> %{fig | name: fig.name <> "_renamed"} end)
      end
    )

    assert Drift.problems(root, "ci-2") == [
             "remove_a_person/en: approved, but it did not run",
             "#{@journey}/en: the approved figure for #{key} is missing from the run",
             "#{@journey}/en: the run captured figure #{key}_renamed, which the lock does not approve",
             "#{@journey}/fr: approved, but it did not run"
           ]
  end

  test "an approved locale the run did not record", %{root: root, declared: declared} do
    Runs.write!(root, declared, "ci-2", @journey, "en")

    assert Drift.problems(root, "ci-2") == [
             "remove_a_person/en: approved, but it did not run",
             "#{@journey}/fr: approved, but it did not run"
           ]
  end

  test "a locale of the run the lock approves nothing for", %{root: root, declared: declared} do
    # The lock stops approving the journey; the run records it anyway.
    {:ok, lock} = Lock.read(root)
    Lock.write!(%{lock | journeys: Map.delete(lock.journeys, @journey)}, root)

    Runs.write!(root, declared, "ci-2", @journey, "en")

    assert Drift.problems(root, "ci-2") == [
             "remove_a_person/en: approved, but it did not run",
             "#{@journey}/en: the run recorded it, and the lock approves nothing for it"
           ]
  end

  test "a candidate whose manifest does not read, and a run that does not exist", %{
    root: root,
    declared: declared
  } do
    Runs.write!(root, declared, "ci-2", @journey, "en")
    File.rm!(Path.join([root, "tmp/journeys/runs/ci-2", @journey, "en", "manifest.json"]))

    manifest = Path.join([root, "tmp/journeys/runs/ci-2", @journey, "en", "manifest.json"])

    assert Drift.problems(root, "ci-2") == [
             "remove_a_person/en: approved, but it did not run",
             "#{@journey}/en: #{manifest}: no manifest",
             "#{@journey}/fr: approved, but it did not run"
           ]

    assert Drift.problems(root, "ci-3") == [
             "no run ci-3 (#{root}/tmp/journeys/runs/ci-3 does not exist)"
           ]
  end

  test "an approved locale of a journey proved outside the CI walk is never reported not run", %{
    root: root,
    declared: declared
  } do
    Application.put_env(:ash_journeys, :outside_the_ci_walk, ["remove_a_person"])
    on_exit(fn -> Application.delete_env(:ash_journeys, :outside_the_ci_walk) end)

    Runs.write!(root, declared, "ci-2", @journey, "en")

    assert Drift.problems(root, "ci-2") == ["#{@journey}/fr: approved, but it did not run"]
  end
end
