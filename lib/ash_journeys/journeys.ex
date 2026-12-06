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
      against it. A module whose journeys walk more than one app gives `apps`
      instead (see "Apps" below);
    * `personas` implements `AshJourneys.Persona`;
    * `world` implements `AshJourneys.World`;
    * `processes` implements `AshJourneys.ProcessRegistry`. A journey that expects
      a process task (`expect task:`) needs it, and ash_bpmn, to check the task;
    * `probe` implements `AshJourneys.Probe`. A journey that waits (`await`) needs
      it: the probe says whether a record is visible in an app yet;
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

  ## Apps

  A journey can walk more than one application, such as an A2UI app and a
  second app whose pages are plain DOM. `apps:` names each one, with the
  registry of its surfaces and the anchor provider that says what its steps can
  name (`AshJourneys.AnchorProvider`):

      use AshJourneys.Journeys,
        apps: [
          admin: [surfaces: MyApp.Journeys.Surfaces],
          shop: [
            surfaces: MyApp.Journeys.ShopSurfaces,
            anchors: {AshJourneys.Anchors.Dom, manifest: "priv/journeys/shop_anchors.json"}
          ]
        ],
        default_app: :admin,
        personas: MyApp.Journeys.Personas,
        world: MyApp.Journeys.World

  An app's `anchors` defaults to `AshJourneys.Anchors.A2ui`, which is how every
  journey was checked before apps existed. A step walks the default app unless it
  says `in: :app` (`step :name, as: :persona, in: :shop do … end`); a step can only
  use the step kinds its app's provider supports, and a step kind it does not is a
  compile error. Each persona signs in once per app it walks
  (`c:AshJourneys.Persona.sign_in/3`), in one browser context.

  `surfaces: registry` is the same as one app named `:default`
  (`single_app/0`) with that registry and the A2UI provider, so a module written
  before apps existed declares exactly what it did. A step's app is in the IR only
  when it is not the default app, so every journey that walks one app keeps its
  hash (`AshJourneys.Ir`).

  `AshJourneys.Dsl` describes the DSL and `AshJourneys.Info` reads it.
  """

  use Spark.Dsl,
    default_extensions: [extensions: [AshJourneys.Dsl]],
    opt_schema: [
      surfaces: [
        type: :atom,
        doc:
          "The host's `AshJourneys.SurfaceRegistry`, for a module whose journeys walk one app. Give `apps` instead for more."
      ],
      apps: [
        type: :keyword_list,
        doc: """
        The apps the journeys walk, by name: each `[surfaces: registry, anchors:
        provider]` (see "Apps" above).
        """
      ],
      default_app: [
        type: :atom,
        doc: "The app a step walks when it names none with `in:`. The first of `apps` by default."
      ],
      personas: [type: :atom, required: true, doc: "The host's `AshJourneys.Persona`."],
      world: [type: :atom, required: true, doc: "The host's `AshJourneys.World`."],
      processes: [type: :atom, doc: "The host's `AshJourneys.ProcessRegistry`."],
      probe: [type: :atom, doc: "The host's `AshJourneys.Probe`, which answers `await`."],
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
            apps: opts[:apps],
            default_app: opts[:default_app],
            personas: opts[:personas],
            world: opts[:world],
            processes: opts[:processes],
            probe: opts[:probe],
            gettext: opts[:gettext],
            gettext_locales: opts[:gettext_locales] || []
          ] do
      {apps, default_app} = AshJourneys.Journeys.apps!(surfaces, apps, default_app, __MODULE__)

      for path <- AshJourneys.Journeys.external_resources(apps) do
        @external_resource path
      end

      @persist {:apps, apps}
      @persist {:default_app, default_app}
      @persist {:surfaces, apps[default_app].surfaces}
      @persist {:personas, personas}
      @persist {:world, world}
      @persist {:processes, processes}
      @persist {:probe, probe}
      @persist {:gettext, gettext}
      @persist {:gettext_locales, AshJourneys.Journeys.gettext_locales!(gettext_locales)}
    end
  end

  @doc """
  The name of the one app of a module that gives `surfaces:` rather than
  `apps:`.
  """
  @spec single_app() :: atom()
  def single_app, do: :default

  @doc false
  # The `surfaces:`/`apps:`/`default_app:` options as `{%{name => App}, default}`.
  # Runs in the journey module's body at compile time: each app's anchor provider
  # reads what it needs (a manifest file, say) now.
  def apps!(surfaces, apps, default_app, module) do
    declared =
      case {surfaces, apps} do
        {nil, nil} ->
          raise ArgumentError,
                "use AshJourneys.Journeys: give `surfaces:` (one app) or `apps:` (one or more)"

        {surfaces, nil} ->
          [{single_app(), [surfaces: surfaces]}]

        {nil, []} ->
          raise ArgumentError, "use AshJourneys.Journeys: `apps:` names no app"

        {nil, apps} ->
          apps

        {_surfaces, _apps} ->
          raise ArgumentError,
                "use AshJourneys.Journeys: give `surfaces:` or `apps:`, not both; " <>
                  "with `apps:` each app names its own `surfaces:`"
      end

    built =
      Enum.map(declared, fn
        {name, app_opts} when is_atom(name) and is_list(app_opts) ->
          {name, AshJourneys.App.build!(name, app_opts, module)}

        other ->
          raise ArgumentError,
                "use AshJourneys.Journeys: each app is `name: [surfaces: …, anchors: …]`, " <>
                  "got #{inspect(other)}"
      end)

    names = Enum.map(built, &elem(&1, 0))

    case names -- Enum.uniq(names) do
      [] ->
        :ok

      repeated ->
        raise ArgumentError,
              "use AshJourneys.Journeys: app #{inspect(hd(repeated))} is declared more than once"
    end

    default = default_app || hd(names)

    unless default in names do
      raise ArgumentError,
            "use AshJourneys.Journeys: default_app #{inspect(default)} is not one of the apps " <>
              "(#{inspect(names)})"
    end

    {Map.new(built), default}
  end

  @doc false
  # The files the apps' anchor providers read at compile time, each a resource the
  # journey module is recompiled for.
  def external_resources(apps) do
    apps
    |> Map.values()
    |> Enum.flat_map(&AshJourneys.App.external_resources/1)
    |> Enum.uniq()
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
