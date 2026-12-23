defmodule AshJourneys.RunEvidenceTest do
  use ExUnit.Case, async: true

  alias AshJourneys.Manifest
  alias AshJourneys.Manifest.Measurement
  alias AshJourneys.RunEvidence
  alias AshJourneys.Test.Runs

  @tree "fedcba9876543210fedcba9876543210fedcba98"
  # Token-shaped values, built here so no source line holds one.
  @jwt [~s({"alg":"HS256"}), ~s({"sub":"fixture-user"}), "fixture-signature-bytes"]
       |> Enum.map_join(".", &Base.url_encode64(&1, padding: false))
  @api_key Enum.join(["sk", "live", "Fixture0NotASecret12345"], "_")
  @keys ~w(capture tree stack snapshot interactions expectations audit a11y)

  setup do
    declared = Runs.declared()
    rasters = Runs.rasters(declared, "revoke_a_leavers_access")
    plain = Runs.manifest(declared, "ci-1", "revoke_a_leavers_access", "en", rasters)
    %{plain: plain, captured: captured(plain)}
  end

  # The fixture run, as a run that captured evidence of every step.
  defp captured(%Manifest{} = manifest) do
    steps =
      Enum.map(manifest.steps, fn step ->
        figures =
          Enum.map(
            step.figures,
            &%{&1 | a11y: Measurement.text("surface", "- heading \"Users\"")}
          )

        %{
          step
          | figures: figures,
            snapshot: %{
              "url" => Measurement.url("http://127.0.0.1:4000/app/users?q=dana"),
              "a11y" => Measurement.text("surface", "- heading \"Users\" [level=1]"),
              "data_model" => Measurement.data_model("users", %{"records" => [%{"id" => "u1"}]})
            },
            interactions: [
              %{"node" => 0, "type" => "open", "surface" => "people", "status" => "performed"}
            ],
            expectations: [%{"node" => 1, "type" => "expect", "status" => "passed"}],
            audit: [
              %{
                "resource" => "MyApp.User",
                "action" => "deactivate",
                "record" => "u1",
                "status" => "measured",
                "rows" => ["a1"]
              }
            ]
        }
      end)

    %{
      manifest
      | capture: Manifest.capture_kinds(),
        tree: %{commit: manifest.commit, id: @tree, clean: true},
        stack: "ca",
        steps: steps
    }
  end

  defp json_keys(json) do
    for {key, value} <- json,
        nested <- [key | nested_keys(value)],
        uniq: true,
        do: nested
  end

  defp nested_keys(%{} = map), do: json_keys(map)
  defp nested_keys(list) when is_list(list), do: Enum.flat_map(list, &nested_keys/1)
  defp nested_keys(_value), do: []

  describe "the manifest's new keys are optional" do
    test "a run that captures nothing writes none of them, byte for byte as before", %{
      plain: plain
    } do
      json = Manifest.to_json(plain)
      assert json_keys(json) -- @keys == json_keys(json)
      assert {:ok, ^plain} = Manifest.decode(Manifest.encode(plain))
    end

    test "a capturing run round-trips every key", %{captured: captured} do
      bytes = Manifest.encode(captured)
      assert {:ok, ^captured} = Manifest.decode(bytes)
      assert Manifest.encode(captured) == bytes
      assert Enum.all?(@keys, &(&1 in json_keys(Manifest.to_json(captured))))
    end
  end

  describe "a manifest with a bad capture does not read" do
    defp step_json(captured, fun) do
      json = Manifest.to_json(captured)
      [step | rest] = json["steps"]
      %{json | "steps" => [fun.(step) | rest]}
    end

    test "a measured snapshot over the bound", %{captured: captured} do
      big = String.duplicate("a ", div(Measurement.max_bytes(), 2) + 1)

      json =
        step_json(captured, &put_in(&1, ["snapshot", "a11y", "text"], big))

      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "manifest.steps[0].snapshot.a11y: measured at"
      assert problem =~ "never cut"
    end

    test "a measured snapshot holding a token", %{captured: captured} do
      json = step_json(captured, &put_in(&1, ["snapshot", "a11y", "text"], "token " <> @jwt))
      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "holds a token-shaped value" and problem =~ "jwt"

      json =
        step_json(
          captured,
          &put_in(&1, ["snapshot", "data_model", "value"], %{"api_token" => "plain"})
        )

      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "secret_key"

      # An unmeasured value's detail, and an audit entry's, may hold none either.
      unmeasured = %{"status" => "unmeasured", "reason" => "errored", "detail" => "got " <> @jwt}
      json = step_json(captured, &put_in(&1, ["snapshot", "a11y"], unmeasured))
      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "snapshot.a11y.detail: holds a token-shaped value" and problem =~ "jwt"

      audit = %{
        "resource" => "R",
        "action" => "a",
        "record" => "1",
        "status" => "unmeasured",
        "reason" => "not_recorded",
        "detail" => "got " <> @jwt
      }

      json = step_json(captured, &Map.put(&1, "audit", [audit]))
      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "audit[0].detail"
    end

    test "an unmeasured value's detail is redacted and kept short" do
      assert %{"detail" => "could not read [redacted]"} =
               Measurement.unmeasured("errored", "could not read " <> @jwt)

      %{"detail" => detail} = Measurement.unmeasured("errored", String.duplicate("y", 5_000))
      assert String.ends_with?(detail, " (cut)")
      assert String.length(detail) == 1_000 + 6
    end

    test "an unmeasured value without a known reason", %{captured: captured} do
      json =
        step_json(
          captured,
          &put_in(&1, ["snapshot", "a11y"], %{"status" => "unmeasured", "reason" => "oops"})
        )

      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "snapshot.a11y.reason: expected one of too_large"

      json = step_json(captured, &put_in(&1, ["snapshot", "a11y"], %{"text" => "x"}))
      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "expected a measurement"
    end

    test "an operated run that captured", %{captured: captured} do
      operated = %{
        captured
        | environment: :operated,
          steps: Enum.map(captured.steps, &%{&1 | figures: []})
      }

      assert {:error, problems} = Manifest.from_json(Manifest.to_json(operated))
      assert Enum.any?(problems, &(&1 =~ "an :operated run captures no snapshot"))
    end

    test "a tree with a short SHA, and a capture list out of order", %{captured: captured} do
      json = Manifest.to_json(%{captured | tree: %{commit: "abc123", id: @tree, clean: true}})
      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "manifest.tree.commit: expected a full lowercase hex SHA"

      json = Manifest.to_json(%{captured | capture: ["url", "a11y", "nope"]})
      assert {:error, problems} = Manifest.from_json(json)
      assert Enum.any?(problems, &(&1 =~ ~s("nope" is not one of)))
      assert Enum.any?(problems, &(&1 =~ "sorted list"))
    end

    test "an interaction through an anchor records the anchor and its effect", %{
      captured: captured
    } do
      sorted = %{
        "node" => 1,
        "type" => "sort",
        "surface" => "assets",
        "anchor" => "assets.sort.name",
        "status" => "performed",
        "effect" => %{
          "kind" => "state",
          "path" => "/query/sort",
          "before" => "null",
          "after" => ~s({"dir":"desc","field":"name"})
        }
      }

      back = %{
        "node" => 2,
        "type" => "back",
        "surface" => "assets",
        "anchor" => "assets.history",
        "status" => "performed",
        "effect" => %{"kind" => "restored", "before" => "", "after" => "/assets"}
      }

      json = step_json(captured, &put_in(&1, ["interactions"], [sorted, back]))
      assert {:ok, manifest} = Manifest.from_json(json)
      assert hd(manifest.steps).interactions == [sorted, back]
      assert Manifest.from_json(Manifest.to_json(manifest)) == {:ok, manifest}

      for {effect, message} <- [
            {%{"kind" => "moved", "after" => "x"}, "effect.kind: expected state, revealed"},
            {%{"kind" => "state"}, "effect.after"},
            {%{"kind" => "state", "after" => 2}, "effect.after: expected a string"},
            {%{"kind" => "state", "after" => "x", "seen" => "y"}, "effect"},
            {"state", "effect: expected an object"}
          ] do
        json =
          step_json(captured, &put_in(&1, ["interactions"], [%{sorted | "effect" => effect}]))

        assert {:error, [problem]} = Manifest.from_json(json)
        assert problem =~ message
      end
    end

    test "a pressed act is an interaction that names the act", %{captured: captured} do
      pressed = %{
        "node" => 1,
        "type" => "press",
        "surface" => "review",
        "act" => "approve",
        "record" => "p1",
        "status" => "performed",
        "effect" => %{"kind" => "landed", "before" => "/review", "after" => "/queue"}
      }

      json = step_json(captured, &put_in(&1, ["interactions"], [pressed]))
      assert {:ok, manifest} = Manifest.from_json(json)
      assert hd(manifest.steps).interactions == [pressed]
    end

    test "an interaction, expectation or audit entry of no known shape", %{captured: captured} do
      json =
        step_json(
          captured,
          &put_in(&1, ["interactions"], [%{"node" => 0, "type" => "open", "status" => "ok"}])
        )

      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "interactions[0].status: expected performed or failed"

      json =
        step_json(
          captured,
          &put_in(&1, ["expectations"], [
            %{"node" => -1, "type" => "expect", "status" => "passed"}
          ])
        )

      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "expectations[0].node"

      audit = hd(Manifest.to_json(captured)["steps"])["audit"] |> hd()

      json = step_json(captured, &put_in(&1, ["audit"], [%{audit | "rows" => []}]))
      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "a non-empty list of row ids"

      unmeasured =
        audit |> Map.delete("rows") |> Map.merge(%{"status" => "unmeasured", "reason" => "x"})

      json = step_json(captured, &put_in(&1, ["audit"], [unmeasured]))
      assert {:error, [problem]} = Manifest.from_json(json)
      assert problem =~ "audit[0].reason"

      fine = Map.put(unmeasured, "reason", "not_recorded")
      assert {:ok, _} = Manifest.from_json(step_json(captured, &put_in(&1, ["audit"], [fine])))
    end
  end

  describe "measurements" do
    test "token-shaped values are redacted, and ids, digests and words are not" do
      text =
        "jwt #{@jwt} key #{@api_key} " <>
          "Authorization: Bearer abcdefABCDEF0123456789xyz " <>
          "opaque Zm9vYmFyQmF6UXV4MTIzNDU2Nzg5MGFiY2RlZg== " <>
          "id 0b6f7c1e-3d5a-4f8e-9c2b-1a2b3c4d5e6f digest " <>
          String.duplicate("ab12", 16) <> " dana@example.com Mar 2, 2026"

      {redacted, count} = Measurement.redact(text)
      assert count == 4
      refute redacted =~ "eyJ"
      refute redacted =~ @api_key
      refute redacted =~ "Zm9vYmFy"
      assert redacted =~ "0b6f7c1e-3d5a-4f8e-9c2b-1a2b3c4d5e6f"
      assert redacted =~ String.duplicate("ab12", 16)
      assert redacted =~ "dana@example.com Mar 2, 2026"
      assert Measurement.secrets(redacted) == []
      assert Measurement.secrets(text) == [:api_key, :bearer, :high_entropy, :jwt]
    end

    test "a data model's secret keys are redacted whatever their value" do
      {value, count} =
        Measurement.redact_value(%{
          "records" => [%{"name" => "Dana", "password" => "hunter2", "csrf_token" => "x"}],
          "token_count" => "3"
        })

      assert count == 2

      assert value["records"] == [
               %{"name" => "Dana", "password" => "[redacted]", "csrf_token" => "[redacted]"}
             ]

      assert value["token_count"] == "3"
      assert Measurement.secrets(value) == []
    end

    test "a value over the bound is unmeasured, never cut" do
      big = String.duplicate("x", Measurement.max_bytes() + 1)

      assert %{"status" => "unmeasured", "reason" => "too_large", "detail" => detail} =
               Measurement.text("surface", big)

      assert detail =~ "over the bound"

      assert %{"status" => "unmeasured", "reason" => "too_large"} =
               Measurement.data_model("s", %{"v" => big})

      assert %{"status" => "measured"} =
               Measurement.text("surface", String.duplicate("x", Measurement.max_bytes()))
    end

    test "a url keeps its path and query, never its host" do
      assert Measurement.url("https://example.com:4000/app/users?q=1") ==
               %{"status" => "measured", "path" => "/app/users?q=1"}

      assert Measurement.url("http://127.0.0.1") == %{"status" => "measured", "path" => "/"}
    end

    test "absent, unmeasured, empty and measured are told apart" do
      assert Measurement.presence(nil) == :absent
      assert Measurement.presence(Measurement.unmeasured("errored", "boom")) == :unmeasured
      assert Measurement.presence(Measurement.text("surface", "  ")) == :empty
      assert Measurement.presence(Measurement.data_model("s", %{"records" => []})) == :empty
      assert Measurement.presence([]) == :empty
      assert Measurement.presence(Measurement.text("surface", "- heading")) == :measured
      assert Measurement.presence(Measurement.data_model("s", %{"records" => [1]})) == :measured
    end
  end

  describe "classify/1" do
    test "a clean first attempt that captured is evidence", %{captured: captured} do
      assert %{evidence?: true, reasons: [], steps: steps, key: key} =
               RunEvidence.classify(captured)

      assert key == %{
               run_id: "ci-1",
               journey: "revoke_a_leavers_access",
               locale: "en",
               attempt: 1
             }

      assert Enum.all?(steps, &(&1.class == :evidence and &1.attempt == 1))
      assert Enum.all?(steps, &(&1.measured["a11y"] == :measured))
      assert length(RunEvidence.evidence_steps(captured)) == length(steps)
    end

    test "a step that passed after a retry is flaky, never evidence, and the run is kept as not evidence",
         %{captured: captured} do
      [first | rest] = captured.steps
      flaky = %{captured | steps: [%{first | attempts: 2} | rest]}

      assert %{evidence?: false, reasons: reasons, steps: [step | _]} =
               RunEvidence.classify(flaky)

      assert %{class: :flaky, attempt: 2} = step
      assert [{:flaky, message}] = reasons
      assert message =~ "#{first.name} (attempt 2)"
      assert RunEvidence.evidence_steps(flaky) == []
    end

    test "a step that passed after a retry inside it is flaky, never evidence", %{
      captured: captured
    } do
      [first | rest] = captured.steps
      retry = %{"kind" => "navigation", "app" => "main", "reason" => "net::ERR_EMPTY_RESPONSE"}
      flaky = %{captured | steps: [%{first | retries: [retry]} | rest]}

      assert %{evidence?: false, reasons: reasons, steps: [step | _]} =
               RunEvidence.classify(flaky)

      assert %{class: :flaky, attempt: 1, retries: 1} = step
      assert [{:flaky, message}] = reasons
      assert message =~ "#{first.name} (attempt 1, 1 retry inside it)"
      assert RunEvidence.evidence_steps(flaky) == []

      # A step that failed after a retry is retried, not evidence of a failure.
      failed = %{flaky | steps: [%{first | retries: [retry], status: :failed} | rest]}
      assert %{steps: [%{class: :retried} | _]} = RunEvidence.classify(failed)

      # The retry survives the manifest's bytes.
      assert {:ok, read} = flaky |> Manifest.encode() |> Manifest.decode()
      assert [%{retries: [^retry]} | _] = read.steps
    end

    test "a step's retries carry their kind and no token-shaped reason", %{captured: captured} do
      [first | rest] = captured.steps

      for {retry, problem} <- [
            {%{"kind" => "reload", "app" => "main", "reason" => "x"}, ".kind: expected"},
            {%{"kind" => "navigation", "app" => "main"}, ".reason: missing"},
            {%{"kind" => "boot", "app" => "main", "reason" => "token " <> @jwt},
             ".reason: holds a token-shaped value (jwt)"}
          ] do
        bytes = Manifest.encode(%{captured | steps: [%{first | retries: [retry]} | rest]})
        assert {:error, problems} = Manifest.decode(bytes)
        assert Enum.any?(problems, &(&1 =~ problem)), inspect(problems)
      end
    end

    test "a step that did not pass records what the page showed, and reads it back", %{
      captured: captured
    } do
      [first | rest] = captured.steps

      failure = %{
        "screenshot" => Measurement.file("01-open.failure.png", "png bytes"),
        "a11y" => Measurement.text("page", "- heading \"Not found\""),
        "url" => Measurement.url("http://127.0.0.1:4000/app/users")
      }

      failed = %{
        captured
        | status: :failed,
          steps: [%{first | status: :failed, failure: failure} | rest]
      }

      assert {:ok, read} = failed |> Manifest.encode() |> Manifest.decode()
      assert [%{failure: ^failure} | _] = read.steps

      # With no page, each value is unmeasured, and still recorded.
      no_page = Map.new(failure, fn {key, _} -> {key, Measurement.unmeasured("no_page")} end)
      errored = %{failed | steps: [%{first | status: :errored, failure: no_page} | rest]}

      assert {:ok, %{steps: [%{failure: ^no_page} | _]}} =
               errored |> Manifest.encode() |> Manifest.decode()

      # A passed step records none, a screenshot is a file name, and every key is there.
      for {step, problem} <- [
            {%{first | failure: failure}, ".failure: recorded for a step that passed"},
            {%{
               first
               | status: :failed,
                 failure: %{
                   failure
                   | "screenshot" => %{
                       "status" => "measured",
                       "file" => "../x.png",
                       "sha256" => String.duplicate("a", 64)
                     }
                 }
             }, ".screenshot.file: expected a file name"},
            {%{first | status: :failed, failure: Map.delete(failure, "a11y")}, ".a11y: missing"}
          ] do
        bytes = Manifest.encode(%{captured | steps: [step | rest]})
        assert {:error, problems} = Manifest.decode(bytes)
        assert Enum.any?(problems, &(&1 =~ problem)), inspect(problems)
      end
    end

    test "a later attempt of the run, or a run that errored, is not evidence", %{
      captured: captured
    } do
      assert %{evidence?: false, reasons: [{:retried, _}], key: %{attempt: 2}} =
               RunEvidence.classify(%{captured | retries: 1})

      assert %{evidence?: false, reasons: [{:errored, _}]} =
               RunEvidence.classify(%{captured | status: :errored})
    end

    test "a run that captured nothing is not evidence", %{plain: plain} do
      assert %{evidence?: false, reasons: reasons, steps: steps} = RunEvidence.classify(plain)
      assert {:not_captured, _} = List.keyfind(reasons, :not_captured, 0)
      assert Enum.all?(steps, fn step -> Enum.all?(step.measured, &(elem(&1, 1) == :absent)) end)
    end

    test "an unknown or dirty tree is refused as evidence", %{captured: captured} do
      for tree <- [
            nil,
            %{commit: nil, id: @tree, clean: true},
            %{commit: "0123456", id: @tree, clean: true},
            %{commit: captured.commit, id: nil, clean: true},
            %{commit: @tree, id: @tree, clean: true},
            %{commit: captured.commit, id: @tree, clean: nil}
          ] do
        assert %{evidence?: false, reasons: [{:unknown_tree, _}]} =
                 RunEvidence.classify(%{captured | tree: tree}),
               "tree #{inspect(tree)}"
      end

      assert %{evidence?: false, reasons: [{:dirty_tree, _}]} =
               RunEvidence.classify(%{captured | tree: %{captured.tree | clean: false}})
    end

    test "an unmeasured or missing snapshot reads as such, never as empty", %{captured: captured} do
      [first, second | rest] = captured.steps

      first = %{
        first
        | snapshot: %{first.snapshot | "a11y" => Measurement.unmeasured("errored", "closed")}
      }

      second = %{second | snapshot: nil, interactions: nil, expectations: nil, audit: nil}

      %{steps: [one, two | _]} =
        RunEvidence.classify(%{captured | steps: [first, second | rest]})

      assert one.measured["a11y"] == :unmeasured
      assert one.measured["data_model"] == :measured
      assert Enum.all?(two.measured, &(elem(&1, 1) == :absent))
    end
  end
end
