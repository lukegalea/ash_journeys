defmodule AshJourneys.Publish.StoredFile do
  @moduledoc false
  # What the directory-backed evidence sink and figure store share: one root to
  # write under, and how they write it. Bytes land through a temp file and a
  # rename, so a reader never sees a partial file; a failure removes the temp
  # file and names the path relative to the root.

  @default_root Path.join("priv/journeys", "evidence")

  @spec root() :: Path.t()
  def root, do: Application.get_env(:ash_journeys, :evidence_root, @default_root)

  @spec atomic(Path.t(), binary()) :: :ok | {:error, {:write, String.t(), term()}}
  def atomic(path, bytes) do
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

  @spec relative(Path.t()) :: String.t()
  def relative(path), do: Path.relative_to(path, root())
end
