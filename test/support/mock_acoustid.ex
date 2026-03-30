defmodule MusicCleanup.MockAcoustID do
  @moduledoc false
  @behaviour MusicCleanup.AcoustID

  @impl true
  def lookup("known-fingerprint", _duration) do
    {:ok,
     [
       %{
         acoustid: "acoustid-123",
         score: 0.95,
         recordings: [
           %{mbid: "rec-comfortably-numb", title: "Comfortably Numb", artist: "Pink Floyd"}
         ]
       }
     ]}
  end

  def lookup(_, _), do: {:ok, []}
end
