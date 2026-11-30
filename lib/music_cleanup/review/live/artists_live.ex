defmodule MusicCleanup.Review.ArtistsLive do
  @moduledoc """
  Artist queue: pick a candidate (`1`-`9`), search MusicBrainz live (`/`), enter
  an MBID by hand (`m`), skip (`x`), next (`n`), undo (`z`), home (`Esc`).
  """
  use Phoenix.LiveView

  alias MusicCleanup.Review.{Queries, Search, Store}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(MusicCleanup.Review.PubSub, "review")

    {:ok,
     socket
     |> assign(artist: nil, last_id: nil, counts: {0, 0})
     |> load_artist(nil)}
  end

  @impl true
  def handle_info({:review_changed, _counts}, socket), do: {:noreply, assign_counts(socket)}

  def handle_info({:search_result, :artist, q, result}, %{assigns: %{query: q}} = socket) do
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
      Search.start(:artist, q, self())
      {:noreply, assign(socket, query: q)}
    end
  end

  def handle_event("manual", %{"mbid" => mbid}, %{assigns: %{artist: a}} = socket)
      when a != nil do
    case String.trim(mbid) do
      "" ->
        {:noreply, socket}

      m ->
        existing = Enum.find(a.candidates, &(&1.mbid_artist == m))

        e = %{
          mbid: m,
          name: a.normalized_name,
          score: nil,
          disambiguation: "manual",
          cand_id: existing && existing.id
        }

        {:noreply, pick(socket, e)}
    end
  end

  def handle_event("key", %{"key" => "Escape"}, socket),
    do: {:noreply, push_navigate(socket, to: "/")}

  def handle_event("key", %{"key" => "n"}, %{assigns: %{artist: a}} = socket) when a != nil,
    do: {:noreply, load_artist(socket, a.id)}

  def handle_event("key", %{"key" => "z"}, socket) do
    case Store.undo_last() do
      {:ok, _} -> {:noreply, reload_after_undo(socket)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, "Cannot undo: #{inspect(reason)}")}
    end
  end

  def handle_event("key", %{"key" => "x"}, %{assigns: %{artist: a}} = socket) when a != nil,
    do: {:noreply, apply_ops(socket, [{:update, "artists", a.id, %{status: "skipped"}}])}

  def handle_event("key", %{"key" => "/"}, socket),
    do: {:noreply, assign(socket, focus_search: true)}

  def handle_event("key", %{"key" => "m"}, socket),
    do: {:noreply, assign(socket, manual: !socket.assigns.manual)}

  def handle_event("key", %{"key" => k}, %{assigns: %{artist: a}} = socket)
      when a != nil and k in ~w(1 2 3 4 5 6 7 8 9) do
    case Enum.at(entries(socket.assigns), String.to_integer(k) - 1) do
      nil -> {:noreply, socket}
      e -> {:noreply, pick(socket, e)}
    end
  end

  def handle_event("key", _, socket), do: {:noreply, socket}

  # What the digit keys address: live results when present, else candidates.
  defp entries(%{results: [], artist: a}), do: Enum.map(a.candidates, &entry(&1, a))
  defp entries(%{results: rs, artist: a}), do: Enum.map(rs, &entry(&1, a))

  defp entry(%{mbid_artist: mbid} = c, _a),
    do: %{
      mbid: mbid,
      name: c.candidate_name,
      score: c.score,
      disambiguation: c.disambiguation,
      cand_id: c.id
    }

  defp entry(%{mbid: mbid} = r, a) do
    existing = Enum.find(a.candidates, &(&1.mbid_artist == mbid))

    %{
      mbid: mbid,
      name: r.name,
      score: r[:score],
      disambiguation: r[:disambiguation],
      cand_id: existing && existing.id
    }
  end

  defp pick(%{assigns: %{artist: a}} = socket, e) do
    siblings =
      for c <- a.candidates, c.selected == 1, c.id != e.cand_id do
        {:update, "artist_candidates", c.id, %{selected: 0}}
      end

    cand_op =
      if e.cand_id do
        {:update, "artist_candidates", e.cand_id, %{selected: 1}}
      else
        {:insert, "artist_candidates",
         %{
           artist_id: a.id,
           mbid_artist: e.mbid,
           candidate_name: e.name,
           score: e.score,
           disambiguation: e.disambiguation,
           selected: 1
         }}
      end

    artist_op =
      {:update, "artists", a.id,
       %{
         mbid_artist: e.mbid,
         canonical_name: e.name,
         status: "resolved",
         resolved_at: DateTime.utc_now() |> DateTime.to_iso8601()
       }}

    apply_ops(socket, [cand_op | siblings] ++ [artist_op])
  end

  defp apply_ops(%{assigns: %{artist: a}} = socket, ops) do
    case Store.label(ops) do
      {:ok, _batch} -> socket |> assign(last_id: a.id) |> load_artist(a.id)
      {:error, reason} -> put_flash(socket, :error, inspect(reason))
    end
  end

  defp reload_after_undo(%{assigns: %{last_id: id}} = socket) do
    case id && Store.read(&{:ok, Queries.load_artist(&1, id)}) do
      {:ok, %{status: st} = a} when st in ["pending", "unresolvable"] ->
        socket |> reset_search() |> assign(artist: a) |> assign_counts()

      _ ->
        load_artist(socket, socket.assigns.artist && socket.assigns.artist.id)
    end
  end

  defp load_artist(socket, after_id) do
    artist = Store.read(&Queries.next_artist(&1, after_id))
    socket |> reset_search() |> assign(artist: artist) |> assign_counts()
  end

  defp reset_search(socket),
    do: assign(socket, query: "", results: [], focus_search: false, manual: false)

  defp assign_counts(socket), do: assign(socket, counts: Store.counts().artists)

  attr(:items, :list, required: true)
  attr(:id, :string, required: true)

  defp entry_list(assigns) do
    ~H"""
    <ol id={@id}>
      <li :for={{e, i} <- Enum.with_index(@items, 1)}>
        <kbd :if={i <= 9}>{i}</kbd>
        {e.name} <em>{e.disambiguation}</em> <span>{e.score}</span>
        <a href={"https://musicbrainz.org/artist/#{e.mbid}"} target="_blank">{e.mbid}</a>
      </li>
    </ol>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="artists" phx-hook="Keys">
      <h1>Artists</h1>
      <p :if={msg = Phoenix.Flash.get(@flash, :error)} class="error">{msg}</p>
      <% {remaining, total} = @counts %>
      <p>{remaining} / {total} remaining</p>
      <%= if @artist do %>
        <% unresolvable = @artist.status == "unresolvable" %>
        <h2>{@artist.normalized_name} <span class="badge">{@artist.status}</span></h2>
        <ul id="aliases">
          <li :for={al <- @artist.aliases}>{al}</li>
        </ul>
        <p>{@artist.file_count} files</p>
        <p :if={@artist.candidates == []}>No candidates</p>
        <.entry_list id="candidates" items={Enum.map(@artist.candidates, &entry(&1, @artist))} />
        <form id="search-form" phx-change="search" phx-submit="search">
          <input
            name="q"
            value={@query}
            phx-debounce="500"
            placeholder="Search MusicBrainz"
            autocomplete="off"
            autofocus={unresolvable or @focus_search}
          />
        </form>
        <.entry_list id="search-results" items={Enum.map(@results, &entry(&1, @artist))} />
        <form :if={@manual or unresolvable} id="manual-form" phx-submit="manual">
          <input name="mbid" placeholder="MusicBrainz artist ID" autocomplete="off" />
        </form>
        <p>1-9 pick · / search · m manual · x skip · n next · z undo · Esc home</p>
      <% else %>
        <p>Queue empty</p>
        <a href="/">Home</a>
      <% end %>
    </div>
    """
  end
end
