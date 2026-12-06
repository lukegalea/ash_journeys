defmodule AshJourneys.Test.SecondSurfaces do
  @moduledoc false
  # The surfaces of a second app, one that is not drawn with A2UI.
  @behaviour AshJourneys.SurfaceRegistry

  @impl true
  def surface(:item), do: %{ui: nil}
  def surface(:items), do: %{ui: nil}
  def surface(_id), do: nil
end

defmodule AshJourneys.Test.SecondNames do
  @moduledoc false
  # Resolves a DOM anchor's translation key per locale, as a host's translations
  # would. `COMMON.SAVE` has a French name; nothing else is translated here, so the
  # manifest's `names` answer.
  def name("COMMON.SAVE", "fr"), do: "Sauvegarder"
  def name(_key, _locale), do: nil
end

defmodule AshJourneys.Test.Probe do
  @moduledoc false
  # Answers `await`: a record is visible once the test says so
  # (`:ash_journeys, :probe_answers`, a list of answers given in turn).
  @behaviour AshJourneys.Probe

  @impl true
  def visible(_app, _kind, _record, _context) do
    case Process.get(:probe_answers, [:visible]) do
      [answer] ->
        answer

      [answer | rest] ->
        Process.put(:probe_answers, rest)
        answer
    end
  end

  @impl true
  def kinds, do: [:item]
end

defmodule AshJourneys.Test.AppJourneys do
  @moduledoc """
  Fixture: a module walking two apps, one drawn with A2UI (`:main`) and one
  addressed by a DOM manifest (`:second`), and a journey that walks both.
  """

  use AshJourneys.Journeys,
    apps: [
      main: [surfaces: AshJourneys.Test.Surfaces],
      second: [
        surfaces: AshJourneys.Test.SecondSurfaces,
        anchors:
          {AshJourneys.Anchors.Dom,
           manifest: "test/fixtures/dom_anchors/second.json",
           translate: {AshJourneys.Test.SecondNames, :name}}
      ]
    ],
    default_app: :main,
    personas: AshJourneys.Test.Personas,
    world: AshJourneys.Test.World,
    probe: AshJourneys.Test.Probe

  journey :edit_in_the_second_app do
    version 1
    purpose [:acceptance]
    title "An edit in the second app is seen in the main one"
    goal "The admin renames an item in the second app."
    outcome "The main app shows the new name."
    locales [:en, :fr]

    persona :admin, :tenant_admin
    world bind: [item: {:item, :lamp}]

    step :find, as: :admin do
      open :people
    end

    step :edit, as: :admin, in: :second do
      open :item, item: :item
      fill "item.title", with: "Renewed"
      select("item.status", option: "done")
      click("item.save")
      expect request: {:graphql, "UpdateItem", :mutation}
      expect text: {"item.title", "Renewed"}
    end

    step :listed, as: :admin, in: :second do
      open :items

      expect row: {"items.row", on: :item, text: ["Renewed"]},
             request: {:http, :patch, "/api/items/:id"}
    end

    step :seen, as: :admin do
      await(visible: {:item, :item}, within: 5_000)
      expect lands_on: :people
    end
  end
end
