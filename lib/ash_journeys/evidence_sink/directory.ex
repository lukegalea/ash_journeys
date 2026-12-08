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

  A manifest that is not evidence is refused, writing nothing:
  `{:error, {:not_evidence, reasons}}`. A run already recorded is not written
  again: `{:error, {:already_recorded, dir}}`, which a caller counts as recorded
  (`AshJourneys.Publish` does). Stored bytes are never rewritten.
  """

  @behaviour AshJourneys.EvidenceSink

  alias AshJourneys.{Json, Manifest, Run, RunEvidence}

  @default_root Path.join("priv/journeys", "evidence")

  @doc """
  Records the run `manifest` describes under the evidence root. `opts[:evidence]`
  is the run's classification (`AshJourneys.RunEvidence.classify/1`); without it,
  the manifest is classified here. `opts[:outcome]` (`:approved` or `:kept`) is
  recorded in `evidence.json`.
  """
  @impl true
  @spec record(map(), AshJourneys.Ir.t(), keyword()) :: :ok | {:error, term()}
  def record(manifest, _ir, opts) do
    classification = Keyword.get_lazy(opts, :evidence, fn -> RunEvidence.classify(manifest) end)

    cond do
      not (Run.name?(manifest.journey) and Run.name?(manifest.locale)) ->
        {:error, {:bad_name, %{journey: manifest.journey, locale: manifest.locale}}}

      not classification.evidence? ->
        {:error, {:not_evidence, classification.reasons}}

      true ->
        bytes = Manifest.encode(manifest)
        dir = Path.join([root(), "runs", manifest.journey, manifest.locale, Json.sha256(bytes)])

        case recorded(dir, bytes) do
          :same -> {:error, {:already_recorded, dir}}
          :different -> {:error, {:mismatch, dir}}
          :absent -> write(dir, bytes, classification, Keyword.fetch!(opts, :outcome))
        end
    end
  end

  defp root, do: Application.get_env(:ash_journeys, :evidence_root, @default_root)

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

  defp write(dir, bytes, classification, outcome) do
    evidence =
      Json.encode!(%{
        format: Manifest.format(),
        key: classification.key,
        evidence?: classification.evidence?,
        reasons:
          Enum.map(classification.reasons, fn {code, text} -> %{code: code, text: text} end),
        steps: classification.steps,
        outcome: outcome
      })

    with :ok <- mkdir(dir),
         :ok <- atomic(Path.join(dir, Manifest.file_name()), bytes),
         :ok <- atomic(Path.join(dir, "evidence.json"), evidence) do
      :ok
    end
  end

  defp mkdir(dir) do
    case File.mkdir_p(dir) do
      :ok -> :ok
      {:error, reason} -> {:error, {:write, relative(dir), reason}}
    end
  end

  defp atomic(path, bytes) do
    tmp = "#{path}.#{System.unique_integer([:positive])}.tmp"

    with :ok <- File.write(tmp, bytes),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      {:error, reason} ->
        File.rm(tmp)
        {:error, {:write, relative(path), reason}}
    end
  end

  defp relative(path), do: Path.relative_to(path, root())
end
