defmodule AshJourneys.Verifiers.VerifyHosts do
  @moduledoc """
  Checks that the `personas:` and `world:` options of `use AshJourneys.Journeys`,
  and each app's `surfaces:`, name modules implementing their behaviours, and so
  do `processes:` and `probe:` when they are given.
  """

  use Spark.Dsl.Verifier

  alias AshJourneys.Verifiers.Errors

  @hosts [
    personas: AshJourneys.Persona,
    world: AshJourneys.World,
    processes: AshJourneys.ProcessRegistry,
    probe: AshJourneys.Probe
  ]

  @optional [:processes, :probe]

  @impl true
  def verify(dsl_state) do
    apps = Spark.Dsl.Verifier.get_persisted(dsl_state, :apps, %{})
    single? = Map.keys(apps) == [AshJourneys.Journeys.single_app()]

    # A module with one app names its registry `surfaces:`, as before apps existed.
    surfaces =
      for {name, app} <- Enum.sort_by(apps, &elem(&1, 0)) do
        option = if single?, do: "surfaces", else: "app #{inspect(name)}: surfaces"
        {option, app.surfaces, AshJourneys.SurfaceRegistry}
      end

    hosts =
      for {option, behaviour} <- @hosts,
          do: {option, Spark.Dsl.Verifier.get_persisted(dsl_state, option), behaviour}

    (surfaces ++ hosts)
    |> Enum.flat_map(fn {option, module, behaviour} ->
      cond do
        is_nil(module) and option in @optional ->
          []

        Code.ensure_loaded?(module) and Spark.implements_behaviour?(module, behaviour) ->
          []

        true ->
          [
            Errors.error(
              dsl_state,
              nil,
              [],
              "#{option}: #{inspect(module)} must be a module implementing #{inspect(behaviour)}"
            )
          ]
      end
    end)
    |> Errors.result()
  end
end
