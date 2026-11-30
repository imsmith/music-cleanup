defmodule MusicCleanup.Review.FilesLiveTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  alias MusicCleanup.Db
  alias MusicCleanup.Review.Store
  @endpoint MusicCleanup.Review.Endpoint

  setup do
    Application.put_env(:music_cleanup, :acoustid_impl, MusicCleanup.MockAcoustID)
    Application.put_env(:music_cleanup, :musicbrainz_impl, MusicCleanup.MockMusicBrainz)
    Application.put_env(:music_cleanup, :wikidata_impl, MusicCleanup.MockWikidata)

    on_exit(fn ->
      Application.delete_env(:music_cleanup, :acoustid_impl)
      Application.delete_env(:music_cleanup, :musicbrainz_impl)
      Application.delete_env(:music_cleanup, :wikidata_impl)
    end)

    start_supervised!({MusicCleanup.Review.Supervisor, db_path: ":memory:", port: 0, config: %{}})
    {:ok, conn: build_conn()}
  end

  defp exec(sql, params), do: :ok = Store.read(&Db.execute(&1, sql, params))
  defp q(sql), do: elem(Store.read(&Db.query(&1, sql, [])), 1)

  defp eventually(fun, n \\ 50) do
    fun.() ||
      if n > 0 do
        Process.sleep(20)
        eventually(fun, n - 1)
      else
        flunk("condition never became true")
      end
  end

  # A low-confidence file with two memberships and candidates
  # rank 1 = `first`, rank 2 = rec-gone (currently selected).
  defp seed(first \\ "rec-comfortably-numb", n \\ 1, confidence \\ 0.5) do
    exec(
      """
      INSERT INTO files (path, original_path, format, duration_ms, bitrate, raw_artist, raw_title,
        raw_album, raw_track_num, clean_artist, clean_title, clean_album, clean_year,
        mbid_recording, status, confidence, needs_review, review_notes)
      VALUES (?, ?, 'flac', 382000, 900, 'pink floyd', 'comf numb', 'wall', 6, 'Pink Flod',
        'Comf Numb', 'Wal', 1980, 'rec-gone', 'matched', ?, 1, 'low_confidence')
      """,
      ["/m/#{n}.flac", "/m/#{n}.flac", confidence]
    )

    [[id]] = q("SELECT MAX(id) FROM files")

    for {name, orig, nr} <- [{"Wal", 1, 0}, {"Echoes", 0, 1}] do
      exec(
        "INSERT INTO album_memberships (file_id, album_artist, album_name, album_year, is_original, needs_review, review_reason, source) VALUES (?, 'Pink Floyd', ?, 1980, ?, ?, 'compilation?', 'musicbrainz')",
        [id, name, orig, nr]
      )
    end

    for {mbid, rank, sel} <- [{first, 1, 0}, {"rec-gone", 2, 1}] do
      exec(
        "INSERT INTO file_candidates (file_id, source, mbid_recording, title, artist_credit, score, rank, selected, created_at) VALUES (?, 'acoustid', ?, 'Comfortably Numb', 'Pink Floyd', 0.5, ?, ?, datetime('now'))",
        [id, mbid, rank, sel]
      )
    end

    id
  end

  defp clean(id),
    do:
      q(
        "SELECT clean_title, clean_artist, clean_album, clean_year, mbid_recording, status, needs_review, review_notes, us_release_date FROM files WHERE id = #{id}"
      )

  defp memberships,
    do:
      q(
        "SELECT id, album_name, album_year, is_original, needs_review, source FROM album_memberships ORDER BY id"
      )

  defp selected, do: q("SELECT mbid_recording, selected FROM file_candidates ORDER BY rank")

  test "renders raw, proposal, memberships and candidates", %{conn: conn} do
    id = seed()
    {:ok, view, html} = live(conn, "/files")
    assert has_element?(view, "section#raw", "comf numb")
    assert has_element?(view, "section#raw", "6:22")
    assert has_element?(view, ~s(audio#audio[phx-hook=Audio][src="/audio/#{id}"]))
    assert has_element?(view, "section#proposal", "Comf Numb")
    assert has_element?(view, "#memberships li", "original")
    assert has_element?(view, "#memberships li", "compilation?")
    assert has_element?(view, "section#candidates ol li", "rec-comfortably-numb")
    assert html =~ "https://musicbrainz.org/recording/rec-gone"
  end

  test "a accepts without touching identity, memberships or candidates", %{conn: conn} do
    id = seed()
    {before_clean, before_m, before_c} = {clean(id), memberships(), selected()}
    {:ok, view, _} = live(conn, "/files")
    render_hook(view, "key", %{"key" => "a"})

    [[t, ar, al, y, rec, st, 0, "review:accept", nil]] = clean(id)
    assert [[t, ar, al, y, rec, st, 1, "low_confidence", nil]] == before_clean
    assert memberships() == before_m
    assert selected() == before_c
    assert render(view) =~ "Queue empty"
  end

  test "1 picks a candidate, replaces memberships, flags selected; z restores", %{conn: conn} do
    id = seed()
    {before_clean, before_m, before_c} = {clean(id), memberships(), selected()}
    {:ok, view, _} = live(conn, "/files")
    render_hook(view, "key", %{"key" => "1"})

    assert [
             [
               "Comfortably Numb",
               "Pink Floyd",
               "The Wall",
               1979,
               "rec-comfortably-numb",
               "matched",
               0,
               "review:candidate",
               "1979-11-30"
             ]
           ] = clean(id)

    assert [[_, "The Wall", 1979, 1, 0, "review"]] = memberships()
    assert selected() == [["rec-comfortably-numb", 1], ["rec-gone", 0]]
    assert render(view) =~ "Queue empty"

    render_hook(view, "key", %{"key" => "z"})
    assert clean(id) == before_clean
    assert memberships() == before_m
    assert selected() == before_c
    assert render(view) =~ "Comf Numb"
  end

  test "1 on an unknown recording flashes and changes nothing", %{conn: conn} do
    id = seed("rec-gone")
    before = {clean(id), memberships(), selected()}
    {:ok, view, _} = live(conn, "/files")
    assert render_hook(view, "key", %{"key" => "1"}) =~ "not_found"
    assert {clean(id), memberships(), selected()} == before
  end

  test "u dismisses as unidentifiable and advances", %{conn: conn} do
    id = seed("rec-comfortably-numb", 1, 0.2)
    seed("rec-comfortably-numb", 2, 0.6)
    {:ok, view, _} = live(conn, "/files")
    render_hook(view, "key", %{"key" => "u"})

    assert [["unidentifiable", 0, "review:dismissed"]] =
             q("SELECT status, needs_review, review_notes FROM files WHERE id = #{id}")

    assert has_element?(view, "h2", "/m/2.flac")
    render_hook(view, "key", %{"key" => "u"})
    assert render(view) =~ "Queue empty"
  end

  test "digit on a candidate without a recording id flashes", %{conn: conn} do
    id = seed("rec-gone")
    exec("UPDATE file_candidates SET mbid_recording = NULL WHERE rank = 1", [])
    before = clean(id)
    {:ok, view, _} = live(conn, "/files")
    assert render_hook(view, "key", %{"key" => "1"}) =~ "candidate has no recording id"
    assert clean(id) == before
  end

  test "s skips to the next file without writing", %{conn: conn} do
    seed("rec-comfortably-numb", 1, 0.2)
    seed("rec-comfortably-numb", 2, 0.6)
    {:ok, view, _} = live(conn, "/files")
    assert has_element?(view, "h2", "/m/1.flac")
    render_hook(view, "key", %{"key" => "s"})
    assert has_element?(view, "h2", "/m/2.flac")
    assert [[0]] = q("SELECT COUNT(*) FROM changelog")
    render_hook(view, "key", %{"key" => "n"})
    assert has_element?(view, "h2", "/m/1.flac")
  end

  test "confirm_membership clears needs_review in place", %{conn: conn} do
    seed()
    [[mid]] = q("SELECT id FROM album_memberships WHERE needs_review = 1")
    {:ok, view, _} = live(conn, "/files")

    view
    |> element(~s(button[phx-click=confirm_membership][phx-value-id="#{mid}"]))
    |> render_click()

    assert [[0]] = q("SELECT needs_review FROM album_memberships WHERE id = #{mid}")
    refute has_element?(view, "#memberships li", "compilation?")
  end

  test "remove_membership deletes it in place", %{conn: conn} do
    seed()
    [[mid]] = q("SELECT id FROM album_memberships WHERE album_name = 'Echoes'")
    {:ok, view, _} = live(conn, "/files")

    view
    |> element(~s(button[phx-click=remove_membership][phx-value-id="#{mid}"]))
    |> render_click()

    assert [[_, "Wal", 1980, 1, 0, "musicbrainz"]] = memberships()
    refute has_element?(view, "#memberships li", "Echoes")
  end

  test "search results take over the digit keys", %{conn: conn} do
    id = seed("rec-gone")
    {:ok, view, _} = live(conn, "/files")
    view |> form("form[phx-change=search]", %{"q" => "Comfortably Numb"}) |> render_change()
    eventually(fn -> has_element?(view, "#search-results li", "The Wall") end)
    render_hook(view, "key", %{"key" => "1"})

    assert [["Comfortably Numb", _, "The Wall", 1979, _, "matched", 0, "review:search", _]] =
             clean(id)

    assert selected() == [["rec-gone", 0], ["rec-gone", 1]]
  end

  test "m shows the manual form; submit applies a manual identity", %{conn: conn} do
    id = seed()
    {:ok, view, _} = live(conn, "/files")
    refute has_element?(view, "form#manual")
    render_hook(view, "key", %{"key" => "m"})

    view
    |> form("form#manual", %{
      "title" => "Numb",
      "artist" => "PF",
      "album_artist" => "PF",
      "album" => "Wall",
      "track" => "6",
      "disc" => "2",
      "year" => "1979"
    })
    |> render_submit()

    assert [["Numb", "PF", "Wall", 1979, nil, "matched", 0, "review:manual", nil]] = clean(id)
    assert [[_, "Wall", 1979, 1, 0, "review"]] = memberships()

    assert [[2]] = q("SELECT clean_disc_num FROM files WHERE id = #{id}")

    assert [["manual", "Numb", 1]] =
             q("SELECT source, title, selected FROM file_candidates WHERE source = 'manual'")
  end

  test "Escape goes home", %{conn: conn} do
    seed()
    {:ok, view, _} = live(conn, "/files")
    render_hook(view, "key", %{"key" => "Escape"})
    assert_redirect(view, "/")
  end

  test "a key for a stale item is ignored; the current item's key applies", %{conn: conn} do
    id = seed()
    {:ok, view, _} = live(conn, "/files")
    assert has_element?(view, ~s(#files[data-item="#{id}"]))

    render_hook(view, "key", %{"key" => "a", "item" => "#{id + 1}"})
    assert [[_, _, _, _, _, _, 1, "low_confidence", nil]] = clean(id)

    render_hook(view, "key", %{"key" => "a", "item" => "#{id}"})
    assert [[_, _, _, _, _, _, 0, "review:accept", nil]] = clean(id)
  end
end
