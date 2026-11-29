defmodule MusicCleanup.ConfigLoader do
  @moduledoc """
  Reads and validates the EDN config file.
  Converts EDN hyphenated keywords (:library-root) to Elixir underscore atoms (:library_root).
  """

  @required_keys [:"music-url", :paths, :behavior]
  @required_path_keys [:"library-root", :"source-root"]

  @spec load(Path.t()) :: {:ok, map()} | {:error, String.t()}
  def load(path) do
    with {:ok, contents} <- read_file(path),
         {:ok, raw} <- decode(contents),
         :ok <- validate_required(raw) do
      {:ok, normalize(raw)}
    end
  end

  defp read_file(path) do
    case File.read(path) do
      {:ok, contents} -> {:ok, contents}
      {:error, reason} -> {:error, "failed to read #{path}: #{reason}"}
    end
  end

  defp decode(contents) do
    case EDN.decode(contents, vectors: :list) do
      {:ok, raw} -> {:ok, raw}
      {:error, err} -> {:error, Exception.message(err)}
    end
  end

  @spec normalize(term()) :: term()
  def normalize(map) when is_map(map) do
    Map.new(map, fn {k, v} ->
      {normalize_key(k), normalize(v)}
    end)
  end

  def normalize(list) when is_list(list) do
    Enum.map(list, &normalize/1)
  end

  def normalize(other), do: other

  defp normalize_key(key) when is_atom(key) do
    key
    |> Atom.to_string()
    |> String.replace("-", "_")
    |> String.to_atom()
  end

  defp normalize_key(key), do: key

  defp validate_required(config) when is_map(config) do
    missing_top = Enum.filter(@required_keys, &(not Map.has_key?(config, &1)))

    missing_paths =
      case Map.get(config, :paths) do
        paths when is_map(paths) ->
          Enum.filter(@required_path_keys, &(not Map.has_key?(paths, &1)))

        _ ->
          []
      end

    case missing_top ++ missing_paths do
      [] ->
        :ok

      missing ->
        {:error,
         "missing required config keys: #{Enum.map_join(missing, ", ", &Atom.to_string/1)}"}
    end
  end

  defp validate_required(_), do: {:error, "config must be a map"}
end
