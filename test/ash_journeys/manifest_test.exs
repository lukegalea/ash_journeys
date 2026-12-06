defmodule AshJourneys.ManifestTest do
  use ExUnit.Case, async: true

  alias AshJourneys.Manifest
  alias AshJourneys.Test.Runs

  setup context do
    declared = Runs.declared()
    rasters = Runs.rasters(declared, "revoke_a_leavers_access")
    manifest = Runs.manifest(declared, "ci-1", "revoke_a_leavers_access", "en", rasters)
    %{root: Runs.root(context), manifest: manifest, json: Manifest.to_json(manifest)}
  end

  test "write!/2 and read/1 round-trip every field", %{root: root, manifest: manifest} do
    path = Manifest.write!(manifest, root)
    assert Path.basename(path) == "manifest.json"
    assert {:ok, ^manifest} = Manifest.read(path)
  end

  test "the file is pretty JSON with sorted keys, so its diff shows only what changed", %{
    manifest: manifest
  } do
    bytes = Manifest.encode(manifest)
    assert String.ends_with?(bytes, "}\n")
    keys = Regex.scan(~r/^  "(\w+)":/m, bytes) |> Enum.map(&List.last/1)
    assert keys == Enum.sort(keys)
    assert Manifest.encode(manifest) == bytes
  end

  test "records what the run and each step need", %{manifest: manifest} do
    assert %{name: "chromium", version: _, executable: _} = manifest.browser
    assert manifest.environment == :test

    step = Enum.find(manifest.steps, &(&1.name == "deactivate"))

    assert %{actor: "admin", attempts: 1, cursor: %{from: _, to: _}, correlation_id: "corr-2"} =
             step

    assert [%{name: "deactivated", settled: true, file_sha256: _, raster_sha256: _}] =
             step.figures
  end

  describe "read/1 never reads a bad manifest as a manifest" do
    test "a missing file", %{root: root} do
      assert {:error, [problem]} = Manifest.read(Path.join(root, "manifest.json"))
      assert problem =~ "no manifest"
    end

    test "bytes that are not JSON, or not an object" do
      assert {:error, ["manifest: not JSON" <> _]} = Manifest.decode("{\"format\": 1,")
      assert {:error, ["manifest: expected a JSON object"]} = Manifest.decode("[]")
      assert {:error, ["manifest: expected a JSON object"]} = Manifest.from_json("1")
    end

    test "another format", %{json: json} do
      assert {:error, ["manifest.format: expected 2, got 1"]} =
               Manifest.from_json(%{json | "format" => 1})

      assert {:error, ["manifest.format: missing"]} =
               Manifest.from_json(Map.delete(json, "format"))
    end

    test "every missing field, with its path", %{json: json} do
      assert {:error, problems} =
               Manifest.from_json(Map.drop(json, ["commit", "browser", "status"]))

      assert "manifest.commit: missing" in problems
      assert "manifest.browser: missing" in problems
      assert "manifest.status: missing" in problems

      step = json["steps"] |> hd() |> Map.delete("attempts")

      assert {:error, ["manifest.steps[0].attempts: missing"]} =
               Manifest.from_json(%{json | "steps" => [step | tl(json["steps"])]})
    end

    test "unknown keys", %{json: json} do
      assert {:error, ["manifest.retried: unknown key"]} =
               Manifest.from_json(Map.put(json, "retried", true))
    end

    test "values of the wrong kind", %{json: json} do
      cases = [
        {"status", "green", "manifest.status: expected one of errored, failed, passed"},
        {"environment", "prod", "manifest.environment: expected one of operated, staging, test"},
        {"declaration_hash", "abc", "manifest.declaration_hash: expected a sha256"},
        {"retries", -1, "manifest.retries: expected an integer >= 0"},
        {"version", 0, "manifest.version: expected an integer >= 1"},
        {"steps", %{}, "manifest.steps: expected a list"},
        {"browser", %{"name" => "chromium", "version" => "1"},
         "manifest.browser.executable: missing"}
      ]

      for {key, value, expected} <- cases do
        assert {:error, [problem]} = Manifest.from_json(%{json | key => value})
        assert String.starts_with?(problem, expected), "#{key}: #{problem}"
      end
    end

    test "a step or figure that is malformed", %{json: json} do
      [first, second | rest] = json["steps"]
      [figure] = second["figures"]

      bad = [
        {%{first | "status" => "unmeasured"}, "manifest.steps[0].status: expected one of"},
        {%{first | "attempts" => 0}, "manifest.steps[0].attempts: expected an integer >= 1"},
        {%{first | "cursor" => %{"from" => 5, "to" => 2}},
         "manifest.steps[0].cursor: from (5) is after to (2)"},
        {%{first | "span_ids" => [""]},
         "manifest.steps[0].span_ids[0]: expected a non-empty string"}
      ]

      for {step, expected} <- bad do
        assert {:error, [problem]} =
                 Manifest.from_json(%{json | "steps" => [step, second | rest]})

        assert String.starts_with?(problem, expected), problem
      end

      bad_figures = [
        {%{figure | "file" => "../escape.png"},
         "manifest.steps[1].figures[0].file: expected a plain file name"},
        {%{figure | "file" => "sub/figure.png"},
         "manifest.steps[1].figures[0].file: expected a plain file name"},
        {%{figure | "file" => ".hidden.png"},
         "manifest.steps[1].figures[0].file: expected a plain file name"},
        {%{figure | "file_sha256" => nil},
         "manifest.steps[1].figures[0].file_sha256: expected a sha256"},
        {%{figure | "settled" => "yes"},
         "manifest.steps[1].figures[0].settled: expected a boolean"},
        {%{figure | "highlight" => %{"x" => 0, "y" => 0, "width" => 0, "height" => 4}},
         "manifest.steps[1].figures[0].highlight.width: expected a number > 0"}
      ]

      for {figure, expected} <- bad_figures do
        step = %{second | "figures" => [figure]}
        assert {:error, [problem]} = Manifest.from_json(%{json | "steps" => [first, step | rest]})
        assert String.starts_with?(problem, expected), problem
      end
    end

    test "an :operated run with figures: figures come only from a seeded world", %{json: json} do
      clock = %{"started_at" => "2026-12-02T09:00:00Z", "finished_at" => "2026-12-02T09:04:00Z"}
      operated = json |> Map.merge(clock) |> Map.put("environment", "operated")

      assert {:error, [problem]} = Manifest.from_json(operated)
      assert problem =~ "an :operated run records no figures"

      no_figures = Enum.map(json["steps"], &%{&1 | "figures" => []})

      assert {:ok, %{environment: :operated}} =
               Manifest.from_json(%{operated | "steps" => no_figures})
    end

    test "an :operated run without its clock: it is dated by its deployment", %{json: json} do
      no_figures = Enum.map(json["steps"], &%{&1 | "figures" => []})

      assert {:error, [problem]} =
               Manifest.from_json(%{json | "environment" => "operated", "steps" => no_figures})

      assert problem =~ "an :operated run records started_at and finished_at"
    end
  end

  describe "a step's tour check" do
    test "is optional: a manifest without it reads, and writes none", %{json: json} do
      refute Enum.any?(json["steps"], &Map.has_key?(&1, "tour_checked"))
      assert {:ok, manifest} = Manifest.from_json(json)
      assert Enum.all?(manifest.steps, &(&1.tour_checked == nil))
      refute Manifest.encode(manifest) =~ "tour_checked"
    end

    test "round-trips true and false", %{root: root, manifest: manifest} do
      [first | rest] = manifest.steps

      checked = %{
        manifest
        | steps: [%{first | tour_checked: true} | Enum.map(rest, &%{&1 | tour_checked: false})]
      }

      path = Manifest.write!(checked, root)
      assert {:ok, ^checked} = Manifest.read(path)

      assert [true | falses] = Enum.map(Manifest.to_json(checked)["steps"], & &1["tour_checked"])
      assert Enum.all?(falses, &(&1 == false))
    end

    test "anything but a boolean is refused, with its path", %{json: json} do
      for bad <- [nil, "true", 1, %{}] do
        json = update_in(json, ["steps", Access.at(0)], &Map.put(&1, "tour_checked", bad))
        assert {:error, [problem]} = Manifest.from_json(json)
        assert problem =~ "manifest.steps[0].tour_checked: expected a boolean"
      end
    end
  end

  describe "the run clock" do
    @started ~U[2026-12-02 09:00:00.123456Z]
    @finished ~U[2026-12-02 09:04:30.000000Z]

    test "is optional: a manifest without it reads, and writes no clock", %{json: json} do
      refute Map.has_key?(json, "started_at") or Map.has_key?(json, "finished_at")
      assert {:ok, %{started_at: nil, finished_at: nil} = manifest} = Manifest.from_json(json)
      refute Manifest.encode(manifest) =~ "started_at"
      refute Manifest.encode(manifest) =~ "finished_at"
    end

    test "round-trips as ISO 8601 in UTC", %{root: root, manifest: manifest} do
      clocked = %{manifest | started_at: @started, finished_at: @finished}
      path = Manifest.write!(clocked, root)
      assert {:ok, ^clocked} = Manifest.read(path)

      assert %{
               "started_at" => "2026-12-02T09:00:00.123456Z",
               "finished_at" => "2026-12-02T09:04:30.000000Z"
             } = Manifest.to_json(clocked)
    end

    test "is written whole: one end without the other is refused", %{json: json} do
      assert {:error, [problem]} =
               Manifest.from_json(Map.put(json, "started_at", "2026-12-02T09:00:00Z"))

      assert problem =~ "manifest.finished_at: missing"

      assert {:error, [problem]} =
               Manifest.from_json(Map.put(json, "finished_at", "2026-12-02T09:00:00Z"))

      assert problem =~ "manifest.started_at: missing"
    end

    test "a run that finishes before it starts is refused", %{json: json} do
      clock = %{"started_at" => "2026-12-02T09:05:00Z", "finished_at" => "2026-12-02T09:00:00Z"}
      assert {:error, [problem]} = Manifest.from_json(Map.merge(json, clock))
      assert problem =~ "manifest.finished_at: 2026-12-02T09:00:00Z is before started_at"
    end

    test "a time that is not ISO 8601 with an offset, or null, is refused", %{json: json} do
      for bad <- ["2026-12-02T09:00:00", "yesterday", "", nil, 1_764_666_000] do
        clock = %{"started_at" => bad, "finished_at" => "2026-12-02T09:00:00Z"}
        assert {:error, [problem]} = Manifest.from_json(Map.merge(json, clock))

        assert problem =~
                 "manifest.started_at: expected an ISO 8601 date and time with an offset"
      end
    end

    test "an offset other than UTC reads as the same instant in UTC", %{json: json} do
      clock = %{
        "started_at" => "2026-12-02T04:00:00-05:00",
        "finished_at" => "2026-12-02T09:01:00Z"
      }

      assert {:ok, %{started_at: ~U[2026-12-02 09:00:00Z]}} =
               Manifest.from_json(Map.merge(json, clock))
    end
  end
end
