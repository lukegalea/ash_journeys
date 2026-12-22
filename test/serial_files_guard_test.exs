defmodule AshJourneys.SerialFilesGuardTest do
  # The checks are ScopedEnv.Guard.Case's (plain file reads, no database). Every list only
  # shrinks: make a file async, or move its write to ScopedEnv.Test, then delete its line.
  use ScopedEnv.Guard.Case,
    # Serial test files when the guard went in.
    serial_seed: ~w(
      test/ash_journeys/anchors_test.exs
      test/ash_journeys/apps_test.exs
      test/ash_journeys/drift_test.exs
      test/ash_journeys/evidence_sink_directory_test.exs
      test/ash_journeys/journey_guide_proofs_test.exs
      test/ash_journeys/manual_paper_test.exs
      test/ash_journeys/manual_verifier_test.exs
      test/ash_journeys/pending_test.exs
      test/ash_journeys/purpose_test.exs
      test/mix/tasks/ash_journeys_drift_test.exs
      test/mix/tasks/ash_journeys_export_messages_test.exs
      test/mix/tasks/ash_journeys_export_test.exs
      test/mix/tasks/ash_journeys_manual_test.exs
      test/mix/tasks/ash_journeys_tasks_test.exs
    )
end
