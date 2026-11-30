defmodule AshJourneys.Journeys do
  @moduledoc """
  Declares journeys in a module:

      defmodule MyApp.Journeys.Offboarding do
        use AshJourneys.Journeys,
          surfaces: MyApp.Journeys.Surfaces,
          personas: MyApp.Journeys.Personas,
          world: MyApp.Journeys.World

        journey :revoke_a_leavers_access do
          version 1
          kind :how_to
          title "Revoke a leaver's access"
          goal "Their sign-in stops working."
          outcome "Their access is revoked."
          locales [:en, :fr]

          persona :admin, :tenant_admin
          world packs: [:offboarding], bind: [leaver: {:user, :leaver}]

          step :find_the_person, as: :admin do
            open :users
            say "Open %{surface} and find the person who is leaving.", surface: ui(:users)
          end
        end
      end

  The options name the host modules the journeys are verified and run against:

    * `surfaces` implements `AshJourneys.SurfaceRegistry`; surface ids are checked
      against it;
    * `personas` implements `AshJourneys.Persona`;
    * `world` implements `AshJourneys.World`;
    * `processes` implements `AshJourneys.ProcessRegistry`. A journey that expects
      a process task (`expect task:`) needs it, and ash_bpmn, to check the task;
    * `gettext` is the host's `Gettext.Backend`. Narration and titles are msgids in
      its `journeys` domain (`mix ash_journeys.gettext.extract`), and labels from
      `ui/1` come from the same backend's `ash_a2ui` and `a2ui_metadata` domains.
      Without it a journey is rendered in the language it is written in.
    * `gettext_locales` maps a journey locale to the Gettext locale that serves
      it, for a host whose catalogs are not named by the journey's locales: with
      `locales [:en, :fr]` and French catalogs in `priv/gettext/fr_CA/`,
      `gettext_locales: [fr: "fr_CA"]`. A locale it does not name is its own
      Gettext locale. Runs, the lock and pages keep the journey's locale (`fr`);
      only the lookups in the backend use the mapped one
      (`AshJourneys.Info.gettext_locale/2`).

  `AshJourneys.Dsl` describes the DSL and `AshJourneys.Info` reads it.
  """

  use Spark.Dsl,
    default_extensions: [extensions: [AshJourneys.Dsl]],
    opt_schema: [
      surfaces: [
        type: :atom,
        required: true,
        doc: "The host's `AshJourneys.SurfaceRegistry`."
      ],
      personas: [type: :atom, required: true, doc: "The host's `AshJourneys.Persona`."],
      world: [type: :atom, required: true, doc: "The host's `AshJourneys.World`."],
      processes: [type: :atom, doc: "The host's `AshJourneys.ProcessRegistry`."],
      gettext: [type: :atom, doc: "The host's `Gettext.Backend`."],
      gettext_locales: [
        type: :keyword_list,
        default: [],
        doc: "The Gettext locale serving each journey locale, where they differ."
      ]
    ]

  @impl Spark.Dsl
  def handle_opts(opts) do
    quote bind_quoted: [
            surfaces: opts[:surfaces],
            personas: opts[:personas],
            world: opts[:world],
            processes: opts[:processes],
            gettext: opts[:gettext],
            gettext_locales: opts[:gettext_locales] || []
          ] do
      @persist {:surfaces, surfaces}
      @persist {:personas, personas}
      @persist {:world, world}
      @persist {:processes, processes}
      @persist {:gettext, gettext}
      @persist {:gettext_locales, AshJourneys.Journeys.gettext_locales!(gettext_locales)}
    end
  end

  @doc false
  # The `gettext_locales:` option as journey locale => Gettext locale, both strings.
  def gettext_locales!(pairs) do
    Map.new(pairs, fn
      {locale, gettext} when is_atom(locale) and is_binary(gettext) ->
        {Atom.to_string(locale), gettext}

      other ->
        raise ArgumentError,
              "gettext_locales: expected journey locale: \"Gettext locale\", got: #{inspect(other)}"
    end)
  end
end
