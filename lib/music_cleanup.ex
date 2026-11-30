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

  ## Review tool

  `mix music.review` is the one long-running task. It starts
  `MusicCleanup.Review.Supervisor`, which holds Phoenix.PubSub, a
  `Task.Supervisor` for live MusicBrainz searches, and
  `MusicCleanup.Review.Store` (which owns the SQLite connection and serializes
  all review writes as undoable changelog batches), plus a Phoenix LiveView
  endpoint bound to 127.0.0.1 on `config.review.port` (default 4040). It prints
  the URL and runs until Ctrl-C. Nothing review-related starts under any other
  task; `MusicCleanup.Application` is unchanged.

  The tool has four queues: Groups, Files, Artists and Duplicates. Decisions
  set `clean_*` columns and flags only; `mix music.tag` writes the tags. Each
  decision is one changelog batch, and `z` undoes the newest one, which is
  refused once the file has been tagged. Design:
  `docs/superpowers/specs/2026-11-29-review-tool-design.md`.
  """
end
