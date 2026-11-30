defmodule MusicCleanup.Review.Live.Keys do
  @moduledoc """
  Key events shared by the four queue screens.

  The `Keys` hook (`priv/static/app.js`) pushes `%{"key" => k, "item" => id}`,
  where `id` is the hook element's `data-item` at keypress time. An event whose
  item is not the item the screen now shows was aimed at a screen that has
  since moved on, so it is dropped. An event without `"item"` is accepted.

  Common keys: `Escape` home, `z` undo the newest review batch, `n` move past
  the current item. A screen implements the callbacks below to say what its
  current item is, what "next" means, and how it reloads after an undo.
  """
  import Phoenix.LiveView, only: [push_navigate: 2, put_flash: 3]

  alias MusicCleanup.Review.Store
  alias Phoenix.LiveView.Socket

  @doc "The item on screen, rendered as the hook element's `data-item`; nil when the queue is empty."
  @callback item(Socket.t()) :: term()
  @doc "Move past the current item (only called while `item/1` is non-nil)."
  @callback next(Socket.t()) :: Socket.t()
  @doc "Reload after a successful `Store.undo_last/0`."
  @callback after_undo(Socket.t()) :: Socket.t()

  @spec handle_common_key(map(), Socket.t()) :: {:handled, Socket.t()} | :unhandled
  def handle_common_key(params, %Socket{view: view} = socket) do
    current = view.item(socket)

    if Map.has_key?(params, "item") and params["item"] != to_string(current) do
      {:handled, socket}
    else
      common(params["key"], current, view, socket)
    end
  end

  defp common("Escape", _current, _view, socket), do: {:handled, push_navigate(socket, to: "/")}

  defp common("z", _current, view, socket) do
    case Store.undo_last() do
      {:ok, _} -> {:handled, view.after_undo(socket)}
      {:error, reason} -> {:handled, put_flash(socket, :error, undo_error(reason))}
    end
  end

  defp common("n", current, view, socket) when current != nil, do: {:handled, view.next(socket)}
  defp common(_key, _current, _view, _socket), do: :unhandled

  @doc "Flash text for a failed undo."
  @spec undo_error(term()) :: String.t()
  def undo_error(:already_tagged), do: "Cannot undo: already tagged; run mix music.undo first"
  def undo_error(reason), do: "Cannot undo: #{inspect(reason)}"
end
