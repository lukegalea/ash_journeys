defmodule AshJourneys.PendingTest do
  @moduledoc """
  A pending journey: it compiles and verifies, a reference the host does not declare
  yet is one of its blockers instead of an error, every other mistake is still an
  error, it fails once nothing blocks it, and every path that would run, approve or
  publish it refuses it, saying why.
  """

  # async: false: a test here compiles a manual, which reads `config :ash_journeys,
  # journeys: [...]` with `Application.compile_env/3`, so it sets that key globally.
  use ExUnit.Case, async: false

  import Spark.Test

  alias AshJourneys.{Approval, Export, Index, Info, Ir, Lock, Pending, Tour}
  alias AshJourneys.Test.{Domain, JourneySource, Runs}

  @reason "needs archived records in the world"

  # The same step as every fixture journey's: it resolves everywhere.
  @resolving """
  step :find, as: :admin do
    open :people
    say "Open %{surface}.", surface: ui(:people)
  end
  """

  describe "a pending journey's blockers" do
    test "are the references the host does not declare yet, as plain data" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open %{surface}.", surface: ui(:people)
        row_action "people.archive", on: :leaver
        figure :list, frame: {:table, "archived_people"}
        open_row "archived_people", on: :leaver
        fill "form.create", email: "a@example.com", nickname: "Al"
        expect shows: [{:section, "archived"}]
      end

      step :browse, as: :admin do
        open :assets
        tab "assets.tab.deleted"
        say "Open %{surface}.", surface: ui(:assets)
      end

      step :restore, as: :admin do
        open :archive
        say "Open the archive."
      end
      """

      {module, errors} = compile(steps, pending: @reason)
      assert errors == []
      assert Info.pending(module, :sample) == @reason

      blockers = Info.blockers(module, :sample)

      assert Enum.map(blockers, &Map.take(&1, [:kind, :id, :surface, :step])) == [
               %{kind: :row_action, id: "people.archive", surface: :people, step: :find},
               %{kind: :table, id: "archived_people", surface: :people, step: :find},
               %{kind: :field, id: {"form.create", :nickname}, surface: :people, step: :find},
               %{kind: :section, id: "archived", surface: :people, step: :find},
               %{kind: :anchor, id: "assets.tab.deleted", surface: :assets, step: :browse},
               %{kind: :surface, id: :archive, surface: nil, step: :restore}
             ]

      [row_action | _] = blockers
      assert row_action.message =~ ~s(row action "people.archive": surface :people has no row)

      assert Pending.describe(row_action) ==
               "step :find: " <> row_action.message
    end

    test "are each reported once, though several steps name the same one" do
      steps = """
      step :one, as: :admin do
        open :archive
        say "Open the archive."
      end

      step :two, as: :admin do
        open :archive
        say "Open it again."
      end
      """

      {module, []} = compile(steps, pending: @reason)
      assert [%{kind: :surface, id: :archive, step: :one}] = Info.blockers(module, :sample)
    end

    test "include a world binding the world says it cannot supply" do
      header = header(~S|world bind: [leaver: {:user, :leaver}, old: {:archived, :one}]|)

      {module, []} =
        compile(@resolving,
          pending: @reason,
          header: header,
          world: "AshJourneys.Test.SupplyingWorld"
        )

      assert [
               %{
                 kind: :binding,
                 id: :old,
                 step: nil,
                 message:
                   "world binding :old: AshJourneys.Test.SupplyingWorld cannot supply {:archived, :one}"
               }
             ] = Info.blockers(module, :sample)
    end

    test "are none for a journey that is not pending" do
      {module, []} = compile(@resolving)
      assert Info.pending(module, :sample) == nil
      assert Info.blockers(module, :sample) == []
    end
  end

  describe "a journey that is not pending fails on what would be a blocker" do
    test "a missing row action, table and anchor are errors" do
      steps = """
      step :find, as: :admin do
        open :assets
        say "Open %{surface}.", surface: ui(:assets)
        tab "assets.tab.deleted"
        row_action "assets.archive", on: :leaver
      end
      """

      {_module, errors} = compile(steps)
      messages = Enum.map(errors, & &1.message)
      assert length(messages) == 2
      assert Enum.any?(messages, &(&1 =~ ~s(has no :tab anchor "assets.tab.deleted")))
      assert Enum.any?(messages, &(&1 =~ ~s(has no row action "assets.archive")))
    end

    test "a binding the world cannot supply is an error, at the world" do
      header = header(~S|world bind: [leaver: {:user, :leaver}, old: {:archived, :one}]|)

      {_module, [error]} =
        compile(@resolving, header: header, world: "AshJourneys.Test.SupplyingWorld")

      assert error.message ==
               "world binding :old: AshJourneys.Test.SupplyingWorld cannot supply {:archived, :one}"
    end

    test "a world that does not say what it supplies is not asked" do
      header = header(~S|world bind: [leaver: {:user, :leaver}, old: {:archived, :one}]|)
      assert {_module, []} = compile(@resolving, header: header)
    end
  end

  describe "everything else still fails a pending journey" do
    test "a misspelt persona" do
      steps = """
      step :find, as: :admn do
        open :archive
        say "Open the archive."
      end
      """

      assert {_module, [error]} = compile(steps, pending: @reason)
      assert error.message =~ "is taken as :admn"
    end

    test "a misspelt binding" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open %{surface}.", surface: ui(:people)
        row_action "people.archive", on: :lever
      end
      """

      assert {_module, [error]} = compile(steps, pending: @reason)
      assert error.message =~ ":lever"
    end

    test "missing narration on a documentation journey" do
      steps = """
      step :find, as: :admin do
        open :archive
      end
      """

      assert {_module, [error]} = compile(steps, pending: @reason)
      assert error.message =~ "step :find has no narration"
    end

    test "an anchor of another kind than the step needs" do
      steps = """
      step :find, as: :admin do
        open :assets
        tab "assets.card.open"
        say "Open %{surface}.", surface: ui(:assets)
      end
      """

      assert {_module, [error]} = compile(steps, pending: @reason)
      assert error.message =~ "is a :card anchor, not a :tab one"
    end

    test "a fill value that does not cast to a field the form has" do
      steps = """
      step :find, as: :admin do
        open :teams
        fill "form.create", name: "X", size: "many"
        say "Open the teams."
      end

      step :later, as: :admin do
        open :archive
        say "Open the archive."
      end
      """

      assert {_module, [error]} = compile(steps, pending: @reason)
      assert error.message =~ ~s("many" does not cast to :size)
    end

    test "a trace naming an action the resource does not have" do
      steps = """
      step :find, as: :admin do
        open :people
        say "Open %{surface}.", surface: ui(:people)
        expect trace: [{:ash_action, :suspend}]
      end

      step :later, as: :admin do
        open :archive
        say "Open the archive."
      end
      """

      assert {_module, [error]} = compile(steps, pending: @reason)
      assert error.message =~ "which AshJourneys.Test.Member does not have"
    end

    test "an unknown step kind" do
      steps = """
      step :find, as: :admin do
        open :archive
        wave_at "the archive"
        say "Open the archive."
      end
      """

      assert_raise CompileError, fn -> compile(steps, pending: @reason) end
    end

    test "a malformed option" do
      steps = """
      step :find, as: :admin do
        open :assets
        sort "assets.sort.name", :sideways
        say "Open the archive."
      end
      """

      assert_raise Spark.Error.DslError, ~r/direction/, fn -> compile(steps, pending: @reason) end
    end

    test "a reason that is not a string" do
      assert_raise Spark.Error.DslError, ~r/pending/, fn ->
        compile(@resolving, pending: :soon)
      end
    end
  end

  describe "the reason" do
    test "a blank one fails, at the journey" do
      source_steps = """
      step :find, as: :admin do
        open :archive
        say "Open the archive."
      end
      """

      for reason <- ["", "   "] do
        {_module, errors} = compile(source_steps, pending: reason)

        assert [%Spark.Error.DslError{message: message}] = errors
        assert message =~ "journey :sample is pending with a blank reason"
      end
    end
  end

  describe "a pending journey with no blocker left" do
    test "fails, saying it is ready to run" do
      {source, errors} = compile_source(@resolving, pending: @reason)

      assert [%Spark.Error.DslError{message: message, location: location}] = errors

      assert message ==
               "journey :sample is ready to run: remove `pending` (#{inspect(@reason)}); " <>
                 "every reference it makes resolves"

      assert :erl_anno.line(location) == JourneySource.line_of(source, "journey :sample")
    end

    test "fails once the world can supply what it binds" do
      header = header(~S|world bind: [leaver: {:user, :leaver}, lamp: {:asset, :lamp}]|)

      {_module, [error]} =
        compile(@resolving,
          pending: @reason,
          header: header,
          world: "AshJourneys.Test.SupplyingWorld"
        )

      assert error.message =~ "is ready to run: remove `pending`"
    end
  end

  describe "the IR" do
    test "carries the reason, so pending and not pending hash differently" do
      {pending, []} = compile(steps_on(:archive), pending: @reason)
      {not_pending, _errors} = compile(steps_on(:archive))

      pending_ir = Info.ir(pending, :sample)
      not_pending_ir = Info.ir(not_pending, :sample)

      assert pending_ir["pending"] == @reason
      refute Map.has_key?(not_pending_ir, "pending")
      assert Map.delete(pending_ir, "pending") == not_pending_ir
      assert Ir.hash(pending_ir) != Ir.hash(not_pending_ir)
      assert Pending.reason(pending_ir) == @reason
      assert Pending.pending?(pending_ir)
      refute Pending.pending?(not_pending_ir)
      assert Pending.refusal(not_pending_ir) == nil
    end
  end

  describe "every path that would run, approve or publish it refuses it" do
    setup context do
      %{root: Runs.root(context), declared: Runs.declared()}
    end

    test "approval refuses its run, naming the journey and why", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", "remove_a_person", "en")
      pending = pending(declared, "remove_a_person")

      assert {:error, problems} = Approval.approve(root, "ci-1", pending, ci: Runs.ci())
      assert ("remove_a_person/en: " <> refusal()) in problems
      refute File.exists?(Lock.path(root))
    end

    test "the lock gate refuses it as :pending, the lock check passes it, and nothing lists it",
         %{root: root, declared: declared} do
      Runs.write!(root, declared, "ci-1", "remove_a_person", "en")
      assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      {:ok, lock} = Lock.read(root)

      pending = pending(declared, "remove_a_person")
      journey = pending["remove_a_person"]

      assert {:error, :pending, [refusal()]} ==
               Lock.verify(root, lock, "remove_a_person", journey, "en")

      status = Lock.check(root, lock, pending)
      assert status.pending == [{"remove_a_person", [refusal()]}]
      refute {"remove_a_person", "en"} in status.current
      assert status.orphaned == []
      assert status.stale ++ status.altered ++ status.drifted == []

      assert Mix.Tasks.AshJourneys.Lock.format(status, map_size(pending)) =~
               "pending     remove_a_person: " <> refusal()

      assert {:not_proven, :pending, [refusal()]} == Index.status(root, lock, journey, "en")
      assert %{status: :pending, title: nil, steps: nil} = Index.guide(root, lock, journey, "en")
      refute "remove_a_person" in Index.for_surface(pending, :people)

      assert {:error, :pending, [refusal()]} ==
               Tour.for_surface(root, lock, journey, :people, "en")

      assert {:ok, export} = Export.pages(root, Map.take(pending, ["remove_a_person"]))
      assert export.pages == []
      assert export.left_out == [%{journey: "remove_a_person", reason: refusal()}]
    end

    test "an operated run of one is never judged", %{declared: declared} do
      ir = pending(declared, "remove_a_person")["remove_a_person"].ir

      assert Approval.steps_problems(%AshJourneys.Manifest{environment: :operated}, ir, :none,
               proof: []
             ) == [refusal()]
    end

    test "a manual that holds one does not compile" do
      module = JourneySource.fresh(__MODULE__)
      journeys = JourneySource.fresh(__MODULE__)

      journeys
      |> JourneySource.module(JourneySource.journey(steps_on(:archive), header: pending_header()))
      |> JourneySource.compile()

      previous = Application.fetch_env!(:ash_journeys, :journeys)
      Application.put_env(:ash_journeys, :journeys, [journeys])
      on_exit(fn -> Application.put_env(:ash_journeys, :journeys, previous) end)

      source = """
      defmodule #{inspect(module)} do
        use AshJourneys.Manual

        manual :later do
          title "Later"
          journeys [:sample]
          locales [:en]
          persona :admin, "Administrator"
          persona :leaver, "Leaver"
        end
      end
      """

      assert [{^module, [error]}] = dsl_errors(do: JourneySource.compile(source))

      assert error.message =~
               "manual :later holds journey :sample, which is pending " <>
                 "(#{inspect(@reason)}); a pending journey is never published"
    end
  end

  describe "the guide reads" do
    setup context do
      root = Runs.root(context)
      module = JourneySource.fresh(__MODULE__)

      module
      |> JourneySource.module(JourneySource.journey(steps_on(:archive), header: pending_header()))
      |> JourneySource.compile()

      previous = Application.fetch_env!(:ash_journeys, :journeys)
      Application.put_env(:ash_journeys, :journeys, [module])
      Application.put_env(:ash_journeys, :root, root)

      on_exit(fn ->
        Application.put_env(:ash_journeys, :journeys, previous)
        Application.delete_env(:ash_journeys, :root)
      end)
    end

    test "leave it out, and refuse it by id with the reason" do
      assert Domain.guides!("en") == []
      assert {:error, error} = Domain.guide("sample", "en")
      assert Exception.message(error) =~ "journey sample is not a guide: " <> refusal()
    end
  end

  defp refusal,
    do: "pending (#{@reason}); a pending journey is never run, approved or published"

  defp pending(declared, id) do
    Map.update!(declared, id, fn journey ->
      ir = Map.put(journey.ir, "pending", @reason)
      %{journey | ir: ir, hash: Ir.hash(ir)}
    end)
  end

  defp steps_on(surface) do
    """
    step :find, as: :admin do
      open #{inspect(surface)}
      say "Open it."
    end
    """
  end

  defp pending_header, do: header("world bind: [leaver: {:user, :leaver}]", @reason)

  defp header(world, pending \\ nil) do
    pending = if pending, do: "pending #{inspect(pending)}\n", else: ""

    """
    version 1
    kind :how_to
    #{pending}title "A sample"
    goal "It is done."
    outcome "It is done."
    locales [:en]
    persona :admin, :tenant_admin
    persona :leaver, :member
    #{world}
    """
  end

  # Compiles journey `:sample` with `steps`; `pending:` adds the line (a string,
  # or any other term to write as given). Returns {module, errors}.
  defp compile(steps, opts \\ []) do
    {_source, errors, module} = compile_all(steps, opts)
    {module, errors}
  end

  defp compile_source(steps, opts) do
    {source, errors, _module} = compile_all(steps, opts)
    {source, errors}
  end

  defp compile_all(steps, opts) do
    module = JourneySource.fresh(__MODULE__)
    header = Keyword.get(opts, :header, header("world bind: [leaver: {:user, :leaver}]"))

    header =
      case Keyword.fetch(opts, :pending) do
        {:ok, reason} ->
          String.replace(header, "kind :how_to\n", "kind :how_to\npending #{inspect(reason)}\n")

        :error ->
          header
      end

    source =
      JourneySource.module(
        module,
        JourneySource.journey(steps, header: header),
        Keyword.take(opts, [:world])
      )

    errors =
      case dsl_errors(do: JourneySource.compile(source)) do
        [{^module, errors}] -> errors
        [] -> []
      end

    {source, errors, module}
  end
end
