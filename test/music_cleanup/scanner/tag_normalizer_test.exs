defmodule MusicCleanup.Scanner.TagNormalizerTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.Scanner.TagNormalizer

  # MP3-style: lowercase tags in format.tags
  describe "extract_tags/1 with MP3 lowercase tags" do
    test "extracts all fields from lowercase format.tags" do
      data = %{
        "format" => %{
          "tags" => %{
            "artist" => "Led Zeppelin",
            "album_artist" => "Led Zeppelin",
            "album" => "IV",
            "title" => "Black Dog",
            "track" => "1",
            "disc" => "1",
            "date" => "1971",
            "genre" => "Rock"
          }
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.artist == "Led Zeppelin"
      assert tags.album_artist == "Led Zeppelin"
      assert tags.album == "IV"
      assert tags.title == "Black Dog"
      assert tags.track_num == 1
      assert tags.disc_num == 1
      assert tags.year == 1971
      assert tags.genre == "Rock"
    end
  end

  # FLAC-style: uppercase tags in format.tags
  describe "extract_tags/1 with FLAC uppercase tags" do
    test "extracts all fields from uppercase format.tags" do
      data = %{
        "format" => %{
          "tags" => %{
            "ARTIST" => "Pink Floyd",
            "ALBUMARTIST" => "Pink Floyd",
            "ALBUM" => "The Wall",
            "TITLE" => "Comfortably Numb",
            "TRACKNUMBER" => "6",
            "DISCNUMBER" => "2",
            "DATE" => "1979-11-30",
            "GENRE" => "Progressive Rock"
          }
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.artist == "Pink Floyd"
      assert tags.album_artist == "Pink Floyd"
      assert tags.album == "The Wall"
      assert tags.title == "Comfortably Numb"
      assert tags.track_num == 6
      assert tags.disc_num == 2
      assert tags.year == 1979
      assert tags.genre == "Progressive Rock"
    end
  end

  # OGG-style: tags in streams[0].tags
  describe "extract_tags/1 with OGG stream tags" do
    test "extracts tags from streams[0].tags" do
      data = %{
        "streams" => [
          %{
            "tags" => %{
              "ARTIST" => "Radiohead",
              "ALBUM" => "OK Computer",
              "TITLE" => "Paranoid Android",
              "TRACKNUMBER" => "2",
              "DATE" => "1997"
            }
          }
        ]
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.artist == "Radiohead"
      assert tags.album == "OK Computer"
      assert tags.title == "Paranoid Android"
      assert tags.track_num == 2
      assert tags.year == 1997
    end
  end

  describe "extract_tags/1 with missing tags" do
    test "returns nil for missing fields" do
      data = %{
        "format" => %{
          "tags" => %{
            "artist" => "Unknown"
          }
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.artist == "Unknown"
      assert tags.album_artist == nil
      assert tags.album == nil
      assert tags.title == nil
      assert tags.track_num == nil
      assert tags.disc_num == nil
      assert tags.year == nil
      assert tags.genre == nil
    end

    test "handles completely empty data" do
      tags = TagNormalizer.extract_tags(%{})

      assert tags.artist == nil
      assert tags.album == nil
    end
  end

  describe "extract_tags/1 track/disc parsing" do
    test "parses N/M format track number" do
      data = %{
        "format" => %{
          "tags" => %{"track" => "3/12", "disc" => "1/2"}
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.track_num == 3
      assert tags.disc_num == 1
    end

    test "parses plain integer track number" do
      data = %{
        "format" => %{
          "tags" => %{"track" => "7"}
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.track_num == 7
    end

    test "parses integer value track number" do
      data = %{
        "format" => %{
          "tags" => %{"track" => 5}
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.track_num == 5
    end
  end

  describe "extract_tags/1 date parsing" do
    test "extracts year from full date string" do
      data = %{
        "format" => %{
          "tags" => %{"date" => "2019-03-15"}
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.year == 2019
    end

    test "extracts year-only date" do
      data = %{
        "format" => %{
          "tags" => %{"DATE" => "1997"}
        }
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.year == 1997
    end
  end

  describe "extract_tags/1 merges format and stream tags" do
    test "stream tags fill in gaps from format tags" do
      data = %{
        "format" => %{
          "tags" => %{
            "artist" => "Tool"
          }
        },
        "streams" => [
          %{
            "tags" => %{
              "ALBUM" => "Lateralus",
              "TITLE" => "Schism"
            }
          }
        ]
      }

      tags = TagNormalizer.extract_tags(data)

      assert tags.artist == "Tool"
      assert tags.album == "Lateralus"
      assert tags.title == "Schism"
    end
  end

  describe "extract_technical/1" do
    test "extracts technical metadata from format and stream" do
      data = %{
        "format" => %{
          "duration" => "234.567890",
          "bit_rate" => "320000",
          "size" => "9382715"
        },
        "streams" => [
          %{
            "sample_rate" => "44100",
            "channels" => 2
          }
        ]
      }

      tech = TagNormalizer.extract_technical(data)

      assert tech.duration_ms == 234_568
      assert tech.bitrate == 320_000
      assert tech.sample_rate == 44_100
      assert tech.channels == 2
      assert tech.size_bytes == 9_382_715
    end

    test "handles missing technical fields" do
      tech = TagNormalizer.extract_technical(%{})

      assert tech.duration_ms == nil
      assert tech.bitrate == nil
      assert tech.sample_rate == nil
      assert tech.channels == nil
      assert tech.size_bytes == nil
    end

    test "handles string channels" do
      data = %{
        "streams" => [
          %{
            "channels" => "2"
          }
        ]
      }

      tech = TagNormalizer.extract_technical(data)

      assert tech.channels == 2
    end
  end
end
