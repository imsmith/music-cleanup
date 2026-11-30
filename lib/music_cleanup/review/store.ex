defmodule MusicCleanup.Review.Store do
  @moduledoc "Holds the review DB connection. Skeleton; Task 5 adds the real API."
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    {:ok, db} = MusicCleanup.Db.open(opts[:db_path])
    :ok = MusicCleanup.Db.Migrations.run(db)
    {:ok, %{db: db}}
  end
end
