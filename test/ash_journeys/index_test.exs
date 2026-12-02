defmodule AshJourneys.IndexTest do
  @moduledoc """
  The index: what each journey references, which journeys walk a surface, and
  which run proves each one. A journey that is not proven in a locale says nothing.
  """

  # The drift case swaps a surface through the application environment.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias AshJourneys.{Approval, Index, Ir, Lock, Tour}
  alias AshJourneys.Dsl.{Expect, Journey, Open, Persona, RowAction, Step}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"
  @commit "0123456789abcdef0123456789abcdef01234567"

  setup context do
    on_exit(fn -> Application.delete_env(:ash_journeys, :people_ui) end)
    %{root: Runs.root(context), declared: Runs.declared()}
  end

  defp approve!(root, declared, run_id \\ "ci-1", units \\ [{@journey, "en"}], opts \\ []) do
    for {id, locale} <- units, do: Runs.write!(root, declared, run_id, id, locale, opts)
    assert {:ok, _} = Approval.approve(root, run_id, declared, ci: Runs.ci())
    {:ok, lock} = Lock.read(root)
    lock
  end

  describe "references/1" do
    test "names the surfaces, tables and row actions, with the Ash action each runs", %{
      declared: declared
    } do
      assert Index.references(declared[@journey]) ==
               {:ok,
                %{
                  opens: ["home", "people"],
                  lands_on: ["sign_in"],
                  acts_on: ["people"],
                  surfaces: ["home", "people", "sign_in"],
                  tables: [%{surface: "people", table: "people"}],
                  row_actions: [
                    %{
                      surface: "people",
                      id: "people.deactivate",
                      table: "people",
                      resource: AshJourneys.Test.Member,
                      action: :deactivate
                    }
                  ],
                  forms: [],
                  transitions: [],
                  tasks: []
                }}

      assert {:ok, %{row_actions: [%{id: "people.remove", action: :remove}], lands_on: []}} =
               Index.references(declared["remove_a_person"])
    end

    test "a row action the surface no longer has is an error, not a missing reference", %{
      declared: declared
    } do
      journey =
        update_in(declared[@journey], [:ir, "steps"], fn steps ->
          Enum.map(steps, fn step ->
            update_in(step["body"], fn body ->
              Enum.map(body, fn
                %{"type" => "row_action"} = action -> %{action | "id" => "people.archive"}
                item -> item
              end)
            end)
          end)
        end)

      assert {:error, [problem]} = Index.references(journey)

      assert problem =~
               ~s(row action people.archive: surface :people has no row action "people.archive")
    end
  end

  describe "for_surface/2" do
    test "the fixture journeys, by the surfaces they open, land on or act on", %{
      declared: declared
    } do
      assert Index.for_surface(declared, :people) == ["remove_a_person", @journey]
      assert Index.for_surface(declared, "home") == [@journey]
      assert Index.for_surface(declared, :sign_in) == [@journey]
      assert Index.for_surface(declared, :reports) == []
    end

    property "returns every journey that opens, lands on or acts on the surface, and no other" do
      check all(journeys <- journeys(), surface <- member_of(surfaces() ++ [:unknown])) do
        declared =
          Map.new(journeys, fn journey ->
            ir = Ir.build(journey)
            {ir["id"], %{module: nil, ir: ir, hash: Ir.hash(ir)}}
          end)

        expected =
          for journey <- journeys, walks?(journey, surface), do: Atom.to_string(journey.name)

        assert Index.for_surface(declared, surface) == Enum.sort(expected)
        assert Index.for_surface(declared, Atom.to_string(surface)) == Enum.sort(expected)
      end
    end
  end

  # An oracle written from the DSL structs, not the IR: a persona is on the last
  # surface its step opens, or else where an earlier step left it (its last open, or
  # where it landed); a row action acts on the surface its persona is on.
  defp walks?(%Journey{steps: steps}, surface) do
    {walked, _on} =
      Enum.reduce(steps, {false, %{}}, fn %Step{as: persona, body: body}, {walked, on} ->
        opened = for %Open{surface: s} <- body, do: s
        landed = for %Expect{lands_on: s} <- body, s != nil, do: s
        here = List.last(opened, on[persona])
        acts? = here != nil and Enum.any?(body, &match?(%RowAction{}, &1))

        walked =
          walked or surface in opened or surface in landed or (acts? and here == surface)

        {walked, Map.put(on, persona, List.last(landed, here))}
      end)

    walked
  end

  defp surfaces, do: [:home, :people, :sign_in, :teams, :reports]

  defp journeys do
    gen all(
          count <- integer(1..4),
          steps <- list_of(list_of(step(), min_length: 1, max_length: 5), length: count)
        ) do
      steps
      |> Enum.with_index()
      |> Enum.map(fn {steps, index} ->
        %Journey{
          name: :"journey_#{index}",
          version: 1,
          kind: :how_to,
          title: "T",
          goal: "G",
          outcome: "O",
          locales: [:en],
          personas: [%Persona{name: :admin, role: :admin}, %Persona{name: :member, role: :member}],
          steps:
            steps
            |> Enum.with_index()
            |> Enum.map(fn {{persona, body}, n} ->
              %Step{name: :"step_#{n}", as: persona, body: body}
            end)
        }
      end)
    end
  end

  defp step do
    tuple(
      {member_of([:admin, :member]),
       list_of(
         one_of([
           map(member_of(surfaces()), &%Open{surface: &1}),
           map(member_of(surfaces()), &%Expect{lands_on: &1}),
           constant(%RowAction{id: "people.deactivate", on: :leaver})
         ]),
         max_length: 4
       )}
    )
  end

  describe "status/5 and guide/5 of a proven journey" do
    test "the proof is the approved run's, and the guide says what the run recorded", %{
      root: root,
      declared: declared
    } do
      lock = approve!(root, declared)
      entry = lock.journeys[@journey]["en"]

      proof = %{
        commit: @commit,
        run_id: "ci-1",
        browser: %{name: "chromium", version: "141.0.7390.37"},
        locale: "en"
      }

      assert Index.status(root, lock, declared[@journey], "en") == {:proven, proof}

      guide = Index.guide(root, lock, declared[@journey], "en")

      assert %{
               id: @journey,
               kind: :how_to,
               locale: "en",
               surfaces: ["home", "people", "sign_in"],
               status: :proven,
               reasons: [],
               title: "Revoke a leaver's access",
               goal: "Their sign-in stops working.",
               outcome: "Their access is revoked."
             } = guide

      assert guide.proof == proof

      assert [signed_in, find, deactivate, dead] = guide.steps

      assert signed_in == %{
               name: "leaver_is_signed_in",
               as: "leaver",
               surface: "home",
               narration: [
                 %{type: :say, text: "The person who is leaving is still signed in.", labels: %{}}
               ],
               figures: []
             }

      assert find.narration == [
               %{
                 type: :say,
                 text: "Open People and find the person who is leaving.",
                 labels: %{"surface" => "People"}
               }
             ]

      people = entry.figures["find_the_person.people"]

      assert find.figures == [
               %{name: "people", digest: people.file_sha256, width: 40, height: 30}
             ]

      assert deactivate.narration == [
               %{type: :say, text: "Choose Deactivate.", labels: %{"action" => "Deactivate"}},
               %{
                 type: :note,
                 kind: :warning,
                 text: "The next thing they do in the app sends them to sign in."
               }
             ]

      assert [%{name: "deactivated"}] = deactivate.figures
      assert dead.surface == "home"
    end

    test "in French, the guide is in French", %{root: root, declared: declared} do
      lock = approve!(root, declared, "ci-1", [{@journey, "en"}, {@journey, "fr"}])
      guide = Index.guide(root, lock, declared[@journey], "fr")

      assert guide.status == :proven
      assert guide.proof.locale == "fr"
      assert guide.title == "Révoquer l'accès d'une personne qui part"

      assert [%{text: "Choisissez Désactiver.", labels: %{"action" => "Désactiver"}}, _note] =
               Enum.at(guide.steps, 2).narration
    end

    test "the commit is the one the approved run recorded, not the repository's HEAD", %{
      root: root,
      declared: declared
    } do
      git!(root, ["init", "--quiet"])
      first = commit!(root, "a")

      lock = approve!(root, declared, "ci-1", [{@journey, "en"}], edit: &%{&1 | commit: first})
      assert {:proven, %{commit: ^first}} = Index.status(root, lock, declared[@journey], "en")

      moved = commit!(root, "b")
      assert moved != first
      assert git!(root, ["rev-parse", "HEAD"]) == moved

      assert {:proven, %{commit: ^first}} = Index.status(root, lock, declared[@journey], "en")
      assert Index.guide(root, lock, declared[@journey], "en").proof.commit == first
    end
  end

  defp git!(root, args) do
    {out, 0} =
      System.cmd("git", ["-c", "user.name=t", "-c", "user.email=t@example.com" | args], cd: root)

    String.trim(out)
  end

  defp commit!(root, name) do
    File.write!(Path.join(root, name), name)
    git!(root, ["add", name])
    git!(root, ["commit", "--quiet", "-m", name])
    git!(root, ["rev-parse", "HEAD"])
  end

  describe "a journey not proven in the locale says nothing" do
    # One test per refusal of `AshJourneys.Lock.verify/6`. The guide and the tour of
    # each surface it acts on are refused alike (`AshJourneys.Tour.for_surface/6`).

    defp assert_says_nothing(guide, refusal) do
      assert guide.status == refusal
      assert [_ | _] = guide.reasons
      assert guide.proof == nil
      assert guide.title == nil
      assert guide.goal == nil
      assert guide.outcome == nil
      assert guide.steps == nil
      assert guide.surfaces == ["home", "people", "sign_in"]
    end

    defp refused(root, lock, journey, locale, refusal) do
      assert {:not_proven, ^refusal, [_ | _] = reasons} =
               Index.status(root, lock, journey, locale)

      guide = Index.guide(root, lock, journey, locale)
      assert_says_nothing(guide, refusal)
      assert guide.reasons == reasons

      for surface <- [:people, "people"],
          do:
            assert(
              Tour.for_surface(root, lock, journey, surface, locale) == {:error, refusal, reasons}
            )

      reasons
    end

    test "none approved", %{root: root, declared: declared} do
      lock = approve!(root, declared)
      [reason] = refused(root, lock, declared[@journey], "fr", :unapproved)
      assert reason =~ "no run is approved"
    end

    test "no CI record of the approved run", %{root: root, declared: declared} do
      approve!(root, declared)
      Runs.downgrade_lock!(root)
      {:ok, lock} = Lock.read(root)

      [reason] = refused(root, lock, declared[@journey], "en", :unrecorded)
      assert reason =~ "unrecorded"
    end

    test "a newer declaration", %{root: root, declared: declared} do
      lock = approve!(root, declared)
      newer = %{declared[@journey] | hash: String.duplicate("a", 64)}
      [reason] = refused(root, lock, newer, "en", :stale)
      assert reason =~ "the declaration is aaaaaaaaaaaa"
    end

    test "another browser pin", %{root: root, declared: declared} do
      lock = approve!(root, declared)
      moved = %{lock | browser: %{name: "chromium", version: "999.0.0.0"}}
      [reason] = refused(root, moved, declared[@journey], "en", :stale)
      assert reason =~ "the lock pins chromium 999.0.0.0"
    end

    test "approved files altered", %{root: root, declared: declared} do
      lock = approve!(root, declared)
      dir = Lock.approved_dir(root, "en", @journey)
      File.write!(Path.join(dir, "find_the_person.people.png"), "not the figure")

      [reason] = refused(root, lock, declared[@journey], "en", :altered)
      assert reason == "find_the_person.people.png is not the file the lock approved"
    end

    test "text drift", %{root: root, declared: declared} do
      lock = approve!(root, declared)
      Application.put_env(:ash_journeys, :people_ui, AshJourneys.Test.RenamedMember)

      reasons = refused(root, lock, declared[@journey], "en", :drifted)

      assert ~s(text find_the_person.ui.surface was "People" in the run, and is now "Staff"; run it again) in reasons
    end
  end
end
