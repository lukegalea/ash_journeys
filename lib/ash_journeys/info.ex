defmodule AshJourneys.Info do
  @moduledoc """
  Reads the journeys a module declares (`AshJourneys.Journeys`).

      AshJourneys.Info.journeys(MyApp.Journeys.Offboarding)
      AshJourneys.Info.ir(MyApp.Journeys.Offboarding, :revoke_a_leavers_access)
      AshJourneys.Info.hash(MyApp.Journeys.Offboarding, :revoke_a_leavers_access)
      AshJourneys.Info.blockers(MyApp.Journeys.Offboarding, :restore_an_archived_record)
  """

  use Spark.InfoGenerator, extension: AshJourneys.Dsl, sections: [:journeys]

  alias AshJourneys.Dsl.Journey
  alias AshJourneys.Ir

  @doc "The journey named `name`, or `nil`."
  @spec journey(module(), atom()) :: Journey.t() | nil
  def journey(module, name), do: Enum.find(journeys(module), &(&1.name == name))

  @doc "The journey named `name`. Raises `ArgumentError` when the module declares none."
  @spec journey!(module(), atom()) :: Journey.t()
  def journey!(module, name) do
    journey(module, name) ||
      raise ArgumentError, "#{inspect(module)} declares no journey #{inspect(name)}"
  end

  @doc "The IR of the journey named `name` (`AshJourneys.Ir`)."
  @spec ir(module(), atom()) :: Ir.t()
  def ir(module, name), do: module |> journey!(name) |> Ir.build()

  @doc "The content hash of the journey named `name` (`AshJourneys.Ir.hash/1`)."
  @spec hash(module(), atom()) :: String.t()
  def hash(module, name), do: module |> ir(name) |> Ir.hash()

  @doc """
  The pending reason of the journey named `name` (`AshJourneys.Pending`), or `nil`
  when it is not pending.
  """
  @spec pending(module(), atom()) :: String.t() | nil
  def pending(module, name), do: journey!(module, name).pending

  @doc """
  What the journey named `name` waits for: each reference it makes that the host
  does not declare yet (`t:AshJourneys.Pending.blocker/0`), as plain data. A
  pending journey that verified has at least one; any other journey that verified
  has none.
  """
  @spec blockers(module(), atom()) :: [AshJourneys.Pending.blocker()]
  def blockers(module, name) do
    AshJourneys.Verifiers.VerifyReferences.blockers(
      module.spark_dsl_config(),
      journey!(module, name)
    )
  end

  @doc "The module's `AshJourneys.SurfaceRegistry` (its `surfaces:` option, or its default app's)."
  @spec surface_registry(module()) :: module()
  def surface_registry(module), do: Spark.Dsl.Extension.get_persisted(module, :surfaces)

  @doc "The `AshJourneys.SurfaceRegistry` of the module's app `app`."
  @spec surface_registry(module(), atom() | nil) :: module()
  def surface_registry(module, nil), do: surface_registry(module)
  def surface_registry(module, app), do: app!(module, app).surfaces

  @doc """
  The apps the module walks (`AshJourneys.App`), by name. A module that gives
  `surfaces:` has one, named `AshJourneys.Journeys.single_app/0`.
  """
  @spec apps(module()) :: %{atom() => AshJourneys.App.t()}
  def apps(module), do: Spark.Dsl.Extension.get_persisted(module, :apps, %{})

  @doc "The module's app `app`, or `nil`."
  @spec app(module(), atom()) :: AshJourneys.App.t() | nil
  def app(module, app), do: Map.get(apps(module), app)

  @doc "The module's app `app`. Raises `ArgumentError` when it has none."
  @spec app!(module(), atom()) :: AshJourneys.App.t()
  def app!(module, app) do
    app(module, app) ||
      raise ArgumentError, "#{inspect(module)} walks no app #{inspect(app)}"
  end

  @doc "The app a step walks when it names none (its `default_app:` option, or its first app)."
  @spec default_app(module()) :: atom()
  def default_app(module), do: Spark.Dsl.Extension.get_persisted(module, :default_app)

  @doc """
  The app a step's IR (`AshJourneys.Ir`) walks: its `"app"`, or the module's
  default app.
  """
  @spec step_app(module(), map()) :: atom()
  def step_app(_module, %{"app" => app}) when is_binary(app), do: String.to_existing_atom(app)
  def step_app(module, %{}), do: default_app(module)

  @doc "The module's `AshJourneys.Probe` (its `probe:` option), or `nil`."
  @spec probe(module()) :: module() | nil
  def probe(module), do: Spark.Dsl.Extension.get_persisted(module, :probe)

  @doc "The module's `AshJourneys.Persona` (its `personas:` option)."
  @spec persona_module(module()) :: module()
  def persona_module(module), do: Spark.Dsl.Extension.get_persisted(module, :personas)

  @doc "The module's `AshJourneys.World` (its `world:` option)."
  @spec world_module(module()) :: module()
  def world_module(module), do: Spark.Dsl.Extension.get_persisted(module, :world)

  @doc "The module's `AshJourneys.ProcessRegistry` (its `processes:` option), or `nil`."
  @spec process_registry(module()) :: module() | nil
  def process_registry(module), do: Spark.Dsl.Extension.get_persisted(module, :processes)

  @doc "The module's `Gettext.Backend` (its `gettext:` option), or `nil`."
  @spec gettext(module()) :: module() | nil
  def gettext(module), do: Spark.Dsl.Extension.get_persisted(module, :gettext)

  @doc """
  The Gettext locale that serves journey locale `locale` in `module` (its
  `gettext_locales:` option): the mapped locale, or `locale` itself.
  """
  @spec gettext_locale(module(), String.t() | atom()) :: String.t()
  def gettext_locale(module, locale) do
    locale = to_string(locale)

    module
    |> Spark.Dsl.Extension.get_persisted(:gettext_locales, %{})
    |> Map.get(locale, locale)
  end
end
