defmodule MusicCleanup.Scanner.TagNormalizer do
  @moduledoc """
  Extracts and normalizes tags from ffprobe JSON output.

  Tags live in different places depending on format (format.tags vs streams[0].tags)
  and key casing varies (lowercase for MP3, uppercase for FLAC/OGG, sometimes mixed).
  This module merges both sources and does case-insensitive lookup with candidate key names.
  """

  @candidate_keys %{
    artist: ["artist", "ARTIST"],
    album_artist: ["album_artist", "ALBUMARTIST", "albumartist", "ALBUM_ARTIST"],
    album: ["album", "ALBUM"],
    title: ["title", "TITLE"],
    track: ["track", "TRACKNUMBER", "tracknumber", "TRACKNUM"],
    disc: ["disc", "DISCNUMBER", "discnumber", "DISCNUM"],
    date: ["date", "DATE", "YEAR", "year"],
    genre: ["genre", "GENRE"]
  }

  @doc """
  Extracts normalized tag metadata from ffprobe JSON data.

  Returns a map with keys: :artist, :album_artist, :album, :title,
  :track_num, :disc_num, :year, :genre. Values are strings, integers, or nil.
  """
  @spec extract_tags(map()) :: map()
  def extract_tags(data) do
    tags = merge_tags(data)

    %{
      artist: lookup(tags, :artist),
      album_artist: lookup(tags, :album_artist),
      album: lookup(tags, :album),
      title: lookup(tags, :title),
      track_num: lookup(tags, :track) |> parse_track_disc(),
      disc_num: lookup(tags, :disc) |> parse_track_disc(),
      year: lookup(tags, :date) |> parse_year(),
      genre: lookup(tags, :genre)
    }
  end

  @doc """
  Extracts technical metadata from ffprobe JSON data.

  Returns a map with keys: :duration_ms, :bitrate, :sample_rate, :channels, :size_bytes.
  """
  @spec extract_technical(map()) :: map()
  def extract_technical(data) do
    format = Map.get(data, "format", %{})
    stream = first_stream(data)

    %{
      duration_ms: format |> Map.get("duration") |> parse_duration(),
      bitrate: format |> Map.get("bit_rate") |> parse_int(),
      sample_rate: stream |> Map.get("sample_rate") |> parse_int(),
      channels: stream |> Map.get("channels") |> parse_int(),
      size_bytes: format |> Map.get("size") |> parse_int()
    }
  end

  # Merge tags from format.tags and streams[0].tags into a single map.
  # Format tags take precedence (stream tags are base, format overlaid on top).
  defp merge_tags(data) do
    stream_tags =
      data
      |> first_stream()
      |> Map.get("tags", %{})

    format_tags =
      data
      |> Map.get("format", %{})
      |> Map.get("tags", %{})

    Map.merge(stream_tags, format_tags)
  end

  defp first_stream(data) do
    data
    |> Map.get("streams", [])
    |> List.first(%{})
  end

  defp lookup(tags, field) do
    candidates = Map.fetch!(@candidate_keys, field)

    Enum.find_value(candidates, fn key ->
      Map.get(tags, key)
    end)
  end

  defp parse_track_disc(nil), do: nil

  defp parse_track_disc(value) when is_integer(value), do: value

  defp parse_track_disc(value) when is_binary(value) do
    value
    |> String.split("/")
    |> List.first()
    |> String.trim()
    |> String.to_integer()
  rescue
    ArgumentError -> nil
  end

  defp parse_year(nil), do: nil

  defp parse_year(value) when is_binary(value) do
    value
    |> String.slice(0, 4)
    |> String.to_integer()
  rescue
    ArgumentError -> nil
  end

  defp parse_duration(nil), do: nil

  defp parse_duration(value) when is_binary(value) do
    {seconds, _} = Float.parse(value)
    round(seconds * 1000)
  end

  defp parse_int(nil), do: nil
  defp parse_int(value) when is_integer(value), do: value

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, _} -> int
      :error -> nil
    end
  end
end
