defmodule AshJourneys.ProcessStepsTest do
  @moduledoc """
  Steps that walk a process: `expect task:` checked against the host's BPMN at
  compile time, state-machine transitions checked against the seeded world when a
  run starts, and both listed by the index.
  """

  use ExUnit.Case, async: true

  import Spark.Test
  import AshJourneys.Test.JourneySource

  alias AshJourneys.{Approval, Index, Info, Ir, Manifest, Preflight, Run}
  alias AshJourneys.Test.{Account, ProcessJourneys, Runs}

  @task_step """
  step :wait, as: :admin do
    open :home
    say "Wait for the review."
    expect task: TASK, subject: :leaver
  end
  """

  defp task_step(task), do: String.replace(@task_step, "TASK", task)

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

  describe "expect task: at compile time" do
    test "a user task of a registered process verifies cleanly" do
      assert {_source, []} = verify(task_step(~S|{"accounts.close", "Review", :waiting}|))
      assert {_source, []} = verify(task_step(~S|{"accounts.close", "Review", :completed}|))
    end

    test "an unknown process" do
      assert_located(
        task_step(~S|{"accounts.archive", "Review", :waiting}|),
        ~s(expect task "Review": "accounts.archive" is not a process in AshJourneys.Test.Processes),
        "expect task:"
      )
    end

    test "an unknown task, naming the user tasks the process has" do
      assert_located(
        task_step(~S|{"accounts.close", "Approve", :waiting}|),
        ~s|process "accounts.close" has no task "Approve" (its user tasks are ["Review"])|,
        "expect task:"
      )
    end

    test "a service task" do
      assert_located(
        task_step(~S|{"accounts.close", "Archive", :completed}|),
        ~s(task "Archive" of process "accounts.close" is a serviceTask, not a user task),
        "expect task:"
      )
    end

    test "a module with no process registry" do
      assert_located(
        task_step(~S|{"accounts.close", "Review", :waiting}|),
        "naming a process task needs a process registry; give `use AshJourneys.Journeys` a `processes:`",
        "expect task:",
        processes: "nil"
      )
    end

    test "a process registry that is not one" do
      {_source, errors} =
        verify(task_step(~S|{"accounts.close", "Review", :waiting}|), processes: "String")

      assert [%Spark.Error.DslError{message: message}] = errors

      assert message =~
               "processes: String must be a module implementing AshJourneys.ProcessRegistry"
    end

    test "a task with no subject, a subject with no task, and an unbound subject" do
      steps = """
      step :wait, as: :admin do
        open :home
        say "Wait for the review."
        expect task: {"accounts.close", "Review", :waiting}
      end
      """

      assert_located(steps, ~s(expect task: "Review" needs the record), "expect task:")

      steps = """
      step :wait, as: :admin do
        open :home
        say "Wait for the review."
        expect lands_on: :home, subject: :leaver
      end
      """

      assert_located(steps, "expect subject: :leaver names the subject", "expect lands_on:")

      assert_located(
        String.replace(task_step(~S|{"accounts.close", "Review", :waiting}|), ":leaver", ":team"),
        ":team is not bound by the world",
        "expect task:"
      )
    end

    @tag :tmp_dir
    test "without ash_bpmn loaded, naming a task fails compilation saying the dependency is needed",
         %{tmp_dir: dir} do
      # A VM with every code path of this one except ash_bpmn's, so the package is
      # absent exactly as it is from a host that does not depend on it.
      source_file = Path.join(dir, "journey.exs")
      module = fresh(__MODULE__)

      source = module(module, journey(task_step(~S|{"accounts.close", "Review", :waiting}|)))
      File.write!(source_file, source)

      script = Path.join(dir, "verify.exs")

      File.write!(script, """
      IO.puts("ash_bpmn loaded: \#{Code.ensure_loaded?(AshBpmn.Compiler)}")
      Code.compile_file(#{inspect(source_file)})
      """)

      paths =
        for path <- :code.get_path(),
            path = to_string(path),
            "ash_bpmn" not in Path.split(path),
            do: ["-pa", path]

      elixir = System.find_executable("elixir") || flunk("no elixir executable on PATH")
      {output, 0} = System.cmd(elixir, List.flatten(paths) ++ [script], stderr_to_stdout: true)

      assert output =~ "ash_bpmn loaded: false"

      assert output =~
               ~s(expect task "Review": naming a process task needs the ash_bpmn dependency, which is not loaded)

      # Reported as every verifier error is, with the declaration's location.
      assert output =~ "journey.exs:#{line_of(source, "expect task:")}"
    end
  end

  describe "the IR" do
    test "a task is a node of its own after the expect, so an expect without one is unchanged" do
      steps = Info.ir(ProcessJourneys, :close_an_account)["steps"]

      assert List.last(Enum.at(steps, 0)["body"]) == %{
               "type" => "task",
               "process" => "accounts.close",
               "task" => "Review",
               "state" => "waiting",
               "subject" => "account"
             }

      assert [
               %{"type" => "open_row"},
               %{"type" => "fill"},
               %{"type" => "submit"},
               %{"type" => "expect", "trace" => [%{"type" => "ash_action", "action" => "close"}]},
               %{"type" => "task", "state" => "completed"}
             ] = Enum.at(steps, 1)["body"]
    end

    test "an expect with a trace and a task is an expect node followed by a task node" do
      module = fresh(__MODULE__)

      steps = """
      step :wait, as: :admin do
        open :home
        say "Wait for the review."
        expect lands_on: :home, task: {"accounts.close", "Review", :waiting}, subject: :leaver
      end
      """

      [module] = compile(module(module, journey(steps)))

      assert [
               %{"type" => "open"},
               %{"type" => "expect", "lands_on" => "home"} = expect,
               %{"type" => "task", "subject" => "leaver"}
             ] = hd(Info.ir(module, :sample)["steps"])["body"]

      refute Map.has_key?(expect, "task")
      assert Ir.hash(Info.ir(module, :sample)) == Info.hash(module, :sample)
    end
  end

  describe "references/1" do
    test "lists each transition and task a journey walks" do
      {:ok, declared} = AshJourneys.Lock.declared([ProcessJourneys])

      assert {:ok, refs} = Index.references(declared["close_an_account"])

      assert refs.transitions == [
               %{resource: Account, action: :close, from: :open, to: :closed},
               %{resource: Account, action: :close, from: :suspended, to: :closed},
               %{resource: Account, action: :suspend, from: :open, to: :suspended}
             ]

      assert refs.tasks == [
               %{
                 process: "accounts.close",
                 task: "Review",
                 state: :completed,
                 subject: "account"
               },
               %{process: "accounts.close", task: "Review", state: :waiting, subject: "account"}
             ]

      assert refs.acts_on == ["accounts"]
    end

    test "a journey with no transition or task lists none" do
      {:ok, declared} = AshJourneys.Lock.declared([AshJourneys.Test.Offboarding])

      assert {:ok, %{transitions: [], tasks: []}} =
               Index.references(declared["revoke_a_leavers_access"])
    end
  end

  describe "check_world/4, the start-of-run check against the seeded world" do
    defp account(state), do: struct(Account, name: "Acme", state: state)

    test "a journey whose transitions the seeded states allow passes" do
      assert :ok = Preflight.check(ProcessJourneys, :close_an_account)

      assert :ok =
               Preflight.check_world(ProcessJourneys, :close_an_account, %{
                 account: account(:open)
               })
    end

    test "a bound record in a state the transition does not leave fails before the first step, naming the transition and the state" do
      assert {:error, [first | _]} =
               Preflight.check_world(ProcessJourneys, :close_an_account, %{
                 account: account(:suspended)
               })

      assert first ==
               ~s(step :suspend: row action "accounts.suspend" runs the transition ) <>
                 "AshJourneys.Test.Account.suspend, which does not leave :suspended, the state " <>
                 ":account is in; it leaves [:open]"
    end

    test "each transition moves the record on, so a later one is checked from the state it entered" do
      assert {:error, errors} =
               Preflight.check_world(ProcessJourneys, :close_an_account, %{
                 account: account(:closed)
               })

      assert [
               ~s(step :suspend: row action "accounts.suspend" runs the transition AshJourneys.Test.Account.suspend, which does not leave :closed) <>
                 _,
               ~s(step :close: form "form.update" runs the transition AshJourneys.Test.Account.close, which does not leave :closed) <>
                 _
             ] = errors
    end

    test "a state stored as a string is read as the machine's state" do
      assert {:error, [message]} =
               Preflight.check_world(ProcessJourneys, :close_an_account, %{
                 account: account("suspended")
               })

      assert message =~ "does not leave :suspended"
    end

    test "a record whose state is unknown fails the check, never passes it" do
      assert {:error, [first, _second]} =
               Preflight.check_world(ProcessJourneys, :close_an_account, %{})

      assert first =~ ":account's state is unknown: the seeded world binds no record to it"

      assert {:error, [message | _]} =
               Preflight.check_world(ProcessJourneys, :close_an_account, %{account: :acme})

      assert message =~ ":account's state is unknown: its value :acme is not a record"

      assert {:error, [message | _]} =
               Preflight.check_world(ProcessJourneys, :close_an_account, %{account: account(nil)})

      assert message =~ "its record has no :state"
    end

    test "a record a create form binds starts in one of the machine's initial states" do
      module = fresh(__MODULE__)

      steps = """
      step :create, as: :admin do
        open :accounts
        fill "form.create", name: "Acme"
        submit "form.create", as: :account
        say "Create the account."
      end

      step :change, as: :admin do
        row_action "accounts.ACTION", on: :account
        say "Change it."
      end
      """

      [suspends] = compile(module(module, journey(String.replace(steps, "ACTION", "suspend"))))
      assert :ok = Preflight.check_world(suspends, :sample, %{})

      module = fresh(__MODULE__)
      [reopens] = compile(module(module, journey(String.replace(steps, "ACTION", "reopen"))))

      assert {:error, [message]} = Preflight.check_world(reopens, :sample, %{})
      assert message =~ "step :change: row action \"accounts.reopen\""
      assert message =~ "does not leave :open, the state :account is in; it leaves [:suspended]"
    end

    test "an action that is no transition is not checked" do
      assert :ok =
               Preflight.check_world(AshJourneys.Test.Offboarding, :revoke_a_leavers_access, %{})
    end
  end

  describe "a run" do
    @journey "close_an_account"

    setup context do
      %{root: Runs.root(context), declared: Runs.declared([ProcessJourneys])}
    end

    defp write_run!(root, declared, run_id, edit \\ & &1) do
      Runs.write!(root, declared, run_id, @journey, "en", edit: edit)
      Run.dir(root, run_id)
    end

    test "records each task a step expects, and reads it back", %{root: root, declared: declared} do
      dir = write_run!(root, declared, "ci-1")
      {:ok, manifest} = Manifest.read(Path.join([dir, @journey, "en", Manifest.file_name()]))

      assert Enum.map(manifest.steps, & &1.tasks) == [
               [
                 %{
                   process: "accounts.close",
                   task: "Review",
                   state: :waiting,
                   subject: "account",
                   instance: "inst-account"
                 }
               ],
               [
                 %{
                   process: "accounts.close",
                   task: "Review",
                   state: :completed,
                   subject: "account",
                   instance: "inst-account"
                 }
               ]
             ]

      assert {:ok, _report} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
    end

    test "a step that expects no task writes no tasks, as manifests did before them", %{
      root: root
    } do
      declared = Runs.declared()
      Runs.write!(root, declared, "ci-1", "revoke_a_leavers_access", "en")

      path =
        Path.join([Run.dir(root, "ci-1"), "revoke_a_leavers_access", "en", Manifest.file_name()])

      json = path |> File.read!() |> Jason.decode!()

      assert Enum.all?(json["steps"], &(not Map.has_key?(&1, "tasks")))
    end

    test "a task recorded in a state it cannot be in, or with no instance, is a problem", %{
      root: root,
      declared: declared
    } do
      dir = write_run!(root, declared, "ci-1")
      path = Path.join([dir, @journey, "en", Manifest.file_name()])
      json = path |> File.read!() |> Jason.decode!()

      json =
        update_in(json, ["steps", Access.at(0), "tasks", Access.at(0)], fn task ->
          %{task | "state" => "late", "instance" => ""}
        end)

      assert {:error, problems} = Manifest.from_json(json)
      assert Enum.any?(problems, &(&1 =~ "manifest.steps[0].tasks[0].state"))
      assert Enum.any?(problems, &(&1 =~ "manifest.steps[0].tasks[0].instance"))
    end

    test "is approved only when each step recorded the task it expects, in that state", %{
      root: root,
      declared: declared
    } do
      write_run!(
        root,
        declared,
        "ci-1",
        &Runs.step(&1, "suspend", fn step -> %{step | tasks: []} end)
      )

      assert {:error, problems} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      assert ("#{@journey}/en: step suspend expects task Review of accounts.close waiting for " <>
                "account but recorded no such task, so it was not measured") in problems

      write_run!(
        root,
        declared,
        "ci-2",
        &Runs.step(&1, "close", fn step ->
          %{step | tasks: Enum.map(step.tasks, fn task -> %{task | state: :waiting} end)}
        end)
      )

      assert {:error, problems} = Approval.approve(root, "ci-2", declared, ci: Runs.ci())

      assert ("#{@journey}/en: step close expects task Review of accounts.close completed for " <>
                "account but recorded no such task, so it was not measured") in problems

      assert ("#{@journey}/en: step close recorded task Review of accounts.close waiting for " <>
                "account, which it does not expect") in problems
    end
  end
end
