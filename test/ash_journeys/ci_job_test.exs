defmodule AshJourneys.CiJobTest do
  use ExUnit.Case, async: true

  alias AshJourneys.CiJob
  alias AshJourneys.Test.Runs

  @commit Runs.commit()
  @tree Runs.tree()

  defp fetch(responses, commit \\ @commit, name \\ "Journeys"),
    do: CiJob.fetch(5, commit, name, Runs.gh(responses))

  defp jobs_path(page \\ 1), do: "actions/runs/5/jobs?filter=latest&per_page=100&page=#{page}"

  defp with_jobs(jobs, total \\ nil) do
    Map.put(
      Runs.github(5),
      jobs_path(),
      Jason.encode!(%{"total_count" => total || length(jobs), "jobs" => jobs})
    )
  end

  describe "run_id/1" do
    test "reads the CI run a run id names" do
      assert CiJob.run_id("ci-46349213884") == {:ok, 46_349_213_884}
    end

    test "refuses any run id that does not name a CI run" do
      for run <- ["local-0123456789ab", "ci-", "ci-0", "ci-12a", "ci--1", "CI-12", "12", ""] do
        assert {:error, [problem]} = CiJob.run_id(run)
        assert problem =~ "is not a CI run"
      end
    end
  end

  describe "fetch/4" do
    test "reads the job; cancelled sibling jobs and a cancelled run do not matter" do
      assert {:ok, job} = fetch(Runs.github(5))

      assert job == %CiJob{
               run_id: 5,
               job: "Journeys",
               job_id: 12,
               conclusion: "success",
               attempt: 1,
               tree: @tree
             }

      assert CiJob.problems(job, "ci-5") == []
    end

    test "reads a job that was run again with its attempt, which problems/2 refuses" do
      assert {:ok, %CiJob{attempt: 2} = job} =
               fetch(Runs.github(5, %{"run_attempt" => 2}))

      assert [problem] = CiJob.problems(job, "ci-5")
      assert problem =~ "concluded on attempt 2"
    end

    test "reads a job that failed with its conclusion, which problems/2 refuses" do
      assert {:ok, %CiJob{conclusion: "failure"} = job} =
               fetch(Runs.github(5, %{"conclusion" => "failure"}))

      assert [problem] = CiJob.problems(job, "ci-5")
      assert problem =~ "concluded failure"
    end

    test "refuses a job that has not concluded" do
      assert {:error, [problem]} =
               fetch(Runs.github(5, %{"status" => "in_progress", "conclusion" => nil}))

      assert problem =~ "has not concluded: it is in_progress"
    end

    test "refuses a run with no job of that name, naming the jobs it has" do
      assert {:error, [problem]} = fetch(Runs.github(5), @commit, "Journeys (advisory)")

      assert problem ==
               "CI run 5 has no job named \"Journeys (advisory)\" (it has \"Compile\", \"Journeys\")"
    end

    test "refuses a run with two jobs of that name" do
      job = %{
        "id" => 1,
        "name" => "Journeys",
        "status" => "completed",
        "conclusion" => "success",
        "run_attempt" => 1
      }

      assert {:error, [problem]} = fetch(with_jobs([job, %{job | "id" => 2}]))
      assert problem =~ ~s(has 2 jobs named "Journeys")
    end

    test "refuses a job that does not read" do
      for broken <- [
            %{"name" => "Journeys", "status" => "completed", "conclusion" => "success"},
            %{"name" => "Journeys", "id" => "12", "run_attempt" => 1, "conclusion" => "success"},
            %{"name" => "Journeys", "id" => 12, "run_attempt" => 0, "conclusion" => "success"}
          ] do
        assert {:error, [problem]} = fetch(with_jobs([broken]))
        assert problem =~ ~s(the CI job "Journeys" of CI run 5 does not read)
      end
    end

    test "reads every page of the run's jobs" do
      filler =
        for id <- 1..100,
            do: %{
              "id" => id,
              "name" => "Shard #{id}",
              "status" => "completed",
              "conclusion" => "cancelled",
              "run_attempt" => 1
            }

      journeys = %{
        "id" => 101,
        "name" => "Journeys",
        "status" => "completed",
        "conclusion" => "success",
        "run_attempt" => 1
      }

      responses =
        filler
        |> with_jobs(101)
        |> Map.put(jobs_path(2), Jason.encode!(%{"total_count" => 101, "jobs" => [journeys]}))

      assert {:ok, %CiJob{job_id: 101}} = fetch(responses)
    end

    test "passes on gh's failure, and refuses an answer that is not JSON or not the shape" do
      assert {:error, [problem]} = fetch(%{})
      assert problem =~ "gh api repos/{owner}/{repo}/actions/runs/5 exited 1: HTTP 404"

      assert {:error, [problem]} = fetch(%{Runs.github(5) | "actions/runs/5" => "<html>"})
      assert problem == "GitHub's answer to actions/runs/5 is not JSON"

      assert {:error, [problem]} = fetch(%{Runs.github(5) | "actions/runs/5" => "[]"})
      assert problem == "GitHub's answer to actions/runs/5 is not a JSON object"

      assert {:error, [problem]} = fetch(%{Runs.github(5) | "actions/runs/5" => "{}"})
      assert problem == "CI run 5 names no head commit and tree"

      assert {:error, [problem]} = fetch(%{Runs.github(5) | jobs_path() => ~s({"jobs": 1})})
      assert problem == "the jobs of CI run 5 do not read"
    end

    test "refuses a commit that is not a git object id, asking GitHub nothing" do
      gh = fn args -> flunk("asked GitHub #{inspect(args)}") end

      for commit <- ["unknown", "", "0123456"] do
        assert {:error, [problem]} = CiJob.fetch(5, commit, "Journeys", gh)
        assert problem =~ "the run's commit is not a git object id"
      end
    end

    test "accepts a commit other than the run's head only when it has the head's tree" do
      merge = String.duplicate("a", 40)

      same =
        Map.put(
          Runs.github(5),
          "git/commits/#{merge}",
          Jason.encode!(%{"tree" => %{"sha" => @tree}})
        )

      assert {:ok, %CiJob{tree: @tree}} = fetch(same, merge)

      other = String.duplicate("b", 40)

      different =
        Map.put(
          Runs.github(5),
          "git/commits/#{merge}",
          Jason.encode!(%{"tree" => %{"sha" => other}})
        )

      assert {:error, [problem]} = fetch(different, merge)
      assert problem =~ "the run recorded commit #{merge} (tree #{other})"
      assert problem =~ "they are not the same code"

      assert {:error, [problem]} = fetch(Runs.github(5), merge)
      assert problem =~ "git/commits/#{merge} exited 1"
    end
  end

  describe "problems/2" do
    test "a run whose job is not recorded is unrecorded, never approvable" do
      assert [problem] = CiJob.problems(nil, "ci-5")
      assert problem =~ "CI provenance unrecorded"
    end

    test "names every reason at once" do
      job = %CiJob{
        run_id: 6,
        job: "Journeys",
        job_id: 1,
        conclusion: "failure",
        attempt: 2,
        tree: @tree
      }

      assert [run, conclusion, attempt] = CiJob.problems(job, "ci-5")
      assert run =~ "is of CI run 6, not of run ci-5"
      assert conclusion =~ "concluded failure"
      assert attempt =~ "concluded on attempt 2"
    end
  end

  describe "to_json/1 and reader/0" do
    setup do
      {:ok, job} = fetch(Runs.github(5))
      %{job: job, json: CiJob.to_json(job)}
    end

    test "round-trip", %{job: job, json: json} do
      assert CiJob.reader().(json, "ci") == {job, []}
    end

    test "every field is required, and no other is read", %{json: json} do
      for key <- Map.keys(json) do
        assert {nil, problems} = CiJob.reader().(Map.delete(json, key), "ci")
        assert "ci.#{key}: missing" in problems
      end

      assert {nil, ["ci.extra: unknown key"]} = CiJob.reader().(Map.put(json, "extra", 1), "ci")

      assert {nil, [problem]} = CiJob.reader().(%{json | "tree" => "main"}, "ci")
      assert problem =~ "ci.tree: expected a git object id"

      assert {nil, [problem]} = CiJob.reader().(%{json | "attempt" => 0}, "ci")
      assert problem =~ "ci.attempt: expected an integer >= 1"
    end
  end
end
