defmodule MusicCleanup.Review.FilesLive do
  @moduledoc """
  Single-file review: accept (`a`), pick a candidate or search result (`1`-`9`),
  search recordings (`/`), manual entry (`m`), unidentifiable (`u`), skip (`s`),
  next (`n`), undo (`z`), home (`Esc`). Space / `,` / `.` drive the audio player.

  Every decision is one `Store.label/1` batch, so one `z` reverts it.
  """
  use Phoenix.LiveView

  alias MusicCleanup.Review.{Apply, Queries, Search, Store}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(MusicCleanup.Review.PubSub, "review")

    {:ok,
     socket
     |> assign(file: nil, last_id: nil, counts: {0, 0})
     |> load_file(nil)}
  end

  @impl true
  def handle_info({:review_changed, _counts}, socket), do: {:noreply, assign_counts(socket)}

  def handle_info({:search_result, :recording, q, result}, %{assigns: %{query: q}} = socket) do
    case result do
      {:ok, list} -> {:noreply, assign(socket, results: list)}
      {:error, r} -> {:noreply, put_flash(socket, :error, inspect(r))}
    end
  end

  def handle_info({:search_result, _, _, _}, socket), do: {:noreply, socket}

  # Task.Supervisor.async_nolink also sends {ref, result} and :DOWN.
  def handle_info({ref, _}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, socket}
  end

  def handle_info({:DOWN, _, _, _, _}, socket), do: {:noreply, socket}

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    if String.length(String.trim(q)) < 3 do
      {:noreply, assign(socket, query: "", results: [])}
    else
      Search.start(:recording, q, self())
      {:noreply, assign(socket, query: q)}
    end
  end

  def handle_event("manual", params, %{assigns: %{file: f}} = socket) when f != nil do
    identity = %{
      title: text(params["title"]),
      artist_credit: text(params["artist"]),
      album_artist: text(params["album_artist"]),
      album: text(params["album"]),
      track_num: int(params["track"]),
      disc_num: int(params["disc"]),
      year: int(params["year"]),
      date: nil,
      us_release_date: nil,
      mbid_recording: nil,
      mbid_release: nil,
      mbid_release_group: nil,
      notes: "review:manual",
      source: :manual,
      candidate_id: nil
    }

    {:noreply, apply_identity(socket, identity)}
  end

  def handle_event("confirm_membership", %{"id" => mid}, socket) do
    op = {:update, "album_memberships", String.to_integer(mid), %{needs_review: 0}}
    {:noreply, edit_membership(socket, op)}
  end

  def handle_event("remove_membership", %{"id" => mid}, socket),
    do:
      {:noreply, edit_membership(socket, {:delete, "album_memberships", String.to_integer(mid)})}

  def handle_event("key", %{"key" => "Escape"}, socket),
    do: {:noreply, push_navigate(socket, to: "/")}

  def handle_event("key", %{"key" => "z"}, socket), do: {:noreply, undo(socket)}

  def handle_event("key", %{"key" => "/"}, socket),
    do: {:noreply, assign(socket, focus_search: true)}

  def handle_event("key", %{"key" => "m"}, socket),
    do: {:noreply, assign(socket, show_manual: !socket.assigns.show_manual)}

  def handle_event("key", %{"key" => k}, %{assigns: %{file: f}} = socket)
      when f != nil and k in ["s", "n"],
      do: {:noreply, load_file(socket, f.id)}

  def handle_event("key", %{"key" => "a"}, %{assigns: %{file: f}} = socket) when f != nil,
    do:
      {:noreply,
       decide(socket, [
         {:update, "files", f.id, %{needs_review: 0, review_notes: "review:accept"}}
       ])}

  def handle_event("key", %{"key" => "u"}, %{assigns: %{file: f}} = socket) when f != nil do
    op =
      {:update, "files", f.id,
       %{status: "unidentifiable", needs_review: 0, review_notes: "review:dismissed"}}

    {:noreply, decide(socket, [op])}
  end

  def handle_event("key", %{"key" => k}, %{assigns: %{file: f}} = socket)
      when f != nil and k in ~w(1 2 3 4 5 6 7 8 9) do
    i = String.to_integer(k) - 1

    picked =
      case socket.assigns.results do
        [] ->
          case Enum.at(f.candidates, i) do
            nil -> nil
            %{mbid_recording: nil} -> {:error, "candidate has no recording id"}
            c -> Apply.from_candidate(c, f)
          end

        rs ->
          r = Enum.at(rs, i)

          r &&
            Apply.from_candidate(%{mbid_recording: r.mbid_recording, id: nil}, f,
              notes: "review:search",
              source: :search
            )
      end

    case picked do
      nil -> {:noreply, socket}
      {:ok, identity} -> {:noreply, apply_identity(socket, identity)}
      {:error, r} when is_binary(r) -> {:noreply, put_flash(socket, :error, r)}
      {:error, r} -> {:noreply, put_flash(socket, :error, inspect(r))}
    end
  end

  def handle_event("key", _, socket), do: {:noreply, socket}

  defp apply_identity(%{assigns: %{file: f}} = socket, identity),
    do: decide(socket, Apply.identity_ops(f, identity))

  # A decision: one batch, then advance.
  defp decide(%{assigns: %{file: f}} = socket, ops) do
    case Store.label(ops) do
      {:ok, _} -> socket |> assign(last_id: f.id) |> clear_flash() |> load_file(f.id)
      {:error, reason} -> put_flash(socket, :error, inspect(reason))
    end
  end

  defp edit_membership(%{assigns: %{file: f}} = socket, op) when f != nil do
    case Store.label([op]) do
      {:ok, _} ->
        socket |> assign(last_id: f.id) |> reload_in_place(f.id)

      {:error, reason} ->
        put_flash(socket, :error, inspect(reason))
    end
  end

  defp edit_membership(socket, _op), do: socket

  defp undo(socket) do
    case Store.undo_last() do
      {:ok, _} -> reload_after_undo(socket)
      {:error, reason} -> put_flash(socket, :error, "Cannot undo: #{inspect(reason)}")
    end
  end

  defp reload_after_undo(%{assigns: %{last_id: id}} = socket) do
    case id && Store.read(&Queries.load_review_file(&1, id)) do
      %{} = f -> socket |> reset_search() |> assign(file: f) |> assign_counts()
      _ -> load_file(socket, socket.assigns.file && socket.assigns.file.id)
    end
  end

  defp reload_in_place(socket, id) do
    if socket.assigns.file && socket.assigns.file.id == id do
      assign(socket, file: Store.read(&Queries.load_review_file(&1, id)))
    else
      socket
    end
  end

  defp load_file(socket, after_id) do
    file = Store.read(&Queries.next_review_file(&1, after_id))
    socket |> reset_search() |> assign(file: file) |> assign_counts()
  end

  defp reset_search(socket),
    do: assign(socket, query: "", results: [], focus_search: false, show_manual: false)

  defp assign_counts(socket), do: assign(socket, counts: Store.counts().files)

  defp text(nil), do: nil

  defp text(s) do
    case String.trim(s) do
      "" -> nil
      t -> t
    end
  end

  defp int(s) do
    case Integer.parse(s || "") do
      {n, _} -> n
      :error -> nil
    end
  end

  defp mmss(nil), do: nil

  defp mmss(ms) do
    s = div(ms, 1000)
    "#{div(s, 60)}:#{s |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp mb(kind, id), do: "https://musicbrainz.org/#{kind}/#{id}"

  defp mbid_links(mbids) do
    for {kind, key} <- [recording: :recording, release: :release, "release-group": :release_group],
        id = mbids[key],
        do: {kind, mb(kind, id)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="files" phx-hook="Keys">
      <h1>Files</h1>
      <p :if={msg = Phoenix.Flash.get(@flash, :error)} class="error">{msg}</p>
      <% {remaining, total} = @counts %>
      <p>{remaining} / {total} remaining</p>
      <%= if @file do %>
        <h2>{@file.path}</h2>
        <div class="columns">
          <section id="raw">
            <h3>Raw</h3>
            <dl>
              <%= for {k, v} <- @file.raw do %>
                <dt>{k}</dt>
                <dd>{v}</dd>
              <% end %>
            </dl>
            <p>{@file.format} · {mmss(@file.duration_ms)} · {@file.bitrate} kbps</p>
            <audio controls preload="none" phx-hook="Audio" id="audio" src={"/audio/#{@file.id}"}>
            </audio>
          </section>
          <section id="proposal">
            <h3>Proposal</h3>
            <dl>
              <%= for {k, v} <- @file.clean do %>
                <dt>{k}</dt>
                <dd>{v}</dd>
              <% end %>
            </dl>
            <p>
              confidence {@file.confidence} · <span class="badge">{@file.status}</span>
              · {@file.review_notes}
            </p>
            <ul>
              <li :for={{kind, url} <- mbid_links(@file.mbids)}>
                <a href={url} target="_blank">{kind}</a>
              </li>
            </ul>
            <ul id="memberships">
              <li :for={m <- @file.memberships}>
                {m.album_name} ({m.album_year})
                <span :if={m.is_original == 1} class="badge">original</span>
                <span :if={m.needs_review == 1} class="badge">{m.review_reason}</span>
                <button phx-click="confirm_membership" phx-value-id={m.id}>confirm</button>
                <button phx-click="remove_membership" phx-value-id={m.id}>remove</button>
              </li>
            </ul>
          </section>
          <section id="candidates">
            <h3>Candidates</h3>
            <ol>
              <li :for={{c, i} <- Enum.with_index(@file.candidates, 1)}>
                <kbd :if={i <= 9}>{i}</kbd>
                {c.title} · {c.artist_credit} · {c.release_title} · {c.release_date}
                <span>{c.score}</span>
                <a :if={c.mbid_recording} href={mb(:recording, c.mbid_recording)} target="_blank">
                  {c.mbid_recording}
                </a>
              </li>
            </ol>
            <form id="search-form" phx-change="search" phx-submit="search">
              <input
                name="q"
                value={@query}
                phx-debounce="500"
                placeholder="Search recordings"
                autocomplete="off"
                autofocus={@focus_search}
              />
            </form>
            <ol id="search-results">
              <li :for={{r, i} <- Enum.with_index(@results, 1)}>
                <kbd :if={i <= 9}>{i}</kbd>
                {r.title} · {r.artist_credit} · {Enum.map_join(r.releases, ", ", & &1.title)}
                <a href={mb(:recording, r.mbid_recording)} target="_blank">{r.mbid_recording}</a>
              </li>
            </ol>
            <form :if={@show_manual} id="manual" phx-submit="manual">
              <input
                :for={n <- ~w(title artist album_artist album track disc year)}
                name={n}
                placeholder={n}
                autocomplete="off"
              />
              <button type="submit">Apply</button>
            </form>
          </section>
        </div>
        <p>a accept · 1-9 pick · / search · m manual · u unidentifiable · s skip · n next · z undo · Esc home</p>
      <% else %>
        <p>Queue empty</p>
        <a href="/">Home</a>
      <% end %>
    </div>
    """
  end
end
