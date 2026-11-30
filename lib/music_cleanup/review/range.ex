defmodule MusicCleanup.Review.Range do
  @moduledoc """
  Parses a single-range HTTP `Range` header against a known file size.

  Malformed or multi-range headers yield `:all` (serve the whole file).
  """

  @spec parse(String.t() | nil, non_neg_integer()) ::
          :all | {:ok, non_neg_integer(), non_neg_integer()} | :unsatisfiable
  def parse("bytes=" <> spec, size) do
    case String.split(spec, "-") do
      ["", n] -> suffix(int(n), size)
      [a, ""] -> open(int(a), size)
      [a, b] -> from(int(a), int(b), size)
      _ -> :all
    end
  end

  def parse(_, _size), do: :all

  defp int(s) do
    case Integer.parse(s) do
      {n, ""} when n >= 0 -> n
      _ -> nil
    end
  end

  defp suffix(nil, _size), do: :all
  defp suffix(n, size) when n >= size, do: {:ok, 0, size}
  defp suffix(n, size), do: {:ok, size - n, n}

  # "N-" means through end of file; keep end >= start so N >= size is
  # reported as unsatisfiable rather than malformed.
  defp open(nil, _size), do: :all
  defp open(a, size), do: from(a, max(size - 1, a), size)

  defp from(a, b, _size) when a == nil or b == nil or a > b, do: :all
  defp from(a, _b, size) when a >= size, do: :unsatisfiable
  defp from(a, b, size), do: {:ok, a, min(b, size - 1) - a + 1}
end
