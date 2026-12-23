defmodule AshJourneys.Test.Surfaces do
  @moduledoc false
  @behaviour AshJourneys.SurfaceRegistry

  @impl true
  # `:people_ui` moves the surface away from what a declaration was verified
  # against, as a rename after approval would.
  def surface(:people),
    do: %{ui: ScopedEnv.get_env(:ash_journeys, :people_ui, AshJourneys.Test.Member)}

  # `:teams_ui` does the same for the teams surface.
  def surface(:teams),
    do: %{ui: ScopedEnv.get_env(:ash_journeys, :teams_ui, AshJourneys.Test.Team)}

  def surface(:accounts), do: %{ui: AshJourneys.Test.Account}
  def surface(:assets), do: %{ui: AshJourneys.Test.Asset}
  def surface(:review), do: %{ui: AshJourneys.Test.ReviewUI}
  def surface(:home), do: %{ui: nil}
  def surface(:sign_in), do: %{ui: nil}
  def surface(_id), do: nil
end

defmodule AshJourneys.Test.Personas do
  @moduledoc false
  @behaviour AshJourneys.Persona

  @impl true
  def actor(_role, name, bindings), do: Map.fetch(bindings, name)
end

defmodule AshJourneys.Test.World do
  @moduledoc false
  @behaviour AshJourneys.World

  @impl true
  def seed(_world, _opts), do: {:ok, %{}}

  @impl true
  def pin_timestamps(_bindings, _clock, _pins), do: :ok
end

defmodule AshJourneys.Test.SupplyingWorld do
  @moduledoc false
  # A world that says which records it can seed: users and assets, but no
  # archived records yet.
  @behaviour AshJourneys.World

  @impl true
  def seed(_world, _opts), do: {:ok, %{}}

  @impl true
  def pin_timestamps(_bindings, _clock, _pins), do: :ok

  @impl true
  def supplies?({kind, _key}), do: kind in [:user, :asset]
end
