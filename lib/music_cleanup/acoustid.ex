defmodule MusicCleanup.AcoustID do
  @moduledoc """
  Behaviour for AcoustID fingerprint lookup.

  Implementations resolve audio fingerprints to candidate recordings.
  """

  @doc "Look up recordings matching a Chromaprint fingerprint and duration."
  @callback lookup(fingerprint :: String.t(), duration :: integer()) ::
              {:ok, [map()]} | {:error, term()}

  @doc "Return the configured implementation module."
  @spec impl() :: module()
  def impl, do: Application.get_env(:music_cleanup, :acoustid_impl, MusicCleanup.AcoustID.Remote)
end
