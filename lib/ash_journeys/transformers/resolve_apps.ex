defmodule AshJourneys.Transformers.ResolveApps do
  @moduledoc false
  # Sets each step's `app` from its `in:`: `nil` when it walks the module's default
  # app (or names none), else the app. The IR records `app` only when it is set, so
  # a journey on the default app keeps the IR and hash it had before apps existed.
  # An app the module does not declare is VerifyJourney's error.

  use Spark.Dsl.Transformer

  alias AshJourneys.Dsl.{Journey, Step}
  alias Spark.Dsl.Transformer

  @impl true
  def transform(dsl_state) do
    default = Transformer.get_persisted(dsl_state, :default_app)

    dsl_state
    |> Transformer.get_entities([:journeys])
    |> Enum.reduce({:ok, dsl_state}, fn
      %Journey{} = journey, {:ok, dsl} ->
        steps = Enum.map(journey.steps, &resolve(&1, default))

        {:ok,
         Transformer.replace_entity(dsl, [:journeys], %{journey | steps: steps}, fn
           %Journey{name: name} -> name == journey.name
           _other -> false
         end)}

      _other, acc ->
        acc
    end)
  end

  defp resolve(%Step{in: app} = step, default) when app == nil or app == default,
    do: %{step | app: nil}

  defp resolve(%Step{in: app} = step, _default), do: %{step | app: app}
end
