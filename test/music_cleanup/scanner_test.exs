defmodule MusicCleanup.ScannerTest do
  @moduledoc false
  use ExUnit.Case, async: false

  alias MusicCleanup.{Db, Scanner}
  alias MusicCleanup.Db.Migrations

  @fixtures_dir Path.join([__DIR__, "..", "support", "fixtures"])

  setup do
    {:ok, db} = Db.open(":memory:")
    Migrations.run(db)
    %{db: db}
  end

  test "scans a directory and inserts files into DB", %{db: db} do
    {:ok, count} = Scanner.scan(db, @fixtures_dir)
    assert count >= 2

    {:ok, rows} = Db.query(db, "SELECT format, status FROM files")
    formats = Enum.map(rows, &List.first/1)
    statuses = Enum.map(rows, &Enum.at(&1, 1))

    assert "flac" in formats
    assert "mp3" in formats
    assert Enum.all?(statuses, &(&1 == "scanned"))
  end

  test "is idempotent", %{db: db} do
    {:ok, first_count} = Scanner.scan(db, @fixtures_dir)
    assert first_count >= 2

    {:ok, second_count} = Scanner.scan(db, @fixtures_dir)
    assert second_count == 0

    {:ok, rows} = Db.query(db, "SELECT id FROM files")
    assert length(rows) == first_count
  end

  test "reads tags from tagged files", %{db: db} do
    Scanner.scan(db, @fixtures_dir)

    {:ok, rows} =
      Db.query(db, "SELECT raw_artist, raw_album, raw_title FROM files WHERE format = 'flac'")

    assert length(rows) >= 1
    [artist, album, title] = List.first(rows)
    assert artist == "Test Artist"
    assert album == "Test Album"
    assert title == "Test Song"
  end

  test "handles untagged files", %{db: db} do
    Scanner.scan(db, @fixtures_dir)

    {:ok, rows} = Db.query(db, "SELECT raw_artist FROM files WHERE format = 'mp3'")
    assert length(rows) >= 1
    [artist] = List.first(rows)
    assert artist == nil
  end

  test "records technical metadata", %{db: db} do
    Scanner.scan(db, @fixtures_dir)

    {:ok, rows} =
      Db.query(
        db,
        "SELECT duration_ms, sample_rate, channels FROM files WHERE format = 'flac'"
      )

    assert length(rows) >= 1
    [duration_ms, sample_rate, channels] = List.first(rows)
    assert duration_ms > 0
    assert sample_rate > 0
    assert channels > 0
  end

  test "skips non-audio files", %{db: db} do
    tmp_dir = Path.join(System.tmp_dir!(), "scanner_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(tmp_dir)
    File.write!(Path.join(tmp_dir, "readme.txt"), "not audio")

    try do
      {:ok, count} = Scanner.scan(db, tmp_dir)
      assert count == 0
    after
      File.rm_rf!(tmp_dir)
    end
  end
end
