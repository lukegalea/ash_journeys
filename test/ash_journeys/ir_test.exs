defmodule AshJourneys.IrTest do
  @moduledoc """
  The IR and its content hash: JSON data, RFC 8785 canonical, the same for the same
  declaration however it is spelled, and different for any change.
  """

  use ExUnit.Case, async: true

  import Spark.Test
  import AshJourneys.Test.JourneySource

  alias AshJourneys.{Info, Ir}
  alias AshJourneys.Test.Offboarding

  @journey """
  journey :sample do
    version 1
    kind :how_to
    title "Revoke access"
    goal "Their sign-in stops working."
    outcome "Their access is revoked."
    locales [:en, :fr]
    metadata controls: ["C-1"], owner: :people_team

    persona :admin, :tenant_admin
    persona :leaver, :member

    world packs: [:offboarding],
          bind: [admin: {:user, :admin}, leaver: {:user, :leaver}],
          clock: ~U[2026-03-02 09:00:00Z],
          timestamps: [admin: [created_on: {0, :minute}], leaver: [created_on: {30, :minute}]]

    step :find, as: :admin do
      open :people
      say "Open %{surface}.", surface: ui(:people)
      figure :people, frame: {:table, "people"}, highlight: {:row, :leaver}, mask: [{:as_of, width: "6rem"}, {:clock, width: "4rem"}]
    end

    step :deactivate, as: :admin do
      row_action "people.deactivate", on: :leaver
      say "Choose %{action}.", action: ui({:row_action, "people.deactivate"})
      note :warning, "They are sent to sign in."
      expect trace: [:handle_event, {:ash_action, :deactivate}], one_correlation: true, audit: true
      expect record: {:leaver, lifecycle_status: :inactive}
    end

    step :dead, as: :leaver do
      open :home
      expect lands_on: :sign_in
      say "They are sent to sign in."
    end
  end
  """

  # The same declaration, spelled differently: options, keyword entries and masks in
  # other orders, options moved into do-blocks, and a default written out.
  @respelled """
  journey :sample do
    metadata owner: :people_team, controls: ["C-1"]
    locales [:en, :fr]
    outcome "Their access is revoked."
    goal "Their sign-in stops working."
    title "Revoke access"
    kind :how_to
    version 1

    persona :admin, :tenant_admin
    persona :leaver, :member

    world timestamps: [leaver: [created_on: {30, :minute}], admin: [created_on: {0, :minute}]],
          clock: ~U[2026-03-02 09:00:00Z],
          bind: [leaver: {:user, :leaver}, admin: {:user, :admin}],
          packs: [:offboarding]

    step :find, as: :admin do
      open :people
      say "Open %{surface}.", surface: ui(:people)

      figure :people do
        mask [{:clock, width: "4rem"}, {:as_of, width: "6rem"}]
        highlight {:row, :leaver}
        frame {:table, "people"}
      end
    end

    step :deactivate, as: :admin do
      row_action "people.deactivate", confirm: false, on: :leaver
      say "Choose %{action}.", action: ui({:row_action, "people.deactivate"})
      note :warning, "They are sent to sign in."
      expect audit: true, one_correlation: true, trace: [:handle_event, {:ash_action, :deactivate}]
      expect record: {:leaver, lifecycle_status: :inactive}
    end

    step :dead, as: :leaver do
      open :home
      expect lands_on: :sign_in
      say "They are sent to sign in."
    end
  end
  """

  # Each is one change to `@journey`; each must change the hash.
  @changes [
    version: {"version 1", "version 2"},
    kind: {"kind :how_to", "kind :tutorial"},
    title: {~s(title "Revoke access"), ~s(title "Revoke someone's access")},
    narration: {~s(say "Open %{surface}."), ~s(say "Go to %{surface}.")},
    note: {"note :warning", "note :tip"},
    locales: {"locales [:en, :fr]", "locales [:en]"},
    metadata: {~s(controls: ["C-1"]), ~s(controls: ["C-2"])},
    persona_role: {"persona :leaver, :member", "persona :leaver, :guest"},
    pack: {"packs: [:offboarding]", "packs: [:offboarding, :extra]"},
    clock: {"~U[2026-03-02 09:00:00Z]", "~U[2026-03-02 10:00:00Z]"},
    offset: {"{30, :minute}", "{31, :minute}"},
    mask_width: {~s(width: "6rem"), ~s(width: "7rem")},
    highlight: {", highlight: {:row, :leaver}", ""},
    confirm: {"on: :leaver\n", "on: :leaver, confirm: true\n"},
    trace: {"[:handle_event, {:ash_action, :deactivate}]", "[{:ash_action, :deactivate}]"},
    one_correlation: {"one_correlation: true", "one_correlation: false"},
    record: {"lifecycle_status: :inactive", "lifecycle_status: :active"},
    lands_on: {"expect lands_on: :sign_in", "expect lands_on: :home"},
    step_name: {"step :dead", "step :gone"}
  ]

  defp hash_of(journey) do
    module = fresh(__MODULE__)
    assert [] = dsl_errors(do: compile(module(module, journey)))
    Info.hash(module, :sample)
  end

  test "the IR is JSON data" do
    ir = Info.ir(Offboarding, :revoke_a_leavers_access)
    assert ir |> Jason.encode!() |> Jason.decode!() == ir
  end

  test "the hash is the SHA-256 of the RFC 8785 canonical JSON of the IR" do
    ir = Info.ir(Offboarding, :revoke_a_leavers_access)
    json = Ir.canonical_json(ir)

    assert json == Jcs.encode(ir)
    assert String.starts_with?(json, ~s({"format":1,"goal":"Their sign-in stops working.","id":))
    refute json =~ ~r/[\n ]{2}/

    assert Info.hash(Offboarding, :revoke_a_leavers_access) ==
             :crypto.hash(:sha256, json) |> Base.encode16(case: :lower)
  end

  test "the hash is stable across compiles" do
    # Pinned: a change to this value is a change to every approved journey's hash.
    assert Info.hash(Offboarding, :revoke_a_leavers_access) ==
             "4b5c68a24f4163115c3c6042899f82d346df2419ed2e0aa3a8406ffc9f460ed4"

    assert hash_of(@journey) == hash_of(@journey)
  end

  test "no fixture journey's hash changes" do
    # Pinned: approved runs prove these hashes, so adding to the DSL must leave every
    # existing declaration's IR, and so its hash, as it is.
    pinned = %{
      {Offboarding, :revoke_a_leavers_access} =>
        "4b5c68a24f4163115c3c6042899f82d346df2419ed2e0aa3a8406ffc9f460ed4",
      {Offboarding, :remove_a_person} =>
        "198e5f42dd483933e4fa56272a11dc3f2a5d8b70ffcd87a0ce1a99b2e36a5151",
      {AshJourneys.Test.RegionalOffboarding, :revoke_a_leavers_access} =>
        "4b5c68a24f4163115c3c6042899f82d346df2419ed2e0aa3a8406ffc9f460ed4",
      {AshJourneys.Test.UnmappedRegionalOffboarding, :revoke_a_leavers_access} =>
        "4b5c68a24f4163115c3c6042899f82d346df2419ed2e0aa3a8406ffc9f460ed4",
      {AshJourneys.Test.TeamJourneys, :create_and_rename_a_team} =>
        "101a82113b7f673f4796f99874854ad5592d9e36e575939b13b954daec360823",
      {AshJourneys.Test.ProcessJourneys, :close_an_account} =>
        "12f24fa4be9f91d20ef3c420c34bead415efb06677839ce54a04734a9135e2c5"
    }

    modules = pinned |> Map.keys() |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    hashes =
      for module <- modules, journey <- Info.journeys(module), into: %{} do
        {{module, journey.name}, Info.hash(module, journey.name)}
      end

    assert hashes == pinned
  end

  @forms """
  journey :sample do
    version 1
    kind :how_to
    title "Create a team"
    goal "It exists."
    outcome "It exists."
    locales [:en]
    persona :admin, :tenant_admin

    step :create, as: :admin do
      open :teams
      fill "form.create", name: "Platform", code: "PLT"
      say "Fill in %{name} on %{step}.", name: ui({:field, "form.create", :name}), step: ui({:step, "form.create", "basics"})
      figure :basics, frame: {:form, "form.create"}
      next_step "form.create"
      back "form.create"
      next_step "form.create"
      submit "form.create", as: :team
    end

    step :find, as: :admin do
      search "teams", "Plat"
      open_row "teams", on: :team
      say "Find it in %{section} and choose %{open}.", section: ui({:section, "all"}), open: ui({:primary_action, "teams"})
      expect shows: [{:section, "all"}, {:field, "all", :name}]
      figure :found, frame: {:section, "all"}
    end
  end
  """

  # Each is one change to `@forms` (`:team` renamed everywhere it appears); each must
  # change the hash.
  @form_changes [
    fill_value: {~s|name: "Platform"|, ~s|name: "Core"|},
    fill_field: {~s|code: "PLT"|, ~s|lead: "PLT"|},
    step_label: {~s|"form.create", "basics"|, ~s|"form.create", "details"|},
    form_frame: {~s|frame: {:form, "form.create"}|, ~s|frame: {:form, "form.update"}|},
    walk: {~s|back "form.create"\n    next_step|, ~s|next_step "form.create"\n    back|},
    bind: {":team\n", ":crew\n"},
    search: {~s|"teams", "Plat"|, ~s|"teams", "Core"|},
    shows: {~s|[{:section, "all"}, {:field, "all", :name}]|, ~s|[{:section, "all"}]|},
    section_frame: {~s|:found, frame: {:section, "all"}|, ~s|:found, frame: :page|},
    primary_action: {~s|open: ui({:primary_action, "teams"})|, ~s|open: ui(:teams)|}
  ]

  for {name, {from, to}} <- @form_changes do
    test "a change to a form step's #{name} changes the hash" do
      {from, to} = {unquote(from), unquote(to)}
      assert @forms =~ from
      changed = String.replace(@forms, from, to, global: unquote(name) == :bind)
      assert hash_of(changed) != hash_of(@forms)
    end
  end

  test "an expect node keeps its shape: shows are a node of their own" do
    plain =
      String.replace(
        @journey,
        "expect lands_on: :sign_in",
        "expect lands_on: :sign_in, shows: []"
      )

    assert hash_of(plain) == hash_of(@journey)
  end

  test "the hash does not depend on how the declaration is spelled or where it lives" do
    assert hash_of(@respelled) == hash_of(@journey)
  end

  for {name, {from, to}} <- @changes do
    test "a change to the #{name} changes the hash" do
      {from, to} = {unquote(from), unquote(to)}
      assert @journey =~ from
      assert hash_of(String.replace(@journey, from, to, global: false)) != hash_of(@journey)
    end
  end

  test "a step's surface is the one its persona is on" do
    steps = Info.ir(Offboarding, :revoke_a_leavers_access)["steps"]

    assert Enum.map(steps, &{&1["name"], &1["as"], &1["surface"]}) == [
             {"leaver_is_signed_in", "leaver", "home"},
             {"find_the_person", "admin", "people"},
             {"deactivate", "admin", "people"},
             {"their_session_is_dead", "leaver", "home"}
           ]

    [_, _, deactivate, _] = steps

    assert %{"type" => "row_action", "id" => "people.deactivate", "surface" => "people"} =
             hd(deactivate["body"])

    assert %{"action" => %{"type" => "row_action", "surface" => "people"}} =
             hd(deactivate["narration"])["bindings"]
  end

  test "the world's offsets are seconds after its clock" do
    assert %{
             "clock" => "2026-03-02T09:00:00Z",
             "bind" => %{"leaver" => ["user", "leaver@example.com"]},
             "timestamps" => %{
               "admin" => %{"created_on" => 0},
               "leaver" => %{"created_on" => 1800}
             }
           } = Info.ir(Offboarding, :revoke_a_leavers_access)["world"]
  end
end
