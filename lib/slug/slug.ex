defmodule Slug do
  @moduledoc "Generates URL-safe slugs from strings, with transliteration and edition tag preservation."

  alias Slug.Transliterate

  @edition_re ~r/\{edition-[^}]*\}/

  @doc "Converts a string into a URL-safe slug."
  @spec slugify(String.t()) :: String.t()
  def slugify(""), do: ""

  def slugify(string) do
    {tags, stripped} = extract_edition_tags(string)

    slug =
      stripped
      |> Transliterate.transliterate()
      |> String.downcase()
      |> String.replace(~r/[''']/, "")
      |> String.replace(~r/[^a-z0-9\s-]/, " ")
      |> String.replace(~r/\s+/, "-")
      |> String.replace(~r/-{2,}/, "-")
      |> String.trim("-")

    restore_edition_tags(slug, tags)
  end

  defp extract_edition_tags(string) do
    tags = Regex.scan(@edition_re, string) |> Enum.map(&hd/1)

    stripped =
      Regex.replace(@edition_re, string, fn _match ->
        " __EDITION_TAG__ "
      end)

    {tags, stripped}
  end

  defp restore_edition_tags(slug, []), do: slug

  defp restore_edition_tags(slug, tags) do
    Enum.reduce(tags, slug, fn tag, acc ->
      slugified_tag = slugify_edition_tag(tag)

      acc
      |> String.replace("edition-tag", slugified_tag, global: false)
      |> String.replace(~r/-{2,}/, "-")
      |> String.trim("-")
    end)
  end

  defp slugify_edition_tag(tag) do
    # Keep the braces, slugify the content inside
    inner =
      tag
      |> String.trim_leading("{")
      |> String.trim_trailing("}")
      |> Transliterate.transliterate()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9\s-]/, " ")
      |> String.replace(~r/\s+/, "-")
      |> String.replace(~r/-{2,}/, "-")
      |> String.trim("-")

    "{" <> inner <> "}"
  end
end
