defmodule AshJourneys.Manual.Dsl.Manual do
  @moduledoc "A declared manual: a title, the journeys it holds in order, its locales and persona labels."

  defstruct [:name, :title, journeys: [], locales: [], personas: [], __spark_metadata__: nil]

  @type t :: %__MODULE__{
          name: atom(),
          title: String.t(),
          journeys: [atom()],
          locales: [atom()],
          personas: [AshJourneys.Manual.Dsl.Persona.t()]
        }
end
