defmodule MusicCleanup.Scanner.FfprobeTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.Scanner.Ffprobe

  @fixtures_dir Path.expand("../../support/fixtures", __DIR__)

  describe "probe/1 with tagged FLAC" do
    test "returns tags and technical metadata" do
      path = Path.join(@fixtures_dir, "tagged.flac")
      assert {:ok, result} = Ffprobe.probe(path)

      assert result.format == "flac"
      assert result.tags.artist == "Test Artist"
      assert result.tags.album_artist == "Test Album Artist"
      assert result.tags.album == "Test Album"
      assert result.tags.title == "Test Song"
      assert result.tags.track_num == 3
      assert result.tags.disc_num == 1
      assert result.tags.year == 2020
      assert result.tags.genre == "Rock"

      assert is_integer(result.technical.duration_ms)
      assert result.technical.duration_ms > 0
      assert is_integer(result.technical.sample_rate)
      assert is_integer(result.technical.channels)
    end
  end

  describe "probe/1 with untagged MP3" do
    test "returns nil tags for untagged file" do
      path = Path.join(@fixtures_dir, "untagged.mp3")
      assert {:ok, result} = Ffprobe.probe(path)

      assert result.format == "mp3"
      assert result.tags.artist == nil
      assert result.tags.album == nil
      assert result.tags.title == nil

      assert is_integer(result.technical.duration_ms)
    end
  end

  describe "probe/1 with missing file" do
    test "returns error for nonexistent file" do
      assert {:error, message} = Ffprobe.probe("/tmp/nonexistent_file_12345.flac")
      assert is_binary(message)
    end
  end

  describe "detect_format/1" do
    test "maps known format names" do
      assert Ffprobe.detect_format("flac") == "flac"
      assert Ffprobe.detect_format("mp3") == "mp3"
      assert Ffprobe.detect_format("ogg") == "ogg"
    end

    test "returns raw name for unknown formats" do
      assert Ffprobe.detect_format("wav") == "wav"
      assert Ffprobe.detect_format("aac") == "aac"
    end
  end
end
