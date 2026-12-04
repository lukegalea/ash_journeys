defmodule AshJourneys.JourneyGuide.Read do
  @moduledoc false
  # The manual read behind `AshJourneys.JourneyGuide`'s actions: the guides of the
  # configured journeys (`AshJourneys.Index.guide/5`), narrowed by the action's
  # arguments, then by the query's filter, sort, offset and limit, as
  # `Ash.DataLayer.Simple` applies them. A journey whose purposes do not include
  # `:docs`, or a pending one, is never a guide: the list reads leave it out, and
  # `:get` refuses it with its reason.

  use Ash.Resource.ManualRead

  alias AshJourneys.{Index, Lock, Pending, Purpose}

  @impl true
  def read(query, _data_layer_query, _opts, context) do
    root = root()
    args = query.arguments

    with {:ok, declared} <- Lock.declared(),
         :ok <- documented(args, declared),
         {:ok, lock} <- Lock.read(root) do
      guides =
        for {id, %{ir: ir} = journey} <- Enum.sort(declared),
            Purpose.docs?(ir),
            not Pending.pending?(ir),
            args.locale in ir["locales"],
            selected?(args, id, ir) do
          struct(query.resource, Index.guide(root, lock, journey, args.locale))
        end

      narrow(guides, query, context)
    else
      {:error, problems} -> {:error, Enum.join(problems, "; ")}
    end
  end

  defp documented(%{id: id}, declared) do
    case declared[id] do
      %{ir: ir} ->
        case Purpose.refusal(ir) || Pending.refusal(ir) do
          nil -> :ok
          reason -> {:error, ["journey #{id} is not a guide: #{reason}"]}
        end

      nil ->
        :ok
    end
  end

  defp documented(_args, _declared), do: :ok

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
