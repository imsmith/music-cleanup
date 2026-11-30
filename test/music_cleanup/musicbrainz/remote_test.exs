defmodule MusicCleanup.MusicBrainz.RemoteTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.MusicBrainz.Remote

  describe "parse_artist_search/1" do
    test "parses artist search results" do
      json = %{
        "artists" => [
          %{
            "id" => "some-mbid-1",
            "name" => "Pink Floyd",
            "disambiguation" => "English rock band",
            "score" => 100
          },
          %{
            "id" => "some-mbid-2",
            "name" => "Pink Floyd Tribute",
            "disambiguation" => "",
            "score" => 42
          }
        ]
      }

      assert [first, second] = Remote.parse_artist_search(json)
      assert first.mbid == "some-mbid-1"
      assert first.name == "Pink Floyd"
      assert first.disambiguation == "English rock band"
      assert first.score == 100
      assert second.score == 42
    end

    test "returns empty list for missing artists key" do
      assert Remote.parse_artist_search(%{}) == []
    end

    test "returns empty list for empty artists" do
      assert Remote.parse_artist_search(%{"artists" => []}) == []
    end
  end

  describe "parse_discography/1" do
    test "parses release groups" do
      json = %{
        "release-groups" => [
          %{
            "id" => "rg-1",
            "title" => "The Wall",
            "primary-type" => "Album",
            "secondary-types" => [],
            "first-release-date" => "1979-11-30"
          }
        ]
      }

      assert [rg] = Remote.parse_discography(json)
      assert rg.mbid_release_group == "rg-1"
      assert rg.title == "The Wall"
      assert rg.primary_type == "Album"
      assert rg.secondary_types == []
      assert rg.first_release_date == "1979-11-30"
    end

    test "returns empty list for missing release-groups key" do
      assert Remote.parse_discography(%{}) == []
    end
  end

  describe "parse_recording_releases/1" do
    test "parses releases with release groups" do
      json = %{
        "releases" => [
          %{
            "id" => "rel-1",
            "title" => "The Wall",
            "release-group" => %{
              "id" => "rg-1",
              "title" => "The Wall",
              "primary-type" => "Album",
              "secondary-types" => ["Live"]
            },
            "date" => "1979-11-30",
            "release-events" => [
              %{
                "date" => "1979-12-08",
                "area" => %{"iso-3166-1-codes" => ["US"]}
              },
              %{
                "date" => "1979-11-30",
                "area" => %{"iso-3166-1-codes" => ["GB"]}
              }
            ]
          }
        ]
      }

      assert [rel] = Remote.parse_recording_releases(json)
      assert rel.mbid_release == "rel-1"
      assert rel.release_title == "The Wall"
      assert rel.mbid_release_group == "rg-1"
      assert rel.release_group_title == "The Wall"
      assert rel.primary_type == "Album"
      assert rel.secondary_types == ["Live"]
      assert rel.first_release_date == "1979-11-30"
      assert rel.us_release_date == "1979-12-08"
    end

    test "returns nil us_release_date when no US event" do
      json = %{
        "releases" => [
          %{
            "id" => "rel-1",
            "title" => "Something",
            "release-group" => %{
              "id" => "rg-1",
              "title" => "Something",
              "primary-type" => "Album",
              "secondary-types" => []
            },
            "date" => "2000-01-01",
            "release-events" => [
              %{"date" => "2000-01-01", "area" => %{"iso-3166-1-codes" => ["GB"]}}
            ]
          }
        ]
      }

      assert [rel] = Remote.parse_recording_releases(json)
      assert rel.us_release_date == nil
    end

    test "returns empty list for missing releases key" do
      assert Remote.parse_recording_releases(%{}) == []
    end
  end

  describe "parse_recording_metadata/1" do
    test "parses recording with multiple artist credits" do
      json = %{
        "title" => "Comfortably Numb",
        "length" => 382_293,
        "artist-credit" => [
          %{
            "name" => "Pink Floyd",
            "artist" => %{"id" => "artist-1"},
            "joinphrase" => " feat. "
          },
          %{
            "name" => "David Gilmour",
            "artist" => %{"id" => "artist-2"},
            "joinphrase" => ""
          }
        ]
      }

      result = Remote.parse_recording_metadata(json)
      assert result.title == "Comfortably Numb"
      assert result.duration_ms == 382_293
      assert result.artist_credit == "Pink Floyd feat. David Gilmour"
      assert result.mbid_artist == "artist-1"
    end

    test "handles single artist credit" do
      json = %{
        "title" => "Time",
        "length" => 413_000,
        "artist-credit" => [
          %{
            "name" => "Pink Floyd",
            "artist" => %{"id" => "artist-1"},
            "joinphrase" => ""
          }
        ]
      }

      result = Remote.parse_recording_metadata(json)
      assert result.artist_credit == "Pink Floyd"
      assert result.mbid_artist == "artist-1"
    end

    test "handles missing artist-credit" do
      json = %{"title" => "Unknown", "length" => 0}

      result = Remote.parse_recording_metadata(json)
      assert result.artist_credit == ""
      assert result.mbid_artist == nil
    end
  end

  describe "parse_recording_search/1" do
    test "extracts recordings with their releases" do
      json = %{
        "recordings" => [
          %{
            "id" => "rec-1",
            "title" => "Comfortably Numb",
            "length" => 382_000,
            "artist-credit" => [%{"name" => "Pink Floyd", "joinphrase" => ""}],
            "releases" => [%{"id" => "rel-1", "title" => "The Wall", "date" => "1979-11-30"}]
          },
          %{"id" => "rec-2", "title" => "No Length", "releases" => nil}
        ]
      }

      assert [r1, r2] = Remote.parse_recording_search(json)

      assert r1 == %{
               mbid_recording: "rec-1",
               title: "Comfortably Numb",
               artist_credit: "Pink Floyd",
               length_ms: 382_000,
               releases: [%{mbid_release: "rel-1", title: "The Wall", date: "1979-11-30"}]
             }

      assert r2.length_ms == nil
      assert r2.releases == []
    end

    test "returns [] for unexpected shape" do
      assert Remote.parse_recording_search(%{}) == []
    end
  end

  describe "parse_release_search/1" do
    test "extracts releases, summing media track counts" do
      json = %{
        "releases" => [
          %{
            "id" => "rel-1",
            "title" => "The Dark Side of the Moon",
            "date" => "1973-03-01",
            "country" => "GB",
            "artist-credit" => [%{"name" => "Pink Floyd", "joinphrase" => ""}],
            "release-group" => %{
              "id" => "rg-1",
              "primary-type" => "Album",
              "secondary-types" => ["Compilation"]
            },
            "media" => [%{"track-count" => 6}, %{"track-count" => 4}]
          },
          %{"id" => "rel-2", "title" => "Top Level", "track-count" => 3}
        ]
      }

      assert [r1, r2] = Remote.parse_release_search(json)

      assert r1 == %{
               mbid_release: "rel-1",
               title: "The Dark Side of the Moon",
               artist_credit: "Pink Floyd",
               date: "1973-03-01",
               country: "GB",
               track_count: 10,
               mbid_release_group: "rg-1",
               primary_type: "Album",
               secondary_types: ["Compilation"]
             }

      assert r2.track_count == 3
      assert r2.mbid_release_group == nil
      assert r2.secondary_types == []
    end

    test "track_count is nil when absent" do
      assert [%{track_count: nil}] =
               Remote.parse_release_search(%{"releases" => [%{"id" => "x"}]})
    end
  end

  describe "parse_release_tracks/1" do
    test "flattens media into tracks with disc, number and artist credit" do
      json = %{
        "artist-credit" => [%{"name" => "Release Artist", "joinphrase" => ""}],
        "media" => [
          %{
            "position" => 1,
            "tracks" => [
              %{
                "position" => 1,
                "number" => "A1",
                "title" => "Speak to Me",
                "length" => 65_000,
                "recording" => %{
                  "id" => "rec-1",
                  "artist-credit" => [
                    %{"name" => "Pink", "joinphrase" => " & "},
                    %{"name" => "Floyd", "joinphrase" => ""}
                  ]
                }
              }
            ]
          },
          %{
            "position" => 2,
            "tracks" => [
              %{
                "position" => 1,
                "number" => "1",
                "title" => "Breathe",
                "recording" => %{"id" => "rec-2"}
              }
            ]
          }
        ]
      }

      assert [t1, t2] = Remote.parse_release_tracks(json)

      assert t1 == %{
               position: 1,
               number: "A1",
               title: "Speak to Me",
               mbid_recording: "rec-1",
               length_ms: 65_000,
               disc: 1,
               artist_credit: "Pink & Floyd"
             }

      assert t2.disc == 2
      assert t2.length_ms == nil
      assert t2.artist_credit == "Release Artist"
    end

    test "returns [] for unexpected shape" do
      assert Remote.parse_release_tracks(%{}) == []
    end
  end
end
