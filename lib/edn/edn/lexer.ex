defmodule Edn.Lexer do
  @moduledoc """
  Tokenizes EDN (Extensible Data Notation) strings into a flat list of tokens.

  Supports the full EDN spec: nil, true, false, strings, integers, floats,
  keywords, symbols, characters, delimiters, tagged literals, discard, and comments.
  """

  @type token :: Edn.Types.token()

  @spec tokenize(String.t()) :: {:ok, [token()]} | {:error, String.t()}
  def tokenize(input) when is_binary(input) do
    case do_tokenize(input, []) do
      {:ok, tokens} -> {:ok, Enum.reverse(tokens)}
      {:error, _} = err -> err
    end
  end

  # --- main dispatch ---

  defp do_tokenize(<<>>, acc), do: {:ok, acc}

  # whitespace and commas
  defp do_tokenize(<<c, rest::binary>>, acc) when c in [?\s, ?\t, ?\n, ?\r, ?,] do
    do_tokenize(rest, acc)
  end

  # comments
  defp do_tokenize(<<?;, rest::binary>>, acc) do
    do_tokenize(skip_comment(rest), acc)
  end

  # strings
  defp do_tokenize(<<?", rest::binary>>, acc) do
    case read_string(rest, []) do
      {:ok, str, rest2} -> do_tokenize(rest2, [{:string, str} | acc])
      {:error, _} = err -> err
    end
  end

  # characters
  defp do_tokenize(<<?\\, rest::binary>>, acc) do
    case read_character(rest) do
      {:ok, char, rest2} -> do_tokenize(rest2, [{:char, char} | acc])
      {:error, _} = err -> err
    end
  end

  # dispatch macro: #{, #_, #tag
  defp do_tokenize(<<?#, rest::binary>>, acc) do
    case rest do
      <<"{", rest2::binary>> -> do_tokenize(rest2, [:open_set | acc])
      <<"_", rest2::binary>> -> do_tokenize(rest2, [:discard | acc])
      _ -> read_tag(rest, acc)
    end
  end

  # delimiters
  defp do_tokenize(<<"{", rest::binary>>, acc), do: do_tokenize(rest, [:open_map | acc])
  defp do_tokenize(<<"}", rest::binary>>, acc), do: do_tokenize(rest, [:close_map | acc])
  defp do_tokenize(<<"[", rest::binary>>, acc), do: do_tokenize(rest, [:open_vector | acc])
  defp do_tokenize(<<"]", rest::binary>>, acc), do: do_tokenize(rest, [:close_vector | acc])
  defp do_tokenize(<<"(", rest::binary>>, acc), do: do_tokenize(rest, [:open_list | acc])
  defp do_tokenize(<<")", rest::binary>>, acc), do: do_tokenize(rest, [:close_list | acc])

  # keywords
  defp do_tokenize(<<":", rest::binary>>, acc) do
    {name, rest2} = read_symbol_chars(rest)
    do_tokenize(rest2, [{:keyword, String.to_atom(name)} | acc])
  end

  # numbers (digit or negative followed by digit)
  defp do_tokenize(<<c, _::binary>> = input, acc) when c in ?0..?9 do
    read_number(input, acc)
  end

  defp do_tokenize(<<"-", c, _::binary>> = input, acc) when c in ?0..?9 do
    read_number(input, acc)
  end

  defp do_tokenize(<<"+", c, _::binary>> = input, acc) when c in ?0..?9 do
    read_number(input, acc)
  end

  # symbols (including nil, true, false)
  defp do_tokenize(<<c, _::binary>> = input, acc) when c not in [?\s, ?\t, ?\n, ?\r, ?,] do
    {name, rest} = read_symbol_chars(input)

    token =
      case name do
        "nil" -> :nil
        "true" -> :true
        "false" -> :false
        other -> {:symbol, other}
      end

    do_tokenize(rest, [token | acc])
  end

  # --- comment skipping ---

  defp skip_comment(<<?\n, rest::binary>>), do: rest
  defp skip_comment(<<_, rest::binary>>), do: skip_comment(rest)
  defp skip_comment(<<>>), do: <<>>

  # --- string reading ---

  defp read_string(<<>>, _acc), do: {:error, "unterminated string"}

  defp read_string(<<?", rest::binary>>, acc) do
    {:ok, acc |> Enum.reverse() |> IO.iodata_to_binary(), rest}
  end

  defp read_string(<<?\\, rest::binary>>, acc) do
    case read_string_escape(rest) do
      {:ok, char, rest2} -> read_string(rest2, [char | acc])
      {:error, _} = err -> err
    end
  end

  defp read_string(<<c::utf8, rest::binary>>, acc) do
    read_string(rest, [<<c::utf8>> | acc])
  end

  defp read_string_escape(<<"n", rest::binary>>), do: {:ok, "\n", rest}
  defp read_string_escape(<<"t", rest::binary>>), do: {:ok, "\t", rest}
  defp read_string_escape(<<"r", rest::binary>>), do: {:ok, "\r", rest}
  defp read_string_escape(<<"\\", rest::binary>>), do: {:ok, "\\", rest}
  defp read_string_escape(<<"\"", rest::binary>>), do: {:ok, "\"", rest}

  defp read_string_escape(<<"u", a, b, c, d, rest::binary>>)
       when a in ?0..?9 or a in ?a..?f or a in ?A..?F do
    hex = <<a, b, c, d>>

    case Integer.parse(hex, 16) do
      {codepoint, ""} -> {:ok, <<codepoint::utf8>>, rest}
      _ -> {:error, "invalid unicode escape: \\u#{hex}"}
    end
  end

  defp read_string_escape(<<c, _::binary>>), do: {:error, "invalid escape sequence: \\#{<<c>>}"}
  defp read_string_escape(<<>>), do: {:error, "unterminated string escape"}

  # --- character reading ---

  # Read all alphanumeric chars after \, then resolve named vs single char.
  defp read_character(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z do
    {remaining_name, rest2} = read_alpha_chars(rest)
    name = <<c>> <> remaining_name

    case name do
      "newline" -> {:ok, "\n", rest2}
      "return" -> {:ok, "\r", rest2}
      "space" -> {:ok, " ", rest2}
      "tab" -> {:ok, "\t", rest2}
      <<single_char>> -> {:ok, <<single_char>>, rest2}
      _ -> {:error, "unknown character literal: \\#{name}"}
    end
  end

  defp read_character(<<c::utf8, rest::binary>>), do: {:ok, <<c::utf8>>, rest}
  defp read_character(<<>>), do: {:error, "unexpected end of input after \\"}

  defp read_alpha_chars(<<c, rest::binary>>, acc) when c in ?a..?z or c in ?A..?Z do
    read_alpha_chars(rest, [c | acc])
  end

  defp read_alpha_chars(rest, acc) do
    {acc |> Enum.reverse() |> List.to_string(), rest}
  end

  defp read_alpha_chars(input), do: read_alpha_chars(input, [])

  # --- number reading ---

  defp read_number(input, acc) do
    {num_str, rest} = read_number_chars(input)

    cond do
      String.ends_with?(num_str, "M") ->
        bare = String.trim_trailing(num_str, "M")

        case Float.parse(bare) do
          {f, ""} -> do_tokenize(rest, [{:float, f} | acc])
          _ -> {:error, "invalid number: #{num_str}"}
        end

      String.ends_with?(num_str, "N") ->
        bare = String.trim_trailing(num_str, "N")

        case Integer.parse(bare) do
          {i, ""} -> do_tokenize(rest, [{:integer, i} | acc])
          _ -> {:error, "invalid number: #{num_str}"}
        end

      String.contains?(num_str, ".") or String.contains?(num_str, "e") or
          String.contains?(num_str, "E") ->
        case Float.parse(num_str) do
          {f, ""} -> do_tokenize(rest, [{:float, f} | acc])
          _ -> {:error, "invalid number: #{num_str}"}
        end

      true ->
        case Integer.parse(num_str) do
          {i, ""} -> do_tokenize(rest, [{:integer, i} | acc])
          _ -> {:error, "invalid number: #{num_str}"}
        end
    end
  end

  defp read_number_chars(input) do
    read_number_chars(input, [])
  end

  defp read_number_chars(<<c, rest::binary>>, acc)
       when c in ?0..?9 or c == ?. or c == ?- or c == ?+ or c == ?e or c == ?E or c == ?M or
              c == ?N do
    read_number_chars(rest, [c | acc])
  end

  defp read_number_chars(rest, acc) do
    {acc |> Enum.reverse() |> List.to_string(), rest}
  end

  # --- tag reading ---

  defp read_tag(input, acc) do
    {name, rest} = read_symbol_chars(input)
    do_tokenize(rest, [{:tag, name} | acc])
  end

  # --- symbol character reading ---

  defp read_symbol_chars(input), do: read_symbol_chars(input, [])

  defp read_symbol_chars(<<c, rest::binary>>, acc)
       when c not in [?\s, ?\t, ?\n, ?\r, ?,, ?{, ?}, ?(, ?), ?[, ?], ?", ?;] do
    read_symbol_chars(rest, [c | acc])
  end

  defp read_symbol_chars(rest, acc) do
    {acc |> Enum.reverse() |> List.to_string(), rest}
  end
end
