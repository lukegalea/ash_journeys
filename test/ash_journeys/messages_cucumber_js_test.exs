defmodule AshJourneys.MessagesCucumberJsTest do
  # The export as the reference Cucumber tools read it: @cucumber/gherkin parses each
  # source into the document the stream carries, @cucumber/query finds each pickle's
  # scenario, and @cucumber/junit-xml-formatter renders each case with the verdict the
  # stream gives it. Versions are pinned in test/cucumber_js/package-lock.json.
  use ExUnit.Case, async: true

  alias AshJourneys.{Messages, Run}
  alias AshJourneys.Test.Runs

  @moduletag :cucumber_js
  @journey "revoke_a_leavers_access"
  @check Path.expand("../cucumber_js/check.mjs", __DIR__)

  setup context, do: %{root: Runs.root(context), declared: Runs.declared()}

  defp write_run!(root, declared, edit \\ & &1, locales \\ ["en", "fr"]) do
    for locale <- locales, do: Runs.write!(root, declared, "ci-1", @journey, locale, edit: edit)
    Run.dir(root, "ci-1")
  end

  # A run filed under `locale`, which the journey does not declare.
  defp write_locale_run!(root, declared, locale) do
    dir = Runs.write!(root, declared, "ci-1", @journey, "fr", edit: &%{&1 | locale: locale})
    File.rename!(dir, Run.candidate_dir(root, "ci-1", @journey, locale))
    Run.dir(root, "ci-1")
  end

  defp export(dir, declared) do
    {:ok, candidates} = Messages.candidates(dir)
    Messages.build(candidates, declared)
  end

  defp read!(messages, root) do
    file = Path.join(root, "stream.ndjson")
    File.write!(file, Messages.encode(messages))
    {out, 0} = System.cmd("node", [@check, file], stderr_to_stdout: true)
    Jason.decode!(out)
  end

  # Every source parses into the stream's own document and compiles into its pickles,
  # and every pickle finds its scenario.
  defp assert_read!(report, cases) do
    assert length(report["sources"]) == cases

    for source <- report["sources"] do
      assert %{"parsed" => true, "document" => true, "pickles" => true} = source,
             inspect(source)
    end

    assert length(report["lineage"]) == cases

    for %{"pickle" => "pickle:" <> id, "scenario" => scenario} <- report["lineage"],
        do: assert(scenario == "scenario:" <> id)
  end

  defp verdicts(report), do: Enum.map(report["junit"]["cases"], & &1["verdict"])

  test "a clean run reads as two passing test cases", %{root: root, declared: declared} do
    report = root |> write_run!(declared) |> export(declared) |> read!(root)

    assert_read!(report, 2)
    assert %{"tests" => 2, "failures" => 0, "skipped" => 0} = report["junit"]
    assert verdicts(report) == ["pass", "pass"]
  end

  test "a narration over lines, or edged with no-break spaces, parses as it was written",
       %{root: root, declared: declared} do
    edit = fn m ->
      texts =
        m.texts
        |> Map.put("deactivate.narration.1", "\u202FChoose Deactivate\n  and confirm.\u00A0")
        |> Map.put("goal", "Their sign-in\u00A0: stops working.")
        |> Map.put("title", "\u00A0\uFEFF")

      %{m | texts: texts}
    end

    report = root |> write_run!(declared, edit) |> export(declared) |> read!(root)
    assert_read!(report, 2)
  end

  for locale <- ["fr_CA", "en_XA"] do
    test "a run in #{locale} parses, and reads as a failure", %{root: root, declared: declared} do
      report =
        root |> write_locale_run!(declared, unquote(locale)) |> export(declared) |> read!(root)

      assert_read!(report, 1)
      assert %{"tests" => 1, "failures" => 1} = report["junit"]
    end
  end

  # Each of these is not a measured pass on the first attempt; no reader may see a pass,
  # or a skip, in any case of it.
  for {name, edit} <- [
        {"a retried run", quote(do: &%{&1 | retries: 1})},
        {"a run that errored with the rest skipped",
         quote(
           do: fn m ->
             m
             |> Runs.step("leaver_is_signed_in", &%{&1 | status: :errored, error: "gone"})
             |> Runs.step("find_the_person", &%{&1 | status: :skipped})
             |> Runs.step("deactivate", &%{&1 | status: :skipped})
             |> Runs.step("their_session_is_dead", &%{&1 | status: :skipped})
             |> Map.put(:status, :errored)
           end
         )},
        {"one unmeasured step among passed ones",
         quote(do: &Runs.step(&1, "deactivate", fn s -> %{s | cursor: nil} end))},
        {"one unmeasured figure",
         quote(do: &Runs.figure(&1, "find_the_person", "people", fn f -> %{f | width: nil} end))},
        {"a declared step not recorded",
         quote(do: fn m -> %{m | steps: Enum.reject(m.steps, &(&1.name == "deactivate"))} end)}
      ] do
    test "#{name} reads as two failures", %{root: root, declared: declared} do
      report = root |> write_run!(declared, unquote(edit)) |> export(declared) |> read!(root)

      assert_read!(report, 2)
      assert %{"tests" => 2, "failures" => 2, "skipped" => 0} = report["junit"]
      assert verdicts(report) == ["failure", "failure"]
    end
  end

  test "a run of a journey nobody declares reads as failures", %{root: root, declared: declared} do
    report = root |> write_run!(declared) |> export(%{}) |> read!(root)

    assert_read!(report, 2)
    assert %{"tests" => 2, "failures" => 2} = report["junit"]
  end

  test "the check compares, rather than accepting anything", %{root: root, declared: declared} do
    messages = root |> write_run!(declared) |> export(declared)

    tampered =
      Enum.map(messages, fn
        %{"gherkinDocument" => %{"uri" => "journeys/" <> @journey <> "/en.feature"} = d} ->
          %{"gherkinDocument" => put_in(d, ["feature", "name"], "Another title")}

        %{"pickle" => %{"uri" => "journeys/" <> @journey <> "/fr.feature"} = p} ->
          %{"pickle" => %{p | "name" => "Another name", "astNodeIds" => ["nowhere"]}}

        message ->
          message
      end)

    report = read!(tampered, root)
    [en, fr] = report["sources"]

    assert %{"document" => false, "pickles" => true} = en
    assert %{"document" => true, "pickles" => false} = fr
    assert %{"scenario" => nil} = Enum.find(report["lineage"], &(&1["pickle"] =~ "/fr"))
    assert report["junit"]["error"] =~ "Lineage"
  end
end
