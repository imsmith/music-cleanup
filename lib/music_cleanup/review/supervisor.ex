defmodule MusicCleanup.Review.Supervisor do
  @moduledoc "Supervises the review tool: PubSub, DB store, web endpoint."
  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    children = [
      {Phoenix.PubSub, name: MusicCleanup.Review.PubSub},
      {MusicCleanup.Review.Store, db_path: opts[:db_path]},
      {Task.Supervisor, name: MusicCleanup.Review.TaskSupervisor},
      MusicCleanup.Review.Endpoint
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
