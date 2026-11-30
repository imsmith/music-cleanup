defmodule MusicCleanup.CLI do
  @moduledoc """
  CLI entry points for mix aliases:

    * `scan` - scan the source directory for new audio files
    * `stats` - print collection statistics
    * `search` - search the local index by title
    * `init` - create a config file
    * `discography` - build artist discographies (`--resolve`, `--fetch`)
    * `fingerprint` - compute AcoustID fingerprints
    * `identify` - identify fingerprinted files via AcoustID + MusicBrainz
      (`--refresh` also re-identifies matched files that have no confidence,
      skipping ones a human has decided; a lookup error keeps the match)
    * `dedup` - group matched files into duplicate sets
    * `tag` - write clean tags; skips matched primaries whose duplicate group
      is unconfirmed
    * `undo` - list or undo tag batches (`--last`, `--all`)
    * `review` - start the local browser review tool (long-running; see
      `MusicCleanup` for what it starts)
  """

  alias MusicCleanup.{
    ConfigLoader,
    Db,
    Deduplicator,
    Discographer,
    Fingerprinter,
    Matcher,
    Scanner,
    Tagger,
    Undoer,
    Progress
  }

  alias MusicCleanup.Db.{Migrations, Queries}

  # Data directory: MUSIC_CLEANUP_DATA, or ./data relative to the cwd.
  defp data_dir, do: System.get_env("MUSIC_CLEANUP_DATA", "data")
  defp config_path, do: Path.join(data_dir(), "config.edn")
  defp db_path, do: Path.join(data_dir(), "music_index.db")

  # --- Public entry points ---

  @doc "Scan source directory for new audio files."
  def scan do
    {:ok, config} = load_config()
    {:ok, db} = open_db(db_path())
    flags = parse_flags(System.argv())

    opts = if flags[:retry_errors], do: [retry_errors: true], else: []
    {:ok, count} = Scanner.scan(db, config.paths.source_root, opts)

    IO.puts("\nScanned #{Progress.format_number(count)} new files.")
    Db.close(db)
  end

  @doc "Print collection statistics."
  def stats do
    {:ok, db} = open_db(db_path())

    {:ok, formats} = Queries.count_by_format(db)
    {:ok, statuses} = Queries.count_by_status(db)
    {:ok, distinct} = Queries.distinct_counts(db)
    {:ok, tags} = Queries.tag_completeness(db)
    {:ok, sizes} = Queries.size_stats(db)
    {:ok, durations} = Queries.duration_stats(db)

    total = formats |> Map.values() |> Enum.sum()

    IO.puts("=== Collection Assessment ===\n")

    IO.puts("Files:  #{pad_number(total)}")

    formats
    |> Enum.sort_by(fn {_fmt, cnt} -> -cnt end)
    |> Enum.each(fn {fmt, cnt} ->
      pct = if total > 0, do: cnt / total * 100, else: 0.0
      IO.puts("  #{fmt}: #{pad_number(cnt)} (#{:erlang.float_to_binary(pct, decimals: 1)}%)")
    end)

    IO.puts("")
    IO.puts("Artists: #{pad_number(distinct.artists)} (distinct raw_album_artist values)")
    IO.puts("Albums:  #{pad_number(distinct.albums)} (distinct raw_album values)")

    IO.puts("\nPipeline status:")

    ["unscanned", "scanned", "error", "fingerprinted", "matched", "tagged", "organized"]
    |> Enum.each(fn status ->
      cnt = Map.get(statuses, status, 0)
      IO.puts("  #{String.pad_trailing(status <> ":", 16)}#{pad_number(cnt)}")
    end)

    IO.puts("\nFile size:")
    IO.puts("  total:  #{pad_number_right(format_bytes(sizes.total))}")
    IO.puts("  max:    #{pad_number_right(format_bytes(sizes.max))}")
    IO.puts("  min:    #{pad_number_right(format_bytes(sizes.min))}")
    IO.puts("  avg:    #{pad_number_right(format_bytes(sizes.avg))}")
    IO.puts("  median: #{pad_number_right(format_bytes(sizes.median))}")

    IO.puts("\nSong length:")
    IO.puts("  max:    #{pad_number_right(format_ms(durations.max))}")
    IO.puts("  min:    #{pad_number_right(format_ms(durations.min))}")
    IO.puts("  avg:    #{pad_number_right(format_ms(durations.avg))}")
    IO.puts("  median: #{pad_number_right(format_ms(durations.median))}")

    IO.puts("\nTag completeness:")
    print_tag_stat("has artist", tags.has_artist, tags.total)
    print_tag_stat("has album_artist", tags.has_album_artist, tags.total)
    print_tag_stat("has album", tags.has_album, tags.total)
    print_tag_stat("has title", tags.has_title, tags.total)
    print_tag_stat("has track_num", tags.has_track_num, tags.total)
    print_tag_stat("has year", tags.has_year, tags.total)

    Db.close(db)
  end

  @doc "Search the database by query string from argv."
  def search do
    argv = System.argv()

    query =
      argv
      |> Enum.reject(&String.starts_with?(&1, "--"))
      |> Enum.join(" ")

    if query == "" do
      IO.puts("Usage: mix music.search <query>")
      System.halt(1)
    end

    {:ok, db} = open_db(db_path())
    {:ok, results} = Queries.search(db, query)

    if results == [] do
      IO.puts("No results for \"#{query}\".")
    else
      IO.puts("#{length(results)} result(s) for \"#{query}\":\n")

      Enum.each(results, fn r ->
        artist = r.artist || "Unknown Artist"
        album = r.album || "Unknown Album"
        title = r.title || "Unknown Title"
        IO.puts("  #{artist} / #{album} / #{title} (#{r.format})")
      end)
    end

    Db.close(db)
  end

  @doc "Interactive setup: create data/config.edn."
  def init do
    IO.puts("Music Cleanup — Initial Setup\n")

    source_root = prompt("Source root (unsorted music directory)")
    library_root = prompt("Library root (organized music directory)")
    music_url = prompt("Music URL (e.g. https://music.example.com)")

    edn = """
    {:paths
     {:library-root "#{library_root}"
      :source-root "#{source_root}"}
     :music-url "#{music_url}"
     :behavior
     {:on-organize :move
      :format-preference [:flac :ogg :mp3]
      :mp3-min-bitrate 192}}
    """

    File.mkdir_p!(data_dir())
    File.write!(config_path(), edn)
    IO.puts("\nWrote #{config_path()}")
  end

  @doc "Manage artist discography: resolve or fetch."
  def discography do
    {:ok, _config} = load_config()
    {:ok, db} = open_db(db_path())
    argv = System.argv()

    cond do
      "--resolve" in argv ->
        artists = Discographer.extract_artists(db)
        Discographer.populate_artists_table(db, artists)
        Discographer.resolve_artists(db)
        IO.puts("Artist resolution complete.")

      "--fetch" in argv ->
        Discographer.fetch_discographies(db)
        Discographer.link_files_to_artists(db)
        IO.puts("Discography fetch complete.")

      true ->
        IO.puts("Usage: mix music.discography [--resolve | --fetch]")
    end

    Db.close(db)
  end

  @doc "Fingerprint scanned audio files."
  def fingerprint do
    {:ok, _config} = load_config()
    {:ok, db} = open_db(db_path())
    flags = parse_flags(System.argv())

    opts = if flags[:retry_errors], do: [retry_errors: true], else: []
    {:ok, count} = Fingerprinter.fingerprint(db, opts)

    IO.puts("\nFingerprinted #{Progress.format_number(count)} files.")
    Db.close(db)
  end

  @doc "Identify fingerprinted files via AcoustID + MusicBrainz."
  def identify do
    {:ok, config} = load_config()
    {:ok, db} = open_db(db_path())
    flags = parse_flags(System.argv())

    opts = [
      refresh: flags[:refresh],
      threshold: config.behavior[:review_confidence_threshold] || 0.7
    ]

    {:ok, count} = Matcher.identify(db, opts)

    IO.puts("\nIdentified #{Progress.format_number(count)} files.")
    Db.close(db)
  end

  @doc "Run deduplication on matched files."
  def dedup do
    {:ok, _config} = load_config()
    {:ok, db} = open_db(db_path())
    {:ok, count} = Deduplicator.dedup(db)

    IO.puts("Deduplicated #{Progress.format_number(count)} groups.")
    Db.close(db)
  end

  @doc "Tag matched files with clean metadata."
  def tag do
    {:ok, _config} = load_config()
    {:ok, db} = open_db(db_path())
    flags = parse_flags(System.argv())

    opts = if flags[:retry_errors], do: [retry_errors: true], else: []
    {:ok, %{tagged: count, skipped_unresolved: skipped}} = Tagger.tag(db, opts)

    IO.puts(
      "Tagged #{Progress.format_number(count)} files. " <>
        "#{Progress.format_number(skipped)} files await duplicate review."
    )

    Db.close(db)
  end

  @doc "Undo tag operations by batch."
  def undo do
    {:ok, _config} = load_config()
    {:ok, db} = open_db(db_path())
    flags = parse_flags(System.argv())

    cond do
      flags[:last] ->
        case Undoer.undo_last(db) do
          {:ok, 0} -> IO.puts("No batches to undo.")
          {:ok, count} -> IO.puts("Undid #{count} changes from last batch.")
        end

      flags[:all] ->
        batches = Undoer.list_batches(db)

        if batches == [] do
          IO.puts("No batches to undo.")
        else
          total =
            Enum.reduce(batches, 0, fn batch, acc ->
              {:ok, count} = Undoer.undo_batch(db, batch.batch_id)
              acc + count
            end)

          IO.puts("Undid #{total} changes across #{length(batches)} batches.")
        end

      true ->
        batches = Undoer.list_batches(db)

        if batches == [] do
          IO.puts("No batches found.")
        else
          IO.puts("Recent batches:\n")

          Enum.each(batches, fn batch ->
            IO.puts(
              "  #{batch.batch_id}  #{batch.change_count} changes  #{batch.first_at}  [#{batch.actions}]"
            )
          end)

          IO.puts("\nUsage:")
          IO.puts("  mix music.undo --last    Undo the most recent batch")
          IO.puts("  mix music.undo --all     Undo all batches")
        end
    end

    Db.close(db)
  end

  @doc "Start the local review web tool."
  def review do
    {:ok, config} = load_config()
    port = get_in(config, [:review, :port]) || 4040
    Application.put_env(:music_cleanup, MusicCleanup.Review.Endpoint, review_endpoint_env(port))

    {:ok, _} =
      MusicCleanup.Review.Supervisor.start_link(db_path: db_path(), port: port, config: config)

    IO.puts("Review tool: http://127.0.0.1:#{port}/")
    Process.sleep(:infinity)
  end

  @doc """
  Endpoint env for `review/0`: the configured env plus server, bind address,
  a fresh secret, and `url` so `check_origin` accepts the printed
  `http://127.0.0.1:<port>` origin.
  """
  def review_endpoint_env(port) do
    :music_cleanup
    |> Application.get_env(MusicCleanup.Review.Endpoint, [])
    |> Keyword.merge(
      server: true,
      http: [ip: {127, 0, 0, 1}, port: port],
      url: [host: "127.0.0.1", port: port],
      secret_key_base: Base.encode64(:crypto.strong_rand_bytes(48))
    )
  end

  # --- Helpers ---

  defp load_config do
    case ConfigLoader.load(config_path()) do
      {:ok, _} = ok ->
        ok

      {:error, reason} ->
        IO.puts(:stderr, "Config error: #{reason}")
        IO.puts(:stderr, "Run `mix music.init` to create a config file.")
        System.halt(1)
    end
  end

  defp open_db(path) do
    File.mkdir_p!(Path.dirname(path))

    case Db.open(path) do
      {:ok, db} ->
        :ok = Migrations.run(db)
        {:ok, db}

      {:error, reason} ->
        IO.puts(:stderr, "Database error: #{inspect(reason)}")
        System.halt(1)
    end
  end

  defp parse_flags(argv) do
    %{
      retry_errors: "--retry-errors" in argv,
      refresh: "--refresh" in argv,
      last: "--last" in argv,
      all: "--all" in argv
    }
  end

  @doc false
  def format_bytes(nil), do: "—"

  def format_bytes(bytes) when bytes >= 1_000_000_000,
    do: "#{Float.round(bytes / 1_000_000_000, 1)} GB"

  def format_bytes(bytes) when bytes >= 1_000_000, do: "#{Float.round(bytes / 1_000_000, 1)} MB"
  def format_bytes(bytes) when bytes >= 1_000, do: "#{Float.round(bytes / 1_000, 1)} KB"
  def format_bytes(bytes), do: "#{bytes} B"

  @doc false
  def format_ms(nil), do: "—"

  def format_ms(ms) when is_number(ms) do
    total_seconds = div(trunc(ms), 1000)
    hours = div(total_seconds, 3600)
    minutes = div(rem(total_seconds, 3600), 60)
    seconds = rem(total_seconds, 60)

    if hours > 0 do
      "#{hours}:#{pad2(minutes)}:#{pad2(seconds)}"
    else
      "#{minutes}:#{pad2(seconds)}"
    end
  end

  defp pad2(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  defp print_tag_stat(label, count, total) do
    pct = if total > 0, do: count / total * 100, else: 0.0

    IO.puts(
      "  #{String.pad_trailing(label <> ":", 22)}#{pad_number(count)} (#{:erlang.float_to_binary(pct, decimals: 1)}%)"
    )
  end

  defp pad_number(n) when is_number(n) do
    String.pad_leading(Progress.format_number(n), 10)
  end

  defp pad_number_right(s) when is_binary(s) do
    String.pad_leading(s, 10)
  end

  defp prompt(label) do
    IO.write("#{label}: ")
    IO.read(:stdio, :line) |> String.trim()
  end
end
