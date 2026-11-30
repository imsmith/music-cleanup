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

  def lookup("low-fingerprint", _duration) do
    {:ok,
     [
       %{
         acoustid: "acoustid-low",
         score: 0.55,
         recordings: [
           %{mbid: "rec-comfortably-numb", title: "Comfortably Numb", artist: "Pink Floyd"}
         ]
       }
     ]}
  end

  def lookup("many-fingerprint", _duration) do
    others =
      for n <- 1..11,
          do: %{
            mbid: "rec-#{String.pad_leading("#{n}", 2, "0")}",
            title: "Other #{n}",
            artist: "Pink Floyd"
          }

    {:ok,
     [
       %{
         acoustid: "acoustid-many",
         score: 0.9,
         recordings: [
           %{mbid: "rec-comfortably-numb", title: "Comfortably Numb", artist: "Pink Floyd"}
           | others
         ]
       }
     ]}
  end

  def lookup("error-fingerprint", _duration), do: {:error, :timeout}

  def lookup(_, _), do: {:ok, []}
end
