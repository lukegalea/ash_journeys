defmodule AshJourneys.Test.PaperTheme do
  @moduledoc "Fixture: the themes test manuals render with (`config :ash_journeys, manual_theme:`)."

  @base %{
    version: 1,
    body_size: 11,
    margin_x: 72,
    margin_y: 72,
    paper: "a4",
    accent: "#1f3a5f"
  }

  @fonts %{
    "carlito" => %{key: "test-carlito", body_font: "Carlito", heading_font: "Carlito"},
    "caladea" => %{key: "test-caladea", body_font: "Caladea", heading_font: "Caladea"}
  }

  @doc "The theme named `name`."
  def theme(name) do
    {:ok, theme} = AshPaper.Theme.new(Map.merge(@base, Map.fetch!(@fonts, name)))
    theme
  end
end
