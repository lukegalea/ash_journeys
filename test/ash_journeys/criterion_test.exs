defmodule AshJourneys.CriterionTest do
  use ExUnit.Case, async: true

  alias AshJourneys.{Approval, Criterion, Lock}
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"

  setup context do
    root = Runs.root(context)
    declared = Runs.declared()
    Runs.write!(root, declared, "ci-1", @journey, "en")
    {:ok, _} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
    %{root: root, declared: declared, opts: [root: root, declared: {:ok, declared}]}
  end

  defp named(journey, extra \\ %{}),
    do: Map.merge(%{"id" => "item/AC-#{journey}", "version" => 2, "journey" => journey}, extra)

  describe "journey?/1" do
    test "a criterion naming a journey is one; any other is not" do
      assert Criterion.journey?(%{"journey" => @journey})
      refute Criterion.journey?(%{"journey" => ""})
      refute Criterion.journey?(%{"observe" => [%{"type" => "test"}]})
    end
  end

  describe "named journeys" do
    test "an approved run that proves the journey now is met", %{opts: opts} do
      assert [entry] = Criterion.entries([named(@journey, %{"locales" => ["en"]})], opts)

      assert %{
               "id" => "item/AC-" <> @journey,
               "version" => 2,
               "journey" => @journey,
               "verdict" => "met",
               "reasons" => ["en: approved run ci-1 proves it"],
               "proven" => [proof]
             } = entry

      assert proof["run"] == "ci-1"
      assert proof["locale"] == "en"
      assert is_integer(proof["journey_version"])
      assert is_binary(proof["declaration_hash"])
    end

    test "a locale with no approved run is insufficient, with the reason", %{opts: opts} do
      assert [%{"verdict" => "insufficient", "reasons" => [reason]}] =
               Criterion.entries([named(@journey)], opts)

      assert reason =~ "fr: unapproved: no run is approved"
    end

    test "an undeclared journey is not_met", %{opts: opts} do
      assert [%{"verdict" => "not_met", "reasons" => ["no journey nope is declared"]}] =
               Criterion.entries([named("nope")], opts)
    end

    test "declarations or a lock that cannot be read are insufficient", %{opts: opts} do
      assert %{"verdict" => "insufficient", "reasons" => ["bad declaration"]} =
               Criterion.verdict(
                 named(@journey),
                 Keyword.put(opts, :declared, {:error, ["bad declaration"]})
               )

      assert %{"verdict" => "insufficient", "reasons" => ["no lock"]} =
               Criterion.verdict(named(@journey), Keyword.put(opts, :lock, {:error, ["no lock"]}))
    end

    test "criteria that name no journey give no entries, and read nothing" do
      assert Criterion.entries([%{"id" => "x", "observe" => []}], root: "/nonexistent") == []
    end
  end

  describe "touched journeys" do
    test "touched/2 adds a criterion per touched journey the goal does not name" do
      impact = %{
        journeys: [
          %{
            id: @journey,
            reasons: [
              %{symbol: "action:Member.revoke", change: "changed", via: ["surface:members"]}
            ]
          },
          %{id: "remove_a_person", reasons: []}
        ]
      }

      assert [named, extra] = Criterion.touched(impact, [named(@journey), %{"id" => "other"}])

      assert named["id"] == "item/AC-" <> @journey
      assert named["touched"] == ["action:Member.revoke changed (via surface:members)"]

      assert %{
               "id" => "journeys/remove_a_person",
               "version" => 1,
               "journey" => "remove_a_person",
               "touched" => []
             } =
               extra
    end

    test "a touched journey whose approved run tested another tree is insufficient", %{opts: opts} do
      opts =
        Keyword.merge(opts,
          touched: [@journey],
          tree: String.duplicate("a", 40),
          commit: String.duplicate("b", 40)
        )

      assert [
               %{
                 "id" => "journeys/" <> @journey,
                 "verdict" => "insufficient",
                 "reasons" => reasons
               }
             ] =
               Criterion.entries([], opts)

      assert Enum.any?(
               reasons,
               &(&1 =~
                   "en: touched by the change; approved run ci-1 tested tree fedcba987654, " <>
                     "not the change's aaaaaaaaaaaa (commit bbbbbbbbbbbb)")
             )
    end

    test "a touched journey with no tree to walk it on is insufficient", %{opts: opts} do
      opts = Keyword.put(opts, :touched, [@journey])

      assert [%{"verdict" => "insufficient", "reasons" => reasons}] =
               Criterion.entries([named(@journey, %{"locales" => ["en"]})], opts)

      assert [reason] = reasons
      assert reason =~ "touched by the change, and the change has no tree"
    end

    test "a touched journey whose approved run tested the change's tree is met", %{opts: opts} do
      opts =
        Keyword.merge(opts,
          touched: %{"journeys" => [%{"id" => @journey}]},
          tree: Runs.tree(),
          commit: Runs.commit()
        )

      assert [
               %{
                 "verdict" => "met",
                 "reasons" => ["en: approved run ci-1 tested the change's tree"]
               }
             ] =
               Criterion.entries([named(@journey, %{"locales" => ["en"]})], opts)
    end

    test "a squash merge keeps the tree, so the approved run still proves the change",
         %{opts: opts} do
      # The squash commit differs from the commit the run tested; its tree does not.
      opts =
        Keyword.merge(opts,
          touched: [@journey],
          tree: Runs.tree(),
          commit: String.duplicate("c", 40)
        )

      assert [%{"verdict" => "met"}] =
               Criterion.entries([named(@journey, %{"locales" => ["en"]})], opts)
    end

    test "a touched journey whose approved run recorded no CI job is insufficient",
         %{opts: opts} do
      {:ok, lock} = Lock.read(opts[:root])

      unrecorded = &Map.new(&1, fn {locale, entry} -> {locale, %{entry | ci: nil}} end)
      lock = %{lock | journeys: Map.update!(lock.journeys, @journey, unrecorded)}

      opts = Keyword.merge(opts, touched: [@journey], tree: Runs.tree(), lock: {:ok, lock})

      assert [%{"verdict" => "insufficient", "reasons" => reasons}] =
               Criterion.entries([named(@journey, %{"locales" => ["en"]})], opts)

      assert Enum.all?(reasons, &(&1 =~ "no recorded CI job" or &1 =~ "CI"))
    end

    test "the lock is read from the root when not given", %{root: root, declared: declared} do
      {:ok, lock} = Lock.read(root)
      opts = [root: root, declared: {:ok, declared}]

      assert Criterion.entries([named(@journey, %{"locales" => ["en"]})], opts) ==
               Criterion.entries(
                 [named(@journey, %{"locales" => ["en"]})],
                 Keyword.put(opts, :lock, {:ok, lock})
               )
    end
  end
end
