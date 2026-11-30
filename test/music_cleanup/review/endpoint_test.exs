defmodule MusicCleanup.Review.EndpointTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  @endpoint MusicCleanup.Review.Endpoint

  setup do
    start_supervised!({MusicCleanup.Review.Supervisor, db_path: ":memory:", port: 0, config: %{}})
    :ok
  end

  test "GET / renders the review home" do
    conn = get(build_conn(), "/")
    assert html_response(conn, 200) =~ "Review"
  end

  test "static JS is served from deps" do
    assert get(build_conn(), "/live_view/phoenix_live_view.min.js").status == 200
  end
end

defmodule MusicCleanup.Review.EndpointOriginTest do
  use ExUnit.Case, async: false
  @endpoint MusicCleanup.Review.Endpoint

  setup do
    saved = Application.get_env(:music_cleanup, @endpoint)
    env = Keyword.put(MusicCleanup.CLI.review_endpoint_env(4040), :server, false)
    Application.put_env(:music_cleanup, @endpoint, env)
    on_exit(fn -> Application.put_env(:music_cleanup, @endpoint, saved) end)
    start_supervised!({MusicCleanup.Review.Supervisor, db_path: ":memory:", port: 0, config: %{}})
    :ok
  end

  test "review env sets url host so check_origin accepts the printed origin" do
    assert @endpoint.config(:url)[:host] == "127.0.0.1"

    conn =
      Plug.Test.conn(:get, "/live/websocket")
      |> Plug.Conn.put_req_header("origin", "http://127.0.0.1:4040")

    refute Phoenix.Socket.Transport.check_origin(conn, Phoenix.LiveView.Socket, @endpoint, []).halted

    bad = Plug.Conn.put_req_header(conn, "origin", "http://evil.example")

    ExUnit.CaptureLog.capture_log(fn ->
      assert Phoenix.Socket.Transport.check_origin(bad, Phoenix.LiveView.Socket, @endpoint, []).halted
    end)
  end
end
