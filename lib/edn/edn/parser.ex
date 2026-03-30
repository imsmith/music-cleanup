defmodule Edn.Parser do
  @moduledoc """
  Recursive descent parser for EDN token lists.

  Takes a token list produced by `Edn.Lexer` and produces native Elixir terms.
  """

  @spec parse([Edn.Types.token()]) :: {:ok, term()} | {:error, String.t()}
  def parse([]), do: {:error, "empty input"}

  def parse(tokens) do
    case parse_form(tokens) do
      {:ok, value, []} -> {:ok, value}
      {:ok, _value, rest} -> {:error, "unexpected tokens after form: #{inspect(rest)}"}
      {:error, _} = err -> err
    end
  end

  # --- Form dispatch ---

  defp parse_form([]), do: {:error, "unexpected end of input"}

  defp parse_form([:nil | rest]), do: {:ok, nil, rest}
  defp parse_form([:true | rest]), do: {:ok, true, rest}
  defp parse_form([:false | rest]), do: {:ok, false, rest}

  defp parse_form([{:string, s} | rest]), do: {:ok, s, rest}
  defp parse_form([{:integer, n} | rest]), do: {:ok, n, rest}
  defp parse_form([{:float, f} | rest]), do: {:ok, f, rest}
  defp parse_form([{:keyword, k} | rest]), do: {:ok, k, rest}
  defp parse_form([{:symbol, s} | rest]), do: {:ok, {:symbol, s}, rest}
  defp parse_form([{:char, c} | rest]), do: {:ok, c, rest}

  defp parse_form([:open_map | rest]), do: parse_map(rest, [])
  defp parse_form([:open_vector | rest]), do: parse_vector(rest, [])
  defp parse_form([:open_list | rest]), do: parse_list(rest, [])
  defp parse_form([:open_set | rest]), do: parse_set(rest, [])

  defp parse_form([{:tag, tag} | rest]) do
    case parse_form(rest) do
      {:ok, value, rest2} -> {:ok, {:tagged, tag, value}, rest2}
      {:error, _} = err -> err
    end
  end

  defp parse_form([:discard | rest]) do
    case parse_form(rest) do
      {:ok, _discarded, rest2} -> parse_form(rest2)
      {:error, _} = err -> err
    end
  end

  defp parse_form([token | _]), do: {:error, "unexpected token: #{inspect(token)}"}

  # --- Map ---

  defp parse_map([], _acc), do: {:error, "unexpected end of input, expected }"}

  defp parse_map([:close_map | rest], acc) do
    pairs = Enum.reverse(acc)

    if rem(length(pairs), 2) != 0 do
      {:error, "map requires even number of elements"}
    else
      map =
        pairs
        |> Enum.chunk_every(2)
        |> Map.new(fn [k, v] -> {k, v} end)

      {:ok, map, rest}
    end
  end

  defp parse_map([:discard | rest], acc) do
    case parse_form(rest) do
      {:ok, _discarded, rest2} -> parse_map(rest2, acc)
      {:error, _} = err -> err
    end
  end

  defp parse_map(tokens, acc) do
    case parse_form(tokens) do
      {:ok, value, rest} -> parse_map(rest, [value | acc])
      {:error, _} = err -> err
    end
  end

  # --- Vector ---

  defp parse_vector([], _acc), do: {:error, "unexpected end of input, expected ]"}

  defp parse_vector([:close_vector | rest], acc) do
    {:ok, Enum.reverse(acc), rest}
  end

  defp parse_vector([:discard | rest], acc) do
    case parse_form(rest) do
      {:ok, _discarded, rest2} -> parse_vector(rest2, acc)
      {:error, _} = err -> err
    end
  end

  defp parse_vector(tokens, acc) do
    case parse_form(tokens) do
      {:ok, value, rest} -> parse_vector(rest, [value | acc])
      {:error, _} = err -> err
    end
  end

  # --- List ---

  defp parse_list([], _acc), do: {:error, "unexpected end of input, expected )"}

  defp parse_list([:close_list | rest], acc) do
    {:ok, {:list, Enum.reverse(acc)}, rest}
  end

  defp parse_list([:discard | rest], acc) do
    case parse_form(rest) do
      {:ok, _discarded, rest2} -> parse_list(rest2, acc)
      {:error, _} = err -> err
    end
  end

  defp parse_list(tokens, acc) do
    case parse_form(tokens) do
      {:ok, value, rest} -> parse_list(rest, [value | acc])
      {:error, _} = err -> err
    end
  end

  # --- Set ---

  defp parse_set([], _acc), do: {:error, "unexpected end of input, expected }"}

  defp parse_set([:close_map | rest], acc) do
    {:ok, MapSet.new(acc), rest}
  end

  defp parse_set([:discard | rest], acc) do
    case parse_form(rest) do
      {:ok, _discarded, rest2} -> parse_set(rest2, acc)
      {:error, _} = err -> err
    end
  end

  defp parse_set(tokens, acc) do
    case parse_form(tokens) do
      {:ok, value, rest} -> parse_set(rest, [value | acc])
      {:error, _} = err -> err
    end
  end
end
