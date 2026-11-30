defmodule MusicCleanup.Review.AudioControllerTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn, only: [get_resp_header: 2]
  alias MusicCleanup.Review.Store
  @endpoint MusicCleanup.Review.Endpoint

  @flac Path.expand("test/support/fixtures/tagged.flac")

  setup do
    start_supervised!({MusicCleanup.Review.Supervisor, db_path: ":memory:", port: 0, config: %{}})
    seed(@flac, "flac")
    seed("/nope.flac", "flac")
    :ok
  end

  defp seed(path, fmt) do
    Store.read(fn db ->
      MusicCleanup.Db.execute(
        db,
        "INSERT INTO files (path, original_path, format, status) VALUES (?1, ?1, ?2, 'matched')",
        [path, fmt]
      )
    end)
  end

  test "full file" do
    conn = get(build_conn(), "/audio/1")
    assert conn.status == 200
    assert byte_size(conn.resp_body) == File.stat!(@flac).size
    assert get_resp_header(conn, "accept-ranges") == ["bytes"]
    assert get_resp_header(conn, "content-type") |> hd() =~ "audio/flac"
  end

  test "range request" do
    conn = build_conn() |> Plug.Conn.put_req_header("range", "bytes=0-9") |> get("/audio/1")
    size = File.stat!(@flac).size
    assert conn.status == 206
    assert byte_size(conn.resp_body) == 10
    assert get_resp_header(conn, "content-range") == ["bytes 0-9/#{size}"]
    assert get_resp_header(conn, "accept-ranges") == ["bytes"]
  end

  test "unsatisfiable range" do
    size = File.stat!(@flac).size

    conn =
      build_conn() |> Plug.Conn.put_req_header("range", "bytes=#{size + 5}-") |> get("/audio/1")

    assert conn.status == 416
    assert get_resp_header(conn, "content-range") == ["bytes */#{size}"]
  end

  test "404s" do
    for id <- ["2", "99", "abc"] do
      conn = get(build_conn(), "/audio/#{id}")
      assert conn.status == 404
      assert conn.resp_body == "not found"
    end
  end
end
