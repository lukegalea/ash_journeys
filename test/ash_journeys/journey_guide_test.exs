defmodule AshJourneys.JourneyGuideTest do
  @moduledoc """
  The guide fragment on a resource with `Ash.DataLayer.Simple`: each read action
  through a code interface, over the configured journeys and the lock.
  """

  # The journeys and the project root are application configuration.
  use ExUnit.Case, async: false

  alias AshJourneys.Approval
  alias AshJourneys.Test.{Domain, JourneyGuide, Runs}

  @journey "revoke_a_leavers_access"

  setup context do
    root = Runs.root(context)
    declared = Runs.declared()

    for locale <- ["en", "fr"], do: Runs.write!(root, declared, "ci-1", @journey, locale)
    assert {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

    previous = Application.fetch_env!(:ash_journeys, :journeys)
    Application.put_env(:ash_journeys, :journeys, [AshJourneys.Test.Offboarding])
    Application.put_env(:ash_journeys, :root, root)

    on_exit(fn ->
      Application.put_env(:ash_journeys, :journeys, previous)
      Application.delete_env(:ash_journeys, :root)
    end)

    %{root: root}
  end

  test ":read gives every journey that declares the locale" do
    assert [remove, revoke] = Domain.guides!("en")

    assert %JourneyGuide{id: "remove_a_person", locale: "en", status: :unapproved, steps: nil} =
             remove

    assert %JourneyGuide{id: @journey, locale: "en", status: :proven, reasons: []} = revoke
    assert revoke.title == "Revoke a leaver's access"
    assert revoke.proof.run_id == "ci-1"
    assert length(revoke.steps) == 4

    assert [%JourneyGuide{id: @journey, title: "Révoquer l'accès d'une personne qui part"}] =
             Domain.guides!("fr")

    assert Domain.guides!("de") == []
  end

  test ":for_surface gives the journeys that open, land on or act on the surface" do
    assert Enum.map(Domain.guides_for_surface!(:people, "en"), & &1.id) ==
             ["remove_a_person", @journey]

    assert Enum.map(Domain.guides_for_surface!("sign_in", "en"), & &1.id) == [@journey]
    assert Domain.guides_for_surface!(:people, "fr") |> Enum.map(& &1.id) == [@journey]
    assert Domain.guides_for_surface!(:reports, "en") == []
  end

  test ":get gives one journey in one locale, or none" do
    assert %JourneyGuide{id: @journey, locale: "fr", status: :proven} =
             Domain.guide!(@journey, "fr")

    assert %JourneyGuide{status: :unapproved, reasons: [_], title: nil} =
             Domain.guide!("remove_a_person", "en")

    assert {:error, %Ash.Error.Invalid{}} = Domain.guide("remove_a_person", "fr")
    assert {:error, %Ash.Error.Invalid{}} = Domain.guide("no_such_journey", "en")
  end

  test "a run whose CI job the lock does not record is unrecorded, with no proof", %{root: root} do
    Runs.downgrade_lock!(root)

    assert %JourneyGuide{status: :unrecorded, reasons: [reason], proof: nil, steps: nil} =
             Domain.guide!(@journey, "en")

    assert reason =~ "CI provenance unrecorded"
  end

  test "the query's filter, sort and limit apply, so a policy's filter would" do
    assert [%JourneyGuide{id: @journey}] =
             Domain.guides!("en", query: [filter: [status: :proven]])

    assert ["revoke_a_leavers_access", "remove_a_person"] =
             Domain.guides!("en", query: [sort: [id: :desc]]) |> Enum.map(& &1.id)

    assert [%JourneyGuide{id: "remove_a_person"}] = Domain.guides!("en", query: [limit: 1])
  end

  test "a configuration that does not read fails the read" do
    Application.put_env(:ash_journeys, :journeys, [String])
    assert {:error, error} = Domain.guides("en")
    assert Exception.message(error) =~ "String does not use AshJourneys.Journeys"
  end
end
