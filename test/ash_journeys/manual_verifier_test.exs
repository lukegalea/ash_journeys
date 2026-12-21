defmodule AshJourneys.ManualVerifierTest do
  @moduledoc """
  Every rule of `AshJourneys.Manual.Verifier`, each with a manual that breaks it and
  the line its error points at.
  """

  # async: false: a manual reads `config :ash_journeys, journeys: [...]` with
  # `Application.compile_env/3` when it compiles, and some tests set it globally.
  use ExUnit.Case, async: false

  import Spark.Test
  import AshJourneys.Test.JourneySource, only: [compile: 1, fresh: 1, line_of: 2]

  @valid """
  manual :administrators do
    title "Administering people and teams"
    journeys [:revoke_a_leavers_access, :create_and_rename_a_team]
    locales [:en, :fr]
    persona :admin, "Administrator"
    persona :leaver, "The person leaving"
  end
  """

  setup do
    previous = Application.fetch_env!(:ash_journeys, :journeys)
    on_exit(fn -> Application.put_env(:ash_journeys, :journeys, previous) end)
  end

  defp verify(manuals) do
    module = fresh(__MODULE__)

    source = """
    defmodule #{inspect(module)} do
      use AshJourneys.Manual

    #{manuals}
    end
    """

    errors =
      case dsl_errors(do: compile(source)) do
        [{^module, errors}] -> errors
        [] -> []
      end

    {source, errors}
  end

  # Asserts exactly one error, matching `pattern`, located at the line holding `marker`.
  defp assert_located(manuals, pattern, marker) do
    {source, errors} = verify(manuals)
    assert [%Spark.Error.DslError{message: message, location: location}] = errors
    assert message =~ pattern
    assert location, "the error carries no location"
    assert :erl_anno.line(location) == line_of(source, marker)
    message
  end

  test "a manual that keeps every rule verifies cleanly" do
    assert {_source, []} = verify(@valid)
  end

  test "a journey no configured module declares" do
    manuals =
      String.replace(@valid, ":create_and_rename_a_team]", ":create_and_rename_a_team, :nope]")

    assert_located(
      manuals,
      "manual :administrators holds journey :nope, which no module in " <>
        "config :ash_journeys, journeys: [...] declares",
      "manual :administrators"
    )
  end

  test "a journey declared, but by a module the configuration does not name" do
    Application.put_env(:ash_journeys, :journeys, [AshJourneys.Test.Offboarding])

    assert_located(
      @valid,
      "holds journey :create_and_rename_a_team, which no module in config",
      "manual :administrators"
    )
  end

  test "a manual locale a journey does not declare" do
    manuals =
      @valid
      |> String.replace(
        "[:revoke_a_leavers_access, :create_and_rename_a_team]",
        "[:remove_a_person]"
      )
      |> String.replace(~s(  persona :leaver, "The person leaving"\n), "")

    assert_located(
      manuals,
      "manual :administrators is made in :fr, which journey :remove_a_person does not " <>
        "declare (it declares [:en])",
      "manual :administrators"
    )
  end

  test "a persona its journeys name, with no label" do
    manuals = String.replace(@valid, ~s(  persona :leaver, "The person leaving"\n), "")

    assert_located(
      manuals,
      "manual :administrators has no label for persona :leaver",
      "manual :administrators"
    )
  end

  test "a label for a persona none of its journeys names" do
    manuals =
      String.replace(@valid, ~s(persona :admin, "Administrator"), ~s(persona :auditor, "Auditor"))

    {source, errors} = verify(manuals)

    assert [unlabelled, unused] = Enum.sort_by(errors, &:erl_anno.line(&1.location))
    assert unlabelled.message =~ "has no label for persona :admin"
    assert unused.message =~ "labels persona :auditor, which none of its journeys names"
    assert unused.message =~ "(they name [:admin, :leaver])"
    assert :erl_anno.line(unused.location) == line_of(source, "persona :auditor")
  end

  test "a persona labelled twice" do
    manuals =
      String.replace(
        @valid,
        ~s(persona :admin, "Administrator"\n),
        ~s(persona :admin, "Administrator"\n    persona :admin, "Admin"\n)
      )

    assert_located(
      manuals,
      "manual :administrators labels persona :admin more than once",
      "manual :administrators"
    )
  end

  test "a duplicate manual id" do
    second =
      String.replace(@valid, "manual :administrators do", "manual :administrators do # again")

    assert_located(
      @valid <> "\n" <> second,
      "manual :administrators is declared more than once",
      "# again"
    )
  end

  test "a journey held twice, no journeys, and no locales" do
    twice =
      String.replace(
        @valid,
        ":create_and_rename_a_team]",
        ":create_and_rename_a_team, :revoke_a_leavers_access]"
      )

    assert_located(
      twice,
      "manual :administrators holds journey :revoke_a_leavers_access more than once",
      "manual :administrators"
    )

    empty = """
    manual :empty do
      title "Nothing"
      journeys []
      locales []
    end
    """

    {_source, errors} = verify(empty)

    assert Enum.map(errors, & &1.message) |> Enum.sort() == [
             "manual :empty holds no journeys",
             "manual :empty is made in no locale"
           ]
  end

  test "journeys translated by different Gettext backends" do
    Application.put_env(:ash_journeys, :journeys, [
      AshJourneys.Test.Offboarding,
      AshJourneys.Test.ProcessJourneys
    ])

    manuals = """
    manual :mixed do
      title "Mixed"
      journeys [:remove_a_person, :close_an_account]
      locales [:en]
      persona :admin, "Administrator"
    end
    """

    message =
      assert_located(
        manuals,
        "manual :mixed holds journeys translated by different Gettext backends",
        "manual :mixed"
      )

    assert message =~ "AshJourneys.Test.Gettext"
  end
end
