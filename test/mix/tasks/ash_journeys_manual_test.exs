defmodule Mix.Tasks.AshJourneysManualTest do
  # The tasks read the working directory and the application environment.
  use ExUnit.Case, async: false

  alias AshJourneys.Manual.Lock, as: ManualLock
  alias AshJourneys.Test.Runs

  @journey "revoke_a_leavers_access"
  @config [:journeys, :manuals, :manual_theme, :ci_job]

  setup context do
    root = Runs.root(context)
    previous = Map.new(@config, &{&1, Application.fetch_env(:ash_journeys, &1)})
    Application.put_env(:ash_journeys, :journeys, [AshJourneys.Test.Offboarding])
    Application.put_env(:ash_journeys, :manuals, [AshJourneys.Test.LeaverManual])

    Application.put_env(
      :ash_journeys,
      :manual_theme,
      {AshJourneys.Test.PaperTheme, :theme, ["carlito"]}
    )

    Application.put_env(:ash_journeys, :ci_job, "Journeys")
    Runs.fake_gh!(root, Map.merge(Runs.github(1), Runs.github(2)))
    Mix.shell(Mix.Shell.Process)
    cwd = File.cwd!()
    File.cd!(root)

    on_exit(fn ->
      File.cd!(cwd)
      Mix.shell(Mix.Shell.IO)

      for {key, value} <- previous do
        case value do
          {:ok, value} -> Application.put_env(:ash_journeys, key, value)
          :error -> Application.delete_env(:ash_journeys, key)
        end
      end
    end)

    %{root: root, declared: Runs.declared()}
  end

  defp output do
    receive do
      {:mix_shell, :info, [message]} -> message
    after
      0 -> flunk("the task printed nothing")
    end
  end

  defp approve!(root, declared, run, colour) do
    for locale <- ["en", "fr"],
        do:
          Runs.write!(root, declared, run, @journey, locale,
            rasters: Runs.rasters(declared, @journey, Runs.raster(40, 30, [], colour))
          )

    Mix.Task.rerun("ash_journeys.approve", [run])
  end

  test "approve names the manuals it made stale, manual makes them, and --check holds them", %{
    root: root,
    declared: declared
  } do
    approve!(root, declared, "ci-1", <<20, 40, 60, 255>>)
    assert output() =~ "ash_journeys.approve: run ci-1"

    assert output() ==
             """
             ash_journeys.approve: these manuals are now stale; run mix ash_journeys.manual
               manual leavers (en): it has not been made
               manual leavers (fr): it has not been made\
             """

    Mix.Task.rerun("ash_journeys.manual", [])
    message = output()
    assert message =~ "ash_journeys.manual: 2 PDF(s) written"
    assert message =~ "priv/journeys/manuals/leavers/en.pdf: 2 page(s), sha256 "
    assert File.exists?(ManualLock.pdf_path(root, "leavers", "fr"))

    Mix.Task.rerun("ash_journeys.manual", ["--check"])

    assert output() ==
             "ash_journeys.manual: 2 PDF(s) are what their manuals, journeys and theme make"

    # Approving the journey again makes both PDFs stale.
    approve!(root, declared, "ci-2", <<200, 40, 60, 255>>)
    _report = output()

    assert output() =~
             "  manual leavers (en): #{@journey} was approved again\n  manual leavers (fr): #{@journey} was approved again"

    error =
      assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.manual", ["--check"]) end

    assert error.message =~ "the manuals are not what they make now; run mix ash_journeys.manual"
    assert error.message =~ "  manual leavers (en): journeys.#{@journey}.manifest_sha256 is"

    Mix.Task.rerun("ash_journeys.manual", [])
    _written = output()
    Mix.Task.rerun("ash_journeys.manual", ["--check"])
    assert output() =~ "2 PDF(s) are what"
  end

  test "a manual one locale of which is not proven writes nothing and exits non-zero", %{
    root: root,
    declared: declared
  } do
    Runs.write!(root, declared, "ci-1", @journey, "en")
    Mix.Task.rerun("ash_journeys.approve", ["ci-1"])

    error = assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.manual", []) end
    assert error.message =~ "ash_journeys.manual: nothing was written"
    assert error.message =~ "  #{@journey} (fr) is unapproved"
    refute File.exists?(ManualLock.path(root))
    refute File.exists?(ManualLock.dir(root))
  end

  test "a manual needs a theme, and with no manuals there is nothing to make or check" do
    Application.delete_env(:ash_journeys, :manual_theme)

    error = assert_raise Mix.Error, fn -> Mix.Task.rerun("ash_journeys.manual", []) end
    assert error.message =~ "config :ash_journeys, manual_theme: {module, function, args}"

    Application.put_env(:ash_journeys, :manuals, [])
    Mix.Task.rerun("ash_journeys.manual", ["--check"])
    assert output() =~ "0 PDF(s) are what"

    assert_raise Mix.Error, ~r/usage: mix ash_journeys.manual \[--check\]/, fn ->
      Mix.Task.rerun("ash_journeys.manual", ["extra"])
    end
  end
end
