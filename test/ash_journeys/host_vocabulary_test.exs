defmodule AshJourneys.HostVocabularyTest do
  @moduledoc """
  `AshJourneys.World.fixtures/0` and `AshJourneys.Persona.roles/0` are optional
  callbacks: a host that implements neither still verifies, and journeys read
  neither, so no journey's IR (or hash) depends on them.
  """

  use ExUnit.Case, async: true

  defmodule DeclaringWorld do
    @moduledoc false
    @behaviour AshJourneys.World

    @impl true
    def seed(_world, _opts), do: {:ok, %{}}

    @impl true
    def pin_timestamps(_bindings, _clock, _pins), do: :ok

    @impl true
    def fixtures, do: [{:user, :admin}, {:user, "leaver@example.com"}]
  end

  defmodule DeclaringPersonas do
    @moduledoc false
    @behaviour AshJourneys.Persona

    @impl true
    def actor(_role, name, bindings), do: Map.fetch(bindings, name)

    @impl true
    def roles, do: [:tenant_admin, :member]
  end

  test "both callbacks are optional" do
    assert {:fixtures, 0} in AshJourneys.World.behaviour_info(:optional_callbacks)
    assert {:roles, 0} in AshJourneys.Persona.behaviour_info(:optional_callbacks)
  end

  test "a host that implements them compiles against the behaviours" do
    assert DeclaringWorld.fixtures() == [{:user, :admin}, {:user, "leaver@example.com"}]
    assert DeclaringPersonas.roles() == [:tenant_admin, :member]
  end

  test "a host that implements neither still verifies" do
    refute function_exported?(AshJourneys.Test.World, :fixtures, 0)
    refute function_exported?(AshJourneys.Test.Personas, :roles, 0)
    assert AshJourneys.Info.journeys(AshJourneys.Test.Offboarding) != []
  end
end
