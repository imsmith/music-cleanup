defmodule MusicCleanup do
  @moduledoc """
  Music collection metadata cleanup.

  ## Execution model

  This is a CLI, not a long-running service. Each `mix music.*` alias runs one
  pipeline stage to completion in the caller's process and exits. Stages are
  sequential by data dependency (scan -> discography -> fingerprint ->
  identify -> dedup -> tag) and run one at a time; there is no concurrency
  *between* stages. Concurrency *within* a stage comes from `Task.async_stream`
  (scanner, fingerprinter) and is bounded by NAS throughput and the external
  APIs' rate limits, not by process structure.

  The OTP supervision tree exists only to hold shared process state that the
  stages consult: the per-service `MusicCleanup.RateLimiter` token buckets
  under `MusicCleanup.ClientSupervisor`, and an optional Postgrex pool when the
  MusicBrainz client is configured for a local database mirror. Nothing in the
  tree does pipeline work, and restarting a child does not restart a stage.

  Every stage writes per-file results to SQLite as it goes, so a crash or an
  interrupted run loses at most the file in flight. Re-running the same stage
  (with `--retry-errors` where applicable) resumes where it left off.

  A supervised daemon that watches the source directory and processes new
  files as they arrive would be a different product. If the collection keeps
  growing after the one-time cleanup, that daemon can be built on top of these
  stages as workers.
  """
end
