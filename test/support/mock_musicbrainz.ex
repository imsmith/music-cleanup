defmodule MusicCleanup.MockMusicBrainz do
  @moduledoc false
  @behaviour MusicCleanup.MusicBrainz

  @dsotm_tracks [
    {"Speak to Me", 65_000},
    {"Breathe", 169_000},
    {"On the Run", 216_000},
    {"Time", 413_000},
    {"The Great Gig in the Sky", 283_000},
    {"Money", 382_000},
    {"Us and Them", 462_000},
    {"Any Colour You Like", 206_000},
    {"Brain Damage", 228_000},
    {"Eclipse", 123_000}
  ]
  @dsotm_indexed Enum.with_index(@dsotm_tracks, 1)
  @floyd "83d91898-7763-47d7-b03b-faaee37bbf57"

  @impl true
  def search_artist("Pink Floyd") do
    {:ok,
     [
       %{
         mbid: "83d91898-7763-47d7-b03b-faaee37bbf57",
         name: "Pink Floyd",
         disambiguation: nil,
         score: 100
       }
     ]}
  end

  def search_artist("Boston") do
    {:ok,
     [
       %{
         mbid: "1f9df192-a621-4f54-8850-2c5373b7eac9",
         name: "Boston",
         disambiguation: "American rock band",
         score: 95
       },
       %{
         mbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
         name: "Boston",
         disambiguation: "soundtrack",
         score: 80
       }
     ]}
  end

  def search_artist(_), do: {:ok, []}

  @impl true
  def artist_discography("83d91898-7763-47d7-b03b-faaee37bbf57") do
    {:ok,
     [
       %{
         mbid_release_group: "rg-dark-side",
         title: "The Dark Side of the Moon",
         primary_type: "Album",
         secondary_types: [],
         first_release_date: "1973-03-01"
       },
       %{
         mbid_release_group: "rg-the-wall",
         title: "The Wall",
         primary_type: "Album",
         secondary_types: [],
         first_release_date: "1979-11-30"
       }
     ]}
  end

  def artist_discography(_), do: {:ok, []}

  @impl true
  def recording_releases("rec-comfortably-numb") do
    {:ok,
     [
       %{
         mbid_release: "rel-the-wall",
         release_title: "The Wall",
         mbid_release_group: "rg-the-wall",
         release_group_title: "The Wall",
         primary_type: "Album",
         secondary_types: [],
         first_release_date: "1979-11-30",
         us_release_date: "1979-11-30"
       },
       %{
         mbid_release: "rel-echoes",
         release_title: "Echoes: The Best of Pink Floyd",
         mbid_release_group: "rg-echoes",
         release_group_title: "Echoes: The Best of Pink Floyd",
         primary_type: "Album",
         secondary_types: ["Compilation"],
         first_release_date: "2001-11-05",
         us_release_date: "2001-11-06"
       }
     ]}
  end

  for {_track, n} <- @dsotm_indexed do
    def recording_releases(
          unquote("rec-dsotm-" <> String.pad_leading(Integer.to_string(n), 2, "0"))
        ) do
      {:ok,
       [
         %{
           mbid_release: "rel-dsotm",
           release_title: "The Dark Side of the Moon",
           mbid_release_group: "rg-dark-side",
           release_group_title: "The Dark Side of the Moon",
           primary_type: "Album",
           secondary_types: [],
           first_release_date: "1973-03-01",
           us_release_date: "1973-03-10"
         }
       ]}
    end
  end

  def recording_releases(_), do: {:ok, []}

  @impl true
  def recording_metadata("rec-comfortably-numb") do
    {:ok,
     %{
       title: "Comfortably Numb",
       artist_credit: "Pink Floyd",
       duration_ms: 382_000,
       mbid_artist: "83d91898-7763-47d7-b03b-faaee37bbf57"
     }}
  end

  for {{title, ms}, n} <- @dsotm_indexed do
    def recording_metadata(
          unquote("rec-dsotm-" <> String.pad_leading(Integer.to_string(n), 2, "0"))
        ) do
      {:ok,
       %{
         title: unquote(title),
         artist_credit: "Pink Floyd",
         duration_ms: unquote(ms),
         mbid_artist: @floyd
       }}
    end
  end

  def recording_metadata(_), do: {:error, :not_found}

  @impl true
  def search_recording("Comfortably Numb") do
    {:ok,
     [
       %{
         mbid_recording: "rec-comfortably-numb",
         title: "Comfortably Numb",
         artist_credit: "Pink Floyd",
         length_ms: 382_000,
         releases: [%{mbid_release: "rel-the-wall", title: "The Wall", date: "1979-11-30"}]
       }
     ]}
  end

  def search_recording(_), do: {:ok, []}

  @impl true
  def search_release("Dark Side of the Moon Pink Floyd") do
    {:ok,
     [
       %{
         mbid_release: "rel-dsotm",
         title: "The Dark Side of the Moon",
         artist_credit: "Pink Floyd",
         date: "1973-03-01",
         country: "GB",
         track_count: 10,
         mbid_release_group: "rg-dark-side",
         primary_type: "Album",
         secondary_types: []
       }
     ]}
  end

  def search_release(_), do: {:ok, []}

  @impl true
  def release_tracks("rel-dsotm") do
    {:ok,
     for {{title, ms}, n} <- @dsotm_indexed do
       %{
         position: n,
         number: Integer.to_string(n),
         title: title,
         mbid_recording: "rec-dsotm-" <> String.pad_leading(Integer.to_string(n), 2, "0"),
         length_ms: ms,
         disc: 1,
         artist_credit: "Pink Floyd"
       }
     end}
  end

  def release_tracks(_), do: {:ok, []}
end
