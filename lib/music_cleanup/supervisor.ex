defmodule MusicCleanup.Supervisor do
  @moduledoc "Top-level supervisor."
  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    children = [{MusicCleanup.ClientSupervisor, opts}]
    Supervisor.init(children, strategy: :one_for_one)
  end
end
