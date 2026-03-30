defmodule MusicCleanup.Supervisor do
  @moduledoc "Top-level supervisor."
  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    children =
      maybe_postgrex_pool() ++
        [{MusicCleanup.ClientSupervisor, opts}]

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp maybe_postgrex_pool do
    case Application.get_env(:music_cleanup, :musicbrainz_impl) do
      MusicCleanup.MusicBrainz.Local ->
        pool_config = Application.get_env(:music_cleanup, MusicCleanup.MBPool, [])
        pool_name = Application.get_env(:music_cleanup, :musicbrainz_pool, MusicCleanup.MBPool)
        [{Postgrex, Keyword.put(pool_config, :name, pool_name)}]

      _ ->
        []
    end
  end
end
