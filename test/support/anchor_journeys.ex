defmodule AshJourneys.Test.AnchorJourneys do
  @moduledoc """
  Fixture: a journey that acts through every kind of manifest anchor — a tab, a
  card, a sort, a page, a reveal, the table's primary action — and goes back in
  the browser's history to the list it left.
  """

  use AshJourneys.Journeys,
    surfaces: AshJourneys.Test.Surfaces,
    personas: AshJourneys.Test.Personas,
    world: AshJourneys.Test.World,
    gettext: AshJourneys.Test.Gettext

  journey :browse_assets do
    version 1
    kind :how_to
    title "Browse assets"
    goal "The admin finds an asset and comes back to the list as it was."
    outcome "The list is where the admin left it."
    locales [:en, :fr]

    persona :admin, :tenant_admin
    world bind: [lamp: {:asset, :lamp}]

    step :narrow, as: :admin do
      open :assets
      tab("assets.tab.archived")
      tab("assets.tab.current")
      select_card("assets.card.open")
      sort("assets.sort.name", :desc)
      page("assets.page", :next)
      say "Open %{surface} and narrow the list.", surface: ui(:assets)
    end

    step :look, as: :admin do
      reveal("assets.reveal.site", on: :lamp)
      primary_action("assets.primary_action", on: :lamp)
      back to: :assets, anchor: "assets.history"
      say "Open the asset, then go back to the list."
    end
  end
end
