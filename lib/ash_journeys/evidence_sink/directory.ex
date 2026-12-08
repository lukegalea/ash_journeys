defmodule AshJourneys.EvidenceSink.Directory do
  @moduledoc """
  An `AshJourneys.EvidenceSink` that records each run under a directory,
  content-addressed by its manifest's exact bytes:

      <evidence_root>/runs/<journey>/<locale>/<manifest_sha256>/manifest.json
      <evidence_root>/runs/<journey>/<locale>/<manifest_sha256>/evidence.json

  The root is `config :ash_journeys, evidence_root:`, by default
  `priv/journeys/evidence`. `manifest.json` holds the manifest's exact bytes as
  `AshJourneys.Manifest.encode/1` writes them — for a run `AshJourneys.Publish`
  records, the bytes the lock hashed. `evidence.json` records what
  `AshJourneys.RunEvidence.classify/1` said of the run, with the run's outcome
  (`:approved` or `:kept`) and the manifest format version.

  The sink records the verdict whatever it is: a run that is not evidence is
  recorded with `evidence?: false` and its reasons in `evidence.json`, kept for
  diagnosis and never read as evidence (`AshJourneys.RunEvidence.evidence_steps/1`
  reads none of it). A run already recorded is not written again:
  `{:error, {:already_recorded, dir}}`, which a caller counts as recorded
  (`AshJourneys.Publish` does). Stored bytes are never rewritten; a record a
  crash left incomplete — the manifest without its `evidence.json` — is
  completed by recording again.
  """

  @behaviour AshJourneys.EvidenceSink

  alias AshJourneys.{Json, Manifest, Run, RunEvidence}
  alias AshJourneys.Publish.StoredFile

  @doc """
  Records the run `manifest` describes under the evidence root. `opts[:evidence]`
  is the run's classification (`AshJourneys.RunEvidence.classify/1`); without it,
  the manifest is classified here. The verdict is recorded whatever it is: a run
  that is not evidence is recorded with `evidence?: false` and its reasons.
  `opts[:outcome]` (`:approved` or `:kept`) is recorded in `evidence.json`.
  """
  @impl true
  @spec record(map(), AshJourneys.Ir.t(), keyword()) :: :ok | {:error, term()}
  def record(manifest, _ir, opts) do
    classification = Keyword.get_lazy(opts, :evidence, fn -> RunEvidence.classify(manifest) end)

    if Run.name?(manifest.journey) and Run.name?(manifest.locale) do
      bytes = Manifest.encode(manifest)

      dir =
        Path.join([
          StoredFile.root(),
          "runs",
          manifest.journey,
          manifest.locale,
          Json.sha256(bytes)
        ])

      case recorded(dir, bytes) do
        :same -> complete(dir, classification, Keyword.fetch!(opts, :outcome))
        :different -> {:error, {:mismatch, dir}}
        :absent -> write(dir, bytes, classification, Keyword.fetch!(opts, :outcome))
      end
    else
      {:error, {:bad_name, %{journey: manifest.journey, locale: manifest.locale}}}
    end
  end

  # What the directory holds for the manifest's bytes, if anything. The
  # directory's name is the manifest's hash, so anything else there was not
  # written by this sink.
  defp recorded(dir, bytes) do
    case File.read(Path.join(dir, Manifest.file_name())) do
      {:ok, there} when there == bytes -> :same
      {:ok, _different} -> :different
      {:error, :enoent} -> :absent
      {:error, reason} -> {:error, reason}
    end
  end

  # The manifest is recorded but its `evidence.json` is not — a crash or a full
  # disk between the two writes. The classification follows from the manifest,
  # so recording again completes the record; the manifest's bytes are never
  # rewritten, and an `evidence.json` already there is not either.
  defp complete(dir, classification, outcome) do
    path = Path.join(dir, "evidence.json")

    if File.exists?(path) do
      {:error, {:already_recorded, dir}}
    else
      StoredFile.atomic(path, evidence_json(classification, outcome))
    end
  end

  defp write(dir, bytes, classification, outcome) do
    with :ok <- mkdir(dir),
         :ok <- StoredFile.atomic(Path.join(dir, Manifest.file_name()), bytes),
         :ok <-
           StoredFile.atomic(
             Path.join(dir, "evidence.json"),
             evidence_json(classification, outcome)
           ) do
      :ok
    end
  end

  defp evidence_json(classification, outcome) do
    Json.encode!(%{
      format: Manifest.format(),
      key: classification.key,
      evidence?: classification.evidence?,
      reasons: Enum.map(classification.reasons, fn {code, text} -> %{code: code, text: text} end),
      steps: classification.steps,
      outcome: outcome
    })
  end

  defp mkdir(dir) do
    case File.mkdir_p(dir) do
      :ok -> :ok
      {:error, reason} -> {:error, {:write, StoredFile.relative(dir), reason}}
    end
  end
end
