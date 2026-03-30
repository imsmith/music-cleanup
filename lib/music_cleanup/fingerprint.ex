defmodule MusicCleanup.Fingerprint do
  @moduledoc "Computes similarity between Chromaprint acoustic fingerprints."
  import Bitwise

  @spec similarity([integer()], [integer()]) :: float()
  def similarity([], _), do: 0.0
  def similarity(_, []), do: 0.0

  def similarity(fp_a, fp_b) do
    pairs = Enum.zip(fp_a, fp_b)
    count = length(pairs)
    total_error = Enum.reduce(pairs, 0, fn {a, b}, acc -> acc + popcount(bxor(a, b)) end)
    1.0 - total_error / (count * 32)
  end

  @spec popcount(non_neg_integer()) :: non_neg_integer()
  def popcount(0), do: 0
  def popcount(n) when n > 0, do: popcount(n >>> 1) + (n &&& 1)
end
