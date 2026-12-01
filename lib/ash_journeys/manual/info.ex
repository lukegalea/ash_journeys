defmodule AshJourneys.Manual.Info do
  @moduledoc "Reads the manuals a module declares (`AshJourneys.Manual`)."

  use Spark.InfoGenerator, extension: AshJourneys.Manual.Dsl, sections: [:manuals]
end
