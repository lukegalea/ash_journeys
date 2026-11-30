defmodule AshJourneys.Messages do
  @moduledoc """
  A run as a [Cucumber Messages](https://github.com/cucumber/messages) stream, so
  report tooling that reads that protocol can read journey runs.

  This is a projection of the run manifests (`AshJourneys.Manifest`) of one run,
  checked against the journeys as declared now (`AshJourneys.Lock.declared/1`), never
  a source: nothing is read back from it, and it records nothing a manifest does not.
  `candidates/1` loads a run directory and `build/3` turns its candidates into the
  messages, one map per envelope; `encode/1` writes them as NDJSON.

  ## The stream

  `meta`, the `hook` of the evidence check (below), then `testRunStarted`, then for
  each journey and locale of the run (in that order): a `source` (the journey as
  Gherkin text), its `gherkinDocument`, a `pickle` (what compiling that document
  gives), a `testCase`, a `testCaseStarted`, a `testStepStarted` and
  `testStepFinished` per step with the step's figures as attachments between them,
  then the evidence check's, and a `testCaseFinished`; and last `testRunFinished`.
  Report tooling resolves a pickle through its document (`@cucumber/query`'s lineage),
  so every pickle and pickle step names the scenario and step it comes from.

  The source is one feature (the journey's title) with one scenario (its goal) whose
  steps are `*` steps: the step's first narration as the run resolved it in its
  locale, or the step's name. Its keywords are always Gherkin's English ones and it
  has no `# language:` header, since a run's locale is a Gettext locale (`fr_CA`, a
  pseudo-locale), not a Gherkin dialect; the run's locale is the pickle's `language`.

  The test steps are the declared steps, in the declared order, then any step the
  run recorded that the declaration does not have (or recorded twice), then the
  evidence check.

  ## Statuses, honestly

  A step is `PASSED` only when the run passed with no retry and the step is a
  measured first-attempt pass of its declaration: every check
  `AshJourneys.Approval.step_problems/3` makes holds (passed, first attempt, the
  declared persona, a cursor window, its expected trace recorded, every declared
  figure captured on a settled page, measured, and the file it names). Anything less
  is never `PASSED`:

    * passed, but any of those checks fails: `UNKNOWN`, the message says which;
    * passed, in a run that needed a retry or did not pass: `UNKNOWN`, and the test
      case's `attempt` is the run's retries;
    * passed, in a run of another declaration or version than the journey's now, or
      of a journey no configured module declares: `UNKNOWN`, since there is nothing
      to check it against;
    * passed, but recorded out of the declared order, twice, or not declared:
      `UNKNOWN`;
    * declared but not recorded: `UNDEFINED`;
    * `errored` (it could not be run to a verdict): `UNKNOWN`;
    * `failed`: `FAILED`, with its error as the exception;
    * `skipped`: `SKIPPED`.

  `testRunFinished.success` is true only when every manifest passed with no retry, in
  a locale its journey declares, and every one of its steps is `PASSED`.

  ## The evidence check

  Report tooling judges a test case by its most severe step, and Cucumber ranks
  `UNKNOWN` below `PASSED` and `SKIPPED` below everything else: a case of passed steps
  and one unmeasured step would read as a pass, and one of an `UNKNOWN` step and
  skipped ones as skipped. So each test case ends with one more test step, an
  `AFTER_TEST_CASE` hook named "a measured pass on the first attempt": `PASSED` when
  the case would count towards `testRunFinished.success`, else `FAILED` with every
  reason it does not as its message. A case is a pass to a reader only when it is one
  here.

  The lock is not read: a run on another browser build than the lock pins, or one
  whose texts no longer resolve as they did, still reports what it measured.

  ## Time

  A manifest records no clock, so every timestamp is the epoch and every duration is
  zero. They are unmeasured, and the export is a pure function of the run directory.

  ## Figures

  Each figure of a step is an attachment of the step, by media type (from the file's
  extension) and sha256. By default it is an `externalAttachment` whose `url` is the
  figure's `file:` URL with the digest as its fragment (`#sha256=<hex>`); with
  `embed: true` it is an `attachment` carrying the bytes, base64, and the file's name.
  Only a figure whose file is there and matches its recorded sha256 is attached; a
  step whose figure is unsettled or unmeasured attaches it and is `UNKNOWN`.

  ## Reading it back

  `summary/1` reads the step count, statuses and figure hashes back out of a stream.
  """

  alias AshJourneys.{Approval, Json, Lock, Manifest, Run}
  alias AshJourneys.Manifest.{Figure, Step}

  @protocol_version "35.0.0"
  @check_hook "hook:evidence-check"
  @epoch %{"seconds" => 0, "nanos" => 0}
  @media_types %{".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg"}

  @typedoc "One envelope of the stream, as JSON data."
  @type message :: %{String.t() => map()}

  @doc "The version of the Cucumber Messages protocol the stream follows."
  @spec protocol_version() :: String.t()
  def protocol_version, do: @protocol_version

  @doc """
  Loads the run directory `dir` (`tmp/journeys/runs/<run-id>`). A directory that does
  not exist, holds no journeys, or holds a candidate whose manifest is missing,
  malformed or misfiled is `{:error, problems}`: nothing of it is exported.
  """
  @spec candidates(Path.t()) :: {:ok, [Run.candidate()]} | {:error, [String.t()]}
  def candidates(dir) do
    with {:ok, candidates} <- Run.load_dir(dir) do
      case Enum.flat_map(candidates, & &1.problems) do
        [] -> {:ok, candidates}
        problems -> {:error, problems}
      end
    end
  end

  @doc """
  The messages of `candidates` (as `candidates/1` returns them), each checked against
  its journey in `declared` (`AshJourneys.Lock.declared/1`). Options: `embed: true`
  carries figures as base64 attachments instead of referencing their files.
  """
  @spec build([Run.candidate()], Lock.declared(), keyword()) :: [message()]
  def build([first | _] = candidates, declared, opts \\ []) do
    embed? = Keyword.get(opts, :embed, false)
    cases = Enum.map(candidates, &test_case(&1, declared[&1.manifest.journey], embed?))
    run_id = first.manifest.run_id

    [
      %{"meta" => meta(first.manifest)},
      %{"hook" => check_hook()},
      %{"testRunStarted" => run_started(run_id)}
    ] ++
      Enum.flat_map(cases, & &1.messages) ++
      [%{"testRunFinished" => run_finished(run_id, cases)}]
  end

  @doc "The messages as NDJSON: one compact JSON object per line."
  @spec encode([message()]) :: String.t()
  def encode(messages), do: Enum.map_join(messages, &(Jason.encode!(&1) <> "\n"))

  defp meta(%Manifest{browser: browser}) do
    %{
      "protocolVersion" => @protocol_version,
      "implementation" => %{
        "name" => "ash_journeys",
        "version" => to_string(Application.spec(:ash_journeys, :vsn))
      },
      "runtime" => %{"name" => browser.name, "version" => browser.version},
      "os" => %{"name" => "unknown"},
      "cpu" => %{"name" => "unknown"}
    }
  end

  defp check_hook do
    %{
      "id" => @check_hook,
      "name" => "a measured pass on the first attempt",
      "type" => "AFTER_TEST_CASE",
      "sourceReference" => %{}
    }
  end

  defp run_started(run_id), do: %{"id" => run_id, "timestamp" => @epoch}

  defp run_finished(run_id, cases) do
    problems =
      for %{id: id, problems: problems} <- cases, problem <- problems, do: "#{id}: #{problem}"

    base = %{"success" => problems == [], "timestamp" => @epoch, "testRunStartedId" => run_id}
    if problems == [], do: base, else: Map.put(base, "message", Enum.join(problems, "; "))
  end

  defp test_case(%{manifest: manifest, dir: dir}, journey, embed?) do
    id = "#{manifest.journey}/#{manifest.locale}"
    {checks, steps} = checked(manifest, journey, dir)

    # A run that needed a retry, or did not pass, passed no step: its verdict is the run's.
    doubts =
      Enum.filter(
        [
          manifest.status != :passed && "the run #{manifest.status}",
          manifest.retries > 0 &&
            "the run needed #{manifest.retries} retr#{if manifest.retries == 1, do: "y", else: "ies"}; " <>
              "only a pass on the first attempt counts"
        ],
        &is_binary/1
      )

    steps =
      steps
      |> Enum.map(&doubt(&1, doubts))
      |> Enum.with_index(1)
      |> Enum.map(fn {step, n} ->
        Map.merge(step, %{key: "#{n}.#{step.name}", text: step_text(manifest, step.name)})
      end)

    problems =
      checks ++
        doubts ++
        for(%{name: name, result: {status, _, _, _}} <- steps, status != "PASSED") do
          "step #{name} is #{status}"
        end

    %{
      id: id,
      problems: problems,
      messages:
        [
          %{"source" => source(id, manifest, steps)},
          %{"gherkinDocument" => gherkin_document(id, manifest, steps)},
          %{"pickle" => pickle(id, manifest, steps)},
          %{"testCase" => case_definition(id, manifest, steps)},
          %{"testCaseStarted" => case_started(id, manifest.retries)}
        ] ++
          Enum.flat_map(steps, &step_messages(id, &1, embed?)) ++
          check_messages(id, problems) ++
          [%{"testCaseFinished" => case_finished(id)}]
    }
  end

  defp doubt(%{result: {"PASSED", _, _, figures}} = step, [_ | _] = doubts),
    do: %{step | result: {"UNKNOWN", Enum.join(doubts, "; "), nil, figures}}

  defp doubt(step, _doubts), do: step

  # {run problems, [%{name:, result:}]}: the steps the case reports, each with its result.
  defp checked(manifest, nil, dir) do
    problem = "no configured module declares journey #{manifest.journey}"
    {[problem], Enum.map(manifest.steps, &recorded(&1, dir, ["cannot be checked: " <> problem]))}
  end

  defp checked(manifest, %{ir: ir, hash: hash}, dir) do
    locale = Approval.locale_problems(manifest, ir)

    case Approval.declaration_problems(manifest, ir, hash) do
      [] ->
        {order, steps} = against(manifest, ir, dir)
        {locale ++ order, steps}

      problems ->
        unchecked = Enum.map(problems, &("cannot be checked: " <> &1))
        {locale ++ problems, Enum.map(manifest.steps, &recorded(&1, dir, unchecked))}
    end
  end

  # The declared steps in order, each with the first recorded step of its name; then
  # the recorded steps none of them took.
  defp against(manifest, ir, dir) do
    {paired, rest} =
      Enum.map_reduce(ir["steps"], Enum.with_index(manifest.steps), fn ir_step, rest ->
        case Enum.find(rest, fn {step, _n} -> step.name == ir_step["name"] end) do
          nil -> {{ir_step, nil}, rest}
          found -> {{ir_step, found}, List.delete(rest, found)}
        end
      end)

    positions = for {_ir_step, {_step, n}} <- paired, do: n
    in_order? = positions == Enum.sort(positions)

    order =
      if in_order?,
        do: [],
        else: [
          "the steps were recorded as #{Enum.map_join(manifest.steps, ", ", & &1.name)}, " <>
            "not in the declared order #{Enum.map_join(ir["steps"], ", ", & &1["name"])}"
        ]

    out_of_order = if in_order?, do: [], else: ["was recorded out of the declared order"]
    declared = MapSet.new(ir["steps"], & &1["name"])

    steps =
      Enum.map(paired, fn
        {ir_step, nil} ->
          %{name: ir_step["name"], result: {"UNDEFINED", "was not recorded", nil, []}}

        {ir_step, {step, _n}} ->
          recorded(step, dir, out_of_order ++ Approval.step_problems(step, ir_step, dir))
      end) ++
        for {step, _n} <- rest do
          reason =
            if step.name in declared, do: "was recorded more than once", else: "is not declared"

          recorded(step, dir, [reason])
        end

    {order, steps}
  end

  # A recorded step's result: `problems` are why a passed step is not a measured pass.
  defp recorded(%Step{} = step, dir, problems),
    do: %{name: step.name, result: step_result(step, dir, problems)}

  defp case_started(id, retries) do
    %{
      "id" => started_id(id),
      "testCaseId" => "case:" <> id,
      "attempt" => retries,
      "timestamp" => @epoch
    }
  end

  # The source's lines: the feature on line 1, the scenario on line 3, step n on line 3 + n.
  @scenario_line 3

  defp source(id, manifest, steps) do
    %{
      "uri" => uri(id),
      "mediaType" => "text/x.cucumber.gherkin+plain",
      "data" =>
        Enum.join(
          [
            "Feature: #{title(manifest)}",
            "",
            "  Scenario: #{scenario_name(manifest)}"
          ] ++ Enum.map(steps, &"    * #{&1.text}"),
          "\n"
        ) <> "\n"
    }
  end

  # What @cucumber/gherkin's parser builds from `source/3`, with ids of its own.
  defp gherkin_document(id, manifest, steps) do
    scenario = %{
      "id" => scenario_id(id),
      "location" => %{"line" => @scenario_line, "column" => 3},
      "tags" => [],
      "keyword" => "Scenario",
      "name" => scenario_name(manifest),
      "description" => "",
      "examples" => [],
      "steps" =>
        for {step, n} <- Enum.with_index(steps, 1) do
          %{
            "id" => gherkin_step_id(id, step),
            "location" => %{"line" => @scenario_line + n, "column" => 5},
            "keyword" => "* ",
            "keywordType" => "Unknown",
            "text" => step.text
          }
        end
    }

    %{
      "uri" => uri(id),
      "comments" => [],
      "feature" => %{
        "location" => %{"line" => 1, "column" => 1},
        "tags" => [],
        "language" => "en",
        "keyword" => "Feature",
        "name" => title(manifest),
        "description" => "",
        "children" => [%{"scenario" => scenario}]
      }
    }
  end

  # What compiling the document gives, but in the run's locale.
  defp pickle(id, manifest, steps) do
    %{
      "id" => "pickle:" <> id,
      "uri" => uri(id),
      "location" => %{"line" => @scenario_line, "column" => 3},
      "name" => scenario_name(manifest),
      "language" => manifest.locale,
      "astNodeIds" => [scenario_id(id)],
      "tags" => [],
      "steps" =>
        for step <- steps do
          %{
            "id" => pickle_step_id(id, step),
            "text" => step.text,
            "type" => "Unknown",
            "astNodeIds" => [gherkin_step_id(id, step)]
          }
        end
    }
  end

  defp case_definition(id, manifest, steps) do
    %{
      "id" => "case:" <> id,
      "pickleId" => "pickle:" <> id,
      "testRunStartedId" => manifest.run_id,
      "testSteps" =>
        for(
          step <- steps,
          do: %{"id" => test_step_id(id, step), "pickleStepId" => pickle_step_id(id, step)}
        ) ++ [%{"id" => check_step_id(id), "hookId" => @check_hook}]
    }
  end

  defp case_finished(id),
    do: %{"testCaseStartedId" => started_id(id), "timestamp" => @epoch, "willBeRetried" => false}

  defp step_messages(id, %{result: {status, message, exception, figures}} = step, embed?) do
    refs = %{"testCaseStartedId" => started_id(id), "testStepId" => test_step_id(id, step)}

    result =
      %{"status" => status, "duration" => %{"seconds" => 0, "nanos" => 0}}
      |> put_unless_nil("message", message)
      |> put_unless_nil("exception", exception)

    finished = Map.merge(refs, %{"testStepResult" => result, "timestamp" => @epoch})

    [%{"testStepStarted" => Map.put(refs, "timestamp", @epoch)}] ++
      Enum.map(figures, &%{attachment_key(embed?) => attachment(&1, refs, embed?)}) ++
      [%{"testStepFinished" => finished}]
  end

  defp check_messages(id, problems) do
    refs = %{"testCaseStartedId" => started_id(id), "testStepId" => check_step_id(id)}

    result =
      case problems do
        [] ->
          %{"status" => "PASSED"}

        _ ->
          reason = Enum.join(problems, "; ")

          %{
            "status" => "FAILED",
            "message" => reason,
            "exception" => %{"type" => "NotAMeasuredPass", "message" => reason}
          }
      end

    finished =
      Map.merge(refs, %{
        "testStepResult" => Map.put(result, "duration", %{"seconds" => 0, "nanos" => 0}),
        "timestamp" => @epoch
      })

    [
      %{"testStepStarted" => Map.put(refs, "timestamp", @epoch)},
      %{"testStepFinished" => finished}
    ]
  end

  defp attachment_key(true), do: "attachment"
  defp attachment_key(false), do: "externalAttachment"

  defp attachment({%Figure{} = figure, path, bytes}, refs, embed?) do
    base = Map.merge(refs, %{"mediaType" => media_type(figure.file), "timestamp" => @epoch})

    if embed? do
      Map.merge(base, %{
        "body" => Base.encode64(bytes),
        "contentEncoding" => "BASE64",
        "fileName" => figure.file
      })
    else
      Map.put(base, "url", "file://#{URI.encode(Path.expand(path))}#sha256=#{figure.file_sha256}")
    end
  end

  # {status, message, exception, attached figures}
  defp step_result(%Step{status: :skipped}, _dir, _problems), do: {"SKIPPED", nil, nil, []}

  defp step_result(%Step{status: :failed} = step, dir, _problems) do
    reason = step.error || "failed"
    exception = %{"type" => "StepFailed", "message" => reason}
    {"FAILED", detail(step, reason), exception, attached(step, dir)}
  end

  defp step_result(%Step{status: :errored} = step, dir, _problems) do
    reason = "errored: " <> (step.error || "no verdict")
    {"UNKNOWN", detail(step, reason), nil, attached(step, dir)}
  end

  defp step_result(%Step{status: :passed} = step, dir, []),
    do: {"PASSED", nil, nil, attached(step, dir)}

  defp step_result(%Step{status: :passed} = step, dir, problems),
    do: {"UNKNOWN", Enum.join(problems, "; "), nil, attached(step, dir)}

  defp detail(%Step{attempts: 1}, message), do: message
  defp detail(%Step{attempts: n}, message), do: "attempts: #{n}; #{message}"

  # The figures whose file is there and is the recorded one.
  defp attached(%Step{figures: figures}, dir) do
    for figure <- figures,
        path = Path.join(dir, figure.file),
        {:ok, bytes} <- [File.read(path)],
        Json.sha256(bytes) == figure.file_sha256,
        do: {figure, path, bytes}
  end

  @doc """
  What a stream records, read back from its NDJSON: `%{run_success:, cases: [%{id:,
  check:, steps: [%{name:, status:, message:, figures: [sha256]}]}]}`, where `check`
  is the status of the case's evidence check. Figure digests come
  from the `#sha256=` fragment of an external attachment's url, or from the bytes of
  an embedded one. `{:error, problems}` for bytes that are not a message stream.
  """
  @spec summary(binary()) :: {:ok, map()} | {:error, [String.t()]}
  def summary(ndjson) do
    ndjson
    |> String.split("\n", trim: true)
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {line, n}, {:ok, acc} ->
      case Jason.decode(line) do
        {:ok, %{} = envelope} -> {:cont, {:ok, [envelope | acc]}}
        _ -> {:halt, {:error, ["line #{n}: not a JSON object"]}}
      end
    end)
    |> case do
      {:ok, envelopes} -> {:ok, summarise(Enum.reverse(envelopes))}
      error -> error
    end
  end

  defp summarise(envelopes) do
    texts =
      for %{"pickle" => pickle} <- envelopes,
          step <- pickle["steps"],
          into: %{},
          do: {step["id"], step["text"]}

    steps =
      for %{"testCase" => test_case} <- envelopes,
          %{"pickleStepId" => pickle_step} = step <- test_case["testSteps"],
          into: %{},
          do: {step["id"], {test_case["id"], texts[pickle_step]}}

    checks =
      for %{"testCase" => test_case} <- envelopes,
          %{"hookId" => @check_hook} = step <- test_case["testSteps"],
          into: %{},
          do: {step["id"], test_case["id"]}

    figures =
      Enum.group_by(
        for(
          envelope <- envelopes,
          {key, a} <- envelope,
          key in ["attachment", "externalAttachment"],
          do: {a["testStepId"], digest(a)}
        ),
        &elem(&1, 0),
        &elem(&1, 1)
      )

    verdicts =
      for %{"testStepFinished" => f} <- envelopes,
          case_id = checks[f["testStepId"]],
          into: %{},
          do: {case_id, f["testStepResult"]["status"]}

    finished =
      for %{"testStepFinished" => f} <- envelopes, Map.has_key?(steps, f["testStepId"]) do
        {case_id, name} = steps[f["testStepId"]]

        {case_id,
         %{
           name: name,
           status: f["testStepResult"]["status"],
           message: f["testStepResult"]["message"],
           figures: Map.get(figures, f["testStepId"], [])
         }}
      end

    %{
      run_success:
        List.first(for %{"testRunFinished" => %{"success" => success}} <- envelopes, do: success),
      cases:
        for {case_id, group} <- Enum.group_by(finished, &elem(&1, 0), &elem(&1, 1)) do
          %{
            id: String.replace_prefix(case_id, "case:", ""),
            check: verdicts[case_id],
            steps: group
          }
        end
    }
  end

  defp digest(%{"body" => body, "contentEncoding" => "BASE64"}),
    do: body |> Base.decode64!() |> Json.sha256()

  defp digest(%{"url" => url}),
    do: url |> URI.parse() |> Map.fetch!(:fragment) |> String.replace_prefix("sha256=", "")

  defp put_unless_nil(map, _key, nil), do: map
  defp put_unless_nil(map, key, value), do: Map.put(map, key, value)

  defp media_type(file),
    do: Map.get(@media_types, Path.extname(file), "application/octet-stream")

  # Names and step texts are one line each, so each is one line of the source.
  defp title(manifest), do: one_line(manifest.texts["title"], manifest.journey)

  defp scenario_name(manifest), do: one_line(manifest.texts["goal"], title(manifest))

  # The step's first narration as the run resolved it, else its name.
  defp step_text(manifest, name), do: one_line(narration(manifest, name), name)

  defp narration(manifest, name) do
    prefix = name <> ".narration."

    manifest.texts
    |> Enum.flat_map(fn {key, text} ->
      with true <- String.starts_with?(key, prefix),
           {n, ""} <- key |> String.replace_prefix(prefix, "") |> Integer.parse() do
        [{n, text}]
      else
        _ -> []
      end
    end)
    |> case do
      [] -> nil
      found -> found |> Enum.min_by(&elem(&1, 0)) |> elem(1)
    end
  end

  # `text` on one line, or `fallback` when that leaves nothing. The ends are trimmed of
  # every space a Gherkin parser trims (no-break spaces too), so the parsed text is this.
  defp one_line(text, fallback) do
    case String.split(text || "") do
      [] ->
        fallback

      words ->
        case Regex.replace(~r/^[\s\x{FEFF}]+|[\s\x{FEFF}]+$/u, Enum.join(words, " "), "") do
          "" -> fallback
          line -> line
        end
    end
  end

  defp uri(id), do: "journeys/#{id}.feature"
  defp started_id(id), do: "started:" <> id
  defp test_step_id(id, step), do: "step:#{id}/#{step.key}"
  defp check_step_id(id), do: "check:" <> id
  defp scenario_id(id), do: "scenario:" <> id
  defp gherkin_step_id(id, step), do: "gherkin-step:#{id}/#{step.key}"
  defp pickle_step_id(id, step), do: "pickle-step:#{id}/#{step.key}"
end
