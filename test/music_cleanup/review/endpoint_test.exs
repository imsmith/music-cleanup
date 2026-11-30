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
