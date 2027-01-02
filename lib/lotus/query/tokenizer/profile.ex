defmodule Lotus.Query.Tokenizer.Profile do
  @moduledoc """
  Lexical rules that tell `Lotus.Query.Tokenizer` which regions of a
  statement are not code: string literals, quoted identifiers and comments.

  A profile does not describe a grammar. It only lists the delimiters the
  tokenizer must skip so that `{{var}}` and `[[...]]` template syntax is
  recognized in code and never inside a literal or a comment.

  Built-in profiles are selected by query language with `for_language/1`.
  An adapter that declares a `dialect_spec` in its editor config can refine
  a base profile with `from_dialect_spec/2`, so one declaration drives both
  the editor's highlighter and the server-side tokenizer.

  ## Fields

    * `:string_quotes` — quotes that open a string literal closed by the
      same quote; a doubled quote stays inside
    * `:identifier_quotes` — quotes that open a quoted identifier closed by
      the same quote; a doubled quote stays inside. `"["` here is read as
      `bracket_identifiers?: true`.
    * `:line_comments` — markers that start a comment running to the end of
      the line
    * `:block_comments?` — `/* ... */` comments
    * `:nested_block_comments?` — block comments nest (PostgreSQL)
    * `:dollar_quotes?` — `$$...$$` and `$tag$...$tag$` strings (PostgreSQL)
    * `:backslash_escapes?` — a backslash escapes the next byte in every
      string literal (MySQL, JSON)
    * `:escape_string_prefix?` — `E'...'` strings take backslash escapes
      even when plain strings do not (PostgreSQL)
    * `:bracket_identifiers?` — `[name]` quotes an identifier, closed by the
      first `]` (SQLite, SQL Server)
    * `:dash_comment_needs_space?` — `--` starts a comment only before
      whitespace, a control character or the end of input (MySQL)
    * `:executable_comments?` — `/*! ... */`, `/*!50000 ... */` and
      `/*M! ... */` are code, not comments (MySQL, MariaDB)
    * `:line_comment_ends_at_cr?` — a carriage return ends a line comment as
      well as a line feed (PostgreSQL)
    * `:json_blocks?` — a `[[` right after the end of a JSON value (`}`,
      `]`, `"`, a digit or a letter, whitespace between) opens a block even
      inside an array, as in `[{...} [[, {...}]]]` (JSON languages)
    * `:attribute_calls?` — `rel.f` calls the function `f` on the row of
      `rel` when it has no such column, as `f(rel)` does (PostgreSQL)

  The built-in profiles assume each engine's default settings: PostgreSQL
  with `standard_conforming_strings` on, MySQL without `ANSI_QUOTES` or
  `NO_BACKSLASH_ESCAPES`.
  """

  @type t :: %__MODULE__{
          string_quotes: [String.t()],
          identifier_quotes: [String.t()],
          line_comments: [String.t()],
          block_comments?: boolean(),
          nested_block_comments?: boolean(),
          dollar_quotes?: boolean(),
          backslash_escapes?: boolean(),
          escape_string_prefix?: boolean(),
          bracket_identifiers?: boolean(),
          dash_comment_needs_space?: boolean(),
          executable_comments?: boolean(),
          line_comment_ends_at_cr?: boolean(),
          attribute_calls?: boolean(),
          json_blocks?: boolean()
        }

  defstruct string_quotes: ["'"],
            identifier_quotes: ["\""],
            line_comments: ["--"],
            block_comments?: true,
            nested_block_comments?: false,
            dollar_quotes?: false,
            backslash_escapes?: false,
            escape_string_prefix?: false,
            bracket_identifiers?: false,
            dash_comment_needs_space?: false,
            executable_comments?: false,
            line_comment_ends_at_cr?: false,
            attribute_calls?: false,
            json_blocks?: false

  @doc """
  Returns the built-in profile for a query language identifier such as
  `"sql:postgres"` or `"json:elasticsearch"`.

  Unknown languages, unknown SQL dialects and `nil` get the ANSI SQL
  profile: single-quoted strings, double-quoted identifiers, `--` and
  `/* */` comments.
  """
  @spec for_language(String.t() | nil) :: t()
  def for_language("sql:postgres") do
    %__MODULE__{
      dollar_quotes?: true,
      nested_block_comments?: true,
      escape_string_prefix?: true,
      line_comment_ends_at_cr?: true,
      attribute_calls?: true
    }
  end

  def for_language("sql:mysql") do
    %__MODULE__{
      string_quotes: ["'", "\""],
      identifier_quotes: ["`"],
      line_comments: ["--", "#"],
      backslash_escapes?: true,
      dash_comment_needs_space?: true,
      executable_comments?: true
    }
  end

  def for_language("sql:sqlite") do
    %__MODULE__{identifier_quotes: ["\"", "`"], bracket_identifiers?: true}
  end

  def for_language(language) when is_binary(language) do
    case language_family(language) do
      "json" ->
        %__MODULE__{
          string_quotes: ["\""],
          identifier_quotes: [],
          line_comments: [],
          block_comments?: false,
          backslash_escapes?: true,
          json_blocks?: true
        }

      _ ->
        %__MODULE__{}
    end
  end

  def for_language(nil), do: %__MODULE__{}

  defp language_family(language) do
    language |> String.split(":", parts: 2) |> hd()
  end

  @doc """
  Refines `base` with the lexical keys of an adapter's `dialect_spec`.

  Recognized keys mirror `t:Lotus.Source.Adapter.dialect_spec/0`:
  `:identifier_quotes`, `:hash_comments`, `:slash_comments`,
  `:double_quoted_strings`, `:double_dollar_quoted_strings`,
  `:backslash_escapes` and `:space_after_dashes` (which sets
  `:dash_comment_needs_space?`). Other keys are ignored. A `nil` spec returns
  `base` unchanged.
  """
  @spec from_dialect_spec(t(), map() | nil) :: t()
  def from_dialect_spec(%__MODULE__{} = base, nil), do: base

  def from_dialect_spec(%__MODULE__{} = base, spec) when is_map(spec) do
    base
    |> apply_identifier_quotes(spec)
    |> apply_line_comment(spec, :hash_comments, "#")
    |> apply_line_comment(spec, :slash_comments, "//")
    |> apply_double_quoted_strings(spec)
    |> apply_flag(spec, :double_dollar_quoted_strings, :dollar_quotes?)
    |> apply_flag(spec, :backslash_escapes, :backslash_escapes?)
    |> apply_flag(spec, :space_after_dashes, :dash_comment_needs_space?)
  end

  defp apply_identifier_quotes(profile, %{identifier_quotes: quotes}) when is_binary(quotes) do
    %{profile | identifier_quotes: String.graphemes(quotes)}
  end

  defp apply_identifier_quotes(profile, _spec), do: profile

  defp apply_line_comment(profile, spec, key, marker) do
    case Map.get(spec, key) do
      true -> %{profile | line_comments: Enum.uniq(profile.line_comments ++ [marker])}
      false -> %{profile | line_comments: List.delete(profile.line_comments, marker)}
      _ -> profile
    end
  end

  defp apply_double_quoted_strings(profile, %{double_quoted_strings: true}) do
    %{
      profile
      | string_quotes: Enum.uniq(profile.string_quotes ++ ["\""]),
        identifier_quotes: List.delete(profile.identifier_quotes, "\"")
    }
  end

  defp apply_double_quoted_strings(profile, %{double_quoted_strings: false}) do
    %{profile | string_quotes: List.delete(profile.string_quotes, "\"")}
  end

  defp apply_double_quoted_strings(profile, _spec), do: profile

  defp apply_flag(profile, spec, key, field) do
    case Map.get(spec, key) do
      value when is_boolean(value) -> Map.put(profile, field, value)
      _ -> profile
    end
  end
end
