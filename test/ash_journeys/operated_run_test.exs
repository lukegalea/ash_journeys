defmodule AshJourneys.OperatedRunTest do
  use ExUnit.Case, async: true

  alias AshJourneys.OperatedRun
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"
  @digest "sha256:" <> String.duplicate("ab", 32)

  setup do
    declared = Runs.declared()
    ir = declared[@journey].ir
    ran = Runs.manifest(declared, "operated-1", @journey, "en", Runs.rasters(declared, @journey))

    # As a runner against a deployment records it, dated by the host's clock.
    operated = %{
      ran
      | environment: :operated,
        started_at: ~U[2026-12-02 09:00:00Z],
        finished_at: ~U[2026-12-02 09:04:00Z],
        steps:
          Enum.map(
            ran.steps,
            &%{&1 | figures: [], cursor: nil, correlation_id: nil, span_ids: []}
          )
    }

    release = %{
      commit: Runs.commit(),
      digest: @digest,
      deploy: "deploy-41",
      deployed_at: ~U[2026-12-02 08:00:00Z],
      superseded_at: nil,
      environment: "staging"
    }

    %{
      ir: ir,
      ran: ran,
      operated: operated,
      release: release,
      proof: [{"deactivate", "host-corr-1"}]
    }
  end

  defp codes(capture), do: Enum.map(capture.reasons, &elem(&1, 0))

  describe "capture/4" do
    test "a proven operated run on a live, known release is evidence of a pass", ctx do
      capture = OperatedRun.capture(ctx.operated, ctx.ir, ctx.release, ctx.proof)

      assert capture.evidence?
      assert capture.verdict == :passed
      assert capture.reasons == []
      assert capture.key == %{run_id: "operated-1", journey: @journey, locale: "en", attempt: 1}
      assert capture.window.finished_at == ~U[2026-12-02 09:04:00Z]
    end

    test "string-keyed releases read the same", ctx do
      release = Map.new(ctx.release, fn {k, v} -> {Atom.to_string(k), v} end)
      assert OperatedRun.capture(ctx.operated, ctx.ir, release, ctx.proof).evidence?
    end

    test "a run that is not operated is never this evidence", ctx do
      capture = OperatedRun.capture(ctx.ran, ctx.ir, ctx.release, ctx.proof)
      assert codes(capture) == [:not_operated]
      assert capture.verdict == :unknown
    end

    test "every missing or malformed release field is unknown, never a pass", ctx do
      for {key, bad} <- [
            commit: "abc123",
            digest: "md5:00",
            deploy: "",
            deployed_at: "yesterday",
            environment: nil
          ] do
        capture =
          OperatedRun.capture(ctx.operated, ctx.ir, %{ctx.release | key => bad}, ctx.proof)

        refute capture.evidence?, "#{key} = #{inspect(bad)} was evidence"
        assert :unknown_release in codes(capture)
        assert capture.verdict == :unknown
      end
    end

    test "a host that did not say whether the release is still live says nothing", ctx do
      capture =
        OperatedRun.capture(
          ctx.operated,
          ctx.ir,
          Map.delete(ctx.release, :superseded_at),
          ctx.proof
        )

      assert codes(capture) == [:unknown_release]
    end

    test "a release not live for the whole run", ctx do
      late = %{ctx.release | deployed_at: ~U[2026-12-02 09:01:00Z]}

      assert codes(OperatedRun.capture(ctx.operated, ctx.ir, late, ctx.proof)) == [
               :unknown_release
             ]

      replaced = %{ctx.release | superseded_at: ~U[2026-12-02 09:03:00Z]}

      assert codes(OperatedRun.capture(ctx.operated, ctx.ir, replaced, ctx.proof)) == [
               :unknown_release
             ]

      after_run = %{ctx.release | superseded_at: ~U[2026-12-02 10:00:00Z]}
      assert OperatedRun.capture(ctx.operated, ctx.ir, after_run, ctx.proof).evidence?
    end

    test "an undated run cannot say which release was live", ctx do
      undated = %{ctx.operated | started_at: nil, finished_at: nil}
      capture = OperatedRun.capture(undated, ctx.ir, ctx.release, ctx.proof)
      assert :unknown_release in codes(capture)
      assert :unproven in codes(capture)
    end

    test "the release's CI run must have passed, when the host names one", ctx do
      passed = Map.merge(ctx.release, %{ci_run: "run-7", ci_result: "success"})
      assert OperatedRun.capture(ctx.operated, ctx.ir, passed, ctx.proof).evidence?

      failed = Map.merge(ctx.release, %{ci_run: "run-7", ci_result: "failure"})

      assert codes(OperatedRun.capture(ctx.operated, ctx.ir, failed, ctx.proof)) == [
               :release_failed_ci
             ]

      no_run = Map.merge(ctx.release, %{ci_result: "success"})

      assert codes(OperatedRun.capture(ctx.operated, ctx.ir, no_run, ctx.proof)) == [
               :unknown_release
             ]
    end

    test "a run of the journey as declared at another commit", ctx do
      other = %{ctx.release | commit: String.duplicate("9", 40)}

      assert codes(OperatedRun.capture(ctx.operated, ctx.ir, other, ctx.proof)) == [
               :declaration_mismatch
             ]
    end

    test "a passing run the deployment did not prove", ctx do
      capture = OperatedRun.capture(ctx.operated, ctx.ir, ctx.release, [])
      assert codes(capture) == [:unproven]
      assert capture.verdict == :unknown
    end

    test "a retried run is not evidence", ctx do
      capture = OperatedRun.capture(%{ctx.operated | retries: 1}, ctx.ir, ctx.release, ctx.proof)
      assert :retried in codes(capture)
    end

    test "a run that failed on its first attempt is evidence of a failure", ctx do
      failed =
        ctx.operated
        |> Map.put(:status, :failed)
        |> Runs.step("deactivate", &%{&1 | status: :failed})

      capture = OperatedRun.capture(failed, ctx.ir, ctx.release, [])
      assert capture.evidence?
      assert capture.verdict == :failed
    end

    test "an errored run reached no verdict", ctx do
      capture =
        OperatedRun.capture(%{ctx.operated | status: :errored}, ctx.ir, ctx.release, ctx.proof)

      assert :errored in codes(capture)
      assert capture.verdict == :unknown
    end
  end

  describe "entry/3" do
    setup ctx do
      %{
        criterion: %{"id" => "journeys/#{@journey}", "version" => 1, "journey" => @journey},
        passed: OperatedRun.capture(ctx.operated, ctx.ir, ctx.release, ctx.proof)
      }
    end

    test "met when an evidence capture passed in every locale", ctx do
      entry = OperatedRun.entry(ctx.criterion, [ctx.passed], locales: ["en"])

      assert %{"verdict" => "met", "journey" => @journey, "id" => "journeys/" <> _} = entry
      assert [reason] = entry["reasons"]
      assert reason =~ "en: operated run operated-1 against release 0123456789ab"
    end

    test "a locale with no evidence capture is insufficient", ctx do
      entry = OperatedRun.entry(ctx.criterion, [ctx.passed], locales: ["en", "fr"])
      assert entry["verdict"] == "insufficient"
      assert Enum.any?(entry["reasons"], &(&1 =~ "fr: no operated run"))
    end

    test "captures that are not evidence never count", ctx do
      unproven = OperatedRun.capture(ctx.operated, ctx.ir, ctx.release, [])

      assert OperatedRun.entry(ctx.criterion, [unproven], locales: ["en"])["verdict"] ==
               "insufficient"
    end

    test "the release must be of the commit and environment asked for", ctx do
      other = String.duplicate("9", 40)

      entry = OperatedRun.entry(ctx.criterion, [ctx.passed], locales: ["en"], commit: other)
      assert entry["verdict"] == "insufficient"
      assert hd(entry["reasons"]) =~ "of release 999999999999"

      assert OperatedRun.entry(ctx.criterion, [ctx.passed],
               locales: ["en"],
               environments: ["production"]
             )["verdict"] == "insufficient"

      assert OperatedRun.entry(ctx.criterion, [ctx.passed],
               locales: ["en"],
               commit: Runs.commit(),
               environments: ["staging"]
             )["verdict"] == "met"
    end

    test "the newest evidence capture of a locale decides it", ctx do
      failed_run =
        %{ctx.operated | run_id: "operated-2", status: :failed}
        |> Map.put(:started_at, ~U[2026-12-02 11:00:00Z])
        |> Map.put(:finished_at, ~U[2026-12-02 11:04:00Z])
        |> Runs.step("deactivate", &%{&1 | status: :failed})

      failed = OperatedRun.capture(failed_run, ctx.ir, ctx.release, [])
      assert failed.evidence?

      assert OperatedRun.entry(ctx.criterion, [ctx.passed, failed], locales: ["en"])["verdict"] ==
               "not_met"

      assert OperatedRun.entry(ctx.criterion, [failed, ctx.passed], locales: ["en"])["verdict"] ==
               "not_met"
    end

    test "locales listed on the criterion win, and no locale proves nothing", ctx do
      criterion = Map.put(ctx.criterion, "locales", ["en"])
      assert OperatedRun.entry(criterion, [ctx.passed], locales: ["fr"])["verdict"] == "met"
      assert OperatedRun.entry(ctx.criterion, [ctx.passed])["verdict"] == "insufficient"
    end
  end
end
