defmodule MusicCleanup.Review.QueriesTest do
  use ExUnit.Case, async: false
  alias MusicCleanup.Db
  alias MusicCleanup.Review.{Queries, Store}

  setup do
    start_supervised!({MusicCleanup.Review.Supervisor, db_path: ":memory:", port: 0, config: %{}})
    :ok
  end

  defp exec(sql, params), do: :ok = Store.read(&Db.execute(&1, sql, params))
  defp q(sql), do: elem(Store.read(&Db.query(&1, sql, [])), 1)

  defp artist(name, status, aliases) do
    exec("INSERT INTO artists (normalized_name, status) VALUES (?, ?)", [name, status])
    [[id]] = q("SELECT MAX(id) FROM artists")

    for a <- aliases,
        do: exec("INSERT INTO artist_aliases (artist_id, raw_name) VALUES (?, ?)", [id, a])

    id
  end

  defp file(n, raw_artist, raw_album_artist) do
    exec(
      "INSERT INTO files (path, original_path, format, raw_artist, raw_album_artist) VALUES (?, ?, 'mp3', ?, ?)",
      ["/m/#{n}", "/m/#{n}", raw_artist, raw_album_artist]
    )
  end

  test "next_artist orders by file_count, anchors by position, wraps" do
    a = artist("pink floyd", "pending", ["Pink Floyd"])
    b = artist("boston", "pending", ["Boston", "BOSTON"])
    c = artist("zz", "unresolvable", [])

    file(1, "Boston", nil)
    file(2, nil, "BOSTON")
    file(3, "Boston", "BOSTON")
    file(4, "Pink Floyd", nil)
    file(5, "Nobody", nil)

    assert %{id: ^b, file_count: 3} = Store.read(&Queries.next_artist(&1))
    assert %{id: ^a, file_count: 1} = Store.read(&Queries.next_artist(&1, b))

    exec("UPDATE artists SET status = 'resolved' WHERE id = ?", [a])
    assert %{id: ^c, file_count: 0} = Store.read(&Queries.next_artist(&1, a))
    assert %{id: ^b} = Store.read(&Queries.next_artist(&1, c))
  end

  defp review_file(n, confidence, needs_review, status) do
    exec(
      "INSERT INTO files (path, original_path, format, raw_title, raw_track_num, clean_title, confidence, needs_review, status) VALUES (?, ?, 'mp3', ?, 3, ?, ?, ?, ?)",
      ["/m/#{n}", "/m/#{n}", "raw #{n}", "clean #{n}", confidence, needs_review, status]
    )

    [[id]] = q("SELECT MAX(id) FROM files")
    id
  end

  test "next_review_file orders confidence ASC NULLS LAST, anchors by position, wraps" do
    null = review_file(1, nil, 0, "unidentifiable")
    hi = review_file(2, 0.9, 1, "matched")
    _done = review_file(3, 0.5, 0, "matched")
    lo = review_file(4, 0.4, 1, "matched")

    exec(
      "INSERT INTO album_memberships (file_id, album_artist, album_name, album_year, is_original, needs_review, review_reason, source) VALUES (?, 'Pink Floyd', 'The Wall', 1979, 1, 1, 'low', 'musicbrainz')",
      [lo]
    )

    for {rank, mbid} <- [{2, "rec-b"}, {1, "rec-a"}] do
      exec(
        "INSERT INTO file_candidates (file_id, source, mbid_recording, title, score, rank, created_at) VALUES (?, 'acoustid', ?, 't', 0.5, ?, datetime('now'))",
        [lo, mbid, rank]
      )
    end

    assert %{
             id: ^lo,
             path: "/m/4",
             confidence: 0.4,
             raw: %{title: "raw 4", track_num: 3},
             clean: %{title: "clean 4"},
             mbids: %{recording: nil, release: nil, release_group: nil},
             memberships: [
               %{
                 album_name: "The Wall",
                 album_year: 1979,
                 is_original: 1,
                 needs_review: 1,
                 review_reason: "low"
               }
             ],
             candidates: [
               %{rank: 1, mbid_recording: "rec-a"},
               %{rank: 2, mbid_recording: "rec-b"}
             ]
           } = Store.read(&Queries.next_review_file(&1))

    assert %{id: ^hi} = Store.read(&Queries.next_review_file(&1, lo))
    assert %{id: ^null} = Store.read(&Queries.next_review_file(&1, hi))
    assert %{id: ^lo} = Store.read(&Queries.next_review_file(&1, null))

    exec("UPDATE files SET needs_review = 0 WHERE id = ?", [hi])
    assert %{id: ^null} = Store.read(&Queries.next_review_file(&1, hi))

    exec("UPDATE files SET needs_review = 0, status = 'matched' WHERE id IN (?, ?)", [lo, null])
    assert Store.read(&Queries.next_review_file(&1)) == nil
  end

  test "next_review_file skips a dismissed unidentifiable file" do
    dismissed = review_file(1, nil, 0, "unidentifiable")
    exec("UPDATE files SET review_notes = 'review:dismissed' WHERE id = ?", [dismissed])
    assert Store.read(&Queries.next_review_file(&1)) == nil

    open = review_file(2, nil, 0, "unidentifiable")
    assert %{id: ^open} = Store.read(&Queries.next_review_file(&1, open))
  end

  test "next_review_file sorts nil-rank manual candidates after ranked ones" do
    id = review_file(1, 0.4, 1, "matched")

    for {rank, mbid} <- [{nil, "rec-manual"}, {2, "rec-b"}, {1, "rec-a"}] do
      exec(
        "INSERT INTO file_candidates (file_id, source, mbid_recording, title, rank, created_at) VALUES (?, 'acoustid', ?, 't', ?, datetime('now'))",
        [id, mbid, rank]
      )
    end

    assert %{candidates: [%{rank: 1}, %{rank: 2}, %{rank: nil, mbid_recording: "rec-manual"}]} =
             Store.read(&Queries.next_review_file(&1))
  end

  defp dir_file(path, track, album, notes \\ nil) do
    exec(
      "INSERT INTO files (path, original_path, format, raw_track_num, raw_album, raw_album_artist, raw_year, needs_review, status, review_notes) VALUES (?1, ?1, 'mp3', ?2, ?3, 'PF', 1973, ?4, 'unidentifiable', ?5)",
      [path, track, album, if(notes, do: 0, else: 1), notes]
    )

    [[id]] = q("SELECT MAX(id) FROM files")
    id
  end

  test "next_group: largest dir first, files and raw_summary ordered, cursor wraps" do
    b = dir_file("/a/b.mp3", nil, nil)
    a1 = dir_file("/z/02 x.mp3", 2, "DSOTM")
    a2 = dir_file("/z/b.mp3", nil, "DSOTM")
    a0 = dir_file("/z/a.mp3", nil, nil)
    a3 = dir_file("/z/01 y.mp3", 1, "DSOTM")

    assert %{dir: "/z", files: files, raw_summary: summary} = Store.read(&Queries.next_group(&1))
    assert Enum.map(files, & &1.id) == [a3, a1, a0, a2]

    assert %{id: ^a3, filename: "01 y.mp3", raw_track_num: 1, status: "unidentifiable"} =
             hd(files)

    assert summary == %{
             album: [{"DSOTM", 3}, {"", 1}],
             album_artist: [{"PF", 4}],
             year: [{1973, 4}]
           }

    assert %{dir: "/a", files: [%{id: ^b}]} = Store.read(&Queries.next_group(&1, {"/z", 4}))
    assert %{dir: "/z"} = Store.read(&Queries.next_group(&1, {"/a", 1}))
  end

  test "next_group skips dirs whose files are all decided; nil when empty" do
    dir_file("/done/1.mp3", 1, "X", "review:dismissed")
    dir_file("/done/2.mp3", 2, "X", "review:group")
    assert Store.read(&Queries.next_group(&1)) == nil

    dir_file("/open/1.mp3", 1, "X")
    assert %{dir: "/open"} = Store.read(&Queries.next_group(&1, {"/done", 2}))
    assert %{dir: "/open"} = Store.read(&Queries.next_group(&1, {"/open", 1}))
  end

  test "next_group anchors by the size the group had when shown, not after a partial apply" do
    # "/0" (size 5) sorts first, so a lost anchor (wrap) would return it, not "/b".
    for {dir, n} <- [{"/0", 5}, {"/a", 4}, {"/b", 3}, {"/c", 2}, {"/d", 1}],
        i <- 1..n,
        do: dir_file("#{dir}/#{i}.mp3", i, "X")

    exec(
      "UPDATE files SET needs_review = 0, review_notes = 'review:group' WHERE original_path IN ('/a/1.mp3', '/a/2.mp3', '/a/3.mp3')",
      []
    )

    assert %{dir: "/b"} = Store.read(&Queries.next_group(&1, {"/a", 4}))
  end
end
