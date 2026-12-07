defmodule AshJourneys.SurfaceLookupTest do
  @moduledoc """
  Every step that names something on a surface reads that surface's A2UI
  manifest, so a manifest in a format this package does not read is refused
  where it enters, naming the surface and the version, before any key is read.
  """

  use ExUnit.Case, async: true

  alias AshJourneys.SurfaceLookup

  # What an ash_a2ui that emits manifest version 2 returns: no forms, sections,
  # steps or primary actions.
  @v2 %{version: 2, surface_id: "people", tables: [], row_actions: []}

  test "a version 2 manifest is refused with the surface and the version" do
    assert SurfaceLookup.checked(@v2, :people) ==
             {:error,
              "surface :people has an A2UI manifest of version 2, but ash_journeys reads " <>
                "version 3; use an ash_a2ui that emits version 3"}
  end

  test "a manifest with no version is refused" do
    assert {:error, message} = SurfaceLookup.checked(Map.delete(@v2, :version), :people)
    assert message =~ "surface :people has an A2UI manifest of version nil"
  end

  test "a version 3 manifest passes through unchanged" do
    v3 = Map.merge(@v2, %{version: 3, forms: [], sections: [], primary_actions: []})
    assert SurfaceLookup.checked(v3, :people) == {:ok, v3}
  end

  test "a registered surface's manifest is the version it reads" do
    assert {:ok, %{version: 3}} = SurfaceLookup.declared(AshJourneys.Test.Surfaces, :people)
  end
end
