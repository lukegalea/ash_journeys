defmodule AshJourneys.Manual.Dsl do
  @moduledoc """
  The manual DSL. A module uses it through `AshJourneys.Manual`.

  `AshJourneys.Manual.Verifier` checks each manual against the journeys
  `config :ash_journeys, journeys: [...]` declares when the module compiles.
  """

  alias AshJourneys.Manual.Dsl

  @persona %Spark.Dsl.Entity{
    name: :persona,
    describe: """
    How the manual calls a persona its journeys name. A journey names a persona
    (`persona :leaver, :member`) but never says how a reader calls it; the label
    does, in every step that persona takes.
    """,
    examples: [~S|persona :leaver, "The person leaving"|],
    target: Dsl.Persona,
    args: [:name, :label],
    schema: [
      name: [type: :atom, required: true, doc: "The persona's name in the journeys."],
      label: [type: :string, required: true, doc: "The msgid of its label."]
    ]
  }

  @manual %Spark.Dsl.Entity{
    name: :manual,
    describe: "A manual: the journeys it holds, in order, under one title.",
    examples: [
      """
      manual :administrators do
        title "Administering people"
        journeys [:revoke_a_leavers_access, :create_and_rename_a_team]
        locales [:en, :fr]
        persona :admin, "Administrator"
        persona :leaver, "The person leaving"
      end
      """
    ],
    target: Dsl.Manual,
    args: [:name],
    entities: [personas: [@persona]],
    schema: [
      name: [type: :atom, required: true, doc: "The manual's id."],
      title: [type: :string, required: true, doc: "The msgid of its title."],
      journeys: [
        type: {:list, :atom},
        required: true,
        doc: "The ids of the journeys it holds, in the order it holds them."
      ],
      locales: [
        type: {:list, :atom},
        required: true,
        doc: "The locales it is made in. Every journey it holds declares each of them."
      ]
    ]
  }

  @manuals %Spark.Dsl.Section{
    name: :manuals,
    top_level?: true,
    describe: "The manuals this module declares.",
    entities: [@manual]
  }

  use Spark.Dsl.Extension, sections: [@manuals], verifiers: [AshJourneys.Manual.Verifier]
end
