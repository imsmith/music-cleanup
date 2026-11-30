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
end
