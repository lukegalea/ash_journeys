defmodule AshJourneys.Dsl.Journey do
  @moduledoc "A declared journey: one persona reaching one goal, in ordered steps."

  defstruct [
    :name,
    :version,
    :kind,
    :title,
    :goal,
    :outcome,
    :world,
    :pending,
    purpose: [:docs],
    locales: [],
    metadata: [],
    personas: [],
    steps: [],
    __spark_metadata__: nil
  ]

  @type t :: %__MODULE__{
          name: atom(),
          version: pos_integer(),
          purpose: [AshJourneys.Purpose.t()],
          kind: :tutorial | :how_to | nil,
          title: String.t(),
          goal: String.t(),
          outcome: String.t(),
          world: AshJourneys.Dsl.World.t() | nil,
          locales: [atom()],
          metadata: keyword(),
          pending: String.t() | nil,
          personas: [AshJourneys.Dsl.Persona.t()],
          steps: [AshJourneys.Dsl.Step.t()]
        }
end
