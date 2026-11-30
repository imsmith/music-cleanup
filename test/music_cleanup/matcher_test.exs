defmodule MusicCleanup.MatcherTest do
  @moduledoc false
  use ExUnit.Case, async: false

  alias MusicCleanup.{Db, Matcher}
  alias MusicCleanup.Db.Migrations

  setup do
    {:ok, db} = Db.open(":memory:")
    Migrations.run(db)

    Application.put_env(:music_cleanup, :acoustid_impl, MusicCleanup.MockAcoustID)
    Application.put_env(:music_cleanup, :musicbrainz_impl, MusicCleanup.MockMusicBrainz)
    Application.put_env(:music_cleanup, :wikidata_impl, MusicCleanup.MockWikidata)

    on_exit(fn ->
      Application.delete_env(:music_cleanup, :acoustid_impl)
      Application.delete_env(:music_cleanup, :musicbrainz_impl)
      Application.delete_env(:music_cleanup, :wikidata_impl)
      Db.close(db)
    end)

    %{db: db}
  end

  # --- rank_releases/1 ---

  test "rank_releases: Album above Compilation" do
    releases = [
      %{
        primary_type: "Album",
        secondary_types: ["Compilation"],
        first_release_date: "2001-01-01"
      },
      %{primary_type: "Album", secondary_types: [], first_release_date: "1979-11-30"}
    ]

    ranked = Matcher.rank_releases(releases)
    assert hd(ranked).first_release_date == "1979-11-30"
    assert List.last(ranked).secondary_types == ["Compilation"]
  end

  test "rank_releases: Single above Compilation" do
    releases = [
      %{
        primary_type: "Album",
        secondary_types: ["Compilation"],
        first_release_date: "2001-01-01"
      },
      %{primary_type: "Single", secondary_types: [], first_release_date: "1980-01-01"}
    ]

    ranked = Matcher.rank_releases(releases)
    assert hd(ranked).primary_type == "Single"
  end

  test "rank_releases: earlier Album above later Album" do
    releases = [
      %{primary_type: "Album", secondary_types: [], first_release_date: "1979-11-30"},
      %{primary_type: "Album", secondary_types: [], first_release_date: "1973-03-01"}
    ]

    ranked = Matcher.rank_releases(releases)
    assert hd(ranked).first_release_date == "1973-03-01"
  end

  test "rank_releases: handles nil dates (dated first)" do
    releases = [
      %{primary_type: "Album", secondary_types: [], first_release_date: nil},
      %{primary_type: "Album", secondary_types: [], first_release_date: "1979-11-30"}
    ]

    ranked = Matcher.rank_releases(releases)
    assert hd(ranked).first_release_date == "1979-11-30"
    assert List.last(ranked).first_release_date == nil
  end

  # --- release_tier/1 ---

  test "release_tier: Album no secondary = 1" do
    assert Matcher.release_tier(%{primary_type: "Album", secondary_types: []}) == 1
  end

  test "release_tier: Single = 2" do
    assert Matcher.release_tier(%{primary_type: "Single", secondary_types: []}) == 2
  end

  test "release_tier: EP = 2" do
    assert Matcher.release_tier(%{primary_type: "EP", secondary_types: []}) == 2
  end

  test "release_tier: Album + Live = 3" do
    assert Matcher.release_tier(%{primary_type: "Album", secondary_types: ["Live"]}) == 3
  end

  test "release_tier: Album + Compilation = 4" do
    assert Matcher.release_tier(%{primary_type: "Album", secondary_types: ["Compilation"]}) == 4
  end

  # --- classify_album_type/1 ---

  test "classify_album_type: Soundtrack" do
    assert Matcher.classify_album_type(%{secondary_types: ["Soundtrack"]}) == "soundtrack"
  end

  test "classify_album_type: Compilation" do
    assert Matcher.classify_album_type(%{secondary_types: ["Compilation"]}) == "compilation"
  end

  test "classify_album_type: Live -> artist" do
    assert Matcher.classify_album_type(%{secondary_types: ["Live"]}) == "artist"
  end

  test "classify_album_type: empty -> artist" do
    assert Matcher.classify_album_type(%{secondary_types: []}) == "artist"
  end

  test "classify_album_type: no secondary_types key -> artist" do
    assert Matcher.classify_album_type(%{}) == "artist"
  end

  test "classify_album_type: Mixtape/Street -> mix-tape" do
    assert Matcher.classify_album_type(%{secondary_types: ["Mixtape/Street"]}) == "mix-tape"
  end

  test "classify_album_type: DJ-mix -> mix-tape" do
    assert Matcher.classify_album_type(%{secondary_types: ["DJ-mix"]}) == "mix-tape"
  end

  # --- identify/2 integration ---

  test "identify matches a known fingerprinted file", %{db: db} do
    Db.execute(db, """
    INSERT INTO files (path, original_path, format, fingerprint, fingerprint_duration, status)
    VALUES ('/music/test.flac', '/music/test.flac', 'flac', 'known-fingerprint', 382, 'fingerprinted')
    """)

    {:ok, count} = Matcher.identify(db)
    assert count == 1

    {:ok, [[status, clean_title, clean_artist, mbid_rec, us_date]]} =
      Db.query(
        db,
        "SELECT status, clean_title, clean_artist, mbid_recording, us_release_date FROM files WHERE id = 1"
      )

    assert status == "matched"
    assert clean_title == "Comfortably Numb"
    assert clean_artist == "Pink Floyd"
    assert mbid_rec == "rec-comfortably-numb"
    assert us_date == "1979-11-30"
  end

  test "identify creates album memberships with correct is_original", %{db: db} do
    Db.execute(db, """
    INSERT INTO files (path, original_path, format, fingerprint, fingerprint_duration, status)
    VALUES ('/music/test.flac', '/music/test.flac', 'flac', 'known-fingerprint', 382, 'fingerprinted')
    """)

    Matcher.identify(db)

    {:ok, memberships} =
      Db.query(
        db,
        "SELECT album_name, is_original, album_type FROM album_memberships WHERE file_id = 1 ORDER BY is_original DESC"
      )

    assert length(memberships) == 2

    [original | rest] = memberships
    assert Enum.at(original, 1) == 1
    assert Enum.all?(rest, fn row -> Enum.at(row, 1) == 0 end)
  end

  test "identify marks unidentifiable files", %{db: db} do
    Db.execute(db, """
    INSERT INTO files (path, original_path, format, fingerprint, fingerprint_duration, status)
    VALUES ('/music/unknown.flac', '/music/unknown.flac', 'flac', 'unknown-fingerprint', 100, 'fingerprinted')
    """)

    {:ok, _count} = Matcher.identify(db)

    {:ok, [[status, needs_review]]} =
      Db.query(db, "SELECT status, needs_review FROM files WHERE id = 1")

    assert status == "unidentifiable"
    assert needs_review == 1
  end

  defp insert_fingerprinted(db, fingerprint) do
    Db.execute(db, """
    INSERT INTO files (path, original_path, format, fingerprint, fingerprint_duration, status, raw_track_num)
    VALUES ('/music/test.flac', '/music/test.flac', 'flac', '#{fingerprint}', 382, 'fingerprinted', 6)
    """)
  end

  test "identify stores confidence and album columns", %{db: db} do
    insert_fingerprinted(db, "known-fingerprint")
    {:ok, 1} = Matcher.identify(db)

    {:ok, [[conf, album, year, date, track]]} =
      Db.query(
        db,
        "SELECT confidence, clean_album, clean_year, clean_date, clean_track_num FROM files"
      )

    assert conf == 0.95 and album == "The Wall" and year == 1979 and date == "1979-11-30"
    assert track == 6
  end

  test "identify flags below threshold", %{db: db} do
    insert_fingerprinted(db, "low-fingerprint")
    {:ok, 1} = Matcher.identify(db, threshold: 0.7)
    {:ok, [[1, "low_confidence"]]} = Db.query(db, "SELECT needs_review, review_notes FROM files")
  end

  test "identify persists ranked candidates capped at 10", %{db: db} do
    insert_fingerprinted(db, "many-fingerprint")
    {:ok, 1} = Matcher.identify(db)
    {:ok, [[10]]} = Db.query(db, "SELECT count(*) FROM file_candidates")
    {:ok, [[1, 1]]} = Db.query(db, "SELECT rank, selected FROM file_candidates WHERE rank = 1")

    {:ok, [[0]]} =
      Db.query(db, "SELECT count(*) FROM file_candidates WHERE selected = 1 AND rank > 1")
  end

  test "identify --refresh replaces candidates instead of appending", %{db: db} do
    insert_fingerprinted(db, "many-fingerprint")
    {:ok, 1} = Matcher.identify(db)
    # Refresh targets matches made before confidence tracking.
    :ok = Db.execute(db, "UPDATE files SET confidence = NULL")
    {:ok, 1} = Matcher.identify(db, refresh: true)
    {:ok, [[10]]} = Db.query(db, "SELECT count(*) FROM file_candidates")
    {:ok, [[2]]} = Db.query(db, "SELECT count(*) FROM album_memberships")
  end

  test "identify --refresh skips human-reviewed files", %{db: db} do
    Db.execute(db, """
    INSERT INTO files (path, original_path, format, fingerprint, fingerprint_duration, status, clean_title, review_notes)
    VALUES ('/music/kept.flac', '/music/kept.flac', 'flac', 'known-fingerprint', 382, 'matched', 'Kept', 'review:accept')
    """)

    assert {:ok, 0} = Matcher.identify(db, refresh: true)
    {:ok, [["Kept"]]} = Db.query(db, "SELECT clean_title FROM files")
  end

  test "identify --refresh leaves confidence-tracked matches alone", %{db: db} do
    insert_fingerprinted(db, "known-fingerprint")
    {:ok, 1} = Matcher.identify(db)
    assert {:ok, 0} = Matcher.identify(db, refresh: true)
  end

  test "identify --refresh keeps a match when AcoustID errors", %{db: db} do
    Db.execute(db, """
    INSERT INTO files (path, original_path, format, fingerprint, fingerprint_duration, status,
                       clean_title, clean_artist, mbid_recording)
    VALUES ('/music/k.flac', '/music/k.flac', 'flac', 'error-fingerprint', 382, 'matched',
            'Kept', 'Band', 'rec-kept')
    """)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:ok, 0} = Matcher.identify(db, refresh: true)
      end)

    assert log =~ "kept match"

    {:ok, [["matched", "Kept", "Band", "rec-kept", 0]]} =
      Db.query(
        db,
        "SELECT status, clean_title, clean_artist, mbid_recording, needs_review FROM files"
      )
  end
end
