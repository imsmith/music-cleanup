defmodule MusicCleanup.Fingerprinter do
  @moduledoc """
  Runs fpcalc (Chromaprint) against scanned files and stores the resulting
  acoustic fingerprint and duration in the database.
  """

  alias MusicCleanup.Db
  alias MusicCleanup.Progress

  @update_success """
  UPDATE files
  SET fingerprint = ?, fingerprint_duration = ?, status = 'fingerprinted'
  WHERE id = ?
  """

  @update_error """
  UPDATE files
  SET status = 'error', error_message = ?
  WHERE id = ?
  """

  @spec fingerprint(Exqlite.Sqlite3.db(), keyword()) :: {:ok, non_neg_integer()}
  def fingerprint(db, opts \\ []) do
    max_concurrency = Keyword.get(opts, :max_concurrency, 4)

    {:ok, rows} = Db.query(db, "SELECT id, path FROM files WHERE status = 'scanned'")

    progress = Progress.new("Fingerprinting", length(rows))

    {count, _progress} =
      rows
      |> Task.async_stream(
        fn [id, path] -> {id, fpcalc(path)} end,
        max_concurrency: max_concurrency,
        ordered: false
      )
      |> Enum.reduce({0, progress}, fn {:ok, {id, result}}, {n, prog} ->
        case result do
          {:ok, fingerprint_str, duration} ->
            Db.execute(db, @update_success, [fingerprint_str, duration, id])

          {:error, message} ->
            Db.execute(db, @update_error, [message, id])
        end

        prog = prog |> Progress.tick() |> Progress.report()
        {n + 1, prog}
      end)

    {:ok, count}
  end

  @spec fpcalc(Path.t()) :: {:ok, String.t(), integer()} | {:error, String.t()}
  def fpcalc(path) do
    case System.cmd("fpcalc", ["-raw", path], stderr_to_stdout: true) do
      {output, _exit_code} ->
        # fpcalc may exit non-zero but still produce valid output
        # (e.g., "Error decoding audio frame" warning on short files).
        # Try to parse; only fail if no FINGERPRINT line found.
        case parse_fpcalc_output(output) do
          {:ok, _, _} = ok -> ok
          {:error, _} -> {:error, "fpcalc failed: #{String.trim(output)}"}
        end
    end
  rescue
    e in ErlangError ->
      {:error, "fpcalc not found: #{inspect(e)}"}
  end

  defp parse_fpcalc_output(output) do
    lines = String.split(output, "\n")

    duration =
      lines
      |> Enum.find_value(fn
        "DURATION=" <> rest -> String.to_integer(rest)
        _ -> nil
      end)

    fingerprint =
      lines
      |> Enum.find_value(fn
        "FINGERPRINT=" <> rest -> String.trim(rest)
        _ -> nil
      end)

    case {duration, fingerprint} do
      {nil, _} -> {:error, "fpcalc output missing DURATION"}
      {_, nil} -> {:error, "fpcalc output missing FINGERPRINT"}
      {d, fp} -> {:ok, fp, d}
    end
  end
end
