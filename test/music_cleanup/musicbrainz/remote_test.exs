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
end
