defmodule Mix.Tasks.AshJourneysDriftTest do
  # The task reads the working directory, JOURNEYS_RUN_ID and --recipe.
  use ExUnit.Case, async: false

  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"

  setup context do
    root = Runs.root(context)
    previous = Application.get_env(:ash_journeys, :journeys)
    Application.put_env(:ash_journeys, :journeys, [AshJourneys.Test.Offboarding])
    Application.put_env(:ash_journeys, :ci_job, "Journeys")
    Runs.fake_gh!(root, Runs.github(1))
    Mix.shell(Mix.Shell.Process)
    cwd = File.cwd!()
    File.cd!(root)
    System.put_env("JOURNEYS_RUN_ID", "ci-2")

    on_exit(fn ->
      File.cd!(cwd)
      Mix.shell(Mix.Shell.IO)
      System.delete_env("JOURNEYS_RUN_ID")
      Application.delete_env(:ash_journeys, :ci_job)

      if previous,
        do: Application.put_env(:ash_journeys, :journeys, previous),
        else: Application.delete_env(:ash_journeys, :journeys)
    end)

    declared = Runs.declared()

    Runs.write!(root, declared, "ci-1", @journey, "en")
    Runs.write!(root, declared, "ci-1", @journey, "fr")
    Runs.write!(root, declared, "ci-1", "remove_a_person", "en")
    Mix.Task.rerun("ash_journeys.approve", ["ci-1"])
    _ = output()

    %{root: root, declared: declared}
  end

  defp output do
    receive do
      {:mix_shell, :info, [message]} -> message
    after
      0 -> flunk("the task printed nothing")
    end
  end

  test "a run that matches every approved run", %{root: root, declared: declared} do
    for {journey, locale} <- [{@journey, "en"}, {@journey, "fr"}, {"remove_a_person", "en"}],
        do: Runs.write!(root, declared, "ci-2", journey, locale)

    Mix.Task.rerun("ash_journeys.drift", [])
    assert output() == "ash_journeys.drift: run ci-2 matches every approved run"

    Mix.Task.rerun("ash_journeys.drift", ["--check"])
    assert output() == "ash_journeys.drift: run ci-2 matches every approved run"
  end

  test "--check fails on drift, with the problems and the recipe line", %{
    root: root,
    declared: declared
  } do
    Runs.write!(root, declared, "ci-2", @journey, "en")

    Mix.Task.rerun("ash_journeys.drift", [])
    message = output()

    assert message ==
             "ash_journeys.drift: run ci-2 differs from what the lock approves:\n" <>
               "  remove_a_person/en: approved, but it did not run\n" <>
               "  #{@journey}/fr: approved, but it did not run\n" <>
               "approve a run that matches: mix ash_journeys.approve ci-2"

    error = assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.drift", ["--check"]) end

    assert error.message =~
             "ash_journeys.drift: run ci-2 differs from the approved lock in 2 way(s)"
  end

  test "--recipe replaces the default line", %{root: root, declared: declared} do
    Runs.write!(root, declared, "ci-2", @journey, "en")

    Mix.Task.rerun("ash_journeys.drift", [
      "--recipe",
      "re-approve from the artifact: mix ash_journeys.approve \"$JOURNEYS_RUN_ID\""
    ])

    message = output()
    assert message =~ "  #{@journey}/fr: approved, but it did not run"

    assert message =~
             "re-approve from the artifact: mix ash_journeys.approve \"$JOURNEYS_RUN_ID\""

    refute message =~ "approve a run that matches"
  end

  test "without a run id argument or the environment the task refuses, and so does an unknown option" do
    System.delete_env("JOURNEYS_RUN_ID")

    assert_raise Mix.Error, ~r/give the run to compare as an argument/, fn ->
      Mix.Task.rerun("ash_journeys.drift", [])
    end

    System.put_env("JOURNEYS_RUN_ID", "ci-2")

    assert_raise Mix.Error, ~r/usage: mix ash_journeys\.drift/, fn ->
      Mix.Task.rerun("ash_journeys.drift", ["--fix"])
    end
  end

  test "a lock that does not read is itself a difference", %{root: root} do
    File.mkdir_p!(Path.dirname(AshJourneys.Lock.path(root)))
    File.write!(AshJourneys.Lock.path(root), "{")

    Mix.Task.rerun("ash_journeys.drift", [])
    assert output() =~ "not JSON"
  end
end
