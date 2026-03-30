defmodule MusicCleanup.DiscographerTest do
  @moduledoc false
  use ExUnit.Case, async: false

  alias MusicCleanup.{Db, Discographer}
  alias MusicCleanup.Db.Migrations

  setup do
    {:ok, db} = Db.open(":memory:")
    Migrations.run(db)

    # Insert test files: 3 Pink Floyd variants, 1 Radiohead, 1 nil artist
    files = [
      {"Pink Floyd", "Pink Floyd"},
      {"pink floyd", "pink floyd"},
      {"PINK FLOYD", "PINK FLOYD"},
      {"Radiohead", "Radiohead"},
      {nil, nil}
    ]

    Enum.each(files, fn {artist, album_artist} ->
      Db.execute(
        db,
        """
        INSERT INTO files (path, original_path, format, raw_artist, raw_album_artist)
        VALUES (?1, ?1, 'flac', ?2, ?3)
        """,
        ["/music/test_#{:erlang.unique_integer([:positive])}.flac", artist, album_artist]
      )
    end)

    Application.put_env(:music_cleanup, :musicbrainz_impl, MusicCleanup.MockMusicBrainz)

    on_exit(fn ->
      Application.delete_env(:music_cleanup, :musicbrainz_impl)
      Db.close(db)
    end)

    %{db: db}
  end

  test "extract_artists returns 2 normalized entries", %{db: db} do
    artists = Discographer.extract_artists(db)
    normalized = Enum.map(artists, & &1.normalized) |> Enum.sort()
    assert normalized == ["pink floyd", "radiohead"]
  end

  test "extract_artists collects all raw name variants for pink floyd", %{db: db} do
    artists = Discographer.extract_artists(db)
    pf = Enum.find(artists, &(&1.normalized == "pink floyd"))
    assert length(pf.raw_names) == 3
    assert "Pink Floyd" in pf.raw_names
    assert "pink floyd" in pf.raw_names
    assert "PINK FLOYD" in pf.raw_names
  end

  test "normalize_artist_name handles lowercase, trim, collapse whitespace, and nil" do
    assert Discographer.normalize_artist_name("  Pink  Floyd  ") == "pink floyd"
    assert Discographer.normalize_artist_name("RADIOHEAD") == "radiohead"
    assert Discographer.normalize_artist_name("  the   Beatles ") == "the beatles"
    assert Discographer.normalize_artist_name(nil) == nil
  end

  test "populate_artists_table inserts artists and aliases correctly", %{db: db} do
    artists = Discographer.extract_artists(db)
    Discographer.populate_artists_table(db, artists)

    {:ok, artist_rows} =
      Db.query(db, "SELECT normalized_name FROM artists ORDER BY normalized_name")

    assert artist_rows == [["pink floyd"], ["radiohead"]]

    {:ok, alias_rows} =
      Db.query(db, "SELECT raw_name FROM artist_aliases ORDER BY raw_name")

    raw_names = List.flatten(alias_rows)
    assert "Pink Floyd" in raw_names
    assert "pink floyd" in raw_names
    assert "PINK FLOYD" in raw_names
    assert "Radiohead" in raw_names
    assert length(raw_names) == 4
  end

  test "resolve_artists auto-resolves Pink Floyd with score 100", %{db: db} do
    artists = Discographer.extract_artists(db)
    Discographer.populate_artists_table(db, artists)
    Discographer.resolve_artists(db)

    {:ok, [[status, mbid, canonical]]} =
      Db.query(
        db,
        "SELECT status, mbid_artist, canonical_name FROM artists WHERE normalized_name = 'pink floyd'"
      )

    assert status == "resolved"
    assert mbid == "83d91898-7763-47d7-b03b-faaee37bbf57"
    assert canonical == "Pink Floyd"

    # Radiohead should be unresolvable (mock returns empty for unknown artists)
    {:ok, [[rh_status]]} =
      Db.query(
        db,
        "SELECT status FROM artists WHERE normalized_name = 'radiohead'"
      )

    assert rh_status == "unresolvable"
  end
end
