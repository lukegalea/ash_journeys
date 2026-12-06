defmodule AshJourneys.ManualTest do
  @moduledoc """
  A manual's content: the journeys it holds, in order, each only while an approved
  run proves it in the locale, or the whole manual refused with every reason.
  """

  # The drift case swaps a surface through the application environment.
  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Export, Index, Json, Lock, Manifest, Manual}
  alias AshJourneys.Test.Runs

  @revoke "revoke_a_leavers_access"
  @team "create_and_rename_a_team"
  @units [{@revoke, "en"}, {@revoke, "fr"}, {@team, "en"}, {@team, "fr"}]
  @magenta <<255, 0, 255, 255>>
  # The team journey names sections and a primary action, which the admin catalog draws.
  @admin [manifest_opts: [catalog: :admin_v1]]

  setup context do
    on_exit(fn -> Application.delete_env(:ash_journeys, :people_ui) end)
    declared = Runs.declared([AshJourneys.Test.Offboarding, AshJourneys.Test.TeamJourneys])
    {:ok, manuals} = Manual.declared([AshJourneys.Test.Manuals])
    %{root: Runs.root(context), declared: declared, manual: manuals["administrators"]}
  end

  # Approves `units` from one run, every figure with one masked pixel.
  defp approve!(root, declared, units \\ @units) do
    masked = Runs.raster(40, 30, [{1, 2, @magenta}])

    for {id, locale} <- units,
        do:
          Runs.write!(root, declared, "ci-1", id, locale,
            rasters: Runs.rasters(declared, id, masked),
            manifest_opts: @admin[:manifest_opts]
          )

    assert {:ok, _report} = Approval.approve(root, "ci-1", declared, [ci: Runs.ci()] ++ @admin)
    {:ok, lock} = Lock.read(root)
    lock
  end

  describe "declared/1" do
    test "a manual by id, with its declaration as strings, and its hash", %{manual: manual} do
      assert %{
               module: AshJourneys.Test.Manuals,
               id: "administrators",
               title: "Administering people and teams",
               journeys: [@revoke, @team],
               locales: ["en", "fr"],
               personas: %{"admin" => "Administrator", "leaver" => "The person leaving"}
             } = manual

      strings =
        Map.new(Manual.strings(), fn {key, msgid} -> {Atom.to_string(key), msgid} end)

      canonical =
        Jcs.encode(%{
          "format" => 1,
          "id" => "administrators",
          "title" => "Administering people and teams",
          "journeys" => [@revoke, @team],
          "locales" => ["en", "fr"],
          "personas" => %{"admin" => "Administrator", "leaver" => "The person leaving"},
          "strings" => strings
        })

      assert manual.hash == Json.sha256(canonical)
    end

    test "a change to the title, the order, a locale, a label or a string changes the hash", %{
      manual: manual
    } do
      changes = [
        %{manual | title: "Another title"},
        %{manual | journeys: Enum.reverse(manual.journeys)},
        %{manual | locales: ["en"]},
        %{manual | personas: %{manual.personas | "admin" => "Admin"}}
      ]

      hashes = Enum.map(changes, &Manual.hash/1)
      assert manual.hash not in hashes
      assert length(Enum.uniq(hashes)) == length(changes)
    end

    test "a module that declares no manuals, and one id declared twice, are refused" do
      assert Manual.declared([String]) == {:error, ["String does not use AshJourneys.Manual"]}

      assert {:error, [problem]} =
               Manual.declared([AshJourneys.Test.Manuals, AshJourneys.Test.Manuals])

      assert problem =~ "manual administrators is declared by AshJourneys.Test.Manuals and"
    end

    test "with nothing configured, no manuals" do
      assert Manual.declared() == {:ok, %{}}
    end
  end

  describe "content/5 of a proven manual" do
    test "the title, the strings, and each journey in order as its guide says it", %{
      root: root,
      declared: declared,
      manual: manual
    } do
      lock = approve!(root, declared)
      assert {:ok, content} = Manual.content(root, declared, manual, "en", @admin)

      assert %{
               id: "administrators",
               locale: "en",
               title: "Administering people and teams",
               strings: %{
                 step: "Step",
                 who: "Who",
                 what_to_do: "What to do",
                 info: "Note",
                 tip: "Tip",
                 warning: "Warning"
               }
             } = content

      assert content.hash == manual.hash
      assert [revoke, team] = content.journeys
      assert revoke.id == @revoke and team.id == @team

      # Each journey is its guide, plus persona labels, published figures and the proof line.
      for journey <- content.journeys do
        guide = Index.guide(root, lock, declared[journey.id], "en", @admin)
        assert Map.drop(journey, [:steps, :proof_line]) == Map.delete(guide, :steps)

        for {step, guided} <- Enum.zip(journey.steps, guide.steps) do
          assert Map.drop(step, [:persona, :figures]) == Map.delete(guided, :figures)

          assert Enum.map(step.figures, &Map.drop(&1, [:bytes, :raster_sha256])) ==
                   guided.figures
        end
      end

      assert revoke.proof_line ==
               "Every step passed on its first attempt in run ci-1, at commit #{binary_part(Runs.commit(), 0, 12)}."

      assert Enum.map(revoke.steps, &{&1.as, &1.persona}) == [
               {"leaver", "The person leaving"},
               {"admin", "Administrator"},
               {"admin", "Administrator"},
               {"leaver", "The person leaving"}
             ]

      assert Enum.at(revoke.steps, 2).narration == [
               %{type: :say, text: "Choose Deactivate.", labels: %{"action" => "Deactivate"}},
               %{
                 type: :note,
                 kind: :warning,
                 text: "The next thing they do in the app sends them to sign in."
               }
             ]
    end

    test "a figure is published as pages publish it: masks neutral, with its raster hash", %{
      root: root,
      declared: declared,
      manual: manual
    } do
      # Every declared journey, so the export has every page.
      lock = approve!(root, declared, [{"remove_a_person", "en"} | @units])
      {:ok, content} = Manual.content(root, declared, manual, "en", @admin)
      {:ok, export} = Export.pages(root, declared, @admin)
      published = Map.new(export.figures, &{&1.file, &1.bytes})

      figures = for journey <- content.journeys, step <- journey.steps, f <- step.figures, do: f
      assert length(figures) == 4

      for figure <- figures do
        bytes = published[figure.digest <> ".png"]
        assert figure.bytes == bytes
        {:ok, raster} = AshJourneys.Raster.decode(bytes)
        assert figure.raster_sha256 == AshJourneys.Raster.hash(raster)
        assert :binary.match(raster.rgba, @magenta) == :nomatch
      end

      # The approved file still holds the magenta the capture painted.
      approved = lock.journeys[@revoke]["en"].figures["find_the_person.people"]
      dir = Lock.approved_dir(root, "en", @revoke)
      {:ok, shot} = AshJourneys.Raster.decode(File.read!(Path.join(dir, approved.file)))
      assert :binary.match(shot.rgba, @magenta) != :nomatch
    end

    test "in French, everything is in French", %{root: root, declared: declared, manual: manual} do
      approve!(root, declared)
      assert {:ok, content} = Manual.content(root, declared, manual, "fr", @admin)

      assert content.title == "Administrer les personnes et les équipes"

      assert content.strings == %{
               step: "Étape",
               who: "Qui",
               what_to_do: "Que faire",
               info: "Remarque",
               tip: "Astuce",
               warning: "Attention"
             }

      [revoke, team] = content.journeys
      assert revoke.title == "Révoquer l'accès d'une personne qui part"
      assert team.title == "Créer puis renommer une équipe"
      assert revoke.proof_line =~ "Chaque étape a réussi du premier coup dans l'exécution ci-1"
      assert hd(revoke.steps).persona == "La personne qui part"
      assert Enum.at(revoke.steps, 1).persona == "Administrateur"

      assert [%{text: "Choisissez Désactiver."}, _note] = Enum.at(revoke.steps, 2).narration
    end
  end

  describe "content/5 refuses the whole manual" do
    defp refused(root, declared, manual, locale) do
      assert {:error, [_ | _] = reasons} = Manual.content(root, declared, manual, locale, @admin)
      reasons
    end

    test "when one journey is unapproved in the locale", %{
      root: root,
      declared: declared,
      manual: manual
    } do
      approve!(root, declared, [{@revoke, "en"}, {@revoke, "fr"}, {@team, "en"}])

      assert {:ok, _} = Manual.content(root, declared, manual, "en", @admin)

      assert [reason] = refused(root, declared, manual, "fr")
      assert reason =~ "#{@team} (fr) is unapproved: no run is approved"
    end

    test "when one journey's run is unrecorded", %{root: root, declared: declared, manual: manual} do
      approve!(root, declared)

      {:ok, map} = root |> Lock.path() |> File.read!() |> Jason.decode()
      map = put_in(map, ["journeys", @team, "en", "ci"], nil)
      File.write!(Lock.path(root), Json.encode!(map))

      assert [reason] = refused(root, declared, manual, "en")
      assert reason =~ "#{@team} (en) is unrecorded: "
    end

    test "when one journey is stale", %{root: root, declared: declared, manual: manual} do
      approve!(root, declared)
      newer = put_in(declared[@team].hash, String.duplicate("a", 64))

      assert [reason] = refused(root, newer, manual, "en")
      assert reason =~ "#{@team} (en) is stale: "
    end

    test "when an approved figure is altered", %{root: root, declared: declared, manual: manual} do
      approve!(root, declared)
      dir = Lock.approved_dir(root, "en", @revoke)
      File.write!(Path.join(dir, "find_the_person.people.png"), "not the figure")

      assert refused(root, declared, manual, "en") == [
               "#{@revoke} (en) is altered: find_the_person.people.png is not the file the lock approved"
             ]
    end

    test "when a label drifted, listing every reason of every journey", %{
      root: root,
      declared: declared,
      manual: manual
    } do
      approve!(root, declared)
      Application.put_env(:ash_journeys, :people_ui, AshJourneys.Test.RenamedMember)
      Application.put_env(:ash_journeys, :teams_ui, AshJourneys.Test.RenamedTeam)
      on_exit(fn -> Application.delete_env(:ash_journeys, :teams_ui) end)

      reasons = refused(root, declared, manual, "en")
      assert Enum.any?(reasons, &String.starts_with?(&1, "#{@revoke} (en) is drifted: "))
      assert Enum.any?(reasons, &String.starts_with?(&1, "#{@team} (en) is drifted: "))

      assert "#{@revoke} (en) is drifted: text find_the_person.ui.surface was \"People\" in the run, and is now \"Staff\"; run it again" in reasons
    end

    test "when a translation changed after approval: the run's text is what it says, so it drifted",
         %{root: root, declared: declared, manual: manual} do
      approve!(root, declared)

      # The French run recorded the title as the catalog translated it then; the
      # catalog has since changed. The manifest stays approved (its hash is the
      # lock's), so only the text comparison stands between it and the manual.
      dir = Lock.approved_dir(root, "fr", @revoke)
      path = Path.join(dir, Manifest.file_name())
      {:ok, manifest} = Manifest.read(path)
      earlier = "Retirer l'accès d'une personne qui part"
      Manifest.write!(%{manifest | texts: %{manifest.texts | "title" => earlier}}, dir)

      {:ok, map} = root |> Lock.path() |> File.read!() |> Jason.decode()

      map =
        put_in(map, ["journeys", @revoke, "fr", "manifest_sha256"], Json.sha256(File.read!(path)))

      File.write!(Lock.path(root), Json.encode!(map))

      assert {:ok, _} = Manual.content(root, declared, manual, "en", @admin)

      assert refused(root, declared, manual, "fr") == [
               "#{@revoke} (fr) is drifted: text title was #{inspect(earlier)} in the run, " <>
                 "and is now \"Révoquer l'accès d'une personne qui part\"; run it again"
             ]
    end

    test "when a journey it holds is not declared", %{
      root: root,
      declared: declared,
      manual: manual
    } do
      approve!(root, declared)

      assert refused(root, Map.delete(declared, @team), manual, "en") == [
               "#{@team} (en): no module in config :ash_journeys, journeys: [...] declares it"
             ]
    end

    test "in a locale it is not made in", %{root: root, declared: declared, manual: manual} do
      approve!(root, declared)

      assert refused(root, declared, manual, "de") == [
               "manual administrators is not made in de (it is made in en, fr)"
             ]
    end

    test "when one of its own strings has no translation in the locale", %{
      root: root,
      declared: declared
    } do
      approve!(root, declared)
      {:ok, %{"teams" => manual}} = Manual.declared([AshJourneys.Test.UntranslatedManual])

      assert {:ok, %{title: "A guide nobody translated"}} =
               Manual.content(root, declared, manual, "en", @admin)

      assert refused(root, declared, manual, "fr") == [
               ~s|manual teams (fr): "A guide nobody translated" has no translation|
             ]
    end
  end

  describe "untranslated/3" do
    test "the manual msgids a locale has no translation for", %{declared: declared} do
      {:ok, manuals} =
        Manual.declared([AshJourneys.Test.Manuals, AshJourneys.Test.UntranslatedManual])

      assert Manual.untranslated(manuals, declared, "en") == [
               {"teams", "fr", "A guide nobody translated"}
             ]

      assert Manual.untranslated(manuals, %{}, "en") == []
    end
  end

  # CI also compiles the package with `--no-optional-deps --warnings-as-errors`.
  test "only the optional paper adapter references the rendering package, and only when it is loaded" do
    adapter = [
      "lib/ash_journeys/manual/paper.ex" | Path.wildcard("lib/ash_journeys/manual/paper/*.ex")
    ]

    for path <- Path.wildcard("lib/**/*.ex"), path not in adapter do
      refute File.read!(path) =~ ~r/AshPaper\.(?!(Render|Raster)\))/,
             "#{path} names an ash_paper module outside the adapter"
    end

    for path <- adapter do
      assert File.read!(path) =~ ~r/\Aif Code\.ensure_loaded\?\(AshPaper\.Raster\) do\n/,
             "#{path} does not compile only when an ash_paper with figures is loaded"
    end
  end
end
