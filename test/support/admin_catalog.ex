defmodule AshJourneys.Test.AdminCatalog do
  @moduledoc """
  Validates a node against one component of ash_a2ui's admin catalog, as the
  catalog defines it in the ash_a2ui this project resolves (`priv/a2ui/admin_v1`).
  Refs to the A2UI 1.0 schemas (`common_types.json`) are served from the same
  package, never the network. The ECMAScript binary properties in one of the
  spec's regexes are rewritten to general categories, as ash_a2ui's own tests do.
  """

  @behaviour JSV.Resolver

  @base "https://a2ui.org/specification/v1_0/"

  defp dir, do: Application.app_dir(:ash_a2ui, ["priv", "a2ui"])

  @doc "The admin catalog, decoded."
  def catalog, do: dir() |> Path.join("admin_v1/catalog.json") |> File.read!() |> Jason.decode!()

  @doc "`:ok` when `node` is valid for the catalog's component `name`, else the errors."
  def validate(name, node) do
    catalog = catalog()

    root =
      catalog["components"][name]
      |> Map.put("$defs", catalog["$defs"])
      |> Map.put("$id", @base <> "catalog_component_#{name}.json")
      |> JSV.build!(resolver: [{__MODULE__, []}, JSV.Resolver.Embedded], formats: true)

    case JSV.validate(node, root, cast: false) do
      {:ok, _} -> :ok
      {:error, error} -> {:error, error |> JSV.normalize_error() |> inspect()}
    end
  end

  @impl JSV.Resolver
  # `catalog.json` is whichever catalog the node is validated against: the admin
  # catalog, its `$id` the requested address so its relative refs land here.
  def resolve(@base <> "catalog.json" = uri, _opts),
    do: {:normal, Map.put(catalog(), "$id", uri)}

  def resolve(@base <> _ = uri, _opts) do
    path = Path.join([dir(), "v1_0", "json", Path.basename(uri)])

    if File.exists?(path) do
      json =
        path
        |> File.read!()
        |> String.replace("\\\\p{XID_Start}", "\\\\p{L}\\\\p{Nl}")
        |> String.replace(
          "\\\\p{XID_Continue}",
          "\\\\p{L}\\\\p{Nl}\\\\p{Mn}\\\\p{Mc}\\\\p{Nd}\\\\p{Pc}"
        )

      {:normal, Jason.decode!(json)}
    else
      {:error, {:not_vendored, uri}}
    end
  end

  def resolve(_uri, _opts), do: {:error, :unsupported}
end
