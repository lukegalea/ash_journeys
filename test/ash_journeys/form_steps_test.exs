defmodule AshJourneys.FormStepsTest do
  @moduledoc """
  A journey that fills, walks and submits forms, opens and searches rows, and checks
  what a page shows, through every projection: the IR, the run manifest, approval,
  the Markdown and Cucumber Messages exports, the index, and the lock's drift check.
  """

  # The teams surface is swapped through the application environment, so these
  # tests run alone.
  use ExUnit.Case, async: false

  alias AshJourneys.{Approval, Export, Index, Info, Ir, Lock, Manifest, Messages, Run}
  alias AshJourneys.Test.{Runs, TeamJourneys}

  @journey "create_and_rename_a_team"
  @admin [catalog: :admin_v1]
  @schema_file Path.expand("../fixtures/cucumber_messages/messages.schema.json", __DIR__)

  setup context do
    on_exit(fn -> Application.delete_env(:ash_journeys, :teams_ui) end)
    %{root: Runs.root(context), declared: Runs.declared([TeamJourneys])}
  end

  # One run of the journey in en and fr, on the admin catalog, each manifest changed
  # by `edit`.
  defp write_run!(root, declared, run_id \\ "ci-1", edit \\ & &1) do
    for locale <- ["en", "fr"],
        do:
          Runs.write!(root, declared, run_id, @journey, locale, manifest_opts: @admin, edit: edit)

    Run.dir(root, run_id)
  end

  defp approve!(root, declared) do
    write_run!(root, declared)

    assert {:ok, _report} =
             Approval.approve(root, "ci-1", declared, manifest_opts: @admin, ci: Runs.ci())
  end

  describe "the IR" do
    test "has a node of its own for each new step, and keeps format 1" do
      ir = Info.ir(TeamJourneys, :create_and_rename_a_team)
      assert Ir.format() == 1
      assert ir["format"] == 1

      types = for step <- ir["steps"], do: Enum.map(step["body"], & &1["type"])

      assert types == [
               ~w(open fill figure next_step fill back next_step submit expect),
               ~w(search open_row shows figure),
               ~w(fill next_step submit expect shows)
             ]

      [create, find, rename] = ir["steps"]

      assert Enum.at(create["body"], 1) == %{
               "type" => "fill",
               "form" => "form.create",
               "values" => %{"name" => "Platform", "code" => "PLT"},
               "surface" => "teams"
             }

      assert Enum.at(create["body"], 7) == %{
               "type" => "submit",
               "form" => "form.create",
               "as" => "team",
               "surface" => "teams"
             }

      assert Enum.at(create["body"], 2)["frame"] == %{
               "type" => "form",
               "form" => "form.create",
               "surface" => "teams"
             }

      assert hd(find["body"]) == %{
               "type" => "search",
               "table" => "teams",
               "text" => "Plat",
               "surface" => "teams"
             }

      assert %{"type" => "open_row", "table" => "teams", "on" => "team"} =
               Enum.at(find["body"], 1)

      assert Enum.at(find["body"], 2)["shows"] == [
               %{"type" => "section", "section" => "all"},
               %{"type" => "field", "in" => "all", "field" => "name"}
             ]

      assert hd(find["narration"])["bindings"] == %{
               "section" => %{"type" => "section", "section" => "all", "surface" => "teams"},
               "open" => %{"type" => "primary_action", "table" => "teams", "surface" => "teams"}
             }

      assert %{"type" => "step", "form" => "form.create", "step" => "basics"} =
               hd(create["narration"])["bindings"]["step"]

      # The expect with `record:` and `shows:` is the expect node it was, then a
      # shows node.
      assert Enum.at(rename["body"], 3) == %{
               "type" => "expect",
               "trace" => [],
               "one_correlation" => false,
               "audit" => false,
               "record" => %{"binding" => "team", "attributes" => %{"name" => "Core platform"}},
               "lands_on" => nil
             }
    end
  end

  describe "a run" do
    test "records the record each submit binds, and reads it back", %{
      root: root,
      declared: declared
    } do
      dir = write_run!(root, declared)
      {:ok, manifest} = Manifest.read(Path.join([dir, @journey, "en", Manifest.file_name()]))

      assert Enum.map(manifest.steps, & &1.bound) == [%{"team" => "rec-team"}, %{}, %{}]

      json = Manifest.to_json(manifest)
      assert hd(json["steps"])["bound"] == %{"team" => "rec-team"}
      # A step that binds nothing writes no `bound`, as manifests did before it.
      refute Map.has_key?(Enum.at(json["steps"], 1), "bound")
    end

    test "a bound record that is not a key is a problem", %{root: root, declared: declared} do
      dir = write_run!(root, declared)
      path = Path.join([dir, @journey, "en", Manifest.file_name()])
      json = path |> File.read!() |> Jason.decode!()
      json = update_in(json, ["steps", Access.at(0), "bound"], &Map.put(&1, "team", 7))

      assert Manifest.from_json(json) ==
               {:error, ["manifest.steps[0].bound.team: expected a non-empty string, got 7"]}
    end

    test "is approved only when it recorded the record its submit binds", %{
      root: root,
      declared: declared
    } do
      write_run!(
        root,
        declared,
        "ci-1",
        &Runs.step(&1, "create", fn step -> %{step | bound: %{}} end)
      )

      assert {:error, problems} =
               Approval.approve(root, "ci-1", declared, manifest_opts: @admin, ci: Runs.ci())

      assert ("#{@journey}/en: step create submits a form as team but recorded no record for it, " <>
                "so the steps after it were not measured") in problems

      write_run!(
        root,
        declared,
        "ci-2",
        &Runs.step(&1, "find", fn step -> %{step | bound: %{"other" => "x"}} end)
      )

      assert {:error, problems} =
               Approval.approve(root, "ci-2", declared, manifest_opts: @admin, ci: Runs.ci())

      assert "#{@journey}/fr: step find recorded a record for other, which it does not bind" in problems
    end

    test "records what each `expect shows:` found, and reads it back", %{
      root: root,
      declared: declared
    } do
      dir = write_run!(root, declared)
      {:ok, manifest} = Manifest.read(Path.join([dir, @journey, "en", Manifest.file_name()]))

      assert Enum.map(manifest.steps, & &1.shown) == [
               [],
               [
                 %{"type" => "section", "section" => "all"},
                 %{"type" => "field", "in" => "all", "field" => "name"}
               ],
               [%{"type" => "field", "in" => "form.update", "field" => "name"}]
             ]

      # A step that expects nothing shown writes no `shown`, as manifests did
      # before it.
      refute Map.has_key?(hd(Manifest.to_json(manifest)["steps"]), "shown")
    end

    test "a shown entry that is not a section or a field is a problem", %{
      root: root,
      declared: declared
    } do
      dir = write_run!(root, declared)
      path = Path.join([dir, @journey, "en", Manifest.file_name()])
      json = path |> File.read!() |> Jason.decode!()

      json =
        put_in(json, ["steps", Access.at(1), "shown"], [%{"type" => "row", "row" => "x"}])

      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "manifest.steps[1].shown[0]"
    end

    test "is approved only when it recorded what each `expect shows:` found", %{
      root: root,
      declared: declared
    } do
      # A runner that does not check `shows:` records nothing for it: its pass
      # measured nothing about what the page showed.
      write_run!(
        root,
        declared,
        "ci-1",
        &Runs.step(&1, "find", fn step -> %{step | shown: []} end)
      )

      assert {:error, problems} =
               Approval.approve(root, "ci-1", declared, manifest_opts: @admin, ci: Runs.ci())

      assert ("#{@journey}/en: step find expects the page to show section all but recorded " <>
                "no such check, so it was not measured") in problems

      assert ("#{@journey}/en: step find expects the page to show field name of all but " <>
                "recorded no such check, so it was not measured") in problems

      write_run!(
        root,
        declared,
        "ci-2",
        &Runs.step(&1, "create", fn step ->
          %{step | shown: [%{"type" => "section", "section" => "all"}]}
        end)
      )

      assert {:error, problems} =
               Approval.approve(root, "ci-2", declared, manifest_opts: @admin, ci: Runs.ci())

      assert ("#{@journey}/fr: step create recorded that the page showed section all, " <>
                "which it does not expect") in problems
    end
  end

  describe "the exports" do
    test "Markdown pages resolve every new label in each locale", %{
      root: root,
      declared: declared
    } do
      approve!(root, declared)
      assert {:ok, export} = Export.pages(root, declared, manifest_opts: @admin)
      pages = Map.new(export.pages, &{&1.path, &1.markdown})

      en = pages["en/#{@journey}.md"]
      assert en =~ "1. Open **Teams** and fill in **Name** on the **Basics** step."
      assert en =~ "2. Find it in **All teams** and choose **View**."
      assert en =~ "3. Change **Name** and save."

      fr = pages["fr/#{@journey}.md"]
      assert fr =~ ~s(title: "Créer puis renommer une équipe")
      assert fr =~ "1. Ouvrez **Équipes** et remplissez **Nom** à l'étape **Essentiel**."
      assert fr =~ "2. Trouvez-la dans **Toutes les équipes** et choisissez **Voir**."
      assert fr =~ "3. Modifiez **Nom** et enregistrez."

      # Figures framing a form and a section are published like any other.
      assert length(export.figures) == 1
      assert Enum.count(String.split(en, "](../figures/")) == 3
    end

    test "Cucumber Messages validate against the schema, with labels in the run's locale", %{
      root: root,
      declared: declared
    } do
      {:ok, schema} = @schema_file |> File.read!() |> Jason.decode!() |> JSV.build()
      dir = write_run!(root, declared)
      assert {:ok, candidates} = Messages.candidates(dir)

      for opts <- [[], [embed: true]] do
        messages = Messages.build(candidates, declared, opts)
        lines = messages |> Messages.encode() |> String.split("\n", trim: true)

        for line <- lines do
          assert {:ok, _} = JSV.validate(Jason.decode!(line), schema), "invalid: #{line}"
        end

        assert %{"success" => true} =
                 Enum.find_value(messages, &Map.get(&1, "testRunFinished"))

        pickles =
          for %{"pickle" => pickle} <- messages, into: %{}, do: {pickle["language"], pickle}

        assert Enum.map(pickles["en"]["steps"], & &1["text"]) == [
                 "Open Teams and fill in Name on the Basics step.",
                 "Find it in All teams and choose View.",
                 "Change Name and save."
               ]

        assert Enum.map(pickles["fr"]["steps"], & &1["text"]) == [
                 "Ouvrez Équipes et remplissez Nom à l'étape Essentiel.",
                 "Trouvez-la dans Toutes les équipes et choisissez Voir.",
                 "Modifiez Nom et enregistrez."
               ]
      end
    end

    test "a step whose bound record was not recorded is not a pass in the messages", %{
      root: root,
      declared: declared
    } do
      dir =
        write_run!(
          root,
          declared,
          "ci-1",
          &Runs.step(&1, "create", fn s -> %{s | bound: %{}} end)
        )

      {:ok, candidates} = Messages.candidates(dir)

      {:ok, summary} =
        candidates |> Messages.build(declared) |> Messages.encode() |> Messages.summary()

      refute summary.run_success

      for %{steps: steps, check: check} <- summary.cases do
        assert check == "FAILED"

        assert [%{status: "UNKNOWN", message: message}] =
                 Enum.reject(steps, &(&1.status == "PASSED"))

        assert message =~ "submits a form as team but recorded no record for it"
      end
    end

    test "a step whose `expect shows:` was not checked is not a pass in the messages", %{
      root: root,
      declared: declared
    } do
      dir =
        write_run!(
          root,
          declared,
          "ci-1",
          &Runs.step(&1, "find", fn s -> %{s | shown: []} end)
        )

      {:ok, candidates} = Messages.candidates(dir)

      {:ok, summary} =
        candidates |> Messages.build(declared) |> Messages.encode() |> Messages.summary()

      refute summary.run_success

      for %{steps: steps, check: check} <- summary.cases do
        assert check == "FAILED"

        assert [%{status: "UNKNOWN", message: message}] =
                 Enum.reject(steps, &(&1.status == "PASSED"))

        assert message =~ "expects the page to show section all but recorded no such check"
      end
    end
  end

  test "the gettext extractor collects every text, and fr translates them all", %{
    declared: declared
  } do
    assert AshJourneys.L10n.messages(declared) |> Map.keys() |> Enum.sort() == [
             "Change %{name} and save.",
             "Create and rename a team",
             "Find it in %{section} and choose %{open}.",
             "Open %{surface} and fill in %{name} on the %{step} step.",
             "The team exists under its new name.",
             "The team has its new name."
           ]

    assert AshJourneys.L10n.untranslated(declared, "en") == []
  end

  test "the index finds the surface and table the journey acts on", %{declared: declared} do
    assert {:ok, refs} = Index.references(declared[@journey])
    assert refs.acts_on == ["teams"]
    assert refs.tables == [%{surface: "teams", table: "teams"}]

    # Each form the journey submits, with the Ash action it runs: what a change to
    # that action, or to its resource's policies, touches.
    assert refs.forms == [
             %{
               surface: "teams",
               id: "form.create",
               resource: AshJourneys.Test.Team,
               action: :create
             },
             %{
               surface: "teams",
               id: "form.update",
               resource: AshJourneys.Test.Team,
               action: :update
             }
           ]

    assert Index.for_surface(declared, :teams) == [@journey]
  end

  describe "the lock" do
    test "reports drift when a field label the run recorded resolves differently now", %{
      root: root,
      declared: declared
    } do
      approve!(root, declared)
      {:ok, lock} = Lock.read(root)
      verify = &Lock.verify(root, lock, @journey, declared[@journey], &1, manifest_opts: @admin)

      assert {:ok, _entry, _manifest} = verify.("en")

      Application.put_env(:ash_journeys, :teams_ui, AshJourneys.Test.RenamedTeam)

      assert {:error, :drifted, reasons} = verify.("en")

      assert ~s(text create.ui.name was "Name" in the run, and is now "Team name"; run it again) in reasons

      assert ~s(text rename.narration.1 was "Change Name and save." in the run, and is now "Change Team name and save."; run it again) in reasons

      assert {:error, :drifted, fr} = verify.("fr")

      assert ~s(text create.ui.name was "Nom" in the run, and is now "Team name"; run it again) in fr
    end
  end
end
