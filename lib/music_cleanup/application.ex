defmodule MusicCleanup.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    MusicCleanup.Supervisor.start_link([])
  end
end
