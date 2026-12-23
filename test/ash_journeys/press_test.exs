defmodule AshJourneys.PressTest do
  @moduledoc """
  The step that presses an act a page pins (`press`), and `expect refused:`: each
  compiles only against an act of the surface's `pinned_acts`, becomes an IR node
  naming the act, is checked at the start of a run against the catalog the run
  renders, is listed by the index and is anchored in a tour. A journey that uses
  neither has the IR, and so the hash, it had before.
  """

  use ExUnit.Case, async: true

  import Spark.Test
  import AshJourneys.Test.JourneySource

  alias AshJourneys.{AnchorProvider, Dsl, Index, Info, Ir, Lock, Preflight, SurfaceLookup, Tour}
  alias AshJourneys.Test.{PressJourneys, Proposal, Runs}

  defp ir(journey), do: PressJourneys |> Info.journey!(journey) |> Ir.build()

  describe "the IR" do
    test "a press is a node naming the act, the record it runs on and the surface" do
      [step] = ir(:decide_a_proposal)["steps"]

      assert [open, press, expect] = step["body"]
      assert open == %{"type" => "open", "surface" => "review"}

      assert press == %{
               "type" => "press",
               "act" => "approve",
               "on" => "proposal",
               "confirm" => false,
               "surface" => "review"
             }

      assert expect["type"] == "expect"

      assert [%{"type" => "say", "bindings" => %{"act" => binding}}] = step["narration"]
      assert binding == %{"type" => "press", "act" => "approve", "surface" => "review"}
    end

    test "the values of a prompt are in the node only when the step gives some" do
      [step] = ir(:answer_a_proposal)["steps"]
      press = Enum.find(step["body"], &(&1["type"] == "press"))
      assert press["values"] == %{"verdict" => "yes"}
      assert press["confirm"]

      [step] = ir(:decide_a_proposal)["steps"]
      refute step["body"] |> Enum.find(&(&1["type"] == "press")) |> Map.has_key?("values")
    end

    test "refused is in the expect node only when it is true" do
      [step] = ir(:decide_your_own_proposal)["steps"]
      assert %{"refused" => true} = Enum.find(step["body"], &(&1["type"] == "expect"))

      [step] = ir(:decide_a_proposal)["steps"]
      refute step["body"] |> Enum.find(&(&1["type"] == "expect")) |> Map.has_key?("refused")
    end

    test "every IR survives JSON, and the hash does not depend on how it was written" do
      for name <- [:decide_a_proposal, :answer_a_proposal, :decide_your_own_proposal] do
        ir = ir(name)
        assert ir |> Jason.encode!() |> Jason.decode!() == ir
        assert Ir.hash(ir) =~ ~r/\A[0-9a-f]{64}\z/
      end
    end
  end

  describe "compile-time checks" do
    defp verify(steps) do
      module = fresh(__MODULE__)
      source = module(module, journey(steps))

      errors =
        case dsl_errors(do: compile(source)) do
          [{^module, errors}] -> errors
          [] -> []
        end

      {source, errors}
    end

    defp assert_located(steps, pattern, marker) do
      {source, errors} = verify(steps)
      assert [%Spark.Error.DslError{message: message, location: location}] = errors
      assert message =~ pattern
      assert :erl_anno.line(location) == line_of(source, marker)
      message
    end

    defp on_review(lines) do
      """
      step :decide, as: :admin do
        open :review
        #{lines}
        say "Decide."
      end
      """
    end

    test "an act of the page's pinned acts verifies cleanly" do
      assert {_source, []} = verify(on_review("press :approve"))
      assert {_source, []} = verify(on_review("press :approve, on: :leaver"))
      assert {_source, []} = verify(on_review("press :page"))

      assert {_source, []} =
               verify(on_review("press :decide, confirm: true, values: [verdict: \"no\"]"))
    end

    test "an unknown act names the acts the page pins" do
      line = "press :reject"
      message = assert_located(on_review(line), "pins no act :reject", line)
      assert message =~ "[:approve, :decide, :page]"
    end

    test "a page that pins no act has none to press" do
      steps = """
      step :decide, as: :admin do
        open :teams
        press :approve
        say "Decide."
      end
      """

      assert_located(steps, "pins no acts", "press :approve")
    end

    test "a press names a bound record" do
      line = "press :approve, on: :ghost"
      assert_located(on_review(line), ":ghost is not bound by the world", line)
    end

    test "a press before the persona opens any surface" do
      steps = """
      step :decide, as: :admin do
        press :approve
        say "Decide."
      end
      """

      {_source, errors} = verify(steps)
      assert [%Spark.Error.DslError{message: message}] = errors
      assert message =~ "press"
    end

    test "an act that asks for a prompt is confirmed, and an act that does not is not" do
      line = ~s(press :decide, values: [verdict: "no"])

      assert_located(
        on_review(line),
        "asks for confirmation (prompt); declare it confirm: true",
        line
      )

      line = "press :approve, confirm: true"
      assert_located(on_review(line), "asks for no confirmation", line)
    end

    test "the prompt's fields: unknown ones, missing required ones and values that do not cast" do
      line = ~s(press :decide, confirm: true, values: [verdict: "no", colour: "red"])
      assert_located(on_review(line), "the prompt has no field :colour", line)

      line = ~s(press :decide, confirm: true, values: [note: "later"])
      assert_located(on_review(line), "needs a value for :verdict", line)

      line = ~s(press :decide, confirm: true, values: [verdict: 7])
      assert_located(on_review(line), "does not cast to the prompt field :verdict", line)
    end

    test "a value that is not JSON data" do
      line = ~s|press :decide, confirm: true, values: [verdict: "no", due: ~D[2026-01-01]]|
      assert_located(on_review(line), "the value of :due must be JSON data", line)
    end

    test "a dialog figure after a confirmed press is declared" do
      steps =
        on_review("""
        press :decide, confirm: true, values: [verdict: "no"]
          figure :prompt, frame: :dialog
        """)

      assert {_source, []} = verify(steps)

      line = "figure :prompt, frame: :dialog"
      assert_located(on_review("press :approve\n#{line}"), "frames a dialog", line)
    end

    test "ui({:press, act}) names an act the page pins" do
      steps = """
      step :decide, as: :admin do
        open :review
        press :approve
        say "Choose %{act}.", act: ui({:press, :approve})
      end
      """

      assert {_source, []} = verify(steps)

      assert_located(
        String.replace(steps, "ui({:press, :approve})", "ui({:press, :nope})"),
        "pins no act :nope",
        "say"
      )
    end

    test "ui/1 refuses an act that is not an atom" do
      assert_raise ArgumentError, ~r/\{:press, act\}/, fn -> AshJourneys.Ui.ui({:press, 3}) end
    end
  end

  describe "expect refused" do
    test "stands for what the step must have caused, alone" do
      assert {_source, []} = verify_refused("expect refused: true")
    end

    test "cannot also expect what a step that worked leaves behind" do
      line = "expect refused: true, record: {:leaver, lifecycle_status: :inactive}"
      {_source, errors} = verify_refused(line)
      assert [%Spark.Error.DslError{message: message}] = errors
      assert message =~ "cannot also expect record"

      {_source, errors} = verify_refused("expect refused: true, lands_on: :home")
      assert [%Spark.Error.DslError{message: message}] = errors
      assert message =~ "cannot also expect lands_on"

      {_source, errors} =
        verify_refused("expect refused: true, trace: [{:ash_action, :approve}]")

      assert [%Spark.Error.DslError{message: message}] = errors
      assert message =~ "cannot also expect trace"
    end

    test "false expects nothing" do
      {_source, errors} = verify_refused("expect refused: false")
      assert [%Spark.Error.DslError{message: message}] = errors
      assert message =~ "expects nothing"
    end

    defp verify_refused(line) do
      verify("""
      step :decide, as: :admin do
        open :review
        press :approve
        #{line}
        say "Decide."
      end
      """)
    end
  end

  describe "providers" do
    test "a press and a refusal are step kinds of the A2UI provider only" do
      assert AnchorProvider.kinds(%Dsl.Press{act: :approve}) == [:press]
      assert AnchorProvider.kinds(%Dsl.Expect{refused: true}) == [:expect_refused]
      assert :press in AshJourneys.Anchors.A2ui.step_kinds(nil)
      assert :expect_refused in AshJourneys.Anchors.A2ui.step_kinds(nil)
      refute :press in AshJourneys.Anchors.Dom.step_kinds(nil)
      refute :expect_refused in AshJourneys.Anchors.Dom.step_kinds(nil)
    end
  end

  describe "the start-of-run check" do
    test "the admin catalog draws the pinned acts" do
      for name <- [:decide_a_proposal, :answer_a_proposal, :decide_your_own_proposal] do
        assert Preflight.check(PressJourneys, name, catalog: :admin_v1) == :ok
      end
    end

    test "the basic catalog draws none, and the step says so" do
      assert {:error, ["step :approve: surface :review pins no acts"]} =
               Preflight.check(PressJourneys, :decide_a_proposal, catalog: :basic)
    end

    test "an act is a transition of the record it runs on" do
      opts = [catalog: :admin_v1]
      proposed = struct(Proposal, name: "Roof", state: :proposed)
      approved = struct(Proposal, name: "Roof", state: :approved)

      assert :ok =
               Preflight.check_world(
                 PressJourneys,
                 :decide_a_proposal,
                 %{proposal: proposed},
                 opts
               )

      assert {:error, [message]} =
               Preflight.check_world(
                 PressJourneys,
                 :decide_a_proposal,
                 %{proposal: approved},
                 opts
               )

      assert message =~ ~s(act :approve runs the transition AshJourneys.Test.Proposal.approve)
      assert message =~ "does not leave :approved"
    end
  end

  describe "the index" do
    setup do: %{declared: Runs.declared([PressJourneys])}

    test "lists each act pressed with the resource and action it runs", %{declared: declared} do
      assert {:ok, references} = Index.references(declared["decide_a_proposal"])

      assert references.pinned_acts == [
               %{surface: "review", act: "approve", resource: Proposal, action: :approve}
             ]

      assert references.acts_on == ["review"]

      assert [%{resource: Proposal, action: :approve, from: :proposed, to: :approved}] =
               references.transitions
    end

    test "a journey that presses no act lists none" do
      declared = Runs.declared([AshJourneys.Test.AnchorJourneys])
      assert {:ok, %{pinned_acts: []}} = Index.references(declared["browse_assets"])
    end

    test "a surface with the act is named by the journeys that press it", %{declared: declared} do
      assert Index.for_surface(declared, :review) ==
               ["answer_a_proposal", "decide_a_proposal", "decide_your_own_proposal"]
    end
  end

  describe "a label" do
    test "ui({:press, act}) is the button text the manifest gives" do
      binding = %{"type" => "press", "act" => "approve", "surface" => "review"}

      assert {:ok, "Approve"} =
               AshJourneys.L10n.label(binding, AshJourneys.Test.Surfaces, nil, "en",
                 catalog: :admin_v1
               )

      assert {:ok, act} = SurfaceLookup.declared(AshJourneys.Test.Surfaces, :review)
      assert {:error, message} = SurfaceLookup.pinned_act(act, :nope, :review)
      assert message =~ "[:approve, :decide, :page]"
    end
  end

  describe "a tour" do
    setup context, do: %{root: Runs.root(context)}

    test "a press is anchored on the act's button, not in a row", %{root: root} do
      opts = [catalog: :admin_v1]
      declared = Runs.declared([PressJourneys])

      for {id, _} <- declared,
          do: Runs.write!(root, declared, "ci-1", id, "en", manifest_opts: opts)

      assert {:ok, _} =
               AshJourneys.Approval.approve(root, "ci-1", declared,
                 manifest_opts: opts,
                 ci: Runs.ci()
               )

      {:ok, lock} = Lock.read(root)

      assert {:ok, tour} =
               Tour.for_surface(root, lock, declared["decide_a_proposal"], :review, "en",
                 manifest_opts: opts
               )

      assert [%{name: "approve", anchor: anchor}] = tour.steps

      assert anchor == %{
               selector: ~s([data-a2ui-pinned-acts] [data-a2ui-action="approve"]),
               shadow: false,
               row: nil
             }
    end
  end
end
