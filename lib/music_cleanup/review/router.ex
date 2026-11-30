defmodule MusicCleanup.Review.Router do
  @moduledoc false
  use Phoenix.Router
  import Phoenix.LiveView.Router

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(:fetch_live_flash)
    plug(:put_root_layout, html: {MusicCleanup.Review.Layouts, :root})
    plug(:protect_from_forgery)
  end

  scope "/" do
    pipe_through(:browser)

    live_session :review do
      live("/", MusicCleanup.Review.HomeLive)
      live("/duplicates", MusicCleanup.Review.DuplicatesLive)
      live("/artists", MusicCleanup.Review.ArtistsLive)
      live("/groups", MusicCleanup.Review.GroupsLive)
      live("/files", MusicCleanup.Review.FilesLive)
    end
  end

  scope "/" do
    get("/audio/:id", MusicCleanup.Review.AudioController, :show)
  end
end
