defmodule AshJourneys.FormatterExportTest do
  @moduledoc """
  The formatter rule a host imports (`import_deps: [:ash_journeys]`) keeps both
  DSLs free of parentheses: a host's `mix format` leaves a manual and a journey
  header as they are written.
  """

  use ExUnit.Case, async: true

  @formatter Path.expand("../../.formatter.exs", __DIR__)

  @manual """
  defmodule MyApp.Manuals do
    use AshJourneys.Manual

    manual :administrators do
      title "Administering people"
      journeys [:revoke_a_leavers_access, :create_and_rename_a_team]
      locales [:en, :fr]
      persona :admin, "Administrator"
      persona :leaver, "The person leaving"
    end
  end
  """

  @journey """
  defmodule MyApp.Journeys do
    use AshJourneys.Journeys, surfaces: MyApp.Surfaces, personas: MyApp.Personas

    journey :create_and_rename_a_team do
      version 1
      kind :how_to
      title "Create a team and rename it"
      goal "A new team is set up, under the name it should have."
      outcome "The team is listed under its new name."
      locales [:en, :fr]
      persona :admin, :tenant_admin
    end
  end
  """

  defp exported do
    {config, _} = Code.eval_file(@formatter)
    config |> Keyword.fetch!(:export) |> Keyword.fetch!(:locals_without_parens)
  end

  defp host_format(source),
    do: IO.iodata_to_binary([Code.format_string!(source, locals_without_parens: exported()), ?\n])

  test "a host keeps a manual declaration without parentheses" do
    assert host_format(@manual) == @manual
  end

  test "a host keeps a journey header without parentheses" do
    assert host_format(@journey) == @journey
  end

  test "without the rule, the same manual gains parentheses" do
    formatted = IO.iodata_to_binary(Code.format_string!(@manual))
    assert formatted =~ "journeys([:revoke_a_leavers_access"
  end
end
