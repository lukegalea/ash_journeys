defmodule Mix.Tasks.AshJourneysExportMessagesTest do
  # The task reads the configured journeys from the application environment.
  use ExUnit.Case, async: false

  alias AshJourneys.{Manifest, Run}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"
  @schema_file Path.expand("../../fixtures/cucumber_messages/messages.schema.json", __DIR__)

  setup_all do
    {:ok, validator} = @schema_file |> File.read!() |> Jason.decode!() |> JSV.build()
    %{validator: validator}
  end

  setup context do
    previous = Application.get_env(:ash_journeys, :journeys)
    Application.put_env(:ash_journeys, :journeys, [AshJourneys.Test.Offboarding])
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)

      if previous,
        do: Application.put_env(:ash_journeys, :journeys, previous),
        else: Application.delete_env(:ash_journeys, :journeys)
    end)

    %{root: Runs.root(context), declared: Runs.declared(), validator: context.validator}
  end

  defp write_run!(root, declared, edit \\ & &1) do
    for locale <- ["en", "fr"],
        do: Runs.write!(root, declared, "ci-1", @journey, locale, edit: edit)

    Run.dir(root, "ci-1")
  end

  defp export!(dir, root) do
    out = Path.join(root, "run.ndjson")
    Mix.Task.rerun("ash_journeys.export.messages", [dir, "--out", out])
    out |> File.read!() |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
  end

  defp step_statuses(messages) do
    Enum.uniq(
      for %{"testStepFinished" => %{"testStepId" => "step:" <> _} = f} <- messages,
          do: f["testStepResult"]["status"]
    )
  end

  # Each case's evidence check status: what a reader concludes of the case.
  defp checks(messages) do
    for %{"testStepFinished" => %{"testStepId" => "check:" <> _} = f} <- messages,
        do: f["testStepResult"]["status"]
  end

  defp success(messages) do
    assert [success] = for(%{"testRunFinished" => f} <- messages, do: f["success"])
    success
  end

  test "writes the stream to a file", %{root: root, declared: declared, validator: validator} do
    messages = export!(write_run!(root, declared), root)

    assert length(messages) > 10
    for message <- messages, do: assert({:ok, _} = JSV.validate(message, validator))
    assert step_statuses(messages) == ["PASSED"]
    assert checks(messages) == ["PASSED", "PASSED"]
    assert success(messages) == true
  end

  test "a retried run exports no passed step", %{root: root, declared: declared} do
    messages = export!(write_run!(root, declared, &%{&1 | retries: 1}), root)

    assert step_statuses(messages) == ["UNKNOWN"]
    assert for(%{"testCaseStarted" => s} <- messages, do: s["attempt"]) == [1, 1]
    assert checks(messages) == ["FAILED", "FAILED"]
    assert success(messages) == false
  end

  test "a run with a traced step unmeasured exports it UNKNOWN", %{root: root, declared: declared} do
    edit = &Runs.step(&1, "deactivate", fn s -> %{s | correlation_id: nil, span_ids: []} end)
    messages = export!(write_run!(root, declared, edit), root)

    assert "UNKNOWN" in step_statuses(messages)
    assert checks(messages) == ["FAILED", "FAILED"]
    assert success(messages) == false
  end

  test "with no journeys configured, nothing can be checked, so nothing passes",
       %{root: root, declared: declared} do
    Application.delete_env(:ash_journeys, :journeys)
    messages = export!(write_run!(root, declared), root)

    assert step_statuses(messages) == ["UNKNOWN"]
    assert checks(messages) == ["FAILED", "FAILED"]
    assert success(messages) == false
  end

  test "prints the stream without --out", %{root: root, declared: declared} do
    Mix.Task.rerun("ash_journeys.export.messages", [write_run!(root, declared), "--embed"])
    assert_received {:mix_shell, :info, [ndjson]}
    assert ndjson =~ ~s("contentEncoding":"BASE64")
  end

  test "writes nothing and raises for a run it cannot read", %{root: root, declared: declared} do
    dir = write_run!(root, declared)
    File.rm!(Path.join([dir, @journey, "fr", Manifest.file_name()]))
    out = Path.join(root, "never.ndjson")

    assert_raise Mix.Error, ~r/nothing was exported\n  .*no manifest/, fn ->
      Mix.Task.rerun("ash_journeys.export.messages", [dir, "--out", out])
    end

    refute File.exists?(out)
  end

  test "wants one run directory" do
    assert_raise Mix.Error, ~r/usage/, fn ->
      Mix.Task.rerun("ash_journeys.export.messages", [])
    end
  end
end
