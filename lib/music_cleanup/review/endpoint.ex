defmodule MusicCleanup.Review.Endpoint do
  @moduledoc false
  use Phoenix.Endpoint, otp_app: :music_cleanup

  @session_options [store: :cookie, key: "_review", signing_salt: "review"]

  socket("/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]])

  plug(Plug.Static, at: "/phoenix", from: {:phoenix, "priv/static"})
  plug(Plug.Static, at: "/live_view", from: {:phoenix_live_view, "priv/static"})
  plug(Plug.Static, at: "/", from: {:music_cleanup, "priv/static"}, only: ~w(app.js app.css))

  plug(Plug.RequestId)

  plug(Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Jason
  )

  plug(Plug.MethodOverride)
  plug(Plug.Head)
  plug(Plug.Session, @session_options)
  plug(MusicCleanup.Review.Router)
end
