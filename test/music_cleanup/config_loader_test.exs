defmodule MusicCleanup.ConfigLoaderTest do
  @moduledoc """
  Tests for MusicCleanup.ConfigLoader — EDN config loading, validation, and normalization.
  """
  use ExUnit.Case, async: true
  alias MusicCleanup.ConfigLoader

  @valid_config """
  {:paths
   {:library-root "/mnt/nas/music"
    :source-root "/mnt/nas/music-unsorted"}
   :music-url "https://music.example.com"
   :databases
   {:mode :remote}
   :naming
   {:song-format :title
    :album-format "{album} ({year})"}
   :behavior
   {:on-organize :move
    :format-preference [:flac :ogg :mp3]
    :mp3-min-bitrate 192}}
  """

  describe "load/1" do
    @tag :tmp_dir
    test "loads and validates a config file", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "config.edn")
      File.write!(path, @valid_config)
      assert {:ok, config} = ConfigLoader.load(path)
      assert config.paths.library_root == "/mnt/nas/music"
      assert config.paths.source_root == "/mnt/nas/music-unsorted"
      assert config.music_url == "https://music.example.com"
      assert config.behavior.format_preference == [:flac, :ogg, :mp3]
    end

    test "returns error for missing file" do
      assert {:error, _} = ConfigLoader.load("/nonexistent.edn")
    end

    @tag :tmp_dir
    test "returns error for missing required key", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "bad.edn")
      File.write!(path, ~s({:paths {:library-root "/mnt" :source-root "/src"}}))
      assert {:error, msg} = ConfigLoader.load(path)
      assert msg =~ "music-url"
    end
  end

  describe "normalize/1" do
    test "converts EDN keyword keys to underscore atoms" do
      edn = %{:"library-root" => "/mnt", :"source-root" => "/src"}
      assert ConfigLoader.normalize(edn) == %{library_root: "/mnt", source_root: "/src"}
    end

    test "normalizes nested maps" do
      edn = %{paths: %{:"library-root" => "/mnt"}}
      assert ConfigLoader.normalize(edn) == %{paths: %{library_root: "/mnt"}}
    end
  end
end
