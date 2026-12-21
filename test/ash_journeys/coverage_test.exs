defmodule AshJourneys.CoverageTest do
  @moduledoc """
  The surfaces no journey names: a journey names a surface it opens, lands on or acts on;
  a pending one names none; an exemption needs its reason and is reported when it is stale
  or names no surface.
  """

  use ExUnit.Case, async: true

  alias AshJourneys.Coverage
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"

  setup do
    %{declared: Runs.declared()}
  end

  test "a surface a journey opens, lands on or acts on is named, with the journeys", %{
    declared: declared
  } do
    report = Coverage.report(declared, [:home, :people, :sign_in, :billing])

    assert report.named == %{
             "home" => [@journey],
             "people" => ["remove_a_person", @journey],
             "sign_in" => [@journey]
           }

    assert report.unnamed == ["billing"]
    refute Coverage.ok?(report)
  end

  test "an exemption with a reason is the way out, and is listed", %{declared: declared} do
    report =
      Coverage.report(declared, [:home, :billing],
        exempt: %{billing: "retired in the next release"}
      )

    assert report.unnamed == []
    assert report.exempt == %{"billing" => "retired in the next release"}
    assert Coverage.ok?(report)
  end

  test "an exemption for a surface a journey names is stale", %{declared: declared} do
    report = Coverage.report(declared, [:home], exempt: [home: "no journey yet"])

    assert report.stale == ["home"]
    refute Coverage.ok?(report)
  end

  test "an exemption for an id that is no surface is unknown", %{declared: declared} do
    report = Coverage.report(declared, [:home], exempt: %{gone: "was removed"})

    assert report.unknown == ["gone"]
    refute Coverage.ok?(report)
  end

  test "a blank reason is refused", %{declared: declared} do
    assert_raise ArgumentError, ~r/surface :billing needs a reason/, fn ->
      Coverage.report(declared, [:billing], exempt: %{billing: "  "})
    end
  end

  test "a pending journey names nothing", %{declared: declared} do
    pending =
      Map.new(declared, fn {id, %{ir: ir} = journey} ->
        {id, %{journey | ir: Map.put(ir, "pending", "waits for the billing page")}}
      end)

    assert Coverage.report(pending, [:home]).unnamed == ["home"]
  end
end
