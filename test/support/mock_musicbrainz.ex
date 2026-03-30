defmodule MusicCleanup.MockMusicBrainz do
  @moduledoc false
  @behaviour MusicCleanup.MusicBrainz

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

  def recording_metadata(_), do: {:error, :not_found}
end
