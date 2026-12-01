defmodule AshJourneys.PinnedTest do
  @moduledoc """
  What approved runs and published pages depend on, pinned. A change to any value
  here changes every host's approved journeys or published pages, so it is a
  change to review, never a side effect.
  """

  use ExUnit.Case, async: true

  alias AshJourneys.{Approval, Export, Json, Lock}
  alias AshJourneys.Test.Runs

  @modules [
    AshJourneys.Test.Offboarding,
    AshJourneys.Test.TeamJourneys,
    AshJourneys.Test.ProcessJourneys
  ]

  # Measured at bfdb97f, before manuals existed.
  @hashes %{
    "close_an_account" => "12f24fa4be9f91d20ef3c420c34bead415efb06677839ce54a04734a9135e2c5",
    "create_and_rename_a_team" =>
      "101a82113b7f673f4796f99874854ad5592d9e36e575939b13b954daec360823",
    "remove_a_person" => "198e5f42dd483933e4fa56272a11dc3f2a5d8b70ffcd87a0ce1a99b2e36a5151",
    "revoke_a_leavers_access" =>
      "4b5c68a24f4163115c3c6042899f82d346df2419ed2e0aa3a8406ffc9f460ed4"
  }

  test "every fixture journey's IR hash" do
    {:ok, declared} = Lock.declared(@modules)
    assert Map.new(declared, fn {id, journey} -> {id, journey.hash} end) == @hashes
  end

  # Measured at bfdb97f: every page and every published figure.
  @export "6131e57d88f71902c2fca3cac7090484df9980a36055a4a0b0c5d67d5efd4831"

  test "the export of approved runs, byte for byte, and the lock's format", context do
    root = Runs.root(context)
    declared = Runs.declared()
    # A magenta pixel in every figure, so the published bytes are repainted ones.
    masked = Runs.raster(40, 30, [{3, 4, <<255, 0, 255, 255>>}])

    for {id, locale} <- [
          {"revoke_a_leavers_access", "en"},
          {"revoke_a_leavers_access", "fr"},
          {"remove_a_person", "en"}
        ],
        do:
          Runs.write!(root, declared, "ci-1", id, locale,
            rasters: Runs.rasters(declared, id, masked)
          )

    assert {:ok, _report} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
    assert {:ok, %{"format" => 2}} = Json.decode_object(File.read!(Lock.path(root)), "lock")

    {:ok, export} = Export.pages(root, declared, figures_ref: "/assets/journeys")

    digest =
      Json.sha256(
        Enum.map(Enum.sort_by(export.pages, & &1.path), &[&1.path, 0, &1.markdown, 0]) ++
          Enum.map(Enum.sort_by(export.figures, & &1.file), &[&1.file, 0, &1.bytes, 0])
      )

    assert digest == @export
  end
end
