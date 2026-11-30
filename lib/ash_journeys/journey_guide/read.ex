defmodule AshJourneys.JourneyGuide.Read do
  @moduledoc false
  # The manual read behind `AshJourneys.JourneyGuide`'s actions: the guides of the
  # configured journeys (`AshJourneys.Index.guide/5`), narrowed by the action's
  # arguments, then by the query's filter, sort, offset and limit, as
  # `Ash.DataLayer.Simple` applies them.

  use Ash.Resource.ManualRead

  alias AshJourneys.{Index, Lock}

  @impl true
  def read(query, _data_layer_query, _opts, context) do
    root = root()
    args = query.arguments

    with {:ok, declared} <- Lock.declared(),
         {:ok, lock} <- Lock.read(root) do
      guides =
        for {id, %{ir: ir} = journey} <- Enum.sort(declared),
            args.locale in ir["locales"],
            selected?(args, id, ir) do
          struct(query.resource, Index.guide(root, lock, journey, args.locale))
        end

      narrow(guides, query, context)
    else
      {:error, problems} -> {:error, Enum.join(problems, "; ")}
    end
  end

  defp selected?(%{id: id}, journey_id, _ir), do: id == journey_id
  defp selected?(%{surface: surface}, _id, ir), do: surface in Index.surfaces(ir)
  defp selected?(_args, _id, _ir), do: true

  defp narrow(guides, query, context) do
    case Ash.Filter.Runtime.filter_matches(query.domain, guides, query.filter,
           actor: context[:actor],
           tenant: query.tenant
         ) do
      {:ok, guides} ->
        guides =
          guides
          |> Ash.Actions.Sort.runtime_sort(query.sort, domain: query.domain, tenant: query.tenant)
          |> Enum.drop(query.offset || 0)

        {:ok, if(query.limit, do: Enum.take(guides, query.limit), else: guides)}

      {:error, error} ->
        {:error, error}
    end
  end

  defp root do
    case Application.get_env(:ash_journeys, :root) do
      nil -> File.cwd!()
      app when is_atom(app) -> Application.app_dir(app)
      path when is_binary(path) -> path
    end
  end
end
