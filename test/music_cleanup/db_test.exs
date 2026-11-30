defmodule MusicCleanup.DbTest do
  use ExUnit.Case, async: true

  alias MusicCleanup.Db

  setup do
    {:ok, db} = Db.open(":memory:")
    on_exit(fn -> Db.close(db) end)
    %{db: db}
  end

  test "open sets a 5 s busy timeout", %{db: db} do
    assert {:ok, [[5000]]} = Db.query(db, "PRAGMA busy_timeout")
  end

  test "query returns errors from prepare and from step", %{db: db} do
    assert {:error, _} = Db.query(db, "SELEC 1")
    # integer overflow is raised while stepping, after a successful prepare
    assert {:error, _} = Db.query(db, "SELECT abs(-9223372036854775808)")
  end
end
