defmodule AshJourneys.PurposeTest do
  @moduledoc """
  A journey's purposes: the default leaves every IR byte as it was, a journey without
  `:docs` needs no kind or narration, a bad `purpose` is a compile error with its
  reason, and every path that would approve or publish a journey that is not a
  documentation journey refuses it, saying why.
  """

  # async: false: a test here compiles a manual, which reads `config :ash_journeys,
  # journeys: [...]` with `Application.compile_env/3`, so it sets that key globally.
  use ExUnit.Case, async: false

  import Spark.Test

  alias AshJourneys.{Approval, Export, Index, Info, Ir, Lock, Manual, Purpose, Tour}
  alias AshJourneys.A2ui.HelpArticle
  alias AshJourneys.Test.{Domain, JourneySource, PurposeJourneys, Runs}

  @golden Path.expand("../fixtures/ir_golden", __DIR__)
  @fixtures %{
    "offboarding" => AshJourneys.Test.Offboarding,
    "team_journeys" => AshJourneys.Test.TeamJourneys,
    "process_journeys" => AshJourneys.Test.ProcessJourneys
  }

  @not_docs "not a documentation journey: its purposes are acceptance, regression; " <>
              "only a journey whose purposes include docs is approved or published"

  describe "the default purpose" do
    # Written from the IR at ee30c83, before purposes existed.
    test "every fixture journey's IR is, byte for byte, the canonical JSON it was" do
      files = File.ls!(@golden)
      assert length(files) == 4

      for file <- files do
        [prefix, id, "json"] = String.split(file, ".")
        module = Map.fetch!(@fixtures, prefix)
        journey = Enum.find(Info.journeys(module), &(Atom.to_string(&1.name) == id))
        ir = Ir.build(journey)

        assert Ir.canonical_json(ir) == File.read!(Path.join(@golden, file)),
               "journey #{id}'s IR bytes changed"

        refute Map.has_key?(ir, "purpose")
        assert Purpose.of(ir) == [:docs]
      end
    end

    test "declaring `purpose [:docs]` is declaring none: the same IR, byte for byte" do
      plain = compile_one(journey_with(""))
      explicit = compile_one(journey_with("purpose [:docs]"))
      wrapped = compile_one(journey_with("purpose :docs"))

      assert Ir.canonical_json(explicit) == Ir.canonical_json(plain)
      assert Ir.canonical_json(wrapped) == Ir.canonical_json(plain)
      refute Map.has_key?(plain, "purpose")
    end
  end

  describe "a journey that is not a documentation journey" do
    test "compiles with no kind and no narration, and its IR says what it is for" do
      ir = Info.ir(PurposeJourneys, :check_a_removal)

      assert ir["purpose"] == ["acceptance", "regression"]
      refute Map.has_key?(ir, "kind")
      assert Purpose.of(ir) == [:acceptance, :regression]
      refute Purpose.docs?(ir)
      assert Purpose.refusal(ir) == @not_docs
    end

    test "its purposes are in the IR in one order, however they were written" do
      one = compile_one(journey_with("purpose [:regression, :acceptance]", kind: false))
      other = compile_one(journey_with("purpose [:acceptance, :regression]", kind: false))

      assert one["purpose"] == ["acceptance", "regression"]
      assert Ir.hash(one) == Ir.hash(other)
    end

    test "a journey for every purpose is a documentation journey" do
      ir = Info.ir(PurposeJourneys, :remove_a_person_for_every_purpose)
      assert ir["purpose"] == ["docs", "acceptance", "regression"]
      assert ir["kind"] == "tutorial"
      assert Purpose.docs?(ir)
      assert Purpose.refusal(ir) == nil
    end
  end

  describe "`purpose` is verified" do
    test "with :docs among its purposes, a journey still needs a kind" do
      message =
        assert_one_error(journey_with("purpose [:docs, :acceptance]", kind: false))

      assert message =~
               "is a documentation journey (its purposes include :docs) and names no kind"
    end

    test "with :docs among its purposes, every step still needs narration" do
      message =
        assert_one_error(journey_with("purpose [:acceptance, :docs]", narration: false))

      assert message =~ "step :find has no narration"
    end

    test "without :docs, neither a kind nor narration is needed" do
      assert [] = errors(journey_with("purpose [:acceptance]", kind: false, narration: false))
    end

    test "an unknown purpose names itself and the purposes there are" do
      message = assert_one_error(journey_with("purpose [:acceptance, :marketing]"))

      assert message =~
               "declares purpose :marketing, which is not a journey purpose; the purposes are " <>
                 "[:docs, :acceptance, :regression]"
    end

    test "an empty list of purposes" do
      message = assert_one_error(journey_with("purpose []"))
      assert message =~ "declares no purpose"
      assert message =~ "leave `purpose` out for the default, [:docs]"
    end

    test "a purpose given twice" do
      message = assert_one_error(journey_with("purpose [:acceptance, :regression, :acceptance]"))
      assert message =~ "declares purpose :acceptance more than once"
    end

    test "the error points at the journey" do
      source = JourneySource.module(fresh(), journey_with("purpose [:nonsense]"))
      [{_module, [error]}] = dsl_errors(do: JourneySource.compile(source))

      assert :erl_anno.line(error.location) == JourneySource.line_of(source, "journey :sample")
    end

    test "a purpose that is not an atom is refused by the option's type" do
      source = JourneySource.module(fresh(), journey_with(~s(purpose ["docs"])))
      assert_raise Spark.Error.DslError, ~r/purpose/, fn -> JourneySource.compile(source) end
    end
  end

  describe "every publication path refuses a journey that is not a documentation journey" do
    setup context do
      %{root: Runs.root(context), declared: Runs.declared([PurposeJourneys])}
    end

    test "approval refuses its run, naming the journey and why", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", "check_a_removal", "en")

      assert {:error, problems} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      assert ("check_a_removal/en: " <> @not_docs) in problems
      refute File.exists?(Lock.path(root))
    end

    test "the lock check reports it once, as not docs, and passes it", %{
      root: root,
      declared: declared
    } do
      {:ok, lock} = Lock.read(root)
      status = Lock.check(root, lock, declared)

      assert status.not_docs == [{"check_a_removal", [@not_docs]}]
      assert status.unapproved == [{"remove_a_person_for_every_purpose", "en"}]
      assert status.stale ++ status.altered ++ status.drifted == []

      assert Mix.Tasks.AshJourneys.Lock.format(status, 2) =~
               "not docs    check_a_removal: " <> @not_docs
    end

    test "the lock's gate refuses it as :not_docs, even with an approved run", %{root: root} do
      # A documentation journey, approved, then declared for acceptance only.
      declared = Runs.declared()
      Runs.write!(root, declared, "ci-1", "remove_a_person", "en")
      assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      {:ok, lock} = Lock.read(root)
      assert Lock.check(root, lock, declared).current == [{"remove_a_person", "en"}]

      moved = acceptance_only(declared, "remove_a_person")

      assert {:error, :not_docs, [reason]} =
               Lock.verify(root, lock, "remove_a_person", moved["remove_a_person"], "en")

      assert reason =~ "not a documentation journey: its purposes are acceptance"

      status = Lock.check(root, lock, moved)
      assert status.current == []
      assert status.orphaned == [{"remove_a_person", "en"}]
      assert [{"remove_a_person", [^reason]}] = status.not_docs

      assert {:not_proven, :not_docs, [^reason]} =
               Index.status(root, lock, moved["remove_a_person"], "en")

      guide = Index.guide(root, lock, moved["remove_a_person"], "en")
      assert %{status: :not_docs, reasons: [^reason], title: nil, steps: nil} = guide
      assert "remove_a_person" in Index.for_surface(declared, :people)
      refute "remove_a_person" in Index.for_surface(moved, :people)

      assert {:error, :not_docs, [^reason]} =
               Tour.for_surface(root, lock, moved["remove_a_person"], :people, "en")

      assert {:error, :not_docs, [^reason]} =
               HelpArticle.node(root, lock, moved["remove_a_person"], "en",
                 figure_url: &"/figures/#{&1}.png"
               )

      assert {:ok, export} = Export.pages(root, Map.take(moved, ["remove_a_person"]))
      assert export.pages == []
      assert export.left_out == [%{journey: "remove_a_person", reason: reason}]
    end

    test "a journey without a kind has a guide with none, and still no words", %{
      root: root,
      declared: declared
    } do
      {:ok, lock} = Lock.read(root)
      guide = Index.guide(root, lock, declared["check_a_removal"], "en")

      assert %{id: "check_a_removal", kind: nil, status: :not_docs, reasons: [@not_docs]} = guide
      assert guide.surfaces == ["people"]
      assert Index.for_surface(declared, :people) == ["remove_a_person_for_every_purpose"]
    end

    test "the export leaves it out and names it; the task says so", %{
      root: root,
      declared: declared
    } do
      Runs.write!(root, declared, "ci-1", "remove_a_person_for_every_purpose", "en")
      assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      assert {:ok, export} = Export.pages(root, declared)
      assert Enum.map(export.pages, & &1.path) == ["en/remove_a_person_for_every_purpose.md"]
      assert export.left_out == [%{journey: "check_a_removal", reason: @not_docs}]
    end

    test "a manual's content refuses it", %{root: root} do
      declared = Runs.declared([AshJourneys.Test.Offboarding, AshJourneys.Test.TeamJourneys])
      {:ok, manuals} = Manual.declared([AshJourneys.Test.Manuals])
      moved = acceptance_only(declared, "revoke_a_leavers_access")

      assert {:error, reasons} =
               Manual.content(root, moved, manuals["administrators"], "en",
                 manifest_opts: [catalog: :admin_v1]
               )

      assert Enum.any?(
               reasons,
               &(&1 =~
                   "revoke_a_leavers_access (en) is not_docs: not a documentation journey")
             )
    end

    test "a manual that holds one does not compile" do
      Application.put_env(:ash_journeys, :journeys, [PurposeJourneys])

      on_exit(fn ->
        Application.put_env(:ash_journeys, :journeys, [
          AshJourneys.Test.Offboarding,
          AshJourneys.Test.TeamJourneys
        ])
      end)

      module = fresh()

      source = """
      defmodule #{inspect(module)} do
        use AshJourneys.Manual

        manual :checks do
          title "Checks"
          journeys [:check_a_removal]
          locales [:en]
          persona :admin, "Administrator"
        end
      end
      """

      assert [{^module, [error]}] = dsl_errors(do: JourneySource.compile(source))

      assert error.message =~
               "manual :checks holds journey :check_a_removal, which is not a documentation " <>
                 "journey (its purposes are [:regression, :acceptance]); a manual holds only " <>
                 "journeys whose purposes include :docs"
    end
  end

  describe "a journey for every purpose publishes as a documentation journey does" do
    setup context do
      %{root: Runs.root(context)}
    end

    test "its page is the docs-only journey's page, but for its id and hash", %{root: root} do
      declared =
        [AshJourneys.Test.Offboarding, PurposeJourneys]
        |> Runs.declared()
        |> Map.drop(["revoke_a_leavers_access"])

      for id <- ["remove_a_person", "remove_a_person_for_every_purpose"],
          do: Runs.write!(root, declared, "ci-1", id, "en")

      assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      {:ok, lock} = Lock.read(root)
      status = Lock.check(root, lock, declared)

      assert {"remove_a_person_for_every_purpose", "en"} in status.current
      assert status.not_docs == [{"check_a_removal", [@not_docs]}]

      assert {:ok, export} = Export.pages(root, declared)
      pages = Map.new(export.pages, &{&1.path, &1.markdown})
      every = declared["remove_a_person_for_every_purpose"]
      docs = declared["remove_a_person"]

      assert pages["en/remove_a_person_for_every_purpose.md"]
             |> String.replace("remove_a_person_for_every_purpose", "remove_a_person")
             |> String.replace(every.hash, docs.hash) ==
               pages["en/remove_a_person.md"]

      assert %{status: :proven, title: "Remove a person"} = Index.guide(root, lock, every, "en")
    end
  end

  describe "the guide reads" do
    setup context do
      root = Runs.root(context)
      declared = Runs.declared([PurposeJourneys])
      Runs.write!(root, declared, "ci-1", "remove_a_person_for_every_purpose", "en")
      assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

      previous = Application.fetch_env!(:ash_journeys, :journeys)
      Application.put_env(:ash_journeys, :journeys, [PurposeJourneys])
      Application.put_env(:ash_journeys, :root, root)

      on_exit(fn ->
        Application.put_env(:ash_journeys, :journeys, previous)
        Application.delete_env(:ash_journeys, :root)
      end)
    end

    test "list only documentation journeys" do
      assert Enum.map(Domain.guides!("en"), & &1.id) == ["remove_a_person_for_every_purpose"]

      assert Enum.map(Domain.guides_for_surface!(:people, "en"), & &1.id) ==
               ["remove_a_person_for_every_purpose"]
    end

    test "refuse one that is not, by id, with the reason" do
      assert {:error, error} = Domain.guide("check_a_removal", "en")
      assert Exception.message(error) =~ "journey check_a_removal is not a guide: " <> @not_docs

      assert %{status: :proven} = Domain.guide!("remove_a_person_for_every_purpose", "en")
    end
  end

  defp acceptance_only(declared, id) do
    Map.update!(declared, id, fn journey ->
      ir = Map.put(journey.ir, "purpose", ["acceptance"])
      %{journey | ir: ir, hash: Ir.hash(ir)}
    end)
  end

  defp fresh, do: JourneySource.fresh(__MODULE__)

  # One journey `:sample` with the default header, plus `extra` header lines.
  # `kind: false` leaves the kind out; `narration: false` the step's `say`.
  defp journey_with(extra, opts \\ []) do
    kind = if Keyword.get(opts, :kind, true), do: "kind :how_to\n", else: ""

    say =
      if Keyword.get(opts, :narration, true),
        do: ~S|say "Open %{surface}.", surface: ui(:people)|,
        else: ""

    header = """
    version 1
    #{kind}#{extra}
    title "A sample"
    goal "It is done."
    outcome "It is done."
    locales [:en]
    persona :admin, :tenant_admin
    persona :leaver, :member
    world bind: [leaver: {:user, :leaver}]
    """

    JourneySource.journey(
      """
      step :find, as: :admin do
        open :people
        #{say}
      end
      """,
      header: header
    )
  end

  defp compile_one(journey) do
    module = fresh()
    [^module] = module |> JourneySource.module(journey) |> JourneySource.compile()
    Info.ir(module, :sample)
  end

  defp errors(journey) do
    module = fresh()

    case dsl_errors(do: module |> JourneySource.module(journey) |> JourneySource.compile()) do
      [{^module, errors}] -> errors
      [] -> []
    end
  end

  defp assert_one_error(journey) do
    assert [%Spark.Error.DslError{message: message}] = errors(journey)
    message
  end
end
