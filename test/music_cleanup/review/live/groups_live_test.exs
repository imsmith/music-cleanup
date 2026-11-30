defmodule MusicCleanup.Review.GroupsLiveTest do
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
    {:ok, conn: build_conn(), ids: seed()}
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

  defp seed do
    for {name, track, ms} <- [
          {"01 speak.mp3", 1, 65_000},
          {"02 breathe.mp3", 2, 169_000},
          {"track03.mp3", nil, 216_000}
        ] do
      path = "/mnt/u/dsotm/" <> name

      exec(
        """
        INSERT INTO files (path, original_path, format, duration_ms, raw_title, raw_track_num,
          raw_album, raw_album_artist, status, needs_review)
        VALUES (?1, ?1, 'mp3', ?2, ?3, ?4, 'Dark Side of the Moon', 'Pink Floyd', 'unidentifiable', 1)
        """,
        [path, ms, name, track]
      )

      [[id]] = q("SELECT MAX(id) FROM files")
      id
    end
  end

  defp rows,
    do:
      q(
        "SELECT clean_track_num, clean_album, clean_title, status, needs_review, review_notes, us_release_date FROM files ORDER BY id"
      )

  defp memberships,
    do: q("SELECT file_id, is_original, source FROM album_memberships ORDER BY file_id")

  defp picked(conn) do
    {:ok, view, _} = live(conn, "/groups")
    eventually(fn -> has_element?(view, ~s(#releases li[phx-value-mbid="rel-dsotm"])) end)
    view |> element(~s(#releases li[phx-value-mbid="rel-dsotm"])) |> render_click()
    eventually(fn -> has_element?(view, "#mapping") end)
    view
  end

  test "header, summary and file table; search fires on mount", %{conn: conn, ids: [a | _]} do
    {:ok, view, _} = live(conn, "/groups")
    assert has_element?(view, "h2", "/mnt/u/dsotm")
    assert has_element?(view, "#summary", ~s(album: "Dark Side of the Moon" ×3))
    assert has_element?(view, "#summary", ~s(album_artist: "Pink Floyd" ×3))
    assert has_element?(view, ~s(#files input[type=checkbox][phx-value-id="#{a}"][checked]))
    assert has_element?(view, ~s(#files audio[src="/audio/#{a}"]))
    assert has_element?(view, "#files", "1:05")

    assert has_element?(
             view,
             ~s(#release-search input[name=q][value="Dark Side of the Moon Pink Floyd"])
           )

    eventually(fn -> has_element?(view, ~s(#releases li[phx-value-mbid="rel-dsotm"])) end)
    assert has_element?(view, "#releases li", "10 tracks")
    refute has_element?(view, "#releases .match")
  end

  test "pick maps by raw number and duration; Enter writes one batch; z restores",
       %{conn: conn, ids: [a, b, c] = ids} do
    before = {rows(), memberships()}
    view = picked(conn)

    for {id, idx} <- [{a, 0}, {b, 1}, {c, 2}] do
      assert has_element?(
               view,
               ~s(#mapping select[name="track[#{id}]"] option[selected][value="#{idx}"])
             )
    end

    assert has_element?(view, "#mapping option", "3. On the Run (3:36)")
    refute has_element?(view, "#conflict")

    render_hook(view, "key", %{"key" => "Enter"})

    assert q("SELECT count(DISTINCT batch_id) FROM changelog WHERE action LIKE 'review%'") == [
             [1]
           ]

    for {[n, album, _, "matched", 0, "review:group", "1973-03-10"], i} <-
          Enum.with_index(rows(), 1) do
      assert {n, album} == {i, "The Dark Side of the Moon"}
    end

    assert [[_, "The Dark Side of the Moon", "Speak to Me" | _] | _] = rows()
    assert memberships() == Enum.map(ids, &[&1, 1, "review"])
    assert render(view) =~ "Queue empty"

    render_hook(view, "key", %{"key" => "z"})
    assert {rows(), memberships()} == before
    assert has_element?(view, "h2", "/mnt/u/dsotm")
  end

  test "two files remapped to one track refuse Enter and write nothing", %{
    conn: conn,
    ids: [_, b, _]
  } do
    before = rows()
    view = picked(conn)

    view |> form("#mapping-form", %{"track" => %{"#{b}" => "0"}}) |> render_change()
    assert has_element?(view, "#conflict", "Speak to Me")

    assert render_hook(view, "key", %{"key" => "Enter"}) =~ "two files mapped to track 1"
    assert rows() == before
    assert q("SELECT count(*) FROM changelog") == [[0]]
  end

  test "an unchecked file is left out of the mapping and the apply", %{conn: conn, ids: [a, b, c]} do
    view = picked(conn)
    view |> element(~s(#files input[phx-value-id="#{c}"])) |> render_click()
    refute has_element?(view, ~s(select[name="track[#{c}]"]))
    view |> element("#mapping-form") |> render_submit()

    assert [[1 | _], [2 | _], [nil, nil, nil, "unidentifiable", 1, nil, nil]] = rows()
    assert has_element?(view, "h2", "/mnt/u/dsotm")
    assert Enum.map(memberships(), &hd/1) == [a, b]
  end

  test "u dismisses the selected files", %{conn: conn, ids: [a, _, _]} do
    {:ok, view, _} = live(conn, "/groups")
    view |> element(~s(#files input[phx-value-id="#{a}"])) |> render_click()
    render_hook(view, "key", %{"key" => "u"})

    assert [[nil, nil, nil, "unidentifiable", 1, nil, nil] | dismissed] = rows()

    assert dismissed ==
             List.duplicate([nil, nil, nil, "unidentifiable", 0, "review:dismissed", nil], 2)

    assert has_element?(view, "#files tr", "01 speak.mp3")
    refute has_element?(view, "#files tr", "02 breathe.mp3")
  end

  test "a key for a stale directory is ignored", %{conn: conn} do
    before = rows()
    {:ok, view, _} = live(conn, "/groups")
    assert has_element?(view, ~s(#groups[data-item="/mnt/u/dsotm"]))

    render_hook(view, "key", %{"key" => "u", "item" => "/mnt/u/other"})
    assert rows() == before

    render_hook(view, "key", %{"key" => "u", "item" => "/mnt/u/dsotm"})
    assert Enum.all?(rows(), &match?([_, _, _, "unidentifiable", 0, "review:dismissed", _], &1))
  end

  test "digit picks the k-th release result", %{conn: conn, ids: [a | _]} do
    {:ok, view, _} = live(conn, "/groups")
    eventually(fn -> has_element?(view, ~s(#releases li[phx-value-mbid="rel-dsotm"])) end)
    render_hook(view, "key", %{"key" => "2"})
    refute has_element?(view, "#mapping")
    render_hook(view, "key", %{"key" => "1"})
    eventually(fn -> has_element?(view, "#mapping") end)
    assert has_element?(view, ~s(#mapping select[name="track[#{a}]"] option[selected][value="0"]))
  end
end
