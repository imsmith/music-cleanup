defmodule MusicCleanup.Review.ArtistsLiveTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  alias MusicCleanup.Db
  alias MusicCleanup.Review.Store
  @endpoint MusicCleanup.Review.Endpoint

  @mbid1 "1f9df192-a621-4f54-8850-2c5373b7eac9"
  @mbid2 "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"

  setup do
    prev = Application.get_env(:music_cleanup, :musicbrainz_impl)
    Application.put_env(:music_cleanup, :musicbrainz_impl, MusicCleanup.MockMusicBrainz)

    on_exit(fn ->
      if prev,
        do: Application.put_env(:music_cleanup, :musicbrainz_impl, prev),
        else: Application.delete_env(:music_cleanup, :musicbrainz_impl)
    end)

    start_supervised!({MusicCleanup.Review.Supervisor, db_path: ":memory:", port: 0, config: %{}})
    {:ok, conn: build_conn()}
  end

  defp exec(sql, params), do: :ok = Store.read(&Db.execute(&1, sql, params))
  defp q(sql), do: elem(Store.read(&Db.query(&1, sql, [])), 1)

  defp artist(name, status, cands) do
    exec("INSERT INTO artists (normalized_name, status) VALUES (?, ?)", [name, status])
    [[id]] = q("SELECT MAX(id) FROM artists")

    for raw <- [String.capitalize(name), String.upcase(name)] do
      exec("INSERT INTO artist_aliases (artist_id, raw_name) VALUES (?, ?)", [id, raw])
    end

    for {mbid, score, dis} <- cands do
      exec(
        "INSERT INTO artist_candidates (artist_id, mbid_artist, candidate_name, score, disambiguation, selected) VALUES (?, ?, ?, ?, ?, 0)",
        [id, mbid, String.capitalize(name), score, dis]
      )
    end

    id
  end

  defp boston, do: artist("boston", "pending", [{@mbid1, 95, "rock"}, {@mbid2, 80, "ost"}])

  defp eventually(fun, n \\ 50) do
    fun.() ||
      if n > 0 do
        Process.sleep(20)
        eventually(fun, n - 1)
      else
        flunk("condition never became true")
      end
  end

  test "renders pending artist with both candidates", %{conn: conn} do
    boston()
    {:ok, view, html} = live(conn, "/artists")
    assert html =~ "boston" and html =~ "1 / 1 remaining"
    assert has_element?(view, "#candidates li", @mbid1)
    assert has_element?(view, "#candidates li", @mbid2)
    assert html =~ "https://musicbrainz.org/artist/#{@mbid1}"
  end

  test "digit picks candidate, flags selected, undo restores", %{conn: conn} do
    id = boston()
    exec("UPDATE artist_candidates SET selected = 1 WHERE mbid_artist = ?", [@mbid1])
    {:ok, view, _} = live(conn, "/artists")
    render_hook(view, "key", %{"key" => "2"})

    assert [[@mbid2, "resolved"]] = q("SELECT mbid_artist, status FROM artists WHERE id = #{id}")

    assert q("SELECT mbid_artist, selected FROM artist_candidates ORDER BY score DESC") ==
             [[@mbid1, 0], [@mbid2, 1]]

    assert render(view) =~ "Queue empty"

    render_hook(view, "key", %{"key" => "z"})
    assert [["pending"]] = q("SELECT status FROM artists WHERE id = #{id}")

    assert q("SELECT selected FROM artist_candidates ORDER BY score DESC") == [[1], [0]]
    assert render(view) =~ "boston"
  end

  test "x skips", %{conn: conn} do
    id = boston()
    {:ok, view, _} = live(conn, "/artists")
    render_hook(view, "key", %{"key" => "x"})
    assert [["skipped"]] = q("SELECT status FROM artists WHERE id = #{id}")
  end

  test "unresolvable shows No candidates, autofocused search and manual form", %{conn: conn} do
    artist("ghost", "unresolvable", [])
    {:ok, view, html} = live(conn, "/artists")
    assert html =~ "No candidates"
    assert has_element?(view, "input[name=q][autofocus]")
    assert has_element?(view, "form[phx-submit=manual]")
  end

  test "manual mbid resolves and inserts a manual candidate", %{conn: conn} do
    id = artist("ghost", "unresolvable", [])
    {:ok, view, _} = live(conn, "/artists")
    view |> form("form[phx-submit=manual]", %{"mbid" => "abc-123"}) |> render_submit()

    assert [["abc-123", "ghost", "resolved"]] =
             q("SELECT mbid_artist, canonical_name, status FROM artists WHERE id = #{id}")

    assert [["abc-123", "manual", 1]] =
             q("SELECT mbid_artist, disambiguation, selected FROM artist_candidates")
  end

  test "search shows live results; digit picks one and inserts a candidate", %{conn: conn} do
    id = artist("ghost", "unresolvable", [])
    {:ok, view, _} = live(conn, "/artists")

    view |> form("form[phx-change=search]", %{"q" => "Boston"}) |> render_change()

    send(
      view.pid,
      {:search_result, :artist, "Other",
       {:ok, [%{mbid: "x", name: "Stale", disambiguation: nil, score: 1}]}}
    )

    eventually(fn -> render(view) =~ "American rock band" end)
    refute render(view) =~ "Stale"
    assert has_element?(view, "#search-results li", "soundtrack")

    render_hook(view, "key", %{"key" => "1"})

    assert [[@mbid1, "Boston", "resolved"]] =
             q("SELECT mbid_artist, canonical_name, status FROM artists WHERE id = #{id}")

    assert [[@mbid1, 1]] = q("SELECT mbid_artist, selected FROM artist_candidates")
  end

  test "search error flashes the reason", %{conn: conn} do
    artist("ghost", "unresolvable", [])
    {:ok, view, _} = live(conn, "/artists")
    view |> form("form[phx-change=search]", %{"q" => "Boston"}) |> render_change()
    send(view.pid, {:search_result, :artist, "Boston", {:error, :timeout}})
    eventually(fn -> render(view) =~ ":timeout" end)
  end

  test "m shows the manual form", %{conn: conn} do
    boston()
    {:ok, view, _} = live(conn, "/artists")
    refute has_element?(view, "form[phx-submit=manual]")
    render_hook(view, "key", %{"key" => "m"})
    assert has_element?(view, "form[phx-submit=manual]")
  end

  test "n advances to the next artist", %{conn: conn} do
    boston()
    artist("zed", "pending", [])
    {:ok, view, _} = live(conn, "/artists")
    assert has_element?(view, "h2", "boston")
    render_hook(view, "key", %{"key" => "n"})
    assert has_element?(view, "h2", "zed")
  end

  test "Escape goes home", %{conn: conn} do
    boston()
    {:ok, view, _} = live(conn, "/artists")
    render_hook(view, "key", %{"key" => "Escape"})
    assert_redirect(view, "/")
  end

  test "manual mbid equal to an existing candidate reuses it", %{conn: conn} do
    boston()
    {:ok, view, _} = live(conn, "/artists")
    render_hook(view, "key", %{"key" => "m"})
    view |> form("form[phx-submit=manual]", %{"mbid" => @mbid2}) |> render_submit()
    assert [[2]] = q("SELECT COUNT(*) FROM artist_candidates")
    assert [[@mbid2]] = q("SELECT mbid_artist FROM artist_candidates WHERE selected = 1")
  end

  test "a key for a stale item is ignored", %{conn: conn} do
    id = boston()
    {:ok, view, _} = live(conn, "/artists")
    assert has_element?(view, ~s(#artists[data-item="#{id}"]))

    render_hook(view, "key", %{"key" => "x", "item" => "#{id + 1}"})
    assert [["pending"]] = q("SELECT status FROM artists WHERE id = #{id}")

    render_hook(view, "key", %{"key" => "x", "item" => "#{id}"})
    assert [["skipped"]] = q("SELECT status FROM artists WHERE id = #{id}")
  end
end
