defmodule AshJourneys.FigureStore.Directory do
  @moduledoc """
  An `AshJourneys.FigureStore` that archives figures under a directory,
  content-addressed by their bytes:

      <evidence_root>/figures/<file_sha256>

  The root is `config :ash_journeys, evidence_root:`, by default
  `priv/journeys/evidence` — the root `AshJourneys.EvidenceSink.Directory`
  records runs under. A figure is written once: bytes already in the store are
  never rewritten, and `c:AshJourneys.FigureStore.put/2` answers their reference
  again. `c:AshJourneys.FigureStore.fetch/1` reads them back.
  """

  @behaviour AshJourneys.FigureStore

  alias AshJourneys.{FigureStore, Json}

  @meta ~w(journey locale run step figure)a
  @default_root Path.join("priv/journeys", "evidence")

  @impl true
  @spec put(binary(), FigureStore.meta()) :: {:ok, String.t()} | {:error, term()}
  def put(bytes, meta) do
    missing = for key <- @meta, not is_binary(meta[key]), do: key

    if missing == [] do
      ref = Json.sha256(bytes)
      path = Path.join([root(), "figures", ref])

      # Content-addressed: what is there is what would be written.
      if File.exists?(path) do
        {:ok, ref}
      else
        with :ok <- File.mkdir_p(Path.dirname(path)),
             :ok <- atomic(path, bytes) do
          {:ok, ref}
        else
          {:error, reason} -> {:error, {:write, relative(path), reason}}
        end
      end
    else
      {:error, {:bad_meta, missing}}
    end
  end

  @impl true
  @spec fetch(String.t()) :: {:ok, binary()} | {:error, :not_found | term()}
  def fetch(ref) do
    if Json.sha256?(ref) do
      path = Path.join([root(), "figures", ref])

      case File.read(path) do
        {:ok, bytes} -> {:ok, bytes}
        {:error, :enoent} -> {:error, :not_found}
        {:error, reason} -> {:error, {:read, relative(path), reason}}
      end
    else
      {:error, {:bad_ref, ref}}
    end
  end

  defp root, do: Application.get_env(:ash_journeys, :evidence_root, @default_root)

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
