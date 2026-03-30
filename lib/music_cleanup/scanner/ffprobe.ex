defmodule MusicCleanup.Scanner.Ffprobe do
  @moduledoc """
  Shells out to ffprobe to extract metadata from audio files.

  Runs `ffprobe -v quiet -print_format json -show_format -show_streams` and
  parses the JSON output. Returns normalized tags and technical metadata
  via `MusicCleanup.Scanner.TagNormalizer`.
  """

  alias MusicCleanup.Scanner.TagNormalizer

  @known_formats ~w(flac mp3 ogg)

  @doc """
  Probes an audio file and returns normalized metadata.

  Returns `{:ok, %{tags: map, technical: map, format: string}}` or `{:error, message}`.
  """
  @spec probe(String.t()) :: {:ok, map()} | {:error, String.t()}
  def probe(path) do
    args = ["-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", path]

    case System.cmd("ffprobe", args, stderr_to_stdout: true) do
      {output, 0} ->
        parse_output(output)

      {output, _exit_code} ->
        {:error, "ffprobe failed: #{String.trim(output)}"}
    end
  rescue
    error in [ErlangError] ->
      {:error, "ffprobe not found: #{inspect(error)}"}
  end

  @doc """
  Maps ffprobe format_name to a normalized format string.
  """
  @spec detect_format(String.t()) :: String.t()
  def detect_format(format_name) when format_name in @known_formats, do: format_name
  def detect_format(format_name), do: format_name

  defp parse_output(output) do
    case Jason.decode(output) do
      {:ok, data} ->
        format_name =
          data
          |> get_in(["format", "format_name"])
          |> to_string()
          |> detect_format()

        {:ok,
         %{
           tags: TagNormalizer.extract_tags(data),
           technical: TagNormalizer.extract_technical(data),
           format: format_name
         }}

      {:error, reason} ->
        {:error, "JSON parse failed: #{inspect(reason)}"}
    end
  end
end
