defmodule AshJourneys.JourneyGuide.Read do
  @moduledoc false
  # The manual read behind `AshJourneys.JourneyGuide`'s actions: the guides of the
  # configured journeys (`AshJourneys.Index.guide/5`), narrowed by the action's
  # arguments, then by the query's filter, sort, offset and limit, as
  # `Ash.DataLayer.Simple` applies them. A journey whose purposes do not include
  # `:docs`, or a pending one, is never a guide: the list reads leave it out, and
  # `:get` refuses it with its reason.
  #
  # Proving a guide reads its approved run and decodes every figure of it, so a read
  # proves a guide last, and only one it may return. The id, locale, kind and surfaces
  # are the declaration's (`Index.declared/2`) and cost nothing: each part of the filter
  # that names only those is applied to them first, which is where a policy's filter on
  # ids or surfaces leaves out what this reader may not see. What is left is proven in
  # the order the query asks for, until its limit is met. A part that names anything
  # else, such as the status, is applied to the proven guide, and a sort by anything
  # else needs every guide that is left. Nothing is kept between reads: a proof is
  # about the files as they are now.

  use Ash.Resource.ManualRead

  alias Ash.Query.{BooleanExpression, Not, Ref}
  alias AshJourneys.{Index, Lock, Pending, Purpose}

  @declared [:id, :locale, :kind, :surfaces]

  @impl true
  def read(query, _data_layer_query, _opts, context) do
    root = root()
    locale = query.arguments.locale
    {on_declared, on_proven} = split(query.filter)

    with {:ok, declared} <- Lock.declared(),
         selected =
           for(
             {id, %{ir: ir} = journey} <- Enum.sort(declared),
             selected?(query.arguments, id, ir),
             do: struct(query.resource, Index.declared(journey, locale))
           ),
         {:ok, readable} <- matching(selected, on_declared, query, context),
         :ok <- documented(readable, declared),
         {:ok, lock} <- Lock.read(root) do
      prove = &struct(query.resource, Index.guide(root, lock, declared[&1.id], locale))

      readable
      |> Enum.filter(&(locale in declared[&1.id].ir["locales"]))
      |> proven(prove, on_proven, query, context)
    else
      {:error, problems} when is_list(problems) -> {:error, Enum.join(problems, "; ")}
      {:error, error} -> {:error, error}
    end
  end

  # `:get` selects its journey whatever it is for, so that `documented/2` can say why
  # it is not a guide; a list read selects only guides.
  defp selected?(%{id: id}, journey_id, _ir), do: id == journey_id
  defp selected?(%{surface: surface}, _id, ir), do: guide?(ir) and surface in Index.surfaces(ir)
  defp selected?(_args, _id, ir), do: guide?(ir)

  defp guide?(ir), do: refusal(ir) == nil

  defp refusal(ir), do: Purpose.refusal(ir) || Pending.refusal(ir)

  defp documented(guides, declared) do
    case for %{id: id} <- guides, reason = refusal(declared[id].ir), do: {id, reason} do
      [] -> :ok
      refused -> {:error, for({id, why} <- refused, do: "journey #{id} is not a guide: #{why}")}
    end
  end

  # The query's filter as two: the parts every match needs that name only what a
  # journey declares, and the rest. Either is `nil` when there is none.
  defp split(nil), do: {nil, nil}

  defp split(%Ash.Filter{expression: expression} = filter) do
    {on_declared, on_proven} = expression |> conjuncts() |> Enum.split_with(&declared?/1)
    {conjunction(filter, on_declared), conjunction(filter, on_proven)}
  end

  defp conjuncts(%BooleanExpression{op: :and, left: left, right: right}),
    do: conjuncts(left) ++ conjuncts(right)

  # An expression that is `nil` matches nothing.
  defp conjuncts(nil), do: [false]
  defp conjuncts(expression), do: [expression]

  defp conjunction(_filter, []), do: nil

  defp conjunction(filter, parts),
    do: %{filter | expression: Enum.reduce(parts, &BooleanExpression.new(:and, &2, &1))}

  # Whether an expression reads nothing but the declared fields. It lists what does;
  # anything else (a relationship, a calculation, an `exists`) waits for the proof.
  defp declared?(%Ref{relationship_path: [], attribute: %Ash.Resource.Attribute{name: name}}),
    do: name in @declared

  defp declared?(%BooleanExpression{left: left, right: right}),
    do: declared?(left) and declared?(right)

  defp declared?(%Not{expression: expression}), do: declared?(expression)

  defp declared?(%{__operator__?: true, left: left, right: right}),
    do: declared?(left) and declared?(right)

  defp declared?(%{__function__?: true, arguments: arguments}), do: declared?(arguments)
  defp declared?(values) when is_list(values), do: Enum.all?(values, &declared?/1)
  defp declared?(%MapSet{} = values), do: Enum.all?(values, &declared?/1)
  defp declared?(value), do: is_atom(value) or is_binary(value) or is_number(value)

  defp proven(guides, prove, on_proven, query, context) do
    cond do
      not Enum.all?(query.sort, fn {field, _order} -> field in @declared end) ->
        with {:ok, guides} <- guides |> Enum.map(prove) |> matching(on_proven, query, context),
             do: {:ok, guides |> sort(query) |> page(query)}

      on_proven == nil ->
        {:ok, guides |> sort(query) |> page(query) |> Enum.map(prove)}

      true ->
        guides |> sort(query) |> until_met(prove, on_proven, query, context)
    end
  end

  # The guides that match once proven, in order, proving none after the last one the
  # query's offset and limit reach.
  defp until_met(guides, prove, on_proven, query, context) do
    wanted = query.limit && query.limit + (query.offset || 0)

    guides
    |> Enum.reduce_while({:ok, []}, fn guide, {:ok, found} ->
      with false <- length(found) == wanted,
           {:ok, matched} <- matching([prove.(guide)], on_proven, query, context) do
        {:cont, {:ok, matched ++ found}}
      else
        true -> {:halt, {:ok, found}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, found} -> {:ok, found |> Enum.reverse() |> page(query)}
      {:error, error} -> {:error, error}
    end
  end

  defp matching(guides, filter, query, context) do
    Ash.Filter.Runtime.filter_matches(query.domain, guides, filter,
      actor: context[:actor],
      tenant: query.tenant
    )
  end

  defp sort(guides, query),
    do:
      Ash.Actions.Sort.runtime_sort(guides, query.sort,
        domain: query.domain,
        tenant: query.tenant
      )

  defp page(guides, query) do
    guides = Enum.drop(guides, query.offset || 0)
    if query.limit, do: Enum.take(guides, query.limit), else: guides
  end

  defp root do
    case Application.get_env(:ash_journeys, :root) do
      nil -> File.cwd!()
      app when is_atom(app) -> Application.app_dir(app)
      path when is_binary(path) -> path
    end
  end
end
