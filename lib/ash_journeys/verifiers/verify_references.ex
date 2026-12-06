defmodule AshJourneys.Verifiers.VerifyReferences do
  @moduledoc """
  Checks every reference a journey makes to the apps it walks. Each step is
  checked on its app (`in:`, or the module's default app):

    * the app supports each kind of step it takes
      (`c:AshJourneys.AnchorProvider.step_kinds/1`); a step of a kind the app does
      not support is an error naming the app and the kinds it has;
    * the app's anchor provider checks what the step names against the app's
      surfaces and anchors (`c:AshJourneys.AnchorProvider.verify_step/3`):
      `AshJourneys.Anchors.A2ui` for an app drawn with A2UI, where every check
      journeys made before apps existed lives, and `AshJourneys.Anchors.Dom` for an
      app addressed by a DOM manifest.

  When the world says which records it can seed (`c:AshJourneys.World.supplies?/1`),
  each record a journey's world binds is one it can supply.

  ## Pending journeys

  A reference to something the host does not declare yet (a surface, a manifest id
  or a world binding, as `AshJourneys.Pending` lists them) is an error for a journey
  that is not pending. For a pending journey it is one of its blockers
  (`blockers/2`), and every other error stays an error. A pending journey with no
  blocker is an error of its own: it is ready to run, so `pending` must go. A
  blocker on a step that walks an app other than the default one names it as
  `app`.

  It runs after the module compiles, so reading the registry and building manifests
  adds no compile-time dependency.
  """

  use Spark.Dsl.Verifier

  alias AshJourneys.Dsl.{Journey, Step}
  alias AshJourneys.{AnchorProvider, App, Info, Ir, Pending}
  alias AshJourneys.Verifiers.Errors

  @impl true
  def verify(dsl_state) do
    dsl_state
    |> Info.journeys()
    |> Enum.flat_map(&outcome(dsl_state, &1, problems(dsl_state, &1)))
    |> Errors.result()
  end

  @doc """
  The blockers of `journey` as declared in `dsl` (a verifier's DSL state, or a
  module's `spark_dsl_config/0`): each reference it makes that the host does not
  declare yet (`AshJourneys.Pending`). `AshJourneys.Info.blockers/2` reads it.
  """
  @spec blockers(map(), Journey.t()) :: [Pending.blocker()]
  def blockers(dsl, %Journey{} = journey) do
    for {:blocker, blocker, _error} <- problems(dsl, journey), do: blocker
  end

  # An unusable registry is VerifyHosts' error to report: the steps on its app are
  # not checked.
  defp usable?(registry),
    do: Code.ensure_loaded?(registry) and function_exported?(registry, :surface, 1)

  # Each problem is an error, or `{:blocker, blocker, error}` for a reference the
  # host does not declare yet.
  defp problems(dsl, journey) do
    apps = Spark.Dsl.Verifier.get_persisted(dsl, :apps, %{})
    default = Spark.Dsl.Verifier.get_persisted(dsl, :default_app)

    problems =
      bindings(dsl, journey) ++
        (journey
         |> Ir.step_surfaces()
         |> Enum.flat_map(&step(dsl, apps, default, journey.name, &1)))

    Enum.uniq_by(problems, fn
      {:blocker, %{kind: kind, id: id, surface: surface} = blocker, _error} ->
        {kind, id, surface, Map.get(blocker, :app)}

      error ->
        error
    end)
  end

  defp outcome(_dsl, %Journey{pending: nil}, problems),
    do: Enum.map(problems, &as_error/1)

  defp outcome(dsl, %Journey{} = journey, []) do
    [
      Errors.error(
        dsl,
        journey,
        [journey.name],
        "journey #{inspect(journey.name)} is ready to run: remove `pending` " <>
          "(#{inspect(journey.pending)}); every reference it makes resolves"
      )
    ]
  end

  defp outcome(_dsl, %Journey{}, problems),
    do: for(%Spark.Error.DslError{} = e <- problems, do: e)

  defp as_error({:blocker, _blocker, error}), do: error
  defp as_error(error), do: error

  # Each record the world binds is one the world can supply, when it says which
  # (`c:AshJourneys.World.supplies?/1`).
  defp bindings(_dsl, %Journey{world: nil}), do: []

  defp bindings(dsl, %Journey{world: world} = journey) do
    host = Spark.Dsl.Verifier.get_persisted(dsl, :world)

    if Code.ensure_loaded?(host) and function_exported?(host, :supplies?, 1) do
      for {name, ref} <- world.bind, not host.supplies?(ref) do
        message =
          "world binding #{inspect(name)}: #{inspect(host)} cannot supply #{inspect(ref)}"

        {:blocker, %{kind: :binding, id: name, surface: nil, step: nil, message: message},
         Errors.error(dsl, world, [journey.name, :world], message)}
      end
    else
      []
    end
  end

  defp step(dsl, apps, default, journey, {%Step{} = step, surface}) do
    with {:ok, %App{} = app} <- Map.fetch(apps, step.app || default),
         true <- usable?(app.surfaces) do
      at = %{
        dsl: dsl,
        registry: app.surfaces,
        processes: Spark.Dsl.Verifier.get_persisted(dsl, :processes),
        path: [journey, :step, step.name],
        step: step.name,
        surface: surface,
        app: app.name
      }

      supported = App.step_kinds(app)
      {body, body_errors} = supported(at, app, step.body, supported)
      {narration, narration_errors} = supported(at, app, step.narration, supported)

      checked =
        app.provider.verify_step(%{step | body: body, narration: narration}, at, app.state)

      body_errors ++ narration_errors ++ Enum.map(checked, &on_app(&1, step.app))
    else
      # An app the module does not declare is VerifyJourney's error to report.
      _unchecked -> []
    end
  end

  # The entities of which the app supports at least one kind, and an error for each
  # kind it does not support.
  defp supported(at, app, entities, supported) do
    Enum.reduce(entities, {[], []}, fn entity, {kept, errors} ->
      kinds = AnchorProvider.kinds(entity)
      unsupported = kinds -- supported

      errors =
        errors ++
          for kind <- unsupported do
            Errors.error(
              at.dsl,
              entity,
              at.path,
              "app #{inspect(app.name)} does not support #{describe_kind(kind)} " <>
                "(#{inspect(app.provider)} supports #{inspect(supported)})"
            )
          end

      if kinds != [] and unsupported == kinds,
        do: {kept, errors},
        else: {kept ++ [entity], errors}
    end)
  end

  defp describe_kind(kind), do: "#{inspect(kind)} steps"

  defp on_app({:blocker, blocker, error}, app) when app != nil,
    do: {:blocker, Map.put(blocker, :app, app), error}

  defp on_app(problem, _app), do: problem
end
