defmodule MusicCleanup.Progress do
  @moduledoc """
  Progress reporter that writes formatted status lines to stderr.

  Tracks label, total count, current count, and start time to compute
  percentage complete and estimated time remaining.
  """

  @enforce_keys [:label, :total, :count, :started_at]
  defstruct [:label, :total, :count, :started_at]

  @type t :: %__MODULE__{
          label: String.t(),
          total: non_neg_integer(),
          count: non_neg_integer(),
          started_at: integer()
        }

  @doc "Create a new progress tracker with the given label and total."
  @spec new(String.t(), non_neg_integer()) :: t()
  def new(label, total) do
    %__MODULE__{
      label: label,
      total: total,
      count: 0,
      started_at: System.monotonic_time(:millisecond)
    }
  end

  @doc "Increment the count by one."
  @spec tick(t()) :: t()
  def tick(%__MODULE__{count: count} = progress) do
    %{progress | count: count + 1}
  end

  @doc "Write the formatted progress string to stderr (carriage return, no newline). Returns progress."
  @spec report(t()) :: t()
  def report(%__MODULE__{} = progress) do
    IO.write(:stderr, "\r#{format(progress)}")
    progress
  end

  @doc "Write the formatted progress string to stderr with a newline (final output)."
  @spec finish(t()) :: t()
  def finish(%__MODULE__{} = progress) do
    IO.write(:stderr, "\r#{format(progress)}\n")
    progress
  end

  @doc "Format progress as `[label] N/M (X.X%)  ~T remaining`."
  @spec format(t()) :: String.t()
  def format(%__MODULE__{label: label, total: total, count: count, started_at: started_at}) do
    pct = if total > 0, do: count / total * 100, else: 0.0

    remaining =
      if count > 0 and count < total do
        elapsed_ms = System.monotonic_time(:millisecond) - started_at
        rate = count / elapsed_ms
        remaining_ms = (total - count) / rate
        "  ~#{format_duration(round(remaining_ms))} remaining"
      else
        ""
      end

    "[#{label}] #{format_number(count)}/#{format_number(total)} (#{:erlang.float_to_binary(pct, decimals: 1)}%)#{remaining}"
  end

  @doc false
  @spec format_number(integer()) :: String.t()
  def format_number(n) when n < 1_000, do: Integer.to_string(n)

  def format_number(n) do
    n
    |> Integer.to_string()
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.map(&Enum.reverse/1)
    |> Enum.reverse()
    |> Enum.map_join(",", &Enum.join/1)
  end

  @doc false
  @spec format_duration(non_neg_integer()) :: String.t()
  def format_duration(ms) when ms < 1_000, do: "#{ms}ms"

  def format_duration(ms) when ms < 60_000 do
    "#{div(ms, 1_000)}s"
  end

  def format_duration(ms) when ms < 3_600_000 do
    minutes = div(ms, 60_000)
    seconds = div(rem(ms, 60_000), 1_000)
    "#{minutes}m#{seconds}s"
  end

  def format_duration(ms) do
    hours = div(ms, 3_600_000)
    minutes = div(rem(ms, 3_600_000), 60_000)
    "#{hours}h#{minutes}m"
  end
end
