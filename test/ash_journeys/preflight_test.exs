defmodule AshJourneys.PreflightTest do
  @moduledoc """
  The start-of-run check: whether a row action asks for confirmation depends on the
  catalog the surface renders with, so a dialog frame is checked here.
  """

  use ExUnit.Case, async: true

  import Spark.Test
  import AshJourneys.Test.JourneySource

  alias AshJourneys.Preflight
  alias AshJourneys.Test.Offboarding

  test "a journey whose declared confirmations match its surfaces passes" do
    assert Preflight.check(Offboarding, :revoke_a_leavers_access, catalog: :admin_v1) == :ok
    assert Preflight.check(Offboarding, :remove_a_person, catalog: :admin_v1) == :ok
  end

  test "a dialog frame on a step whose action asks for no confirmation is rejected" do
    # The basic catalog removes without asking.
    assert {:error, errors} = Preflight.check(Offboarding, :remove_a_person, catalog: :basic)

    assert ("step :remove: figure :confirm frames a dialog, but no row action before it asks " <>
              "for confirmation on this surface") in errors

    assert ~s(step :remove: row action "people.remove" is declared confirm: true, but asks for no confirmation) in errors
  end

  test "an action that asks for confirmation must be declared to" do
    module = fresh(__MODULE__)

    steps = """
    step :remove, as: :admin do
      open :people
      row_action "people.remove", on: :leaver
      say "Remove them."
    end
    """

    assert [] = dsl_errors(do: compile(module(module, journey(steps))))

    assert Preflight.check(module, :sample, catalog: :admin_v1) ==
             {:error,
              [
                ~S|step :remove: row action "people.remove" asks for confirmation (destructive); declare it confirm: true|
              ]}

    assert Preflight.check(module, :sample, catalog: :basic) == :ok
  end

  describe "forms, rows and what a page shows" do
    alias AshJourneys.Test.TeamJourneys

    test "a journey that walks its forms in order, on a catalog drawing what it names, passes" do
      assert Preflight.check(TeamJourneys, :create_and_rename_a_team, catalog: :admin_v1) == :ok
    end

    test "sections and a primary action the run's catalog does not draw are rejected" do
      assert Preflight.check(TeamJourneys, :create_and_rename_a_team, catalog: :basic) ==
               {:error,
                [
                  ~s(step :find: section "all" is not drawn on this catalog),
                  ~s(step :find: field :name of section "all" is not drawn on this catalog),
                  ~s(step :find: table "teams" draws no primary action on this catalog)
                ]}
    end

    defp walk(steps) do
      module = fresh(__MODULE__)

      steps = """
      step :create, as: :admin do
        open :teams
        say "Open the teams."
      #{steps}
      end
      """

      assert [] = dsl_errors(do: compile(module(module, journey(steps))))
      Preflight.check(module, :sample, catalog: :admin_v1)
    end

    test "a field filled on a step the form is not on" do
      assert walk(~s|fill "form.create", name: "A", size: 2\nsubmit "form.create"|) ==
               {:error,
                [
                  ~s(step :create: fill on form "form.create": :size is on step "details", but the form is on step "basics"),
                  ~s(step :create: submit on form "form.create" on step "basics", before its last step "details")
                ]}
    end

    test "next_step past the last step, and back from the first" do
      assert walk(~s|back "form.create"\nnext_step "form.create"\nnext_step "form.create"|) ==
               {:error,
                [
                  ~s(step :create: back on form "form.create" from its first step "basics"),
                  ~s(step :create: next_step on form "form.create" from its last step "details")
                ]}
    end

    test "a create submitted without a field it requires" do
      assert walk(
               ~s|fill "form.create", code: "X"\nnext_step "form.create"\nsubmit "form.create"|
             ) ==
               {:error,
                [
                  ~s(step :create: submit on form "form.create" without filling the fields it requires: :name)
                ]}
    end

    test "an edit form used before its row is opened" do
      assert walk(~s|fill "form.update", name: "B"|) ==
               {:error,
                [
                  ~s(step :create: form "form.update" edits a row of table "teams"; open that row with open_row before using the form)
                ]}

      assert walk(
               ~s|open_row "teams", on: :leaver\nfill "form.update", name: "B"\nnext_step "form.update"\nsubmit "form.update"|
             ) ==
               :ok
    end

    test "a form's progress carries from step to step, and an open starts afresh" do
      module = fresh(__MODULE__)

      steps = """
      step :start, as: :admin do
        open :teams
        fill "form.create", name: "A"
        next_step "form.create"
        say "Start."
      end

      step :finish, as: :admin do
        submit "form.create"
        say "Finish."
      end

      step :again, as: :admin do
        open :teams
        submit "form.create"
        say "Again."
      end
      """

      assert [] = dsl_errors(do: compile(module(module, journey(steps))))

      assert Preflight.check(module, :sample, catalog: :admin_v1) ==
               {:error,
                [
                  ~s(step :again: submit on form "form.create" on step "basics", before its last step "details"),
                  ~s(step :again: submit on form "form.create" without filling the fields it requires: :name)
                ]}
    end
  end
end
