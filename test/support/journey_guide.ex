defmodule AshJourneys.Test.JourneyGuide do
  @moduledoc "Fixture: the guide fragment on a resource with no data layer of its own."

  use Ash.Resource,
    domain: AshJourneys.Test.Domain,
    data_layer: Ash.DataLayer.Simple,
    fragments: [AshJourneys.JourneyGuide]
end
