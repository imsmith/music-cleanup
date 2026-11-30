defmodule MusicCleanup.Review.TrackMap do
  @moduledoc """
  Pure file-to-track assignment for the Groups screen.

  Three passes over the files, in order, each over the files still unmapped:
  `raw_track_num` equals the track's parsed `number`; the filename's leading
  integer equals it; `duration_ms` within 3 s of `length_ms` (nearest first).
  A number match also needs the file's `raw_disc_num` to equal the track's
  `disc` when the file has one; without it, disc 1 is preferred.
  A track is taken once, so the automatic pass never produces a conflict.
  """

  @tolerance_ms 3000

  @spec map([map()], [map()]) :: %{integer() => map() | nil}
  def map(files, tracks) do
    {mapping, _taken} =
      Enum.reduce(
        [&by_raw/2, &by_filename/2, &by_duration/2],
        {Map.new(files, &{&1.id, nil}), MapSet.new()},
        fn pass, acc ->
          Enum.reduce(files, acc, fn f, {m, taken} = acc ->
            with nil <- m[f.id],
                 %{} = t <- pass.(f, Enum.reject(tracks, &MapSet.member?(taken, &1))) do
              {Map.put(m, f.id, t), MapSet.put(taken, t)}
            else
              _ -> acc
            end
          end)
        end
      )

    mapping
  end

  @doc "Tracks assigned to more than one file, in `position` order."
  @spec conflicts(%{integer() => map() | nil}) :: [map()]
  def conflicts(mapping) do
    mapping
    |> Map.values()
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies()
    |> Enum.filter(fn {_, n} -> n > 1 end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort_by(& &1.position)
  end

  @doc "`number` as an integer; nil unless it is wholly numeric (`\"A1\"` → nil)."
  @spec number(map()) :: integer() | nil
  def number(%{number: n}) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} -> i
      _ -> nil
    end
  end

  def number(_), do: nil

  defp by_raw(%{raw_track_num: n} = f, tracks) when is_integer(n), do: by_number(n, f, tracks)
  defp by_raw(_, _), do: nil

  defp by_filename(%{filename: name} = f, tracks) when is_binary(name) do
    case Regex.run(~r/^\s*(\d{1,3})/, name) do
      [_, d] -> by_number(String.to_integer(d), f, tracks)
      nil -> nil
    end
  end

  defp by_filename(_, _), do: nil

  defp by_number(n, %{raw_disc_num: disc}, tracks) when is_integer(disc),
    do: Enum.find(tracks, &(number(&1) == n and &1[:disc] == disc))

  defp by_number(n, _file, tracks) do
    hits = Enum.filter(tracks, &(number(&1) == n))
    Enum.find(hits, &(&1[:disc] in [1, nil])) || List.first(hits)
  end

  defp by_duration(%{duration_ms: ms}, tracks) when is_integer(ms) do
    tracks
    |> Enum.filter(&(is_integer(&1.length_ms) and abs(ms - &1.length_ms) <= @tolerance_ms))
    |> Enum.min_by(&abs(ms - &1.length_ms), fn -> nil end)
  end

  defp by_duration(_, _), do: nil
end
