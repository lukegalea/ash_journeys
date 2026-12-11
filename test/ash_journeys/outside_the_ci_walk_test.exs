defmodule AshJourneys.OutsideTheCiWalkTest do
  @moduledoc """
  A mixed walk: journeys proved by the CI browser walk, and journeys proved by
  another transport (`config :ash_journeys, outside_the_ci_walk:`), pass the
  lock together. Reads the application environment, so it runs alone.
  """

  # Reads config :ash_journeys, outside_the_ci_walk:.
  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Lock}
  alias AshJourneys.Test.Runs

  @headless "remove_a_person"
  @browser_build %{name: "chromium", version: "141.0.7390.37"}
  @headless_build %{name: "phoenix_live_view_test", version: "1.2.3"}
  @another_headless %{name: "phoenix_live_view_test", version: "2.0.0"}

  setup context do
    root = Runs.root(context)
    declared = Runs.declared()

    Application.put_env(:ash_journeys, :outside_the_ci_walk, [@headless])
    on_exit(fn -> Application.delete_env(:ash_journeys, :outside_the_ci_walk) end)

    %{root: root, declared: declared}
  end

  # The browser walk approves first and pins its build; the headless journey's
  # run is approved against it from its own transport.
  defp mixed_walk(root, declared) do
    Runs.write!(root, declared, "ci-1", "revoke_a_leavers_access", "en")
    Runs.write!(root, declared, "ci-1", "revoke_a_leavers_access", "fr")
    assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

    Runs.write!(root, declared, "ci-2", @headless, "en",
      edit: fn manifest ->
        %{
          manifest
          | browser: %{
              manifest.browser
              | name: @headless_build.name,
                version: @headless_build.version
            }
        }
      end
    )

    assert {:ok, _} = Approval.approve(root, "ci-2", declared, ci: Runs.ci())
    Lock.read(root)
  end

  test "a mixed walk is approved, and its lock checks as all current", %{
    root: root,
    declared: declared
  } do
    {:ok, lock} = mixed_walk(root, declared)

    assert lock.browser == @browser_build
    assert lock.journeys[@headless]["en"].browser == @headless_build
    assert lock.journeys["revoke_a_leavers_access"]["en"].browser == @browser_build

    status = Lock.check(root, lock, declared)

    assert status.current == [
             {@headless, "en"},
             {"revoke_a_leavers_access", "en"},
             {"revoke_a_leavers_access", "fr"}
           ]

    assert status.stale == []
    assert status.altered == []
  end

  test "a run of an outside-the-walk journey on a third build re-approves without refusal", %{
    root: root,
    declared: declared
  } do
    {:ok, _} = mixed_walk(root, declared)

    Runs.write!(root, declared, "ci-3", @headless, "en",
      edit: fn manifest ->
        %{
          manifest
          | browser: %{
              manifest.browser
              | name: @another_headless.name,
                version: @another_headless.version
            }
        }
      end
    )

    assert {:ok, _} = Approval.approve(root, "ci-3", declared, ci: Runs.ci())

    {:ok, lock} = Lock.read(root)
    assert lock.browser == @browser_build
    assert lock.journeys[@headless]["en"].browser == @another_headless
  end

  test "a walk journey on another build is still refused while the walk's build is pinned", %{
    root: root,
    declared: declared
  } do
    {:ok, _} = mixed_walk(root, declared)

    Runs.write!(root, declared, "ci-3", "revoke_a_leavers_access", "en",
      edit: fn manifest ->
        %{
          manifest
          | browser: %{
              manifest.browser
              | name: @headless_build.name,
                version: @headless_build.version
            }
        }
      end
    )

    assert {:error, [reason]} = Approval.approve(root, "ci-3", declared, ci: Runs.ci())

    assert reason =~
             "the run is from #{@headless_build.name} #{@headless_build.version}, " <>
               "but the lock pins #{@browser_build.name} #{@browser_build.version}"
  end

  test "outside_the_ci_walk?/1 is false with the config absent or unset for the journey" do
    on_exit(fn -> Application.delete_env(:ash_journeys, :outside_the_ci_walk) end)

    Application.delete_env(:ash_journeys, :outside_the_ci_walk)
    refute Lock.outside_the_ci_walk?(@headless)

    Application.put_env(:ash_journeys, :outside_the_ci_walk, ["another_journey"])
    refute Lock.outside_the_ci_walk?(@headless)

    Application.put_env(:ash_journeys, :outside_the_ci_walk, [:remove_a_person])
    assert Lock.outside_the_ci_walk?(@headless)
  end
end
