defmodule AshJourneys.SurfaceLookup do
  @moduledoc """
  Surfaces and their A2UI manifests, as the journey verifiers and the start-of-run
  check read them from a host's `AshJourneys.SurfaceRegistry`.

  It is public so that a package verifying other declarations against the same
  surfaces (an acceptance criterion naming a table, a column or a row action)
  reads them exactly as journeys do. ash_a2ui is optional: without it, nothing on
  a surface can be named.
  """

  @compile {:no_warn_undefined, AshA2ui.Manifest}

  # The A2UI manifest version every lookup here reads (forms, sections, steps and
  # primary actions arrived in version 3).
  @manifest_version 3

  @doc "Whether the registry has a surface `id`."
  @spec known?(module(), atom()) :: boolean()
  def known?(registry, id), do: registry.surface(id) != nil

  @doc "The A2UI manifest of the registered surface `id`, built with `opts`."
  @spec manifest(module(), atom() | nil, keyword()) :: {:ok, map()} | {:error, String.t()}
  def manifest(_registry, nil, _opts),
    do: {:error, "its persona has no surface open; `open` one first"}

  def manifest(registry, id, opts) do
    case registry.surface(id) do
      nil ->
        {:error, "#{inspect(id)} is not a surface in #{inspect(registry)}"}

      %{ui: nil} ->
        {:error,
         "surface #{inspect(id)} is not an A2UI surface, so it has no tables or row actions"}

      %{ui: ui} ->
        if Code.ensure_loaded?(AshA2ui.Manifest),
          do: ui |> AshA2ui.Manifest.for_surface(opts) |> checked(id),
          else: {:error, "naming a table or row action needs ash_a2ui, which is not loaded"}
    end
  end

  @doc """
  The manifest of surface `id` when it is in the format this package reads (A2UI
  manifest version #{@manifest_version}), or an error naming the surface and the
  version it has. Every lookup below reads keys of that version, so a manifest of
  another version is refused here rather than failing on a missing key.
  """
  @spec checked(map(), atom()) :: {:ok, map()} | {:error, String.t()}
  def checked(%{version: @manifest_version} = manifest, _id), do: {:ok, manifest}

  def checked(manifest, id) do
    {:error,
     "surface #{inspect(id)} has an A2UI manifest of version #{inspect(Map.get(manifest, :version))}, " <>
       "but ash_journeys reads version #{@manifest_version}; " <>
       "use an ash_a2ui that emits version #{@manifest_version}"}
  end

  @doc """
  The manifest of surface `id` as the admin catalog draws it, which is every form,
  table, section and primary action the surface declares. Compile-time checks read
  it; whether the catalog a run renders draws a section or a primary action is the
  start-of-run check's (`AshJourneys.Preflight`).
  """
  @spec declared(module(), atom() | nil) :: {:ok, map()} | {:error, String.t()}
  def declared(registry, id), do: manifest(registry, id, catalog: :admin_v1)

  @doc "The manifest's form `id`, or an error naming the ones it has."
  @spec form(map(), String.t(), atom()) :: {:ok, map()} | {:error, String.t()}
  def form(manifest, id, surface), do: find(manifest.forms, id, surface, "form")

  @doc "The manifest's table `id`, or an error naming the ones it has."
  @spec table(map(), String.t(), atom()) :: {:ok, map()} | {:error, String.t()}
  def table(manifest, id, surface), do: find(manifest.tables, id, surface, "table")

  @doc "The manifest's section `id` (its anchor), or an error naming the ones it has."
  @spec section(map(), String.t(), atom()) :: {:ok, map()} | {:error, String.t()}
  def section(manifest, id, surface), do: find(manifest.sections, id, surface, "section")

  @doc "The form or section `id` (forms first), or an error naming both kinds it has."
  @spec container(map(), String.t(), atom()) :: {:ok, map()} | {:error, String.t()}
  def container(manifest, id, surface) do
    with {:error, _} <- form(manifest, id, surface),
         {:error, _} <- section(manifest, id, surface) do
      {:error,
       "surface #{inspect(surface)} has no form or section #{inspect(id)} " <>
         "(its forms are #{inspect(ids(manifest.forms))}, its sections #{inspect(ids(manifest.sections))})"}
    end
  end

  @doc "The field `name` of a form or a section, or an error naming the ones it has."
  @spec field(map(), atom()) :: {:ok, map()} | {:error, String.t()}
  def field(%{id: id, fields: fields}, name) do
    case Enum.find(fields, &(&1.name == name)) do
      nil ->
        {:error,
         "#{inspect(id)} has no field #{inspect(name)} (it has #{inspect(Enum.map(fields, & &1.name))})"}

      field ->
        {:ok, field}
    end
  end

  @doc "The step `id` of a stepped form, or an error naming the ones it has."
  @spec step(map(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def step(%{id: form, steps: steps}, id) do
    case Enum.find(steps, &(&1.id == id)) do
      nil ->
        {:error,
         "form #{inspect(form)} has no step #{inspect(id)} (it has #{inspect(ids(steps))})"}

      step ->
        {:ok, step}
    end
  end

  defp find(items, id, surface, kind) do
    case Enum.find(items, &(&1.id == id)) do
      nil ->
        {:error,
         "surface #{inspect(surface)} has no #{kind} #{inspect(id)} (it has #{inspect(ids(items))})"}

      item ->
        {:ok, item}
    end
  end

  defp ids(items), do: Enum.map(items, & &1.id)

  @doc """
  The manifest's anchor `id` when it is of `kind` (`AshA2ui.Manifest`'s `anchors`),
  or an error naming the anchor and both kinds when it is of another, or the
  anchors of `kind` the surface has when it has no anchor `id`.
  """
  @spec anchor(map(), String.t(), atom(), atom()) :: {:ok, map()} | {:error, String.t()}
  def anchor(manifest, id, kind, surface) do
    case Map.fetch(manifest, :anchors) do
      :error ->
        {:error,
         "the manifest of surface #{inspect(surface)} lists no anchors; " <>
           "ash_a2ui is older than its `anchors`"}

      {:ok, anchors} ->
        case Enum.find(anchors, &(&1.id == id)) do
          %{kind: ^kind} = anchor ->
            {:ok, anchor}

          %{kind: other} ->
            {:error,
             "anchor #{inspect(id)} of surface #{inspect(surface)} is a #{inspect(other)} " <>
               "anchor, not a #{inspect(kind)} one"}

          nil ->
            {:error,
             "surface #{inspect(surface)} has no #{inspect(kind)} anchor #{inspect(id)} " <>
               "(its #{inspect(kind)} anchors are #{inspect(for %{kind: ^kind, id: a} <- anchors, do: a)})"}
        end
    end
  end

  @doc "The manifest's row action `id`, or an error naming the ones it has."
  @spec row_action(map(), String.t(), atom()) :: {:ok, map()} | {:error, String.t()}
  def row_action(manifest, id, surface) do
    case Enum.find(manifest.row_actions, &(&1.id == id)) do
      nil ->
        {:error,
         "surface #{inspect(surface)} has no row action #{inspect(id)} " <>
           "(it has #{inspect(Enum.map(manifest.row_actions, & &1.id))})"}

      action ->
        {:ok, action}
    end
  end

  @doc """
  The act `name` of the manifest's `pinned_acts`, or an error naming the ones the
  surface pins (or saying it pins none: the basic catalog draws no pinned acts, and
  a surface pinned to an instant has none that run).
  """
  @spec pinned_act(map(), atom(), atom()) :: {:ok, map()} | {:error, String.t()}
  def pinned_act(manifest, name, surface) do
    case Map.get(manifest, :pinned_acts) do
      nil ->
        {:error, "surface #{inspect(surface)} pins no acts"}

      %{actions: actions} ->
        case Enum.find(actions, &(&1.name == name)) do
          nil ->
            {:error,
             "surface #{inspect(surface)} pins no act #{inspect(name)} " <>
               "(it pins #{inspect(Enum.map(actions, & &1.name))})"}

          act ->
            {:ok, act}
        end
    end
  end
end
