defmodule AshJourneys.SourceLanguageTest do
  @moduledoc """
  A run in a locale other than the one the msgids are written in is approvable only
  when its texts are in its own language: no prose text as the source language says
  it, and not every `ui/1` label as the source language labels it. A text it did not
  record, or a source text that does not resolve, is never a pass.
  """

  use ExUnit.Case, async: true

  alias AshJourneys.{Approval, Impact, Lock}
  alias AshJourneys.Test.{JourneySource, Runs, UnmappedRegionalOffboarding}

  @header """
  version 1
  kind :how_to
  title "Revoke a leaver's access"
  goal "Their sign-in stops working."
  outcome "Their access is revoked."
  locales [:en, :fr]
  persona :admin, :tenant_admin
  persona :leaver, :member
  world bind: [leaver: {:user, :leaver}]
  """

  @steps """
  step :find_the_person, as: :admin do
    open :people
    say "Open %{surface} and find the person who is leaving.", surface: ui(:people)
  end

  step :deactivate, as: :admin do
    row_action "people.deactivate", on: :leaver
    say "Choose %{action}.", action: ui({:row_action, "people.deactivate"})
    note :warning, "The next thing they do in the app sends them to sign in."
  end
  """

  @header_fr %{
    "Revoke a leaver's access" => "Révoquer l'accès d'une personne qui part",
    "Their sign-in stops working." => "Sa connexion ne fonctionne plus.",
    "Their access is revoked." => "Son accès est révoqué."
  }

  @narration_fr %{
    "Open %{surface} and find the person who is leaving." =>
      "Ouvrez %{surface} et trouvez la personne qui part.",
    "Choose %{action}." => "Choisissez %{action}.",
    "The next thing they do in the app sends them to sign in." =>
      "Sa prochaine action dans l'application la renvoie vers la connexion."
  }

  @labels_fr %{"People" => "Personnes", "Deactivate" => "Désactiver"}

  @narration ~w(find_the_person.narration.1 deactivate.narration.1 deactivate.narration.2)

  setup context do
    %{root: Runs.root(context)}
  end

  # The journey above, with a Gettext backend compiled for the test whose catalogs
  # are `catalogs` (`{locale, domain, %{msgid => msgstr}}`).
  defp sample!(root, catalogs) do
    priv = Path.join(root, "gettext")

    for {locale, domain, entries} <- catalogs do
      dir = Path.join([priv, locale, "LC_MESSAGES"])
      File.mkdir_p!(dir)

      po =
        Enum.map_join(entries, "\n", fn {id, str} ->
          "msgid #{inspect(id)}\nmsgstr #{inspect(str)}\n"
        end)

      File.write!(Path.join(dir, domain <> ".po"), po)
    end

    backend = JourneySource.fresh(AshJourneys.Test.SourceLanguage)

    Code.compile_string("""
    defmodule #{inspect(backend)} do
      use Gettext.Backend, otp_app: :ash_journeys, priv: #{inspect(priv)}
    end
    """)

    module = JourneySource.fresh(AshJourneys.Test.SourceLanguage)

    module
    |> JourneySource.module(JourneySource.journey(@steps, header: @header), gettext: backend)
    |> JourneySource.compile()

    {:ok, declared} = Lock.declared([module])
    declared
  end

  defp fr(journeys, labels), do: [{"fr", "journeys", journeys}, {"fr", "a2ui_metadata", labels}]

  defp problems(root, declared, journey, locale, opts \\ []) do
    Runs.write!(root, declared, "ci-1", journey, locale, opts)
    {:ok, [candidate]} = AshJourneys.Run.load(root, "ci-1")
    Approval.check(candidate, declared, %Lock{})
  end

  describe "a run in another locale than the source one" do
    test "whose texts are all in the source language is refused, naming each, and impact says so",
         %{root: root} do
      {:ok, declared} = Lock.declared([UnmappedRegionalOffboarding])
      journey = "revoke_a_leavers_access"

      for locale <- ["en", "fr"], do: Runs.write!(root, declared, "ci-1", journey, locale)

      assert {:error, problems} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())
      refute File.exists?(Lock.path(root))
      refute Enum.any?(problems, &String.starts_with?(&1, "#{journey}/en:"))

      for key <-
            ~w(title goal outcome leaver_is_signed_in.narration.1 find_the_person.narration.1
               deactivate.narration.1 deactivate.narration.2 their_session_is_dead.narration.1) do
        assert Enum.any?(
                 problems,
                 &(&1 =~ ~r/^#{journey}\/fr: text #{Regex.escape(key)} is ".*", as en says it/)
               ),
               "#{key} not named in #{inspect(problems)}"
      end

      assert (~s(#{journey}/fr: every ui label is as en labels it ) <>
                ~s{(deactivate.ui.action "Deactivate", find_the_person.ui.surface "People"); } <>
                "a run in fr records its labels in fr") in problems

      assert {:ok, %{results: results}} = Impact.report(root, "ci-1", declared)
      assert %{problems: []} = Enum.find(results, &(&1.locale == "en"))
      assert %{problems: [_ | _] = impact} = Enum.find(results, &(&1.locale == "fr"))
      assert Enum.sort(impact) == Enum.sort(Enum.filter(problems, &(&1 =~ "/fr:")))
    end

    test "with one label translated but its narration in the source language is refused", %{
      root: root
    } do
      declared = sample!(root, fr(@header_fr, Map.take(@labels_fr, ["People"])))
      problems = problems(root, declared, "sample", "fr")

      assert problems == [
               ~s(sample/fr: text deactivate.narration.1 is "Choose Deactivate.", as en says it; ) <>
                 "a run in fr records its text in fr",
               ~s(sample/fr: text deactivate.narration.2 is "The next thing they do in the app sends them to sign in.", as en says it; ) <>
                 "a run in fr records its text in fr",
               ~s(sample/fr: text find_the_person.narration.1 is "Open Personnes and find the person who is leaving.", as en says it; ) <>
                 "a run in fr records its text in fr"
             ]
    end

    test "with its prose translated but every label in the source language is refused", %{
      root: root
    } do
      declared = sample!(root, fr(Map.merge(@header_fr, @narration_fr), %{}))

      assert problems(root, declared, "sample", "fr") == [
               ~s(sample/fr: every ui label is as en labels it ) <>
                 ~s{(deactivate.ui.action "Deactivate", find_the_person.ui.surface "People"); } <>
                 "a run in fr records its labels in fr"
             ]
    end

    test "fully translated passes, and so does the source locale's run", %{root: root} do
      declared = sample!(root, fr(Map.merge(@header_fr, @narration_fr), @labels_fr))

      for locale <- ["en", "fr"], do: Runs.write!(root, declared, "ci-1", "sample", locale)

      assert {:ok, %{results: [_en, _fr]}} =
               Approval.approve(root, "ci-1", declared, ci: Runs.ci())
    end

    test "the fixtures' translated runs pass, in a mapped Gettext locale too", %{root: root} do
      for module <- [AshJourneys.Test.Offboarding, AshJourneys.Test.RegionalOffboarding] do
        {:ok, declared} = Lock.declared([module])
        run = "ci-#{System.unique_integer([:positive])}"

        for locale <- ["en", "fr"],
            do: Runs.write!(root, declared, run, "revoke_a_leavers_access", locale)

        assert {:ok, _report} = Approval.approve(root, run, declared, ci: Runs.ci())
      end
    end
  end

  describe "a text that cannot be compared is never a pass" do
    setup %{root: root} do
      %{declared: sample!(root, fr(Map.merge(@header_fr, @narration_fr), @labels_fr))}
    end

    test "a text the run did not record", %{root: root, declared: declared} do
      problems =
        problems(root, declared, "sample", "fr",
          edit: &%{&1 | texts: Map.delete(&1.texts, "deactivate.narration.2")}
        )

      assert "sample/fr: text deactivate.narration.2 was not recorded, so its language was not measured" in problems
    end

    test "a run that recorded no texts", %{root: root, declared: declared} do
      problems = problems(root, declared, "sample", "fr", edit: &%{&1 | texts: %{}})

      for key <-
            ~w(title goal outcome deactivate.ui.action find_the_person.ui.surface) ++ @narration do
        assert "sample/fr: text #{key} was not recorded, so its language was not measured" in problems
      end
    end

    # Gettext logs the unbound placeholder.
    @tag :capture_log
    test "a source text that does not resolve", %{root: root} do
      declared =
        sample!(
          root,
          fr(Map.merge(@header_fr, @narration_fr), @labels_fr) ++
            [{"en", "journeys", %{"Choose %{action}." => "Choose %{action} %{where}."}}]
        )

      assert [problem] = problems(root, declared, "sample", "fr")

      assert problem =~
               "sample/fr: its en text does not resolve, so its language was not measured: "

      assert problem =~ "where"
    end
  end
end
