defmodule AshJourneys.AnchorsTest do
  @moduledoc """
  The step kinds that act through a manifest anchor (`AshA2ui.Manifest`'s
  `anchors`): `primary_action`, `reveal`, `select_card`, `tab`, `sort`, `page`,
  and `back` in the browser's history. Each compiles only against an anchor of
  its kind on its surface, becomes an IR node naming the anchor, is checked at
  the start of a run against the catalog the run renders, and is anchored in a
  tour.
  """

  # Tours read approved runs from a temporary root.
  use ExUnit.Case, async: false

  import Spark.Test
  import AshJourneys.Test.JourneySource

  alias AshJourneys.{Approval, Dsl, Index, Info, Ir, Lock, Preflight, Tour}
  alias AshJourneys.Test.{AnchorJourneys, Runs}

  @kinds %{
    primary_action: :primary_action,
    reveal: :reveal,
    select_card: :card,
    tab: :tab,
    sort: :sort,
    page: :page,
    back: :history
  }

  test "each anchored step kind names the manifest anchor kind it acts through" do
    assert Dsl.anchored_kinds() == @kinds
    assert Enum.all?(Map.values(@kinds), &(&1 in AshA2ui.Manifest.anchor_kinds()))
  end

  describe "the IR" do
    test "each step names its anchor; a history back names the surface it returns to" do
      ir = AnchorJourneys |> Info.journey!(:browse_assets) |> Ir.build()
      [narrow, look] = ir["steps"]

      assert Enum.map(narrow["body"], &Map.delete(&1, "surface")) == [
               %{"type" => "open", "surface" => "assets"} |> Map.delete("surface"),
               %{"type" => "tab", "anchor" => "assets.tab.archived"},
               %{"type" => "tab", "anchor" => "assets.tab.current"},
               %{"type" => "select_card", "anchor" => "assets.card.open"},
               %{"type" => "sort", "anchor" => "assets.sort.name", "direction" => "desc"},
               %{"type" => "page", "anchor" => "assets.page", "to" => "next"}
             ]

      assert Enum.all?(narrow["body"], &(&1["surface"] == "assets"))

      assert look["body"] == [
               %{
                 "type" => "reveal",
                 "anchor" => "assets.reveal.site",
                 "on" => "lamp",
                 "surface" => "assets"
               },
               %{
                 "type" => "primary_action",
                 "anchor" => "assets.primary_action",
                 "on" => "lamp",
                 "surface" => "assets"
               },
               %{
                 "type" => "back",
                 "to" => "assets",
                 "anchor" => "assets.history",
                 "surface" => "assets"
               }
             ]
    end

    test "a history back lands its persona on the surface it returns to" do
      journey = Info.journey!(AnchorJourneys, :browse_assets)
      assert [{_narrow, :assets}, {_look, :assets}] = Ir.step_surfaces(journey)

      assert {:ok, refs} =
               Index.references(%{module: AnchorJourneys, ir: Ir.build(journey)})

      assert refs.lands_on == ["assets"]
      assert refs.acts_on == ["assets"]
    end

    test "a wizard back keeps its form node, so approved journeys hash as before" do
      ir = AshJourneys.Test.TeamJourneys |> Info.journey!(:create_and_rename_a_team) |> Ir.build()
      backs = for step <- ir["steps"], %{"type" => "back"} = node <- step["body"], do: node
      assert backs == [%{"type" => "back", "form" => "form.create", "surface" => "teams"}]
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

    defp on_assets(line) do
      """
      step :browse, as: :admin do
        open :assets
        #{line}
        say "Browse."
      end
      """
    end

    test "every kind against an anchor of its kind verifies cleanly" do
      steps =
        on_assets("""
        tab "assets.tab.archived"
          select_card "assets.card.closed"
          sort "assets.sort.status", :asc
          page "assets.page", :previous
          reveal "assets.reveal.site", on: :leaver
          primary_action "assets.primary_action", on: :leaver
          back to: :assets, anchor: "assets.history"
        """)

      assert {_source, []} = verify(steps)
    end

    test "an unknown anchor names the anchor and the ones of its kind" do
      line = ~s(tab "assets.tab.deleted")
      message = assert_located(on_assets(line), ~s(no :tab anchor "assets.tab.deleted"), line)
      assert message =~ ~s(["assets.tab.current", "assets.tab.archived"])
    end

    test "an anchor of the wrong kind names both kinds" do
      line = ~s(sort "assets.page", :asc)

      assert_located(
        on_assets(line),
        ~s(anchor "assets.page" of surface :assets is a :page anchor, not a :sort one),
        line
      )

      line = ~s(select_card "assets.tab.current")
      assert_located(on_assets(line), "is a :tab anchor, not a :card one", line)
    end

    test "a history back checks its anchor on the surface it returns to" do
      line = ~s(back to: :teams, anchor: "assets.history")
      assert_located(on_assets(line), ~s(surface :teams has no :history anchor), line)

      line = ~s(back to: :nowhere, anchor: "assets.history")
      assert_located(on_assets(line), ":nowhere", line)
    end

    test "a back with both a form and history, or with neither" do
      line = ~s(back "form.create", to: :assets, anchor: "assets.history")
      steps = on_assets(line) |> String.replace("open :assets", "open :teams")
      assert_located(steps, "give one or the other", line)

      line = ~s(back to: :assets)
      assert_located(on_assets(line), "back needs a wizard form", line)
    end

    test "an anchored step on a row names a bound record" do
      line = ~s(primary_action "assets.primary_action", on: :ghost)
      assert_located(on_assets(line), ":ghost is not bound by the world", line)

      line = ~s(reveal "assets.reveal.site", on: :ghost)
      assert_located(on_assets(line), ":ghost is not bound by the world", line)
    end

    test "an anchored step before the persona opens any surface" do
      steps = """
      step :browse, as: :admin do
        tab "assets.tab.current"
        say "Browse."
      end
      """

      {_source, errors} = verify(steps)
      assert [%Spark.Error.DslError{message: message}] = errors
      assert message =~ "tab"
    end

    test "a surface whose manifest lists no anchors is an error, never a pass" do
      assert {:error, message} =
               AshJourneys.SurfaceLookup.anchor(%{tables: []}, "assets.page", :page, :assets)

      assert message =~ "lists no anchors"
    end
  end

  describe "the start-of-run check" do
    test "every anchor is drawn on the admin catalog" do
      assert Preflight.check(AnchorJourneys, :browse_assets, catalog: :admin_v1) == :ok
    end

    test "the basic catalog draws no sort, page or reveal: each is named" do
      assert {:error, errors} = Preflight.check(AnchorJourneys, :browse_assets, catalog: :basic)

      assert Enum.sort(errors) == [
               ~s|step :look: surface :assets has no :primary_action anchor "assets.primary_action" (its :primary_action anchors are []) on this catalog|,
               ~s|step :look: surface :assets has no :reveal anchor "assets.reveal.site" (its :reveal anchors are []) on this catalog|,
               ~s|step :narrow: surface :assets has no :page anchor "assets.page" (its :page anchors are []) on this catalog|,
               ~s|step :narrow: surface :assets has no :sort anchor "assets.sort.name" (its :sort anchors are []) on this catalog|
             ]
    end

    test "browser history leaves the page: an open edit form goes with it" do
      module = fresh(__MODULE__)

      steps = """
      step :edit, as: :admin do
        open :teams
        open_row "teams", on: :leaver
        back to: :assets, anchor: "assets.history"
        fill "form.update", name: "Core"
        say "Edit."
      end
      """

      [^module] = module |> module(journey(steps)) |> compile()

      assert {:error, [error]} = Preflight.check(module, :sample, catalog: :admin_v1)
      assert error =~ "open that row with open_row before using the form"
    end
  end

  describe "a tour" do
    setup context, do: %{root: Runs.root(context)}

    test "each anchored step is anchored on its anchor; history back on nothing",
         %{root: root} do
      declared = Runs.declared([AnchorJourneys])
      opts = [catalog: :admin_v1]

      for {id, _} <- declared,
          do: Runs.write!(root, declared, "ci-1", id, "en", manifest_opts: opts)

      assert {:ok, _} =
               Approval.approve(root, "ci-1", declared, manifest_opts: opts, ci: Runs.ci())

      {:ok, lock} = Lock.read(root)
      [{_id, journey}] = Map.to_list(declared)

      assert {:ok, tour} =
               Tour.for_surface(root, lock, journey, :assets, "en", manifest_opts: opts)

      row = %{selector: "[data-a2ui-row-id]", visible_only: true}

      assert Enum.map(tour.steps, & &1.anchor) == [
               %{selector: ~s([data-a2ui-tab="archived"]), shadow: false, row: nil},
               %{
                 selector: ~s([data-a2ui-column="site"] [data-a2ui-reveal="site"]),
                 shadow: false,
                 row: row
               }
             ]
    end
  end
end
