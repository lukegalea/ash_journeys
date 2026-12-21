defmodule AshJourneys.EvidenceSinkDirectoryTest do
  # async: false: a test here changes the working directory, which is node-global.
  use ExUnit.Case, async: false

  alias AshJourneys.EvidenceSink.Directory
  alias AshJourneys.{Json, Manifest, RunEvidence}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"

  setup context do
    root = Runs.root(context)
    Application.put_env(:ash_journeys, :evidence_root, Path.join(root, "evidence"))
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:ash_journeys, :evidence_root) end)

    %{root: root, declared: Runs.declared()}
  end

  # A manifest of a run that captured, from a known clean tree: evidence.
  defp manifest(declared, run_id, edit \\ & &1) do
    declared
    |> Runs.manifest(run_id, @journey, "en", Runs.rasters(declared, @journey))
    |> then(fn manifest ->
      %{
        manifest
        | capture: ~w(a11y url),
          tree: %{commit: Runs.commit(), id: Runs.tree(), clean: true}
      }
    end)
    |> edit.()
  end

  defp record(declared, manifest, outcome \\ :approved) do
    Directory.record(manifest, declared[@journey].ir,
      outcome: outcome,
      evidence: RunEvidence.classify(manifest)
    )
  end

  defp run_dir(root, manifest) do
    Path.join([root, "evidence", "runs", @journey, "en", Json.sha256(Manifest.encode(manifest))])
  end

  # What evidence.json must hold, built here from the public API: the exact
  # bytes the sink writes, since `Json.encode!/1` is deterministic.
  defp evidence_json(manifest, outcome) do
    classification = RunEvidence.classify(manifest)

    Json.encode!(%{
      format: Manifest.format(),
      key: classification.key,
      evidence?: classification.evidence?,
      reasons: Enum.map(classification.reasons, fn {code, text} -> %{code: code, text: text} end),
      steps: classification.steps,
      outcome: outcome
    })
  end

  test "records the manifest's exact bytes under its digest, with the classification beside it",
       %{
         root: root,
         declared: declared
       } do
    manifest = manifest(declared, "ci-1")

    assert :ok = record(declared, manifest)

    dir = run_dir(root, manifest)
    assert File.read!(Path.join(dir, Manifest.file_name())) == Manifest.encode(manifest)
    assert File.read!(Path.join(dir, "evidence.json")) == evidence_json(manifest, :approved)
  end

  test "records a kept run with its outcome", %{root: root, declared: declared} do
    manifest = manifest(declared, "ci-2")

    assert :ok = record(declared, manifest, :kept)

    assert File.read!(Path.join(run_dir(root, manifest), "evidence.json")) ==
             evidence_json(manifest, :kept)
  end

  test "is idempotent: a run already recorded is not written again", %{
    root: root,
    declared: declared
  } do
    manifest = manifest(declared, "ci-1")
    assert :ok = record(declared, manifest)

    dir = run_dir(root, manifest)
    path = Path.join(dir, Manifest.file_name())
    stat = File.stat!(path, time: :posix)

    assert {:error, {:already_recorded, ^dir}} = record(declared, manifest, :kept)
    assert File.stat!(path, time: :posix) == stat
    assert File.read!(path) == Manifest.encode(manifest)
  end

  test "never rewrites bytes someone else left at the address", %{
    root: root,
    declared: declared
  } do
    manifest = manifest(declared, "ci-1")
    assert :ok = record(declared, manifest)

    dir = run_dir(root, manifest)
    File.write!(Path.join(dir, Manifest.file_name()), "tampered")

    assert {:error, {:mismatch, ^dir}} = record(declared, manifest)
    assert File.read!(Path.join(dir, Manifest.file_name())) == "tampered"
  end

  test "records a manifest that is not evidence, with its verdict and reasons", %{
    root: root,
    declared: declared
  } do
    retried = manifest(declared, "ci-1", &%{&1 | retries: 1})

    assert :ok = record(declared, retried)

    dir = run_dir(root, retried)
    assert File.read!(Path.join(dir, Manifest.file_name())) == Manifest.encode(retried)
    assert File.read!(Path.join(dir, "evidence.json")) == evidence_json(retried, :approved)

    assert %{"evidence?" => false, "reasons" => reasons} =
             dir |> Path.join("evidence.json") |> File.read!() |> Jason.decode!()

    assert Enum.any?(reasons, &(&1["code"] == "retried"))
  end

  test "refuses a manifest whose journey or locale cannot form a safe path", %{
    root: root,
    declared: declared
  } do
    assert {:error, {:bad_name, %{journey: "../escape", locale: "en"}}} =
             record(declared, manifest(declared, "ci-1", &%{&1 | journey: "../escape"}))

    assert {:error, {:bad_name, %{journey: @journey, locale: "en/../fr"}}} =
             record(declared, manifest(declared, "ci-1", &%{&1 | locale: "en/../fr"}))

    refute File.exists?(Path.join(root, "evidence"))
  end

  test "completes a record whose evidence.json was lost, without rewriting the manifest", %{
    root: root,
    declared: declared
  } do
    manifest = manifest(declared, "ci-1")
    assert :ok = record(declared, manifest)

    dir = run_dir(root, manifest)
    path = Path.join(dir, Manifest.file_name())
    stat = File.stat!(path, time: :posix)
    File.rm!(Path.join(dir, "evidence.json"))

    assert :ok = record(declared, manifest, :kept)
    assert File.read!(path) == Manifest.encode(manifest)
    assert File.stat!(path, time: :posix) == stat
    assert File.read!(Path.join(dir, "evidence.json")) == evidence_json(manifest, :kept)

    # Both files are there now: recording again writes nothing.
    assert {:error, {:already_recorded, ^dir}} = record(declared, manifest, :kept)
  end

  test "writes under priv/journeys/evidence when no root is configured", %{
    root: root,
    declared: declared
  } do
    Application.delete_env(:ash_journeys, :evidence_root)
    cwd = File.cwd!()
    File.cd!(root)
    ExUnit.Callbacks.on_exit(fn -> File.cd!(cwd) end)

    manifest = manifest(declared, "ci-1")
    assert :ok = record(declared, manifest)

    dir = Path.join([root, "priv/journeys/evidence", "runs", @journey, "en"])

    assert File.read!(Path.join([dir, Json.sha256(Manifest.encode(manifest)), "manifest.json"])) ==
             Manifest.encode(manifest)
  end
end
