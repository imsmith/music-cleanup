defmodule MusicCleanup.Review.AudioController do
  @moduledoc false
  use Phoenix.Controller, formats: []
  import Plug.Conn
  alias MusicCleanup.{Db, Review.Range, Review.Store}

  def show(conn, %{"id" => id}) do
    with {int, ""} <- Integer.parse(id),
         {:ok, [[path, format]]} <-
           Store.read(&Db.query(&1, "SELECT path, format FROM files WHERE id = ?1", [int])),
         {:ok, %File.Stat{size: size}} <- File.stat(path) do
      conn =
        conn
        |> put_resp_content_type(content_type(format), nil)
        |> put_resp_header("accept-ranges", "bytes")

      case Range.parse(conn |> get_req_header("range") |> List.first(), size) do
        :all ->
          send_file(conn, 200, path)

        {:ok, offset, len} ->
          conn
          |> put_resp_header("content-range", "bytes #{offset}-#{offset + len - 1}/#{size}")
          |> send_file(206, path, offset, len)

        :unsatisfiable ->
          conn |> put_resp_header("content-range", "bytes */#{size}") |> send_resp(416, "")
      end
    else
      _ -> conn |> put_resp_content_type("text/plain") |> send_resp(404, "not found")
    end
  end

  defp content_type("flac"), do: "audio/flac"
  defp content_type("mp3"), do: "audio/mpeg"
  defp content_type("ogg"), do: "audio/ogg"
  defp content_type(_), do: "application/octet-stream"
end
