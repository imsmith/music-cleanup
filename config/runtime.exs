import Config

# Data source configuration
# Set MUSIC_CLEANUP_DB_MODE=local to use local PostgreSQL databases
# Default: remote (API-based)
db_mode = System.get_env("MUSIC_CLEANUP_DB_MODE", "remote") |> String.to_atom()

if db_mode == :local do
  config :music_cleanup,
    musicbrainz_impl: MusicCleanup.MusicBrainz.Local,
    musicbrainz_pool: MusicCleanup.MBPool

  config :music_cleanup, MusicCleanup.MBPool,
    hostname: System.get_env("MB_DB_HOST", "localhost"),
    port: String.to_integer(System.get_env("MB_DB_PORT", "5432")),
    database: System.get_env("MB_DB_NAME", "musicbrainz"),
    username: System.get_env("MB_DB_USER", "musicbrainz"),
    password: System.get_env("MB_DB_PASS", "musicbrainz"),
    pool_size: 5
end

# AcoustID application key (https://acoustid.org/new-application); required by
# `mix music.identify`.
config :music_cleanup, acoustid_api_key: System.get_env("ACOUSTID_API_KEY", "")
