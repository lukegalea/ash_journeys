defmodule AshJourneys.App do
  @moduledoc """
  One app a journey module walks (`use AshJourneys.Journeys, apps: …`): its name,
  the registry of its surfaces (`AshJourneys.SurfaceRegistry`) and its anchor
  provider (`AshJourneys.AnchorProvider`) with the state the provider built when
  the journey module compiled.

  `AshJourneys.Info.apps/1` and `AshJourneys.Info.app/2` read them.
  """

  @enforce_keys [:name, :surfaces, :provider, :state]
  defstruct [:name, :surfaces, :provider, :state]

  @type t :: %__MODULE__{
          name: atom(),
          surfaces: module(),
          provider: module(),
          state: term()
        }

  @default_provider AshJourneys.Anchors.A2ui

  @doc "The anchor provider an app has when it names none."
  @spec default_provider() :: module()
  def default_provider, do: @default_provider

  @doc false
  # Builds app `name` of journey module `module` from its options, running its
  # provider's `init/2`. Raises `ArgumentError` naming the app on any problem: it
  # runs while the journey module compiles.
  @spec build!(atom(), keyword(), module()) :: t()
  def build!(name, opts, module) do
    unknown = Keyword.keys(opts) -- [:surfaces, :anchors]

    if unknown != [] do
      raise ArgumentError,
            "use AshJourneys.Journeys: app #{inspect(name)} takes `surfaces:` and `anchors:`, " <>
              "got #{inspect(unknown)}"
    end

    surfaces =
      case Keyword.fetch(opts, :surfaces) do
        {:ok, surfaces} when is_atom(surfaces) and surfaces != nil ->
          surfaces

        _missing ->
          raise ArgumentError,
                "use AshJourneys.Journeys: app #{inspect(name)} needs `surfaces:`, " <>
                  "its AshJourneys.SurfaceRegistry"
      end

    {provider, provider_opts} =
      case Keyword.get(opts, :anchors, @default_provider) do
        {provider, provider_opts} when is_atom(provider) and is_list(provider_opts) ->
          {provider, provider_opts}

        provider when is_atom(provider) ->
          {provider, []}

        other ->
          raise ArgumentError,
                "use AshJourneys.Journeys: app #{inspect(name)}: `anchors:` is a provider " <>
                  "module or `{provider, opts}`, got #{inspect(other)}"
      end

    case Code.ensure_compiled(provider) do
      {:module, _} ->
        :ok

      {:error, reason} ->
        raise ArgumentError,
              "use AshJourneys.Journeys: app #{inspect(name)}: anchor provider " <>
                "#{inspect(provider)} is not available (#{reason})"
    end

    unless Spark.implements_behaviour?(provider, AshJourneys.AnchorProvider) do
      raise ArgumentError,
            "use AshJourneys.Journeys: app #{inspect(name)}: #{inspect(provider)} does not " <>
              "implement AshJourneys.AnchorProvider"
    end

    case provider.init(provider_opts, %{app: name, module: module}) do
      {:ok, state} ->
        %__MODULE__{name: name, surfaces: surfaces, provider: provider, state: state}

      {:error, message} ->
        raise ArgumentError,
              "use AshJourneys.Journeys: app #{inspect(name)}: #{inspect(provider)}: #{message}"
    end
  end

  @doc false
  @spec external_resources(t()) :: [Path.t()]
  def external_resources(%__MODULE__{provider: provider, state: state}) do
    if function_exported?(provider, :external_resources, 1),
      do: provider.external_resources(state),
      else: []
  end

  @doc "The step kinds the app's provider supports (`c:AshJourneys.AnchorProvider.step_kinds/1`)."
  @spec step_kinds(t()) :: [AshJourneys.AnchorProvider.step_kind()]
  def step_kinds(%__MODULE__{provider: provider, state: state}), do: provider.step_kinds(state)

  @doc "Whether the app is drawn with A2UI (its provider is `AshJourneys.Anchors.A2ui`)."
  @spec a2ui?(t()) :: boolean()
  def a2ui?(%__MODULE__{provider: provider}), do: provider == @default_provider
end
