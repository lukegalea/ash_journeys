defmodule Mix.Tasks.AshJourneys.Gettext.Extract do
  @shortdoc "Extracts journeys' and manuals' text into a .pot file"
  @moduledoc """
  `mix ash_journeys.gettext.extract [--output FILE] [--check-up-to-date | --check-translated]`

  Writes every msgid the journeys declared by the modules in
  `config :ash_journeys, journeys: [...]` say (titles, goals, outcomes, `say` and
  `note` text), and every msgid the manuals in `config :ash_journeys, manuals:
  [...]` say (titles, persona labels and `AshJourneys.Manual.strings/0`), to
  `priv/gettext/journeys.pot`, each with the file that declares it. The file's
  basename is its gettext domain, which must be `journeys`.

    * `--output`: the `.pot` path. Defaults to `priv/gettext/journeys.pot`.
    * `--check-up-to-date`: write nothing, and fail when the file differs from what
      extraction would write. Put it in the static checks.
    * `--check-translated`: write nothing, and fail when a journey's or a manual's
      locale other than Gettext's default locale (the one the msgids are written in)
      has no translation for a msgid it says. Without it, a narration line nobody
      translated is published in the msgid's language, silently. Put it in the
      static checks.

  Then `mix gettext.merge priv/gettext --locale fr` and translate the `msgstr`s of
  `fr/LC_MESSAGES/journeys.po`.
  """

  use Mix.Task

  alias AshJourneys.{L10n, Manual}

  @default_output "priv/gettext/journeys.pot"

  @impl true
  def run(args) do
    {opts, rest, invalid} =
      OptionParser.parse(args,
        strict: [output: :string, check_up_to_date: :boolean, check_translated: :boolean]
      )

    if rest != [] or invalid != [] or (opts[:check_up_to_date] && opts[:check_translated]),
      do:
        Mix.raise(
          "usage: mix ash_journeys.gettext.extract [--output FILE] " <>
            "[--check-up-to-date | --check-translated]"
        )

    output = Keyword.get(opts, :output, @default_output)

    if Path.basename(output, ".pot") != L10n.domain(),
      do: Mix.raise("the file must be named #{L10n.domain()}.pot: its name is its gettext domain")

    declared = Mix.AshJourneys.declared!()
    manuals = Mix.AshJourneys.manuals!()

    messages =
      Map.merge(L10n.messages(declared), Manual.messages(manuals), fn _msgid, ours, theirs ->
        Enum.sort(Enum.uniq(ours ++ theirs))
      end)

    content = L10n.pot(messages)

    cond do
      opts[:check_translated] ->
        check_translated!(declared, manuals)

      opts[:check_up_to_date] ->
        if File.read(output) != {:ok, content},
          do:
            Mix.raise(
              "#{output} is out of date. Run `mix ash_journeys.gettext.extract` and commit it."
            )

        Mix.shell().info("#{output} is up to date.")

      true ->
        output |> Path.dirname() |> File.mkdir_p!()
        File.write!(output, content)
        Mix.shell().info("#{output}: #{map_size(messages)} message(s) written.")
    end
  end

  defp check_translated!(declared, manuals) do
    source = L10n.source_locale()

    missing =
      for(
        {id, locale, msgid} <- L10n.untranslated(declared, source),
        do: "#{id}/#{locale}: #{inspect(msgid)}"
      ) ++
        for {id, locale, msgid} <- Manual.untranslated(manuals, declared, source),
            do: "manual #{id}/#{locale}: #{inspect(msgid)}"

    case missing do
      [] ->
        Mix.shell().info("Every journey text has a translation in every declared locale.")

      missing ->
        Mix.AshJourneys.refuse!(
          "journey text with no translation (the msgids are written in #{source}):",
          missing
        )
    end
  end
end
