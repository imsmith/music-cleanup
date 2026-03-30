defmodule Edn do
  @moduledoc """
  EDN (Extensible Data Notation) parser for Elixir.

  Full implementation of the EDN spec. Designed to be extracted as a standalone hex package.
  """

  @spec decode(String.t()) :: {:ok, term()} | {:error, String.t()}
  def decode(input) when is_binary(input) do
    with {:ok, tokens} <- Edn.Lexer.tokenize(input) do
      Edn.Parser.parse(tokens)
    end
  end

  @spec decode_file(Path.t()) :: {:ok, term()} | {:error, String.t()}
  def decode_file(path) do
    case File.read(path) do
      {:ok, contents} -> decode(contents)
      {:error, reason} -> {:error, "failed to read #{path}: #{reason}"}
    end
  end
end
