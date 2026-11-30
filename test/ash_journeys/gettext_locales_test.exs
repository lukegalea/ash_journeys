defmodule AshJourneys.GettextLocalesTest do
  @moduledoc """
  A journey locale served by a differently named Gettext locale (`gettext_locales:`):
  a journey declared in `:fr` against catalogs filed under `fr_CA`.
  """

  use ExUnit.Case, async: true

  alias AshJourneys.{Approval, Export, Info, L10n, Lock}
  alias AshJourneys.Test.{RegionalOffboarding, Runs, UnmappedRegionalOffboarding}

  @journey "revoke_a_leavers_access"

  defp declared(module) do
    {:ok, declared} = Lock.declared([module])
    declared
  end

  test "the module maps a journey locale to its Gettext locale, and leaves the rest" do
    assert Info.gettext_locale(RegionalOffboarding, "fr") == "fr_CA"
    assert Info.gettext_locale(RegionalOffboarding, :fr) == "fr_CA"
    assert Info.gettext_locale(RegionalOffboarding, "en") == "en"
    assert Info.gettext_locale(UnmappedRegionalOffboarding, "fr") == "fr"
    assert Info.gettext_locale(AshJourneys.Test.Offboarding, "fr") == "fr"
  end

  test "texts in the journey's locale come from the mapped catalogs: narration and ui labels" do
    assert {:ok, texts} = L10n.texts(declared(RegionalOffboarding)[@journey], "fr")

    assert texts["title"] == "Révoquer l'accès d'une personne qui part"
    assert texts["find_the_person.ui.surface"] == "Personnes"

    assert texts["find_the_person.narration.1"] ==
             "Ouvrez Personnes et trouvez la personne qui part."

    assert texts["deactivate.ui.action"] == "Désactiver"
  end

  test "without the mapping the same catalogs are never consulted, and the text stays English" do
    assert {:ok, texts} = L10n.texts(declared(UnmappedRegionalOffboarding)[@journey], "fr")

    assert texts["title"] == "Revoke a leaver's access"
    assert texts["deactivate.ui.action"] == "Deactivate"
  end

  test "the untranslated check reads the mapped catalogs" do
    assert L10n.untranslated(declared(RegionalOffboarding), "en") == []

    assert {@journey, "fr", "Revoke a leaver's access"} in L10n.untranslated(
             declared(UnmappedRegionalOffboarding),
             "en"
           )
  end

  test "a run approves and exports under the journey's locale, in the mapped language", context do
    root = Runs.root(context)
    declared = declared(RegionalOffboarding)

    for locale <- ["en", "fr"], do: Runs.write!(root, declared, "ci-1", @journey, locale)
    assert {:ok, _report} = Approval.approve(root, "ci-1", declared, ci: Runs.ci())

    assert {:ok, export} = Export.pages(root, declared, [])
    pages = Map.new(export.pages, &{&1.path, &1.markdown})

    fr = pages["fr/#{@journey}.md"]
    assert fr =~ ~s(locale: "fr")
    assert fr =~ "2. Ouvrez **Personnes** et trouvez la personne qui part."
    assert fr =~ "3. Choisissez **Désactiver**."
    refute fr =~ "Deactivate"
  end

  test "a gettext_locales entry that is not locale: \"Gettext locale\" is refused" do
    assert_raise ArgumentError, ~r/gettext_locales/, fn ->
      AshJourneys.Journeys.gettext_locales!(fr: :fr_CA)
    end
  end
end
