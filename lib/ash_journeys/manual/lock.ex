defmodule AshJourneys.Manual.Lock do
  @moduledoc """
  The manuals' lock: what each manual's PDF was made from, per locale.

  `priv/journeys/manuals.lock.json` is written by `mix ash_journeys.manual` beside
  the PDFs it renders (`priv/journeys/manuals/<manual>/<locale>.pdf`), and committed
  with them. A manual is derived, never approved: everything it says is what the
  journeys' approved runs recorded, so the lock only records what it was made from,
  and `mix ash_journeys.manual --check` re-derives every entry and fails on any
  difference. Its shape:

      {
        "format": 1,
        "manuals": {
          "administrators": {
            "en": {
              "file": "manuals/administrators/en.pdf",
              "pdf_sha256": "…", "document_id": "…", "pages": 3,
              "manual_hash": "<AshJourneys.Manual.hash/1>",
              "layout": {"key": "ash_journeys_manual", "version": 2, "hash": "…"},
              "schema": {"key": "ash_journeys_manual", "version": 2, "hash": "…"},
              "theme": {"key": "…", "version": 1, "hash": "…"},
              "pins": {"typst": "…", "fonts": "…", "paper_lib": "…", …},
              "journeys": {
                "revoke_a_leavers_access": {
                  "hash": "<IR hash>", "manifest_sha256": "…",
                  "figures": {"find_the_person.people": "<SHA-256 of the published bytes>"}
                }
              }
            }
          }
        }
      }

  `journeys` holds, for each journey the manual holds, the declaration hash and
  the approved manifest's `manifest_sha256` that `priv/journeys/journeys.lock.json`
  named when the PDF was made, and the SHA-256 of each figure's published bytes
  (`AshJourneys.Export.published_figure/4`) as the PDF prints it, by
  `"<step>.<figure>"`. `stale/3` compares the first two with the journeys' lock, so
  `mix ash_journeys.approve` can say which manuals an approval made stale without
  rendering anything.

  This module reads and writes plain data. Rendering is the optional
  `AshJourneys.Manual.Paper`, which needs ash_paper.
  """

  alias AshJourneys.Json

  @format 1
  @file_name "manuals.lock.json"
  @priv "priv/journeys"

  @typedoc "The lock as data: string keys, as the file has them."
  @type t :: %{String.t() => term()}

  @doc "The format this module writes."
  @spec format() :: pos_integer()
  def format, do: @format

  @doc "The lock file's path under the project root `root`."
  @spec path(Path.t()) :: Path.t()
  def path(root), do: Path.join([root, @priv, @file_name])

  @doc "Where the manuals' PDFs live under the project root `root`."
  @spec dir(Path.t()) :: Path.t()
  def dir(root), do: Path.join([root, @priv, "manuals"])

  @doc "The PDF of manual `id` in `locale`, relative to `priv/journeys` (the lock's `file`)."
  @spec file(String.t(), String.t()) :: String.t()
  def file(id, locale), do: "manuals/#{id}/#{locale}.pdf"

  @doc "The PDF of manual `id` in `locale` under the project root `root`."
  @spec pdf_path(Path.t(), String.t(), String.t()) :: Path.t()
  def pdf_path(root, id, locale), do: Path.join([root, @priv, file(id, locale)])

  @doc "An empty lock."
  @spec new() :: t()
  def new, do: %{"format" => @format, "manuals" => %{}}

  @doc """
  The lock under the project root `root`: `{:ok, nil}` when there is none, or why
  it does not read.
  """
  @spec read(Path.t()) :: {:ok, t() | nil} | {:error, [String.t()]}
  def read(root) do
    case File.read(path(root)) do
      {:ok, bytes} ->
        with {:ok, map} <- Json.decode_object(bytes, @file_name) do
          case map do
            %{"format" => @format, "manuals" => manuals} = lock when is_map(manuals) ->
              {:ok, lock}

            _other ->
              {:error, ["#{@file_name}: expected format #{@format} with a \"manuals\" object"]}
          end
        end

      {:error, :enoent} ->
        {:ok, nil}

      {:error, reason} ->
        {:error, ["#{@file_name}: #{:file.format_error(reason)}"]}
    end
  end

  @doc "The lock's bytes, as `mix ash_journeys.manual` writes them."
  @spec encode(t()) :: String.t()
  def encode(lock), do: Json.encode!(lock)

  @doc """
  Which manual PDFs the journeys' lock (`AshJourneys.Lock`) has moved past, as
  `{manual id, locale, reasons}`: a manual and locale the manuals' lock has no
  entry for, one whose declaration changed since, and one holding a journey whose
  declaration hash or approved manifest is not the one its PDF was made from.
  `manuals` are `AshJourneys.Manual.declared/1`'s.
  """
  @spec stale(t() | nil, %{String.t() => AshJourneys.Manual.t()}, AshJourneys.Lock.t()) ::
          [{String.t(), String.t(), [String.t()]}]
  def stale(lock, manuals, %AshJourneys.Lock{journeys: approved}) do
    made = (lock || new())["manuals"]

    for {id, manual} <- Enum.sort(manuals),
        locale <- manual.locales,
        reasons = reasons(made[id][locale], manual, locale, approved),
        reasons != [],
        do: {id, locale, reasons}
  end

  defp reasons(nil, _manual, _locale, _approved), do: ["it has not been made"]

  defp reasons(entry, manual, locale, approved) do
    declaration =
      if entry["manual_hash"] == manual.hash, do: [], else: ["its declaration changed"]

    made = entry["journeys"] || %{}

    declaration ++
      Enum.flat_map(manual.journeys, &journey(&1, approved[&1][locale], made[&1]))
  end

  defp journey(id, nil, _made), do: ["#{id} is not approved"]

  defp journey(id, now, made) do
    if made != nil and made["hash"] == now.hash and made["manifest_sha256"] == now.manifest_sha256,
      do: [],
      else: ["#{id} was approved again"]
  end
end
