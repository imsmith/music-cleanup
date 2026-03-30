defmodule Slug.Transliterate do
  @moduledoc "Maps accented and diacritic characters to their ASCII equivalents."

  @mapping %{
    "À" => "A",
    "Á" => "A",
    "Â" => "A",
    "Ã" => "A",
    "Ä" => "A",
    "Å" => "A",
    "Æ" => "AE",
    "Ç" => "C",
    "È" => "E",
    "É" => "E",
    "Ê" => "E",
    "Ë" => "E",
    "Ì" => "I",
    "Í" => "I",
    "Î" => "I",
    "Ï" => "I",
    "Ð" => "D",
    "Ñ" => "N",
    "Ò" => "O",
    "Ó" => "O",
    "Ô" => "O",
    "Õ" => "O",
    "Ö" => "O",
    "Ø" => "O",
    "Ù" => "U",
    "Ú" => "U",
    "Û" => "U",
    "Ü" => "U",
    "Ý" => "Y",
    "Þ" => "Th",
    "ß" => "ss",
    "à" => "a",
    "á" => "a",
    "â" => "a",
    "ã" => "a",
    "ä" => "a",
    "å" => "a",
    "æ" => "ae",
    "ç" => "c",
    "è" => "e",
    "é" => "e",
    "ê" => "e",
    "ë" => "e",
    "ì" => "i",
    "í" => "i",
    "î" => "i",
    "ï" => "i",
    "ð" => "d",
    "ñ" => "n",
    "ò" => "o",
    "ó" => "o",
    "ô" => "o",
    "õ" => "o",
    "ö" => "o",
    "ø" => "o",
    "ù" => "u",
    "ú" => "u",
    "û" => "u",
    "ü" => "u",
    "ý" => "y",
    "þ" => "th",
    "ÿ" => "y",
    # Polish
    "Ł" => "L",
    "ł" => "l",
    "Ś" => "S",
    "ś" => "s",
    "Ź" => "Z",
    "ź" => "z",
    "Ż" => "Z",
    "ż" => "z",
    "Ą" => "A",
    "ą" => "a",
    "Ę" => "E",
    "ę" => "e",
    "Ć" => "C",
    "ć" => "c",
    "Ń" => "N",
    "ń" => "n",
    # Czech/Slovak
    "Č" => "C",
    "č" => "c",
    "Ř" => "R",
    "ř" => "r",
    "Š" => "S",
    "š" => "s",
    "Ž" => "Z",
    "ž" => "z"
  }

  @doc "Transliterates a string, replacing accented characters with ASCII equivalents."
  @spec transliterate(String.t()) :: String.t()
  def transliterate(string) do
    string
    |> String.graphemes()
    |> Enum.map(&map_char/1)
    |> Enum.join()
  end

  for {from, to} <- @mapping do
    defp map_char(unquote(from)), do: unquote(to)
  end

  defp map_char(char), do: char
end
