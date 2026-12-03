defmodule AshJourneys.TourTest do
  @moduledoc """
  A proven journey's tour of one surface: the main persona's steps there, in
  order, each anchored on the element the runner acts on, with the approved run's
  texts. A journey that is not proven has no tour (the refusals are shared with
  the guide's, in `AshJourneys.IndexTest`), and a step without an anchor refuses
  the whole tour.
  """

  # Surfaces are swapped through the application environment.
  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Index, Lock, Manifest, Tour}
  alias AshJourneys.Test.{JourneySource, Runs, TeamJourneys}

  @journey "revoke_a_leavers_access"
  @admin [catalog: :admin_v1]

  setup context do
    on_exit(fn ->
      Application.delete_env(:ash_journeys, :people_ui)
      Application.delete_env(:ash_journeys, :teams_ui)
    end)

    %{root: Runs.root(context), declared: Runs.declared()}
  end

  defp approve!(root, declared, units, manifest_opts \\ []) do
    for {id, locale} <- units,
        do: Runs.write!(root, declared, "ci-1", id, locale, manifest_opts: manifest_opts)

    assert {:ok, _} =
             Approval.approve(root, "ci-1", declared,
               manifest_opts: manifest_opts,
               ci: Runs.ci()
             )

    {:ok, lock} = Lock.read(root)
    lock
  end

  # A journey `:sample` of a fresh module, declared alone; personas `:admin` (the
  # main one) and `:leaver`, the world binding `:leaver`.
  defp sample(steps) do
    module = JourneySource.fresh(__MODULE__)

    [^module] =
      module |> JourneySource.module(JourneySource.journey(steps)) |> JourneySource.compile()

    Runs.declared([module])
  end

  defp texts(root, locale, journey) do
    path = Path.join(Lock.approved_dir(root, locale, journey), Manifest.file_name())
    {:ok, %Manifest{texts: texts}} = Manifest.read(path)
    texts
  end

  describe "a proven journey" do
    test "the main persona's steps on the surface, in order, anchored, with the run's texts",
         %{root: root, declared: declared} do
      lock = approve!(root, declared, [{@journey, "en"}])
      journey = declared[@journey]

      assert {:ok, tour} = Tour.for_surface(root, lock, journey, :people, "en")
      assert Tour.for_surface(root, lock, journey, "people", "en") == {:ok, tour}
      assert {:proven, proof} = Index.status(root, lock, journey, "en")

      assert %{
               journey: @journey,
               surface: "people",
               locale: "en",
               persona: "admin",
               title: "Revoke a leaver's access",
               outcome: "Their access is revoked.",
               continues: nil
             } = tour

      assert tour.proof == proof

      # The leaver's two steps on home are not the main persona's.
      assert tour.steps == [
               %{
                 name: "find_the_person",
                 title: "Open People and find the person who is leaving.",
                 body: [],
                 anchor: nil
               },
               %{
                 name: "deactivate",
                 title: "Choose Deactivate.",
                 body: [
                   %{
                     type: :note,
                     kind: :warning,
                     text: "The next thing they do in the app sends them to sign in."
                   }
                 ],
                 anchor: %{
                   selector: ~s([data-a2ui-action="deactivate"]),
                   shadow: false,
                   row: %{selector: "[data-a2ui-row-id]", visible_only: false}
                 }
               }
             ]
    end

    test "every text is the approved run's recorded text", %{root: root, declared: declared} do
      lock = approve!(root, declared, [{@journey, "en"}, {@journey, "fr"}])

      for locale <- ["en", "fr"] do
        texts = texts(root, locale, @journey)
        {:ok, tour} = Tour.for_surface(root, lock, declared[@journey], :people, locale)
        [find, deactivate] = tour.steps

        assert tour.title == texts["title"]
        assert tour.outcome == texts["outcome"]
        assert find.title == texts["find_the_person.narration.1"]
        assert deactivate.title == texts["deactivate.narration.1"]
        assert [%{text: note}] = deactivate.body
        assert note == texts["deactivate.narration.2"]
      end

      {:ok, tour} = Tour.for_surface(root, lock, declared[@journey], :people, "fr")
      assert tour.title == "Révoquer l'accès d'une personne qui part"
      assert Enum.at(tour.steps, 1).title == "Choisissez Désactiver."
    end

    test "the anchors follow what the persona did before on the page, as the runner does",
         %{root: root} do
      declared = Runs.declared([TeamJourneys])
      lock = approve!(root, declared, [{"create_and_rename_a_team", "en"}], @admin)
      journey = declared["create_and_rename_a_team"]

      assert {:ok, tour} =
               Tour.for_surface(root, lock, journey, :teams, "en", manifest_opts: @admin)

      # create: the form is not open, so the first thing done is opening it; find:
      # the search box; rename: the edit form opens from a row's control.
      assert Enum.map(tour.steps, &{&1.name, &1.anchor}) == [
               {"create",
                %{selector: ~s([data-a2ui-action="start_create"]), shadow: false, row: nil}},
               {"find",
                %{selector: ~s([data-a2ui-field="/query/search"]), shadow: false, row: nil}},
               {"rename",
                %{
                  selector: ~s([data-a2ui-action="start_edit"]),
                  shadow: false,
                  row: %{selector: "[data-a2ui-row-id]", visible_only: true}
                }}
             ]

      assert hd(tour.steps).title == "Open Teams and fill in Name on the Basics step."
      assert tour.continues == nil
    end

    test "an open form's field, Next, Back and submit; a row opened; a fresh page", %{
      root: root
    } do
      declared =
        sample("""
        step :start, as: :admin do
          open :teams
          fill "form.create", name: "Platform"
          say "Start."
        end

        step :more, as: :admin do
          fill "form.create", code: "PLT"
          say "Give it a code."
        end

        step :forward, as: :admin do
          next_step "form.create"
          say "Go on."
        end

        step :backward, as: :admin do
          back "form.create"
          say "Go back."
        end

        step :forward_again, as: :admin do
          next_step "form.create"
          say "Go on again."
        end

        step :save, as: :admin do
          submit "form.create"
          say "Save it."
        end

        step :open_one, as: :admin do
          open_row "teams", on: :leaver
          say "Open one."
        end

        step :again, as: :admin do
          open :teams
          fill "form.create", name: "Other"
          say "Start again."
        end
        """)

      lock = approve!(root, declared, [{"sample", "en"}], @admin)

      assert {:ok, tour} =
               Tour.for_surface(root, lock, declared["sample"], :teams, "en",
                 manifest_opts: @admin
               )

      row = %{selector: "[data-a2ui-row-id]", visible_only: true}

      assert Enum.map(tour.steps, &{&1.name, &1.anchor.selector, &1.anchor.row}) == [
               {"start", ~s([data-a2ui-action="start_create"]), nil},
               {"more", ~s([data-a2ui-field="/form/code"]), nil},
               {"forward", ~s([data-a2ui-step="basics.next"]), nil},
               {"backward", ~s([data-a2ui-step="details.back"]), nil},
               {"forward_again", ~s([data-a2ui-step="basics.next"]), nil},
               {"save", ~s([data-a2ui-action="submit_form"]), nil},
               {"open_one", "[data-a2ui-primary-action]", row},
               {"again", ~s([data-a2ui-action="start_create"]), nil}
             ]
    end

    test "a row opened where the catalog draws no primary action anchors on the row itself", %{
      root: root
    } do
      declared =
        sample("""
        step :open_one, as: :admin do
          open :teams
          open_row "teams", on: :leaver
          say "Open one."
        end
        """)

      lock = approve!(root, declared, [{"sample", "en"}])

      assert {:ok, %{steps: [%{anchor: anchor}]}} =
               Tour.for_surface(root, lock, declared["sample"], :teams, "en")

      assert anchor == %{
               selector: nil,
               shadow: false,
               row: %{selector: "[data-a2ui-row-id]", visible_only: false}
             }
    end

    test "other personas and other surfaces are left out, in declaration order, and the tour says where the journey continues",
         %{root: root} do
      declared =
        sample("""
        step :a, as: :admin do
          open :teams
          search "teams", "Plat"
          say "A."
        end

        step :the_leaver_looks, as: :leaver do
          open :teams
          search "teams", "Plat"
          say "The leaver looks."
        end

        step :b, as: :admin do
          open :people
          say "B."
        end

        step :c, as: :admin do
          open :teams
          say "C."
        end

        step :d, as: :admin do
          open :people
          row_action "people.deactivate", on: :leaver
          say "D."
        end
        """)

      lock = approve!(root, declared, [{"sample", "en"}])
      journey = declared["sample"]

      assert {:ok, teams} = Tour.for_surface(root, lock, journey, :teams, "en")
      assert Enum.map(teams.steps, & &1.name) == ["a", "c"]
      assert teams.continues == %{step: "d", surface: "people", title: "D."}

      assert {:ok, people} = Tour.for_surface(root, lock, journey, :people, "en")
      assert Enum.map(people.steps, &{&1.name, &1.title}) == [{"b", "B."}, {"d", "D."}]
      assert people.continues == nil
    end
  end

  describe "before a run proves it" do
    test "the declaration's tour, with the texts it resolves to now and no proof", %{
      root: root,
      declared: declared
    } do
      journey = declared[@journey]
      lock = approve!(root, declared, [{@journey, "en"}])
      {:ok, proven} = Tour.for_surface(root, lock, journey, :people, "en")

      # No lock at all: the run that would approve the journey checks this tour.
      assert {:ok, tour} = Tour.for_declaration(journey, :people, "en")
      assert tour.proof == nil
      assert Map.delete(tour, :proof) == Map.delete(proven, :proof)

      assert {:ok, %{title: "Révoquer l'accès d'une personne qui part"}} =
               Tour.for_declaration(journey, "people", "fr")
    end

    test "refuses as the proven tour does: no steps, or a target gone from the surface", %{
      declared: declared
    } do
      assert {:error, :no_steps, [_reason]} =
               Tour.for_declaration(declared[@journey], :home, "en")

      journey =
        sample("""
        step :add, as: :admin do
          open :people
          fill "form.create", email: "new@example.com"
          say "Add them."
        end
        """)["sample"]

      assert {:ok, %{steps: [_add]}} = Tour.for_declaration(journey, :people, "en")

      Application.put_env(:ash_journeys, :people_ui, AshJourneys.Test.RenamedMember)

      assert Tour.for_declaration(journey, :people, "en") ==
               {:error, :unanchored,
                [
                  ~s|step add on surface "people": surface :people has no form "form.create" (it has [])|
                ]}
    end
  end

  describe "no tour" do
    test "of a surface the main persona takes no step on", %{root: root, declared: declared} do
      lock = approve!(root, declared, [{@journey, "en"}])

      # The leaver opens home and lands on sign in; the admin does neither.
      for surface <- [:home, :sign_in, "reports", "not a surface"] do
        assert {:error, :no_steps, [reason]} =
                 Tour.for_surface(root, lock, declared[@journey], surface, "en")

        assert reason ==
                 "the main persona (admin) takes no step on surface #{inspect(to_string(surface))}"
      end
    end

    test "when a step's target is gone from the surface: the whole tour, never the step alone",
         %{root: root} do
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
      assert {:ok, %{steps: [_look, _add]}} = Tour.for_surface(root, lock, journey, :people, "en")

      # The renamed surface draws no form. No text names it, so the run still proves
      # the journey; only the tour has nothing to point at.
      Application.put_env(:ash_journeys, :people_ui, AshJourneys.Test.RenamedMember)
      assert {:proven, _proof} = Index.status(root, lock, journey, "en")

      assert Tour.for_surface(root, lock, journey, :people, "en") ==
               {:error, :unanchored,
                [
                  ~s|step add on surface "people": surface :people has no form "form.create" (it has [])|
                ]}
    end

    test "when the surface has no A2UI manifest to anchor on", %{root: root} do
      declared =
        sample("""
        step :act, as: :admin do
          open :people
          row_action "people.deactivate", on: :leaver
          say "Act."
        end
        """)

      lock = approve!(root, declared, [{"sample", "en"}])
      Application.put_env(:ash_journeys, :people_ui, nil)

      assert {:error, :unanchored, [reason]} =
               Tour.for_surface(root, lock, declared["sample"], :people, "en")

      assert reason =~ ~s(step act on surface "people": surface :people is not an A2UI surface)
    end
  end

  describe "an anchor" do
    @locators %{
      action: %{attribute: "data-a2ui-action", shadow: false},
      row_id: %{attribute: "data-a2ui-row-id", shadow: false},
      field: %{attribute: "data-a2ui-field", shadow: true}
    }
    @row %{selector: "[data-a2ui-row-id]", visible_only: true}

    test "selects only by attributes the manifest's locators name, and carries their shadow flag" do
      manifest = %{version: 3, locators: @locators}

      assert Tour.anchor(manifest, ~s([data-a2ui-action="x"]), @row) ==
               {:ok, %{selector: ~s([data-a2ui-action="x"]), shadow: false, row: @row}}

      assert {:ok, %{shadow: true}} = Tour.anchor(manifest, ~s([data-a2ui-field="/form/a"]), nil)
      assert {:ok, %{selector: nil, row: @row}} = Tour.anchor(manifest, nil, @row)
    end

    test "is refused for a missing selector, an unknown attribute, no attribute, or no locators" do
      manifest = %{version: 3, locators: @locators}

      assert Tour.anchor(manifest, nil, nil) == {:error, "the manifest names no selector for it"}

      assert Tour.anchor(manifest, ~s([data-a2ui-section="s"]), nil) ==
               {:error,
                ~s([data-a2ui-section="s"] selects by data-a2ui-section, ) <>
                  "which none of the surface's locators names"}

      # Each of the two must select by a locator's attribute: a row framed by a class is not.
      assert Tour.anchor(manifest, ~s([data-a2ui-action="x"]), %{@row | selector: ".row"}) ==
               {:error, ".row selects by no attribute"}

      assert Tour.anchor(manifest, "button.primary", nil) ==
               {:error, "button.primary selects by no attribute"}

      assert Tour.anchor(%{version: 2}, ~s([data-a2ui-action="x"]), nil) ==
               {:error, "the surface's manifest (version 2) has no locators"}
    end
  end
end
