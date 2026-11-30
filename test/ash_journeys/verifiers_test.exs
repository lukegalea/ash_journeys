defmodule AshJourneys.VerifiersTest do
  @moduledoc """
  Every verifier rule, each with a journey that breaks it and the line its error
  points at. Errors are collected with `Spark.Test` rather than printed.
  """

  use ExUnit.Case, async: true

  import Spark.Test
  import AshJourneys.Test.JourneySource

  @valid_step """
  step :find, as: :admin do
    open :people
    say "Open %{surface}.", surface: ui(:people)
  end
  """

  # Compiles one journey with `steps` and returns {source, errors}.
  defp verify(steps, opts \\ []) do
    module = fresh(__MODULE__)
    source = module(module, journey(steps, opts), opts)

    errors =
      case dsl_errors(do: compile(source)) do
        [{^module, errors}] -> errors
        [] -> []
      end

    {source, errors}
  end

  # Asserts exactly one error, matching `pattern`, located at the line holding `marker`.
  defp assert_located(steps, pattern, marker, opts \\ []) do
    {source, errors} = verify(steps, opts)
    assert [%Spark.Error.DslError{message: message, location: location}] = errors
    assert message =~ pattern
    assert location, "the error carries no location"
    assert :erl_anno.line(location) == line_of(source, marker)
    message
  end

  test "a journey that keeps every rule verifies cleanly" do
    assert {_source, []} = verify(@valid_step)
  end

  describe "the journey on its own terms" do
    test "a step taken as an undeclared persona" do
      steps = """
      step :find, as: :auditor do
        open :people
        say "Open the list."
      end
      """

      message = assert_located(steps, "is taken as :auditor", "step :find")
      assert message =~ "[:admin, :leaver]"
    end

    test "a step with no narration" do
      steps = """
      step :silent, as: :admin do
        open :people
        note :tip, "A note is an aside, not narration."
      end
      """

      assert_located(steps, "step :silent has no narration", "step :silent")
    end

    test "two steps with one name" do
      steps = @valid_step <> String.replace(@valid_step, "as: :admin do", "as: :admin do # again")
      assert_located(steps, "step :find is declared more than once", "# again")
    end

    test "two personas with one name" do
      header = """
      version 1
      kind :how_to
      title "T"
      goal "G"
      outcome "O"
      locales [:en]
      persona :admin, :tenant_admin
      persona :admin, :member # again
      """

      assert_located(@valid_step, "persona :admin is declared more than once", "# again",
        header: header
      )
    end

    test "two journeys with one name" do
      module = fresh(__MODULE__)
      source = module(module, journey(@valid_step) <> journey(@valid_step))
      assert [{^module, [error]}] = dsl_errors(do: compile(source))
      assert error.message =~ "journey :sample is declared more than once"
    end

    test "a mask without a size" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        figure :people, mask: [:as_of]
      end
      """

      message = assert_located(steps, "masks :as_of without a fixed-width box", "figure :people")
      assert message =~ ~s({:as_of, width: "6rem"})
    end

    test "a mask whose width is not a length" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        figure :people, mask: [{:as_of, width: "wide"}]
      end
      """

      assert_located(steps, "without a fixed-width box", "figure :people")
    end

    test "a mask with an option other than width" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        figure :people, mask: [{:as_of, width: "6rem", colour: "red"}]
      end
      """

      assert_located(steps, "takes only `width`", "figure :people")
    end

    test "a dialog frame with no confirmed row action before it" do
      steps = """
      step :remove, as: :admin do
        open :people
        figure :confirm, frame: :dialog
        row_action "people.remove", on: :leaver
        say "Remove them."
      end
      """

      assert_located(steps, "figure :confirm frames a dialog", "figure :confirm")
    end

    test "a placeholder with no binding, and a binding with no placeholder" do
      unbound = """
      step :find, as: :admin do
        open :people
        say "Open %{surface}."
      end
      """

      assert_located(unbound, "has no binding for %{surface}", "say ")

      unused = """
      step :find, as: :admin do
        open :people
        say "Open the list.", surface: ui(:people)
      end
      """

      assert_located(unused, "binds surface, which it never uses", "say ")
    end

    test "a placeholder bound to something other than ui/1" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open %{surface}.", surface: "People"
      end
      """

      assert_located(steps, "bind it to ui/1", "say ")
    end

    test "a step naming a record the world does not bind" do
      steps = """
      step :deactivate, as: :admin do
        open :people
        row_action "people.deactivate", on: :ghost
        say "Deactivate them."
      end
      """

      assert_located(steps, ":ghost is not bound by the world", "row_action")
    end

    test "an expect that expects nothing, and an audit with no trace" do
      nothing = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        expect one_correlation: false
      end
      """

      assert_located(nothing, "expect expects nothing", "expect ")

      audit = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        expect audit: true
      end
      """

      assert_located(audit, "audit: true qualifies a trace", "expect ")
    end

    test "timestamps with no clock, and for a record the world does not bind" do
      header = """
      version 1
      kind :how_to
      title "T"
      goal "G"
      outcome "O"
      locales [:en]
      persona :admin, :tenant_admin
      world bind: [leaver: {:user, :leaver}], timestamps: [ghost: [created_on: {1, :hour}]]
      """

      {source, errors} = verify(@valid_step, header: header)
      messages = Enum.map(errors, & &1.message)
      assert Enum.any?(messages, &(&1 =~ "pins :ghost, which `bind` does not bind"))
      assert Enum.any?(messages, &(&1 =~ "give the world a clock"))

      assert Enum.all?(errors, &(:erl_anno.line(&1.location) == line_of(source, "world bind")))
    end

    test "metadata that is not JSON data" do
      header = """
      version 1
      kind :how_to
      title "T"
      goal "G"
      outcome "O"
      locales [:en]
      metadata owner: {:team, 1}
      persona :admin, :tenant_admin
      """

      assert_located(@valid_step, "metadata must be JSON data", "journey :sample", header: header)
    end

    test "a journey with no locales" do
      header = """
      version 1
      kind :how_to
      title "T"
      goal "G"
      outcome "O"
      locales []
      persona :admin, :tenant_admin
      """

      assert_located(@valid_step, "names no locales", "journey :sample", header: header)
    end
  end

  describe "references to the application" do
    test "an unknown surface" do
      steps = """
      step :find, as: :admin do
        open :nowhere
        say "Open the list."
      end
      """

      assert_located(
        steps,
        ":nowhere is not a surface in AshJourneys.Test.Surfaces",
        "open :nowhere"
      )
    end

    test "an unknown surface to land on, and in ui/1" do
      landing = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        expect lands_on: :nowhere
      end
      """

      assert_located(landing, ":nowhere is not a surface", "expect ")

      label = """
      step :find, as: :admin do
        open :people
        say "Open %{surface}.", surface: ui(:nowhere)
      end
      """

      assert_located(label, ":nowhere is not a surface", "say ")
    end

    test "an unknown row-action id" do
      steps = """
      step :deactivate, as: :admin do
        open :people
        row_action "people.suspend", on: :leaver
        say "Suspend them."
      end
      """

      message =
        assert_located(
          steps,
          ~s(surface :people has no row action "people.suspend"),
          "row_action"
        )

      assert message =~ ~s("people.deactivate")
    end

    test "an unknown row-action id in ui/1" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Choose %{action}.", action: ui({:row_action, "people.suspend"})
      end
      """

      assert_located(steps, ~s(has no row action "people.suspend"), "say ")
    end

    test "a row action on a surface that is not an A2UI surface" do
      steps = """
      step :deactivate, as: :admin do
        open :home
        row_action "people.deactivate", on: :leaver
        say "Deactivate them."
      end
      """

      assert_located(steps, "surface :home is not an A2UI surface", "row_action")
    end

    test "a row action before the persona opens any surface" do
      steps = """
      step :deactivate, as: :admin do
        row_action "people.deactivate", on: :leaver
        say "Deactivate them."
      end
      """

      assert_located(steps, "its persona has no surface open", "row_action")
    end

    test "a row action on the surface another persona has open" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open the list."
      end

      step :deactivate, as: :leaver do
        row_action "people.deactivate", on: :leaver
        say "Deactivate them."
      end
      """

      assert_located(steps, "its persona has no surface open", "row_action")
    end

    test "an unknown table" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        figure :people, frame: {:table, "staff"}
      end
      """

      assert_located(steps, ~s(surface :people has no table "staff"), "figure :people")
    end

    test "an unknown Ash action in a trace" do
      steps = """
      step :deactivate, as: :admin do
        open :people
        row_action "people.deactivate", on: :leaver
        say "Deactivate them."
        expect trace: [:handle_event, {:ash_action, :suspend}]
      end
      """

      assert_located(
        steps,
        "trace names Ash action :suspend, which AshJourneys.Test.Member does not have",
        "expect "
      )
    end

    test "an Ash action in a trace with no resource to check it on" do
      steps = """
      step :home, as: :admin do
        open :home
        say "Go home."
        expect trace: [{:ash_action, :read}]
      end
      """

      assert_located(steps, "no resource to check it on", "expect ")
    end

    test "a host module that does not implement its behaviour" do
      module = fresh(__MODULE__)
      source = module(module, journey(@valid_step), surfaces: "AshJourneys.Test.Personas")
      assert [{^module, [error]}] = dsl_errors(do: compile(source))

      assert error.message =~
               "surfaces: AshJourneys.Test.Personas must be a module implementing AshJourneys.SurfaceRegistry"
    end
  end

  describe "forms, rows and what a page shows" do
    # A valid step on the teams surface, with `line` added at the end of its body.
    defp teams_step(line) do
      """
      step :create, as: :admin do
        open :teams
        say "Open the teams."
        #{line}
      end
      """
    end

    test "a journey using every new step verifies cleanly" do
      steps = """
      step :create, as: :admin do
        open :teams
        fill "form.create", name: "Platform", code: "PLT"
        say "Fill in %{name} on %{step}.", name: ui({:field, "form.create", :name}), step: ui({:step, "form.create", "basics"})
        figure :basics, frame: {:form, "form.create"}
        next_step "form.create"
        back "form.create"
        next_step "form.create"
        submit "form.create", as: :team
      end

      step :find, as: :admin do
        search "teams", "Plat"
        open_row "teams", on: :team
        say "Find it in %{section} and choose %{open}.", section: ui({:section, "all"}), open: ui({:primary_action, "teams"})
        expect shows: [{:section, "all"}, {:field, "all", :name}, {:field, "form.update", :code}]
        figure :found, frame: {:section, "all"}
      end
      """

      assert {_source, []} = verify(steps)
    end

    test "an unknown form, in fill, submit, next_step and back" do
      for line <- [
            ~s(fill "form.delete", name: "X"),
            ~s(submit "form.delete"),
            ~s(next_step "form.delete"),
            ~s(back "form.delete")
          ] do
        message =
          assert_located(teams_step(line), ~s(surface :teams has no form "form.delete"), line)

        assert message =~ ~s(["form.create", "form.update"])
      end
    end

    test "an unknown field" do
      line = ~s(fill "form.create", name: "X", colour: "red")
      message = assert_located(teams_step(line), ~s("form.create" has no field :colour), line)
      assert message =~ "[:name, :code, :size, :lead]"
    end

    test "an uncastable fill value names the action input and its type" do
      line = ~s(fill "form.create", name: "X", size: "many")

      message =
        assert_located(
          teams_step(line),
          ~s(fill "form.create": "many" does not cast to :size: the input :size of ) <>
            "AshJourneys.Test.Team.create is Ash.Type.Integer",
          line
        )

      assert message =~ "[min: 1]"
    end

    test "a fill value outside the input's constraints" do
      line = ~s(fill "form.create", name: "X", size: 0)

      message =
        assert_located(teams_step(line), "0 does not cast to :size", line)

      assert message =~ "Ash.Type.Integer [min: 1]"
      assert message =~ "1"
    end

    test "a fill value that is not JSON data" do
      line = ~s(fill "form.create", name: {:a, :b})
      {source, errors} = verify(teams_step(line))

      # It does not cast either; both are said, at the fill.
      assert Enum.map(errors, & &1.message)
             |> Enum.any?(&(&1 =~ "fill :name: the value must be JSON data"))

      assert Enum.all?(errors, &(:erl_anno.line(&1.location) == line_of(source, line)))
    end

    test "walking a form that has no steps" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        next_step "form.create"
      end
      """

      assert_located(
        steps,
        ~s|next_step "form.create": the form has no steps; next_step walks a stepped form|,
        "next_step"
      )
    end

    test "an unknown wizard step in ui/1" do
      line = ~s|say "On %{step}.", step: ui({:step, "form.create", "extras"})|
      steps = teams_step("") |> String.replace(~s(say "Open the teams."), line)
      message = assert_located(steps, ~s(form "form.create" has no step "extras"), "say ")
      assert message =~ ~s(["basics", "details"])
    end

    test "an unknown table, to open a row of and to search" do
      for line <- [~s(open_row "staff", on: :leaver), ~s(search "staff", "x")] do
        message = assert_located(teams_step(line), ~s(surface :teams has no table "staff"), line)
        assert message =~ ~s(["teams"])
      end
    end

    test "a table with no search box" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open the list."
        search "people", "Ana"
      end
      """

      assert_located(steps, ~s(search "people": the table has no search box), "search ")
    end

    test "a table with no primary action in ui/1" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Choose %{open}.", open: ui({:primary_action, "people"})
      end
      """

      assert_located(steps, "the table declares no primary action", "say ")
    end

    test "an unknown section, to expect, to frame and in ui/1" do
      for {line, marker} <- [
            {~s|expect shows: [{:section, "archive"}]|, "expect "},
            {~s|figure :archive, frame: {:section, "archive"}|, "figure "}
          ] do
        message =
          assert_located(teams_step(line), ~s(surface :teams has no section "archive"), marker)

        assert message =~ ~s(["all"])
      end

      line = ~s|say "In %{section}.", section: ui({:section, "archive"})|
      steps = teams_step("") |> String.replace(~s(say "Open the teams."), line)
      assert_located(steps, ~s(surface :teams has no section "archive"), "say ")
    end

    test "an unknown form to frame" do
      line = ~s|figure :form, frame: {:form, "form.delete"}|
      assert_located(teams_step(line), ~s(surface :teams has no form "form.delete"), "figure ")
    end

    test "an unknown field of a section or form, to expect and in ui/1" do
      line = ~s|expect shows: [{:field, "all", :lead}]|
      message = assert_located(teams_step(line), ~s("all" has no field :lead), "expect ")
      assert message =~ "[:name, :code, :size]"

      line = ~s|expect shows: [{:field, "archive", :name}]|

      message =
        assert_located(
          teams_step(line),
          ~s(surface :teams has no form or section "archive"),
          "expect "
        )

      assert message =~ ~s(its forms are ["form.create", "form.update"], its sections ["all"])

      line = ~s|say "Fill in %{name}.", name: ui({:field, "form.create", :colour})|
      steps = teams_step("") |> String.replace(~s(say "Open the teams."), line)
      assert_located(steps, ~s("form.create" has no field :colour), "say ")
    end

    test "an unbound binding to open a row of" do
      line = ~s(open_row "teams", on: :team)
      assert_located(teams_step(line), ":team is not bound by the world", line)
    end

    test "a binding used before the submit that binds it" do
      steps = """
      step :find, as: :admin do
        open :teams
        open_row "teams", on: :team
        say "Open it."
      end

      step :create, as: :admin do
        fill "form.create", name: "Platform"
        submit "form.create", as: :team
        say "Create it."
      end
      """

      assert_located(steps, ":team is not bound by the world", "open_row")
    end

    test "a submit that rebinds a name" do
      line = ~s(submit "form.create", as: :leaver)
      assert_located(teams_step(line), "submit binds :leaver, which is already bound", line)
    end

    test "a trace after a submit is checked against the form's resource" do
      line = ~s|submit "form.create"\n  expect trace: [{:ash_action, :archive}]|

      assert_located(
        teams_step(line),
        "trace names Ash action :archive, which AshJourneys.Test.Team does not have",
        "expect "
      )
    end
  end
end
