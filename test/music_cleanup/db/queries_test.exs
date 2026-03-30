defmodule MusicCleanup.Db.QueriesTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias MusicCleanup.Db
  alias MusicCleanup.Db.Migrations
  alias MusicCleanup.Db.Queries

  @insert_sql """
  INSERT INTO files (
    path, original_path, format, status,
    raw_artist, raw_album_artist, raw_album, raw_title,
    raw_track_num, raw_year, raw_genre,
    duration_ms, sample_rate, channels, size_bytes
  ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  """

  setup do
    {:ok, db} = Db.open(":memory:")
    :ok = Migrations.run(db)

    seed_data = [
      # 1. flac, scanned, full tags
      [
        "/m/1.flac",
        "/m/1.flac",
        "flac",
        "scanned",
        "Artist A",
        "Album Artist A",
        "Album 1",
        "Song 1",
        1,
        2020,
        "Rock",
        300_000,
        44100,
        2,
        30_000_000
      ],
      # 2. flac, scanned, full tags
      [
        "/m/2.flac",
        "/m/2.flac",
        "flac",
        "scanned",
        "Artist A",
        "Album Artist A",
        "Album 1",
        "Song 2",
        2,
        2020,
        "Rock",
        240_000,
        44100,
        2,
        25_000_000
      ],
      # 3. flac, scanned, no album_artist, no genre
      [
        "/m/3.flac",
        "/m/3.flac",
        "flac",
        "scanned",
        "Artist B",
        nil,
        "Album 2",
        "Song 3",
        1,
        1997,
        nil,
        180_000,
        48000,
        2,
        20_000_000
      ],
      # 4. mp3, scanned, untagged
      [
        "/m/4.mp3",
        "/m/4.mp3",
        "mp3",
        "scanned",
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        200_000,
        44100,
        2,
        5_000_000
      ],
      # 5. mp3, scanned, full tags
      [
        "/m/5.mp3",
        "/m/5.mp3",
        "mp3",
        "scanned",
        "Artist C",
        "Artist C",
        "Album 3",
        "Song 5",
        1,
        2015,
        "Pop",
        210_000,
        44100,
        2,
        6_000_000
      ],
      # 6. mp3, error, all nil technical
      [
        "/m/6.mp3",
        "/m/6.mp3",
        "mp3",
        "error",
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil,
        nil
      ]
    ]

    for params <- seed_data do
      :ok = Db.execute(db, @insert_sql, params)
    end

    on_exit(fn -> Db.close(db) end)
    %{db: db}
  end

  describe "count_by_format/1" do
    test "returns correct counts per format", %{db: db} do
      {:ok, result} = Queries.count_by_format(db)
      assert result == %{"flac" => 3, "mp3" => 3}
    end
  end

  describe "count_by_status/1" do
    test "returns correct counts per status", %{db: db} do
      {:ok, result} = Queries.count_by_status(db)
      assert result == %{"scanned" => 5, "error" => 1}
    end
  end

  describe "tag_completeness/1" do
    test "counts non-null non-empty tag fields", %{db: db} do
      {:ok, result} = Queries.tag_completeness(db)
      assert result.total == 6
      # files 1,2,3,5 have artist
      assert result.has_artist == 4
      # files 1,2,5 have album_artist
      assert result.has_album_artist == 3
      # files 1,2,3,5 have album
      assert result.has_album == 4
      # files 1,2,3,5 have title
      assert result.has_title == 4
      # files 1,2,3,5 have track_num
      assert result.has_track_num == 4
      # files 1,2,3,5 have year
      assert result.has_year == 4
    end
  end

  describe "size_stats/1" do
    test "returns correct aggregate size statistics", %{db: db} do
      {:ok, result} = Queries.size_stats(db)
      # 5 files have size_bytes (file 6 is nil)
      # total = 30M + 25M + 20M + 5M + 6M = 86M
      assert result.total == 86_000_000
      assert result.max == 30_000_000
      assert result.min == 5_000_000
      assert is_integer(result.avg)
      assert is_integer(result.median)
    end
  end

  describe "duration_stats/1" do
    test "returns correct aggregate duration statistics", %{db: db} do
      {:ok, result} = Queries.duration_stats(db)
      # 5 files have duration (file 6 is nil)
      assert result.max == 300_000
      assert result.min == 180_000
      assert is_integer(result.avg)
      assert is_integer(result.median)
    end
  end

  describe "distinct_counts/1" do
    test "returns distinct artist and album counts", %{db: db} do
      {:ok, result} = Queries.distinct_counts(db)
      # distinct album_artists: Album Artist A, Artist C (nil excluded) = 2
      # BUT Artist B has no album_artist, so row 3 contributes album but not artist
      assert result.artists == 2
      # distinct albums: Album 1, Album 2, Album 3 = 3
      assert result.albums == 3
    end
  end

  describe "search/2" do
    test "matches by title", %{db: db} do
      {:ok, results} = Queries.search(db, "Song 1")
      assert length(results) == 1
      assert hd(results).title == "Song 1"
    end

    test "matches by artist", %{db: db} do
      {:ok, results} = Queries.search(db, "Artist A")
      # Artist A appears as raw_artist in files 1,2 and as album_artist in 1,2
      assert length(results) == 2
    end

    test "case-insensitive match", %{db: db} do
      {:ok, results} = Queries.search(db, "song 5")
      assert length(results) == 1
    end

    test "no match returns empty list", %{db: db} do
      {:ok, results} = Queries.search(db, "nonexistent")
      assert results == []
    end
  end
end
