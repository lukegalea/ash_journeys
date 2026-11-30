defmodule AshJourneys.MessagesTest do
  use ExUnit.Case, async: true

  alias AshJourneys.{Json, Manifest, Messages, Run}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"
  @fixtures Path.expand("../fixtures/cucumber_messages", __DIR__)
  @schema_file Path.join(@fixtures, "messages.schema.json")
  @people "find_the_person.people"

  setup_all do
    {:ok, root} = @schema_file |> File.read!() |> Jason.decode!() |> JSV.build()
    %{validator: root}
  end

  setup context do
    %{root: Runs.root(context), declared: Runs.declared(), validator: context.validator}
  end

  # One run of the offboarding journey in en and fr, each manifest changed by `edit`.
  defp write_run!(root, declared, edit \\ & &1) do
    for locale <- ["en", "fr"],
        do: Runs.write!(root, declared, "ci-1", @journey, locale, edit: edit)

    Run.dir(root, "ci-1")
  end

  # Checked against the fixtures' declared journeys, unless `declared:` says otherwise.
  # Every stream any test builds is also checked to read, to report tooling, exactly as
  # its own verdicts say.
  defp messages!(dir, opts \\ []) do
    {declared, opts} = Keyword.pop_lazy(opts, :declared, &Runs.declared/0)
    assert {:ok, candidates} = Messages.candidates(dir)
    messages = Messages.build(candidates, declared, opts)
    assert_reads_as_its_verdicts!(messages)
    messages
  end

  # Cucumber's severity order: a reader takes a test case's most severe step result.
  @severity ~w(UNKNOWN PASSED SKIPPED PENDING UNDEFINED AMBIGUOUS FAILED)

  # What report tooling concludes of each case, by case id.
  defp read_as(messages) do
    for(
      %{"testStepFinished" => f} <- messages,
      do: {String.replace_prefix(f["testCaseStartedId"], "started:", ""), f["testStepResult"]}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)["status"])
    |> Map.new(fn {id, statuses} ->
      {id, Enum.max_by(statuses, fn status -> Enum.find_index(@severity, &(&1 == status)) end)}
    end)
  end

  # Each case's evidence check result, by case id.
  defp checks(messages) do
    for %{"testStepFinished" => %{"testStepId" => "check:" <> id} = f} <- messages,
        into: %{},
        do: {id, f["testStepResult"]}
  end

  defp both(status), do: %{"#{@journey}/en" => status, "#{@journey}/fr" => status}

  # A case reads as passed exactly when its evidence check passed, which is exactly
  # when every step of it passed; a case that is not a pass reads as a failure, never
  # as passed or skipped; and the run is a success only when every case passed.
  defp assert_reads_as_its_verdicts!(messages) do
    read = read_as(messages)
    checks = checks(messages)
    assert Map.keys(read) == Map.keys(checks)

    for {id, check} <- checks do
      steps = for {step_id, r} <- finished(messages), String.contains?(step_id, ":#{id}/"), do: r

      if Enum.all?(steps, &(&1["status"] == "PASSED")) and check["status"] == "PASSED" do
        assert read[id] == "PASSED"
      else
        assert check["status"] == "FAILED"
        assert read[id] == "FAILED"
        assert check["message"] != ""
      end
    end

    assert success?(messages) == Enum.all?(Map.values(read), &(&1 == "PASSED"))
  end

  defp assert_valid!(%{validator: validator}, messages) do
    for message <- messages do
      # Through JSON, as a reader of the NDJSON sees it.
      data = message |> Jason.encode!() |> Jason.decode!()

      case JSV.validate(data, validator) do
        {:ok, _} -> :ok
        {:error, error} -> flunk("invalid #{inspect(message)}: #{Exception.message(error)}")
      end
    end
  end

  # The journey's steps' results, without the evidence check.
  defp finished(messages) do
    for %{"testStepFinished" => %{"testStepId" => "step:" <> _} = f} <- messages,
        do: {f["testStepId"], f["testStepResult"]}
  end

  defp statuses(messages),
    do: messages |> finished() |> Enum.map(&elem(&1, 1)["status"]) |> Enum.uniq()

  defp attempts(messages), do: for(%{"testCaseStarted" => s} <- messages, do: s["attempt"])

  defp summary(messages), do: messages |> Messages.encode() |> Messages.summary()

  defp success?(messages),
    do: Enum.find_value(messages, false, &get_in(&1, ["testRunFinished", "success"]))

  defp status(messages, step_name) do
    {_id, result} =
      Enum.find(finished(messages), fn {id, _} -> String.ends_with?(id, "." <> step_name) end)

    result
  end

  describe "the pinned schema" do
    test "is the one recorded, at the version the export follows" do
      version = File.read!(Path.join(@fixtures, "VERSION.md"))
      sha = Json.sha256(File.read!(@schema_file))

      assert version =~ "sha256: `#{sha}`"
      assert version =~ "Protocol version #{Messages.protocol_version()}"
      assert version =~ "Licence: MIT"
      assert File.read!(Path.join(@fixtures, "LICENSE")) =~ "MIT License"
    end

    test "rejects a status it does not define", ctx do
      bad = %{
        "testStepFinished" => %{
          "testCaseStartedId" => "a",
          "testStepId" => "b",
          "timestamp" => %{"seconds" => 0, "nanos" => 0},
          "testStepResult" => %{
            "status" => "PASSEDISH",
            "duration" => %{"seconds" => 0, "nanos" => 0}
          }
        }
      }

      assert_raise ExUnit.AssertionError, fn -> assert_valid!(ctx, [bad]) end
    end
  end

  describe "a clean run" do
    test "every message validates, referenced or embedded",
         %{root: root, declared: declared} = ctx do
      dir = write_run!(root, declared)

      for opts <- [[], [embed: true]] do
        messages = messages!(dir, opts)
        assert_valid!(ctx, messages)

        # And as the NDJSON a reader gets, line by line.
        lines = messages |> Messages.encode() |> String.split("\n", trim: true)
        assert length(lines) == length(messages)
        assert_valid!(ctx, Enum.map(lines, &Jason.decode!/1))
      end
    end

    test "passes every step, and the run", %{root: root, declared: declared} do
      messages = messages!(write_run!(root, declared))

      assert success?(messages)
      assert read_as(messages) == both("PASSED")
      assert checks(messages) |> Map.values() |> Enum.map(& &1["status"]) == ["PASSED", "PASSED"]

      assert [
               %{"meta" => _},
               %{"hook" => %{"type" => "AFTER_TEST_CASE"}},
               %{"testRunStarted" => _} | _
             ] = messages

      assert %{"testRunFinished" => finished} = List.last(messages)
      refute Map.has_key?(finished, "message")
      assert finished(messages) |> Enum.all?(fn {_, result} -> result["status"] == "PASSED" end)
    end

    test "round-trips the step count, statuses and figure hashes", %{
      root: root,
      declared: declared
    } do
      dir = write_run!(root, declared)
      {:ok, candidates} = Messages.candidates(dir)

      for opts <- [[], [embed: true]] do
        ndjson = candidates |> Messages.build(declared, opts) |> Messages.encode()
        assert {:ok, %{run_success: true, cases: cases}} = Messages.summary(ndjson)

        for %{manifest: manifest} <- candidates do
          assert %{steps: steps} = Enum.find(cases, &(&1.id == "#{@journey}/#{manifest.locale}"))
          assert length(steps) == length(manifest.steps)
          assert Enum.all?(steps, &(&1.status == "PASSED"))

          expected = for step <- manifest.steps, f <- step.figures, do: f.file_sha256
          assert expected != []
          assert Enum.sort(Enum.flat_map(steps, & &1.figures)) == Enum.sort(expected)
        end
      end
    end

    test "is the same bytes every time, in the run's own language", %{
      root: root,
      declared: declared
    } do
      dir = write_run!(root, declared)
      assert Messages.encode(messages!(dir)) == Messages.encode(messages!(dir))

      messages = messages!(dir)
      fr = for %{"pickle" => %{"language" => "fr"} = pickle} <- messages, do: pickle
      assert [%{"name" => "Sa connexion cesse de fonctionner.", "uri" => uri}] = fr

      assert [%{"feature" => %{"name" => "Révoquer l'accès d'une personne qui part"}}] =
               for(%{"gherkinDocument" => %{"uri" => ^uri} = doc} <- messages, do: doc)
    end
  end

  describe "never reported as a pass" do
    test "a retried step says its attempts, and the run is not clean",
         %{root: root, declared: declared} = ctx do
      dir =
        write_run!(root, declared, &Runs.step(&1, "deactivate", fn s -> %{s | attempts: 3} end))

      messages = messages!(dir)

      assert_valid!(ctx, messages)
      assert %{"status" => "UNKNOWN", "message" => message} = status(messages, "deactivate")
      assert message =~ "took 3 attempts"
      refute success?(messages)
      assert %{"testRunFinished" => %{"message" => run}} = List.last(messages)
      assert run =~ "step deactivate is UNKNOWN"
      assert {:ok, %{run_success: false}} = Messages.summary(Messages.encode(messages))
    end

    # A CI re-run starts in an empty directory: the runner records the run's retries
    # and every step at its first attempt. Report tooling reads a case's verdict from
    # its steps and its attempt, so neither may say "passed first time".
    for retries <- [1, 2] do
      test "a run that needed #{retries} retries passes no step, though each passed first time",
           %{root: root, declared: declared} = ctx do
        retries = unquote(retries)
        messages = messages!(write_run!(root, declared, &%{&1 | retries: retries}))

        assert_valid!(ctx, messages)
        assert statuses(messages) == ["UNKNOWN"]

        for {_id, result} <- finished(messages),
            do: assert(result["message"] =~ "the run needed #{retries} retr")

        assert attempts(messages) == [retries, retries]

        assert for(%{"testCaseFinished" => f} <- messages, do: f["willBeRetried"]) == [
                 false,
                 false
               ]

        refute success?(messages)
        assert {:ok, %{run_success: false, cases: cases}} = summary(messages)
        refute Enum.any?(cases, fn c -> Enum.any?(c.steps, &(&1.status == "PASSED")) end)
      end
    end

    test "a retried run keeps a failed step FAILED and a skipped one SKIPPED",
         %{root: root, declared: declared} = ctx do
      edit = fn manifest ->
        manifest
        |> Runs.step("deactivate", &%{&1 | status: :failed, error: "no dialog"})
        |> Runs.step("their_session_is_dead", &%{&1 | status: :skipped})
        |> Map.merge(%{status: :failed, retries: 1})
      end

      messages = messages!(write_run!(root, declared, edit))

      assert_valid!(ctx, messages)
      assert %{"status" => "FAILED"} = status(messages, "deactivate")
      assert %{"status" => "SKIPPED"} = status(messages, "their_session_is_dead")
      assert %{"status" => "UNKNOWN"} = status(messages, "leaver_is_signed_in")
      refute success?(messages)
    end

    for run_status <- [:failed, :errored] do
      test "a run that #{run_status} passes no step, though each passed",
           %{root: root, declared: declared} = ctx do
        run_status = unquote(run_status)
        messages = messages!(write_run!(root, declared, &%{&1 | status: run_status}))

        assert_valid!(ctx, messages)
        assert statuses(messages) == ["UNKNOWN"]
        assert status(messages, "deactivate")["message"] == "the run #{run_status}"
        refute success?(messages)
      end
    end

    test "an errored step is UNKNOWN, a failed one FAILED, a skipped one SKIPPED",
         %{root: root, declared: declared} = ctx do
      edit = fn manifest ->
        manifest
        |> Runs.step("find_the_person", &%{&1 | status: :errored, error: "browser crashed"})
        |> Runs.step("deactivate", &%{&1 | status: :failed, error: "no dialog"})
        |> Runs.step("their_session_is_dead", &%{&1 | status: :skipped})
        |> Map.put(:status, :errored)
      end

      messages = messages!(write_run!(root, declared, edit))

      assert_valid!(ctx, messages)

      assert %{"status" => "UNKNOWN", "message" => "errored: browser crashed"} =
               status(messages, "find_the_person")

      assert %{"status" => "FAILED", "exception" => %{"message" => "no dialog"}} =
               status(messages, "deactivate")

      assert %{"status" => "SKIPPED"} = status(messages, "their_session_is_dead")
      # It passed, in a run that errored: the run's verdict, not a pass.
      assert %{"status" => "UNKNOWN", "message" => "the run errored"} =
               status(messages, "leaver_is_signed_in")

      refute success?(messages)
    end

    test "a step with no cursor window is unmeasured", %{root: root, declared: declared} = ctx do
      messages =
        messages!(
          write_run!(root, declared, &Runs.step(&1, "deactivate", fn s -> %{s | cursor: nil} end))
        )

      assert_valid!(ctx, messages)
      assert %{"status" => "UNKNOWN", "message" => message} = status(messages, "deactivate")
      assert message =~ "not measured"
      refute success?(messages)
    end

    for {name, change, reason} <- [
          {"a figure with no raster hash", quote(do: &%{&1 | raster_sha256: nil}),
           "not measured"},
          {"a figure with no size", quote(do: &%{&1 | width: nil}), "not measured"},
          {"a figure captured before the page settled", quote(do: &%{&1 | settled: false}),
           "before the page settled"}
        ] do
      test "#{name} is unmeasured", %{root: root, declared: declared} = ctx do
        change = unquote(change)
        edit = &Runs.figure(&1, "find_the_person", "people", change)
        messages = messages!(write_run!(root, declared, edit))

        assert_valid!(ctx, messages)

        assert %{"status" => "UNKNOWN", "message" => message} =
                 status(messages, "find_the_person")

        assert message =~ unquote(reason)
        refute success?(messages)
      end
    end

    test "a missing figure file is unmeasured and attached to nothing",
         %{root: root, declared: declared} = ctx do
      dir = write_run!(root, declared)
      File.rm!(Path.join([dir, @journey, "en", @people <> ".png"]))
      messages = messages!(dir)

      assert_valid!(ctx, messages)
      assert %{"status" => "UNKNOWN", "message" => message} = status(messages, "find_the_person")
      assert message =~ "cannot be read"
      refute success?(messages)
      assert {:ok, %{cases: cases}} = Messages.summary(Messages.encode(messages))
      en_case = Enum.find(cases, &(&1.id == "#{@journey}/en"))
      fr_case = Enum.find(cases, &(&1.id == "#{@journey}/fr"))
      assert Enum.find(en_case.steps, &(&1.status == "UNKNOWN")).figures == []
      assert Enum.all?(fr_case.steps, &(&1.status == "PASSED"))
    end

    test "a figure file that is not the recorded one is unmeasured and not attached",
         %{root: root, declared: declared} = ctx do
      dir = write_run!(root, declared)
      File.write!(Path.join([dir, @journey, "en", @people <> ".png"]), "not the figure")
      messages = messages!(dir, embed: true)

      assert_valid!(ctx, messages)
      assert %{"status" => "UNKNOWN", "message" => message} = status(messages, "find_the_person")
      assert message =~ "its file's sha256"

      refute Enum.any?(
               messages,
               &match?(
                 %{
                   "attachment" => %{
                     "fileName" => @people <> ".png",
                     "body" => "bm90IHRoZSBmaWd1cmU="
                   }
                 },
                 &1
               )
             )

      refute success?(messages)
    end

    test "a manifest with no steps passes nothing: every declared step is UNDEFINED",
         %{root: root, declared: declared} = ctx do
      messages = messages!(write_run!(root, declared, &%{&1 | steps: []}))

      assert_valid!(ctx, messages)
      assert statuses(messages) == ["UNDEFINED"]
      assert length(finished(messages)) == 2 * length(declared[@journey].ir["steps"])
      refute success?(messages)
      assert %{"testRunFinished" => %{"message" => message}} = List.last(messages)
      assert message =~ "step deactivate is UNDEFINED"
    end
  end

  # What a manifest cannot show on its own: what the declaration expected of it.
  describe "checked against the declaration" do
    test "a traced step that recorded no correlation id or no spans is unmeasured",
         %{root: root, declared: declared} = ctx do
      for {name, change} <- [
            {"no ids", &%{&1 | correlation_id: nil, span_ids: []}},
            {"no correlation id", &%{&1 | correlation_id: nil}},
            {"no spans", &%{&1 | span_ids: []}}
          ] do
        root = Path.join(root, String.replace(name, " ", "_"))
        messages = messages!(write_run!(root, declared, &Runs.step(&1, "deactivate", change)))

        assert_valid!(ctx, messages)
        assert %{"status" => "UNKNOWN", "message" => message} = status(messages, "deactivate")
        assert message =~ "expects a trace but recorded no correlation id", name
        assert %{"status" => "PASSED"} = status(messages, "find_the_person")
        refute success?(messages), name
      end
    end

    test "a step with no trace to expect passes without one",
         %{root: root, declared: declared} do
      edit =
        &Runs.step(&1, "find_the_person", fn s -> %{s | correlation_id: nil, span_ids: []} end)

      assert success?(messages!(write_run!(root, declared, edit)))
    end

    test "a declared step the run did not record is UNDEFINED, and counted",
         %{root: root, declared: declared} = ctx do
      edit = fn m -> %{m | steps: Enum.reject(m.steps, &(&1.name == "deactivate"))} end
      messages = messages!(write_run!(root, declared, edit))

      assert_valid!(ctx, messages)

      assert %{"status" => "UNDEFINED", "message" => "was not recorded"} =
               status(messages, "deactivate")

      refute success?(messages)
      assert {:ok, %{run_success: false, cases: cases}} = summary(messages)
      assert Enum.all?(cases, &(length(&1.steps) == length(declared[@journey].ir["steps"])))
    end

    test "a declared figure the run did not capture is unmeasured",
         %{root: root, declared: declared} = ctx do
      for edit <- [
            &Runs.step(&1, "find_the_person", fn s -> %{s | figures: []} end),
            fn m -> %{m | steps: Enum.map(m.steps, &%{&1 | figures: []})} end
          ] do
        root = Path.join(root, "#{:erlang.phash2(edit)}")
        messages = messages!(write_run!(root, declared, edit))

        assert_valid!(ctx, messages)

        assert %{"status" => "UNKNOWN", "message" => message} =
                 status(messages, "find_the_person")

        assert message =~ "did not capture figure people"
        refute success?(messages)
      end
    end

    test "a figure missing its declared highlight is unmeasured",
         %{root: root, declared: declared} = ctx do
      edit = &Runs.figure(&1, "find_the_person", "people", fn f -> %{f | highlight: nil} end)
      messages = messages!(write_run!(root, declared, edit))

      assert_valid!(ctx, messages)
      assert %{"status" => "UNKNOWN", "message" => message} = status(messages, "find_the_person")
      assert message =~ "declares a highlight but recorded no highlight box"
    end

    test "a step run as another persona is not a pass", %{root: root, declared: declared} do
      messages =
        messages!(
          write_run!(
            root,
            declared,
            &Runs.step(&1, "deactivate", fn s -> %{s | actor: "leaver"} end)
          )
        )

      assert %{"status" => "UNKNOWN", "message" => message} = status(messages, "deactivate")
      assert message =~ "ran as leaver"
      refute success?(messages)
    end

    test "a step the journey does not declare, or one recorded twice, is not a pass",
         %{root: root, declared: declared} = ctx do
      edit = fn m ->
        extra = hd(m.steps)
        %{m | steps: m.steps ++ [extra, %{extra | name: "made_up"}]}
      end

      messages = messages!(write_run!(root, declared, edit))

      assert_valid!(ctx, messages)
      results = Enum.map(finished(messages), &elem(&1, 1))
      assert Enum.count(results, &(&1["message"] == "was recorded more than once")) == 2
      assert Enum.count(results, &(&1["message"] == "is not declared")) == 2
      refute success?(messages)
    end

    test "steps recorded out of the declared order pass nothing",
         %{root: root, declared: declared} = ctx do
      messages = messages!(write_run!(root, declared, &%{&1 | steps: Enum.reverse(&1.steps)}))

      assert_valid!(ctx, messages)
      assert statuses(messages) == ["UNKNOWN"]

      assert %{"message" => "was recorded out of the declared order"} =
               status(messages, "deactivate")

      assert %{"testRunFinished" => %{"message" => message}} = List.last(messages)
      assert message =~ "not in the declared order"
      refute success?(messages)
    end

    for {what, edit} <- [
          {"another declaration",
           quote(do: &%{&1 | declaration_hash: String.duplicate("0", 64)})},
          {"another version", quote(do: &%{&1 | version: 99})}
        ] do
      test "a run of #{what} cannot be checked, so passes nothing",
           %{root: root, declared: declared} = ctx do
        messages = messages!(write_run!(root, declared, unquote(edit)))

        assert_valid!(ctx, messages)
        assert statuses(messages) == ["UNKNOWN"]
        assert %{"message" => "cannot be checked: " <> _} = status(messages, "deactivate")
        refute success?(messages)
      end
    end

    test "a run of a journey nobody declares passes nothing",
         %{root: root, declared: declared} = ctx do
      messages = messages!(write_run!(root, declared), declared: %{})

      assert_valid!(ctx, messages)
      assert statuses(messages) == ["UNKNOWN"]
      assert %{"testRunFinished" => %{"message" => message}} = List.last(messages)
      assert message =~ "no configured module declares journey #{@journey}"
      refute success?(messages)
    end

    test "a run in a locale the journey does not declare is not a success",
         %{root: root, declared: declared} = ctx do
      dir = write_run!(root, declared)
      en = Run.candidate_dir(root, "ci-1", @journey, "en")
      xa = Run.candidate_dir(root, "ci-1", @journey, "en_XA")
      File.rename!(en, xa)
      {:ok, manifest} = Manifest.read(Path.join(xa, Manifest.file_name()))
      Manifest.write!(%{manifest | locale: "en_XA"}, xa)

      messages = messages!(dir)

      assert_valid!(ctx, messages)
      refute success?(messages)
      assert %{"testRunFinished" => %{"message" => message}} = List.last(messages)
      assert message =~ "not declared in locale en_XA"
    end
  end

  describe "read by report tooling" do
    # A run's candidate filed under `locale`, as a runner in that locale writes it.
    defp write_locale_run!(root, declared, locale) do
      dir = Runs.write!(root, declared, "ci-1", @journey, "fr", edit: &%{&1 | locale: locale})
      File.rename!(dir, Run.candidate_dir(root, "ci-1", @journey, locale))
      Run.dir(root, "ci-1")
    end

    defp documents(messages),
      do: Map.new(for(%{"gherkinDocument" => d} <- messages, do: {d["uri"], d}))

    # The source, line by line, is the document: each node's keyword and name or text
    # on the line its location names, and nothing else on any other line.
    defp assert_source_is_document!(%{"data" => data, "uri" => uri}, documents) do
      lines = String.split(data, "\n")
      refute data =~ "# language:"
      assert %{"feature" => feature} = documents[uri]
      assert feature["language"] == "en"
      [%{"scenario" => scenario}] = feature["children"]

      expected =
        [
          {feature["location"], "Feature: " <> feature["name"]},
          {scenario["location"], "  Scenario: " <> scenario["name"]}
        ] ++ for step <- scenario["steps"], do: {step["location"], "    * " <> step["text"]}

      for {%{"line" => line, "column" => column}, text} <- expected do
        assert Enum.at(lines, line - 1) == text
        assert column == byte_size(text) - byte_size(String.trim_leading(text)) + 1
      end

      covered = MapSet.new(expected, fn {location, _} -> location["line"] end)

      for {line, n} <- Enum.with_index(lines, 1),
          n not in covered,
          do: assert(String.trim(line) == "")
    end

    for locale <- ["fr_CA", "en_XA"] do
      test "a run in #{locale} has a source with no dialect header", %{
        root: root,
        declared: declared
      } do
        messages = messages!(write_locale_run!(root, declared, unquote(locale)))
        documents = documents(messages)

        for %{"source" => source} <- messages, do: assert_source_is_document!(source, documents)
        assert [%{"language" => unquote(locale)}] = for(%{"pickle" => p} <- messages, do: p)
        # Its journey does not declare the locale: never a pass, to any reader.
        refute success?(messages)
        assert read_as(messages) == %{"#{@journey}/#{unquote(locale)}" => "FAILED"}
      end
    end

    test "every source is its document, in every locale", %{root: root, declared: declared} do
      messages = messages!(write_run!(root, declared))
      documents = documents(messages)
      sources = for %{"source" => source} <- messages, do: source

      assert length(sources) == 2
      assert map_size(documents) == 2
      for source <- sources, do: assert_source_is_document!(source, documents)
    end

    test "every pickle and pickle step names the node it comes from",
         %{root: root, declared: declared} = ctx do
      messages = messages!(write_run!(root, declared))
      assert_valid!(ctx, messages)
      documents = documents(messages)

      ids =
        for %{"gherkinDocument" => d} <- messages,
            %{"scenario" => sc} <- d["feature"]["children"],
            id <- [sc["id"] | Enum.map(sc["steps"], & &1["id"])],
            do: id

      assert ids == Enum.uniq(ids)

      for %{"pickle" => pickle} <- messages do
        %{"feature" => %{"children" => [%{"scenario" => scenario}]}} = documents[pickle["uri"]]
        assert pickle["astNodeIds"] == [scenario["id"]]
        assert pickle["name"] == scenario["name"]
        assert pickle["location"] == scenario["location"]
        assert length(pickle["steps"]) == length(scenario["steps"])

        for {pickle_step, step} <- Enum.zip(pickle["steps"], scenario["steps"]) do
          assert pickle_step["astNodeIds"] == [step["id"]]
          assert pickle_step["text"] == step["text"]
        end
      end
    end

    test "a step whose narration spans lines, or is blank, is still one step line",
         %{root: root, declared: declared} do
      edit = fn manifest ->
        texts =
          manifest.texts
          |> Map.put("find_the_person.narration.1", "Open the list\n\n  and   find them.")
          |> Map.put("deactivate.narration.1", "   ")
          |> Map.put("title", "A title\nover two lines")

        %{manifest | texts: texts}
      end

      messages = messages!(write_run!(root, declared, edit))
      documents = documents(messages)

      for %{"source" => source} <- messages, do: assert_source_is_document!(source, documents)

      [en | _] = for %{"pickle" => p} <- messages, do: Enum.map(p["steps"], & &1["text"])
      assert "Open the list and find them." in en
      assert "deactivate" in en

      assert Enum.all?(
               Map.values(documents),
               &(&1["feature"]["name"] == "A title over two lines")
             )
    end

    test "a case of passed steps and one unmeasured step reads as a failure, saying why",
         %{root: root, declared: declared} do
      edit = &Runs.step(&1, "deactivate", fn s -> %{s | cursor: nil} end)
      messages = messages!(write_run!(root, declared, edit))

      assert "PASSED" in statuses(messages)
      assert read_as(messages) == both("FAILED")

      for {_id, check} <- checks(messages) do
        assert check["message"] =~ "step deactivate is UNKNOWN"
        assert check["exception"]["type"] == "NotAMeasuredPass"
      end
    end

    test "a case of an errored step and skipped ones reads as a failure, not skipped",
         %{root: root, declared: declared} do
      edit = fn manifest ->
        manifest
        |> Runs.step("leaver_is_signed_in", &%{&1 | status: :errored, error: "no browser"})
        |> Runs.step("find_the_person", &%{&1 | status: :skipped})
        |> Runs.step("deactivate", &%{&1 | status: :skipped})
        |> Runs.step("their_session_is_dead", &%{&1 | status: :skipped})
        |> Map.put(:status, :errored)
      end

      messages = messages!(write_run!(root, declared, edit))

      assert Enum.sort(statuses(messages)) == ["SKIPPED", "UNKNOWN"]
      assert read_as(messages) == both("FAILED")
      for {_id, check} <- checks(messages), do: assert(check["message"] =~ "the run errored")
    end

    test "summary reads each case's evidence check apart from its steps",
         %{root: root, declared: declared} do
      clean = messages!(write_run!(root, declared))
      assert {:ok, %{cases: cases}} = summary(clean)
      assert Enum.all?(cases, &(&1.check == "PASSED"))
      assert Enum.all?(cases, &(length(&1.steps) == length(declared[@journey].ir["steps"])))

      retried = messages!(write_run!(Runs.root(%{test: :retried}), declared, &%{&1 | retries: 1}))
      assert {:ok, %{run_success: false, cases: cases}} = summary(retried)
      assert Enum.all?(cases, &(&1.check == "FAILED"))
    end
  end

  describe "exports nothing" do
    test "for a run that does not exist", %{root: root} do
      assert {:error, [problem]} = Messages.candidates(Run.dir(root, "nope"))
      assert problem =~ "does not exist"
    end

    test "for a run with no journeys", %{root: root} do
      File.mkdir_p!(Run.dir(root, "empty"))
      assert {:error, [problem]} = Messages.candidates(Run.dir(root, "empty"))
      assert problem =~ "holds no journeys"
    end

    test "for a missing manifest", %{root: root, declared: declared} do
      dir = write_run!(root, declared)
      File.rm!(Path.join([dir, @journey, "fr", Manifest.file_name()]))
      assert {:error, [problem]} = Messages.candidates(dir)
      assert problem =~ "no manifest"
    end

    test "for a malformed manifest, whole", %{root: root, declared: declared} do
      dir = write_run!(root, declared)
      File.write!(Path.join([dir, @journey, "en", Manifest.file_name()]), ~s({"format": 2}))
      assert {:error, problems} = Messages.candidates(dir)
      assert "manifest.run_id: missing" in problems
    end

    test "for a manifest that is not JSON", %{root: root, declared: declared} do
      dir = write_run!(root, declared)
      File.write!(Path.join([dir, @journey, "en", Manifest.file_name()]), "{nope")
      assert {:error, [problem]} = Messages.candidates(dir)
      assert problem =~ "not JSON"
    end
  end
end
