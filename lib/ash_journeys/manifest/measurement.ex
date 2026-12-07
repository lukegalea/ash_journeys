defmodule AshJourneys.Manifest.Measurement do
  @moduledoc """
  One thing a run that captures evidence (`AshJourneys.Manifest`'s `capture`)
  measured of a step or a figure, as JSON data with string keys. Either it was
  measured, with its value, or it was not, with the reason:

      %{"status" => "measured", ...the value's keys}
      %{"status" => "unmeasured", "reason" => "too_large", "detail" => "..."}

  A key the manifest does not write was not captured at all. So a reader can
  always tell the three apart, and never reads one as another:

    * **absent**: the run did not capture it (an older run, a run that captures
      nothing, a skipped step);
    * **unmeasured**: the run tried and has no value: the page had no such
      region, the capture errored, the page did not settle, there was no page
      to read (`no_page`: it had closed, or never opened), or the value was
      over the bound (`max_bytes/0`). An unmeasured value is never an empty one;
    * **empty**: measured, and there was nothing: a region with no text, a data
      model with no records.

  The kinds, each a map with string keys:

    * `text`: an accessibility snapshot of a region, `%{"status" => "measured",
      "region" => region, "text" => text, "redacted" => n}`. `text` is the
      region's accessibility tree as Playwright's ARIA snapshot writes it (roles,
      accessible names, the text a reader hears, in reading order), in the
      locale the page rendered. `region` says what it covers: `"surface"` (the
      A2UI surface of the step), `"page"` (the page's main content, on a surface
      with no A2UI root), `"dialog"`, `"table"`, `"row"`, `"form"` or
      `"section"` (a figure's frame);
    * `data_model`: the A2UI data model the renderer held for the surface,
      `%{"status" => "measured", "surface_id" => id, "value" => json,
      "redacted" => n}`: the records, cells and counts the server sent;
    * `url`: the page the persona was on, `%{"status" => "measured", "path" =>
      path}`, its path and query only (never a host);
    * `file`: a file the run wrote beside the manifest, such as the screenshot
      of a step that did not pass, `%{"status" => "measured", "file" => name,
      "sha256" => digest}`: its name in the run's directory and the SHA-256 of
      its bytes.

  `redacted` counts the token-shaped values `redact/1` replaced before the
  value was written. A measured value never holds one (`secrets/1`): a manifest
  that does is refused when it is read.

  ## The bound

  A measured `text` or `data_model` is at most `max_bytes/0` bytes (the data
  model as JSON). A runner that captures a larger one records it as unmeasured
  with reason `"too_large"`, and its size in `detail`; it is never cut to fit, so
  a value that reads as complete is complete. A manifest with a measured value
  over the bound is refused when it is read.
  """

  @max_bytes 262_144
  @max_detail 1_000
  @reasons ~w(too_large errored unsettled no_surface not_recorded no_page)
  @regions ~w(surface page dialog table row form section)
  @redacted "[redacted]"

  @typedoc "A measurement as JSON data."
  @type t :: %{String.t() => term()}

  @typedoc "What a measurement is of."
  @type kind :: :text | :data_model | :url | :file

  @typedoc "How a reader takes a measurement (see the moduledoc)."
  @type presence :: :absent | :unmeasured | :empty | :measured

  @doc "The most bytes a measured `text` or `data_model` holds."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc "The reasons a value may be unmeasured."
  @spec reasons() :: [String.t()]
  def reasons, do: @reasons

  @doc "The regions a `text` measurement may cover."
  @spec regions() :: [String.t()]
  def regions, do: @regions

  @doc """
  An unmeasured value, for `reason` (one of `reasons/0`), with an optional
  `detail` for a person. The detail is redacted (`redact/1`) and kept to its
  first #{@max_detail} characters, marked `(cut)` when it was longer: an error
  message can quote the very value that could not be taken.
  """
  @spec unmeasured(String.t(), String.t() | nil) :: t()
  def unmeasured(reason, detail \\ nil) when reason in @reasons do
    base = %{"status" => "unmeasured", "reason" => reason}

    case detail && detail |> redact() |> elem(0) |> cut() do
      empty when empty in [nil, ""] -> base
      detail -> Map.put(base, "detail", detail)
    end
  end

  defp cut(detail) do
    if String.length(detail) > @max_detail,
      do: String.slice(detail, 0, @max_detail) <> " (cut)",
      else: detail
  end

  @doc """
  A measured accessibility snapshot of `region`, redacted (`redact/1`), or
  unmeasured `"too_large"` when it is over the bound.
  """
  @spec text(String.t(), String.t()) :: t()
  def text(region, text) when region in @regions and is_binary(text) do
    {text, count} = redact(text)

    if byte_size(text) > @max_bytes,
      do: too_large(byte_size(text)),
      else: %{"status" => "measured", "region" => region, "text" => text, "redacted" => count}
  end

  @doc """
  A measured A2UI data model of surface `surface_id`, redacted
  (`redact_value/1`), or unmeasured `"too_large"` when its JSON is over the
  bound.
  """
  @spec data_model(String.t(), term()) :: t()
  def data_model(surface_id, value) when is_binary(surface_id) do
    {value, count} = redact_value(value)
    size = byte_size(Jason.encode!(value))

    if size > @max_bytes,
      do: too_large(size),
      else: %{
        "status" => "measured",
        "surface_id" => surface_id,
        "value" => value,
        "redacted" => count
      }
  end

  @doc """
  A measured file named `name`, written beside the manifest, whose bytes are
  `bytes`: its name and their SHA-256.
  """
  @spec file(String.t(), binary()) :: t()
  def file(name, bytes) when is_binary(name) and is_binary(bytes) do
    %{
      "status" => "measured",
      "file" => name,
      "sha256" => :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
    }
  end

  @doc "A measured page path: the path and query of `url`, never its host."
  @spec url(String.t()) :: t()
  def url(url) when is_binary(url) do
    uri = URI.parse(url)
    path = if uri.path in [nil, ""], do: "/", else: uri.path
    path = if uri.query, do: path <> "?" <> uri.query, else: path
    {path, _count} = redact(path)
    %{"status" => "measured", "path" => path}
  end

  defp too_large(size),
    do: unmeasured("too_large", "#{size} bytes, over the bound of #{@max_bytes}")

  @doc """
  How a reader takes `measurement`, the value a manifest key holds (`nil` when
  the key is not written): `:absent`, `:unmeasured`, `:empty` (measured, with no
  text, no records, or an empty list) or `:measured`.
  """
  @spec presence(t() | list() | nil) :: presence()
  def presence(nil), do: :absent
  def presence([]), do: :empty
  def presence(list) when is_list(list), do: :measured
  def presence(%{"status" => "unmeasured"}), do: :unmeasured
  def presence(%{"status" => "measured", "text" => text}), do: empty_if(String.trim(text) == "")
  def presence(%{"status" => "measured", "value" => value}), do: empty_if(blank?(value))
  def presence(%{"status" => "measured"}), do: :measured

  defp empty_if(true), do: :empty
  defp empty_if(false), do: :measured

  defp blank?(value) when value in [nil, %{}, [], ""], do: true

  defp blank?(%{} = map),
    do: map |> Map.values() |> Enum.all?(&blank?/1)

  defp blank?(_value), do: false

  # --- Secrets -------------------------------------------------------------------

  # Token-shaped values. Each is narrow enough not to take ids, digests, dates or
  # words: a UUID or a hex digest has no upper-case letter, so the generic rule
  # never takes one.
  @patterns [
    pem: ~r/-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)/s,
    jwt: ~r/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/,
    bearer: ~r/\b[Bb]earer\s+[A-Za-z0-9._~+\/-]{16,}=*/,
    api_key:
      ~r/\b(?:(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{16,}|sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|xox[abprs]-[A-Za-z0-9-]{10,}|glpat-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{35}|AKIA[0-9A-Z]{16})/,
    high_entropy:
      ~r/(?<![A-Za-z0-9+\/_=-])(?=[A-Za-z0-9+\/_-]*[A-Z])(?=[A-Za-z0-9+\/_-]*[a-z])(?=[A-Za-z0-9+\/_-]*[0-9])[A-Za-z0-9+\/_-]{32,}={0,2}(?![A-Za-z0-9+\/_=-])/
  ]

  # A data-model key whose string value is a secret whatever it looks like.
  @secret_key ~r/(?:^|[_\-.])(?:password|passwd|secret|token|api[_-]?key|private[_-]?key|credentials?)$/i

  @doc "What replaces a token-shaped value: `#{inspect(@redacted)}`."
  @spec redaction() :: String.t()
  def redaction, do: @redacted

  @doc """
  `text` with every token-shaped value replaced by `redaction/0`, and how many
  were. The kinds: a PEM private key, a JWT, a bearer token, a provider API key
  (Stripe, OpenAI, GitHub, Slack, GitLab, Google, AWS), and any run of 32 or
  more base64 characters with an upper-case letter, a lower-case letter and a
  digit.
  """
  @spec redact(String.t()) :: {String.t(), non_neg_integer()}
  def redact(text) when is_binary(text) do
    Enum.reduce(@patterns, {text, 0}, fn {_kind, pattern}, {text, count} ->
      found = length(Regex.scan(pattern, text))

      if found == 0,
        do: {text, count},
        else: {Regex.replace(pattern, text, @redacted), count + found}
    end)
  end

  @doc """
  `value` (JSON data) with every string redacted (`redact/1`), and the whole
  string value of a key that names a secret (`password`, `token`, `api_key`,
  `secret`, ...) replaced; with how many were.
  """
  @spec redact_value(term()) :: {term(), non_neg_integer()}
  def redact_value(value) when is_binary(value), do: redact(value)

  def redact_value(list) when is_list(list) do
    Enum.map_reduce(list, 0, fn item, count ->
      {item, n} = redact_value(item)
      {item, count + n}
    end)
  end

  def redact_value(%{} = map) do
    {pairs, count} =
      Enum.map_reduce(map, 0, fn {key, value}, count ->
        if is_binary(value) and secret_key?(key) and value not in ["", @redacted] do
          {{key, @redacted}, count + 1}
        else
          {value, n} = redact_value(value)
          {{key, value}, count + n}
        end
      end)

    {Map.new(pairs), count}
  end

  def redact_value(value), do: {value, 0}

  defp secret_key?(key), do: Regex.match?(@secret_key, to_string(key))

  @doc """
  The kinds of token-shaped value left in `value` (text or JSON data), each
  once, sorted; `[]` when there are none. A value `redact_value/1` returned has
  none.
  """
  @spec secrets(term()) :: [atom()]
  def secrets(value), do: value |> found([]) |> Enum.uniq() |> Enum.sort()

  defp found(text, acc) when is_binary(text),
    do: for({kind, pattern} <- @patterns, Regex.match?(pattern, text), do: kind) ++ acc

  defp found(list, acc) when is_list(list), do: Enum.reduce(list, acc, &found/2)

  defp found(%{} = map, acc) do
    Enum.reduce(map, acc, fn {key, value}, acc ->
      if is_binary(value) and secret_key?(key) and value not in ["", @redacted],
        do: [:secret_key | acc],
        else: found(value, acc)
    end)
  end

  defp found(_value, acc), do: acc

  # --- Reading -------------------------------------------------------------------

  @doc """
  Reads a measurement of `kind` at `path` of a manifest: `{measurement, []}` or
  `{nil, problems}`. A measured value over the bound, or holding a token-shaped
  value, is a problem.
  """
  @spec read(kind(), term(), String.t()) :: {t() | nil, [String.t()]}
  def read(_kind, %{"status" => "unmeasured"} = map, path) do
    problems =
      unknown(map, ~w(status reason detail), path) ++
        cond do
          map["reason"] not in @reasons ->
            [
              "#{path}.reason: expected one of #{Enum.join(@reasons, ", ")}, got #{inspect(map["reason"])}"
            ]

          Map.has_key?(map, "detail") and not (is_binary(map["detail"]) and map["detail"] != "") ->
            ["#{path}.detail: expected a non-empty string, got #{inspect(map["detail"])}"]

          Map.has_key?(map, "detail") and String.length(map["detail"]) > @max_detail + 6 ->
            ["#{path}.detail: longer than #{@max_detail} characters"]

          Map.has_key?(map, "detail") and secrets(map["detail"]) != [] ->
            [
              "#{path}.detail: holds a token-shaped value (#{Enum.join(secrets(map["detail"]), ", ")})"
            ]

          true ->
            []
        end

    result(map, problems)
  end

  def read(:text, %{"status" => "measured"} = map, path) do
    problems =
      unknown(map, ~w(status region text redacted), path) ++
        one_of(map, "region", @regions, path) ++
        text_field(map, path) ++ count(map, path)

    result(map, problems ++ if(problems == [], do: bounded(map["text"], path), else: []))
  end

  def read(:data_model, %{"status" => "measured"} = map, path) do
    problems =
      unknown(map, ~w(status surface_id value redacted), path) ++
        non_empty(map, "surface_id", path) ++
        if(Map.has_key?(map, "value"), do: [], else: ["#{path}.value: missing"]) ++
        count(map, path)

    result(map, problems ++ if(problems == [], do: bounded(map["value"], path), else: []))
  end

  def read(:url, %{"status" => "measured"} = map, path) do
    problems =
      unknown(map, ~w(status path), path) ++
        case map["path"] do
          "/" <> _ = page -> secret_problems(page, "#{path}.path")
          other -> ["#{path}.path: expected a path starting with /, got #{inspect(other)}"]
        end

    result(map, problems)
  end

  def read(:file, %{"status" => "measured"} = map, path) do
    problems =
      unknown(map, ~w(status file sha256), path) ++
        case map["file"] do
          name when is_binary(name) and name != "" ->
            if Path.basename(name) == name,
              do: [],
              else: ["#{path}.file: expected a file name, got #{inspect(name)}"]

          other ->
            ["#{path}.file: expected a file name, got #{inspect(other)}"]
        end ++
        if(is_binary(map["sha256"]) and map["sha256"] =~ ~r/\A[0-9a-f]{64}\z/,
          do: [],
          else: ["#{path}.sha256: expected a SHA-256 digest, got #{inspect(map["sha256"])}"]
        )

    result(map, problems)
  end

  def read(_kind, value, path),
    do:
      {nil,
       [
         "#{path}: expected a measurement (status measured or unmeasured), got #{inspect(value, limit: 5)}"
       ]}

  defp result(map, []), do: {map, []}
  defp result(_map, problems), do: {nil, problems}

  defp unknown(map, known, path) do
    for key <- map |> Map.keys() |> Enum.sort(),
        key not in known,
        do: "#{path}.#{key}: unknown key"
  end

  defp one_of(map, key, values, path) do
    if map[key] in values,
      do: [],
      else: [
        "#{path}.#{key}: expected one of #{Enum.join(values, ", ")}, got #{inspect(map[key])}"
      ]
  end

  defp non_empty(map, key, path) do
    if is_binary(map[key]) and map[key] != "",
      do: [],
      else: ["#{path}.#{key}: expected a non-empty string, got #{inspect(map[key])}"]
  end

  defp text_field(map, path) do
    if is_binary(map["text"]),
      do: [],
      else: ["#{path}.text: expected a string, got #{inspect(map["text"], limit: 5)}"]
  end

  defp count(map, path) do
    if is_integer(map["redacted"]) and map["redacted"] >= 0,
      do: [],
      else: ["#{path}.redacted: expected an integer >= 0, got #{inspect(map["redacted"])}"]
  end

  defp bounded(value, path) do
    size = if is_binary(value), do: byte_size(value), else: byte_size(Jason.encode!(value))

    if size > @max_bytes,
      do: [
        "#{path}: measured at #{size} bytes, over the bound of #{@max_bytes}; a runner " <>
          "records a larger value as unmeasured (too_large), never cut"
      ],
      else: secret_problems(value, path)
  end

  defp secret_problems(value, path) do
    case secrets(value) do
      [] ->
        []

      kinds ->
        [
          "#{path}: holds a token-shaped value (#{Enum.join(kinds, ", ")}); a measurement " <>
            "is redacted before it is written"
        ]
    end
  end
end
