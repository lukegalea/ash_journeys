defmodule AshJourneys.A2ui.HelpArticleTest do
  @moduledoc """
  A proven journey as the admin catalog's `helpArticle`: valid for the catalog's
  definition in en and fr, only the words an approved run recorded, `showMe` only
  where the surface has a proven tour. A journey that is not proven gives no node.
  """

  # Surfaces are swapped through the application environment.
  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Index, Lock}
  alias AshJourneys.A2ui.HelpArticle
  alias AshJourneys.Test.{AdminCatalog, JourneySource, Runs}

  @journey "revoke_a_leavers_access"
  @admin [catalog: :admin_v1]
  @show_me %{
    label: "Show me",
    action: %{
      name: "show_tour",
      context: %{guide: @journey, surface: %{"@path": "/page/surface"}}
    }
  }

  setup context do
    on_exit(fn ->
      Application.delete_env(:ash_journeys, :people_ui)
      Application.delete_env(:ash_journeys, :teams_ui)
    end)

    %{root: Runs.root(context), declared: Runs.declared()}
  end

  defp approve!(root, declared, units) do
    for {id, locale} <- units,
        do: Runs.write!(root, declared, "ci-1", id, locale, manifest_opts: @admin)

    assert {:ok, _} =
             Approval.approve(root, "ci-1", declared, manifest_opts: @admin, ci: Runs.ci())

    {:ok, lock} = Lock.read(root)
    lock
  end

  defp url(digest), do: "/figures/" <> digest <> ".png"

  defp node(root, lock, journey, locale, opts \\ []) do
    HelpArticle.node(
      root,
      lock,
      journey,
      locale,
      Keyword.merge([figure_url: &url/1, manifest_opts: @admin], opts)
    )
  end

  defp sample(steps) do
    module = JourneySource.fresh(__MODULE__)

    [^module] =
      module |> JourneySource.module(JourneySource.journey(steps)) |> JourneySource.compile()

    Runs.declared([module])
  end

  describe "a proven journey" do
    test "is a node the 3.21 admin catalog accepts, in en and fr, as the golden fixtures say", %{
      root: root,
      declared: declared
    } do
      lock = approve!(root, declared, [{@journey, "en"}, {@journey, "fr"}])

      for locale <- ["en", "fr"] do
        assert {:ok, node} = node(root, lock, declared[@journey], locale)
        assert :ok = AdminCatalog.validate("helpArticle", node)

        # The node is JSON: it survives a round trip unchanged.
        assert node == node |> Jason.encode!() |> Jason.decode!()

        golden = "test/fixtures/help_article/#{locale}.json"
        assert node == golden |> File.read!() |> Jason.decode!()
      end
    end

    test "has the guide's words: the journey's, in order, the labels strong, the notes' kind in the reader's words",
         %{root: root, declared: declared} do
      lock = approve!(root, declared, [{@journey, "en"}, {@journey, "fr"}])

      for {locale, warning} <- [{"en", "Warning"}, {"fr", "Attention"}] do
        journey = declared[@journey]
        guide = Index.guide(root, lock, journey, locale, manifest_opts: @admin)
        assert {:ok, node} = node(root, lock, journey, locale)

        assert node["title"] == guide.title
        assert node["goal"] == guide.goal
        assert node["outcome"] == guide.outcome
        assert node["proof"] =~ "ci-1"
        assert node["proof"] =~ "0123456789ab"
        refute Map.has_key?(node, "showMe")

        assert Enum.map(node["steps"], & &1["number"]) == [1, 2, 3, 4]

        for {step, node_step} <- Enum.zip(guide.steps, node["steps"]) do
          says = for %{type: :say} = say <- step.narration, do: say

          # Each paragraph reads as the approved run recorded it, and its strong
          # runs are exactly that say's labels.
          assert Enum.map(node_step["text"], fn runs -> Enum.map_join(runs, & &1["text"]) end) ==
                   Enum.map(says, & &1.text)

          strong = for runs <- node_step["text"], %{"strong" => true, "text" => t} <- runs, do: t
          assert Enum.sort(strong) == Enum.sort(Enum.flat_map(says, &Map.values(&1.labels)))
        end

        [_signed_in, find, deactivate, _dead] = node["steps"]
        assert [%{"text" => _plain}, %{"strong" => true}] = Enum.take(hd(find["text"]), 2)

        assert [%{"kind" => "warning", "label" => ^warning, "text" => note}] = deactivate["notes"]
        assert note == Enum.at(guide.steps, 2).narration |> List.last() |> Map.fetch!(:text)
        refute Map.has_key?(find, "notes")
      end
    end

    test "a step's figures are the approved files: addressed by the host, as big as approved, alt from its words",
         %{root: root, declared: declared} do
      lock = approve!(root, declared, [{@journey, "en"}])
      journey = declared[@journey]
      guide = Index.guide(root, lock, journey, "en", manifest_opts: @admin)
      assert {:ok, node} = node(root, lock, journey, "en")

      [signed_in, find, deactivate, _dead] = node["steps"]
      refute Map.has_key?(signed_in, "figures")

      for {step, node_step} <- [
            {Enum.at(guide.steps, 1), find},
            {Enum.at(guide.steps, 2), deactivate}
          ] do
        [approved] = step.figures

        assert [figure] = node_step["figures"]
        assert figure["src"] == url(approved.digest)
        assert {figure["width"], figure["height"]} == {approved.width, approved.height}
        assert figure["alt"] == hd(for %{type: :say, text: t} <- step.narration, do: t)
        refute Map.has_key?(figure, "caption")
      end
    end
  end

  describe "no node" do
    test "for a journey that is not proven: the guide's refusal and reasons, nothing it would say",
         %{root: root, declared: declared} do
      # Only English is approved.
      lock = approve!(root, declared, [{@journey, "en"}])
      journey = declared[@journey]

      %{status: refusal, reasons: reasons} =
        Index.guide(root, lock, journey, "fr", manifest_opts: @admin)

      assert refusal == :unapproved
      assert node(root, lock, journey, "fr") == {:error, refusal, reasons}

      # With a tour asked for, still nothing: there is no article to hang it on.
      assert node(root, lock, journey, "fr", tour_surface: :people, show_me: @show_me) ==
               {:error, refusal, reasons}
    end

    test "for a declaration newer than its approved run, or an approved file that was altered",
         %{root: root, declared: declared} do
      lock = approve!(root, declared, [{@journey, "en"}])
      journey = declared[@journey]

      newer = %{journey | hash: String.duplicate("a", 64)}
      assert {:error, :stale, [_ | _]} = node(root, lock, newer, "en")

      dir = Lock.approved_dir(root, "en", @journey)
      File.write!(Path.join(dir, "find_the_person.people.png"), "not the figure")
      assert {:error, :altered, [_ | _]} = node(root, lock, journey, "en")
    end

    test "for text that resolves differently than the run recorded", %{
      root: root,
      declared: declared
    } do
      lock = approve!(root, declared, [{@journey, "en"}])
      Application.put_env(:ash_journeys, :people_ui, AshJourneys.Test.RenamedMember)

      assert {:error, :drifted, [_ | _]} = node(root, lock, declared[@journey], "en")
    end

    test "when a figure has no address: the node is refused, never drawn without its image", %{
      root: root,
      declared: declared
    } do
      lock = approve!(root, declared, [{@journey, "en"}])

      for blank <- [nil, "", :atom, 42] do
        assert {:error, :figure_url, [reason | _]} =
                 node(root, lock, declared[@journey], "en", figure_url: fn _digest -> blank end)

        assert reason =~ "has no address"
      end
    end

    test "when the host names no figure address or an inconsistent tour", %{
      root: root,
      declared: declared
    } do
      lock = approve!(root, declared, [{@journey, "en"}])
      journey = declared[@journey]

      assert_raise KeyError, fn ->
        HelpArticle.node(root, lock, journey, "en", manifest_opts: @admin)
      end

      for opts <- [
            [tour_surface: :people],
            [show_me: @show_me],
            [tour_surface: :people, show_me: %{label: "Show me"}],
            [tour_surface: :people, show_me: %{label: "", action: %{name: nil}}]
          ] do
        assert_raise ArgumentError, fn -> node(root, lock, journey, "en", opts) end
      end
    end
  end

  describe "showMe" do
    test "is set when the surface has a proven tour, as the host gave it", %{
      root: root,
      declared: declared
    } do
      lock = approve!(root, declared, [{@journey, "en"}])

      assert {:ok, node} =
               node(root, lock, declared[@journey], "en",
                 tour_surface: :people,
                 show_me: @show_me
               )

      assert node["showMe"] == %{
               "label" => "Show me",
               "action" => %{
                 "name" => "show_tour",
                 "context" => %{"guide" => @journey, "surface" => %{"@path" => "/page/surface"}}
               }
             }

      assert :ok = AdminCatalog.validate("helpArticle", node)
    end

    test "is left out where the main persona takes no step, or the surface is unknown", %{
      root: root,
      declared: declared
    } do
      lock = approve!(root, declared, [{@journey, "en"}])

      for surface <- [:home, :sign_in, "reports", "not a surface"] do
        assert {:ok, node} =
                 node(root, lock, declared[@journey], "en",
                   tour_surface: surface,
                   show_me: @show_me
                 )

        refute Map.has_key?(node, "showMe")
        assert :ok = AdminCatalog.validate("helpArticle", node)
      end
    end

    test "is left out when a step of the tour has nothing to point at; the article stands", %{
      root: root
    } do
      declared =
        sample("""
        step :look, as: :admin do
          open :people
          say "Look."
        end

        step :add, as: :admin do
          fill "form.create", email: "new@example.com"
          say "Add them."
        end
        """)

      lock = approve!(root, declared, [{"sample", "en"}])
      journey = declared["sample"]

      assert {:ok, %{"showMe" => _}} =
               node(root, lock, journey, "en", tour_surface: :people, show_me: @show_me)

      # The renamed surface draws no form. No text names it, so the run still proves
      # the journey; only the tour has nothing to point at.
      Application.put_env(:ash_journeys, :people_ui, AshJourneys.Test.RenamedMember)
      assert {:proven, _proof} = Index.status(root, lock, journey, "en", manifest_opts: @admin)

      assert {:ok, node} =
               node(root, lock, journey, "en", tour_surface: :people, show_me: @show_me)

      refute Map.has_key?(node, "showMe")
      assert Enum.map(node["steps"], & &1["number"]) == [1, 2]
    end
  end

  describe "the validator" do
    test "refuses what the catalog defines as invalid, so a pass above means something" do
      node = %{
        "id" => "root",
        "component" => "helpArticle",
        "title" => "T",
        "steps" => [%{"number" => 1, "text" => [[%{"text" => "x"}]]}]
      }

      assert :ok = AdminCatalog.validate("helpArticle", node)

      for broken <- [
            put_in(node, ["steps", Access.at(0), "number"], 0),
            put_in(node, ["steps", Access.at(0), "text"], []),
            put_in(node, ["steps"], []),
            put_in(node, ["steps", Access.at(0), "notes"], [%{"kind" => "danger", "text" => "x"}]),
            put_in(node, ["steps", Access.at(0), "figures"], [%{"src" => "/a.png", "alt" => "a"}]),
            Map.put(node, "showMe", %{"label" => "Go"})
          ] do
        assert {:error, _errors} = AdminCatalog.validate("helpArticle", broken)
      end
    end
  end
end
