defmodule AshJourneys.Coverage do
  @moduledoc """
  Which of a host's surfaces no journey names.

  A surface is **named** when a declared journey opens it, lands on it or acts on it
  (`AshJourneys.Index.surfaces/1`). A pending journey (`AshJourneys.Pending`) is declared but
  cannot run, so it names nothing. A journey of any purpose counts, a regression journey as
  much as a documentation one: this asks whether the surface is walked, not whether a reader
  is shown it.

  The host knows its own surfaces (`AshJourneys.SurfaceRegistry` has no list), so it passes
  their ids. A surface it chooses not to cover goes in `:exempt`, each with the reason; that
  is the only way a surface with no journey passes. An exemption that is no longer needed
  (the surface is named) and one for an id the host does not list are reported too, so the
  list cannot rot.

      {:ok, declared} = AshJourneys.Lock.declared()
      report = AshJourneys.Coverage.report(declared, MyApp.Surfaces.ids(), exempt: %{old_page: "retired next release"})
      [] = report.unnamed
  """

  alias AshJourneys.{Index, Lock, Pending}

  @typedoc "What `report/3` finds."
  @type report :: %{
          named: %{String.t() => [String.t()]},
          unnamed: [String.t()],
          exempt: %{String.t() => String.t()},
          stale: [String.t()],
          unknown: [String.t()]
        }

  @doc """
  Judge `surfaces` (ids, as atoms or strings) against the `declared` journeys
  (`AshJourneys.Lock.declared/0`).

  Returns a map of:

    * `:named`, each surface a journey names, to the ids of the non-pending journeys that do;
    * `:unnamed`, the surfaces named by none and not exempt, sorted;
    * `:exempt`, the exempt surfaces named by none, to their reasons;
    * `:stale`, the exempt surfaces a journey names now (drop their exemption);
    * `:unknown`, the exemptions for an id that is not in `surfaces`.

  Options: `:exempt`, a map (or keyword list) of surface id to reason. A blank reason raises
  `ArgumentError`.
  """
  @spec report(Lock.declared(), [atom() | String.t()], keyword()) :: report()
  def report(declared, surfaces, opts \\ []) when is_map(declared) do
    ids = surfaces |> Enum.map(&to_string/1) |> Enum.uniq() |> Enum.sort()
    exempt = exemptions(Keyword.get(opts, :exempt, %{}))
    named = named(declared)

    %{
      named: Map.take(named, ids),
      unnamed: for(id <- ids, not is_map_key(named, id), not is_map_key(exempt, id), do: id),
      exempt:
        for(
          {id, reason} <- exempt,
          id in ids,
          not is_map_key(named, id),
          into: %{},
          do: {id, reason}
        ),
      stale: for(id <- ids, is_map_key(named, id), is_map_key(exempt, id), do: id),
      unknown: for(id <- Enum.sort(Map.keys(exempt)), id not in ids, do: id)
    }
  end

  @doc "Whether the report has nothing to fix: no surface unnamed, no stale or unknown exemption."
  @spec ok?(report()) :: boolean()
  def ok?(%{unnamed: [], stale: [], unknown: []}), do: true
  def ok?(%{}), do: false

  defp named(declared) do
    for {id, %{ir: ir}} <- declared,
        not Pending.pending?(ir),
        surface <- Index.surfaces(ir),
        reduce: %{} do
      acc -> Map.update(acc, surface, [id], &Enum.sort([id | &1]))
    end
  end

  defp exemptions(exempt) do
    Map.new(exempt, fn {id, reason} ->
      if not is_binary(reason) or String.trim(reason) == "" do
        raise ArgumentError, "the exemption of surface #{inspect(id)} needs a reason"
      end

      {to_string(id), reason}
    end)
  end
end
