defmodule AshJourneys.Manual.Verifier do
  @moduledoc """
  Checks each manual against the journeys `config :ash_journeys, journeys: [...]`
  declares, as the module compiles:

    * manual ids are unique in the module;
    * a manual holds at least one journey, each once, and is made in at least one
      locale;
    * every journey it holds is declared by a configured module, and is a
      documentation journey (its purposes include `:docs`, `AshJourneys.Purpose`)
      that is not pending (`AshJourneys.Pending`);
    * every journey it holds declares every locale the manual is made in;
    * every persona its journeys name has exactly one label, and every label names
      one of those personas;
    * its journeys share one Gettext backend and locale mapping, which translates
      the manual's own strings too.
  """

  use Spark.Dsl.Verifier

  alias AshJourneys.Info
  alias AshJourneys.Manual.Dsl.Manual

  @impl true
  def verify(dsl_state) do
    manuals = AshJourneys.Manual.Info.manuals(dsl_state)
    journeys = configured(Spark.Dsl.Verifier.get_persisted(dsl_state, :configured_journeys))

    repeated =
      manuals
      |> Enum.group_by(& &1.name)
      |> Enum.flat_map(fn {name, [_first | repeats]} ->
        for manual <- repeats,
            do: error(dsl_state, manual, "manual #{inspect(name)} is declared more than once")
      end)

    case repeated ++ Enum.flat_map(manuals, &manual(dsl_state, &1, journeys)) do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  # The configured journeys by name, with the module declaring each.
  defp configured(modules) do
    for module <- List.wrap(modules),
        match?({:module, _}, Code.ensure_compiled(module)),
        function_exported?(module, :spark_dsl_config, 0),
        AshJourneys.Dsl in Spark.extensions(module),
        journey <- Info.journeys(module),
        into: %{},
        do: {journey.name, {module, journey}}
  end

  defp manual(dsl_state, %Manual{} = manual, configured) do
    error = &error(dsl_state, manual, "manual #{inspect(manual.name)} " <> &1)
    known = for name <- Enum.uniq(manual.journeys), configured[name], do: configured[name]

    empty =
      [
        manual.journeys == [] && error.("holds no journeys"),
        manual.locales == [] && error.("is made in no locale")
      ]
      |> Enum.filter(& &1)

    repeated =
      for {name, count} <- Enum.frequencies(manual.journeys),
          count > 1,
          do: error.("holds journey #{inspect(name)} more than once")

    unknown =
      for name <- Enum.uniq(manual.journeys),
          configured[name] == nil,
          do:
            error.(
              "holds journey #{inspect(name)}, which no module in " <>
                "config :ash_journeys, journeys: [...] declares"
            )

    not_docs =
      for {_module, journey} <- known,
          :docs not in journey.purpose,
          do:
            error.(
              "holds journey #{inspect(journey.name)}, which is not a documentation journey " <>
                "(its purposes are #{inspect(journey.purpose)}); a manual holds only journeys " <>
                "whose purposes include :docs"
            )

    pending =
      for {_module, journey} <- known,
          journey.pending != nil,
          do:
            error.(
              "holds journey #{inspect(journey.name)}, which is pending " <>
                "(#{inspect(journey.pending)}); a pending journey is never published, " <>
                "so a manual cannot hold it until `pending` is removed"
            )

    locales =
      for {_module, journey} <- known,
          locale <- manual.locales,
          locale not in journey.locales,
          do:
            error.(
              "is made in #{inspect(locale)}, which journey #{inspect(journey.name)} " <>
                "does not declare (it declares #{inspect(journey.locales)})"
            )

    empty ++
      repeated ++
      unknown ++
      not_docs ++
      pending ++ locales ++ personas(dsl_state, manual, known, error) ++ backends(known, error)
  end

  defp personas(dsl_state, manual, known, error) do
    named =
      for {_module, journey} <- known, persona <- journey.personas, uniq: true, do: persona.name

    labelled = Enum.map(manual.personas, & &1.name)

    unlabelled =
      for name <- Enum.sort(named),
          name not in labelled,
          do: error.("has no label for persona #{inspect(name)}")

    unused =
      for persona <- manual.personas,
          known != [],
          persona.name not in named,
          do:
            error(
              dsl_state,
              persona,
              "manual #{inspect(manual.name)} labels persona #{inspect(persona.name)}, " <>
                "which none of its journeys names (they name #{inspect(Enum.sort(named))})"
            )

    twice =
      for {name, count} <- Enum.frequencies(labelled),
          count > 1,
          do: error.("labels persona #{inspect(name)} more than once")

    unlabelled ++ unused ++ twice
  end

  defp backends(known, error) do
    hosts =
      known
      |> Enum.map(fn {module, _journey} ->
        {Info.gettext(module), Spark.Dsl.Extension.get_persisted(module, :gettext_locales, %{})}
      end)
      |> Enum.uniq()

    if length(hosts) > 1,
      do: [
        error.(
          "holds journeys translated by different Gettext backends or locale mappings " <>
            "(#{Enum.map_join(hosts, ", ", &inspect/1)}); one backend translates a manual"
        )
      ],
      else: []
  end

  defp error(dsl_state, entity, message) do
    Spark.Error.DslError.exception(
      module: Spark.Dsl.Verifier.get_persisted(dsl_state, :module),
      path: [:manuals],
      message: message,
      location: Spark.Dsl.Entity.anno(entity)
    )
  end
end
