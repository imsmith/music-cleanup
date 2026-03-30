defmodule MusicCleanup.MixProject do
  @moduledoc false
  use Mix.Project

  def project do
    [
      app: :music_cleanup,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {MusicCleanup.Application, []}
    ]
  end

  defp deps do
    [
      {:comn, github: "imsmith/comn"},
      {:postgrex, "~> 0.19"},
      {:req, "~> 0.5"},
      {:jason, "~> 1.4"},
      {:exqlite, "~> 0.23"}
    ]
  end

  defp aliases do
    [
      "music.scan": "run --no-halt -e 'MusicCleanup.CLI.scan()'",
      "music.stats": "run --no-halt -e 'MusicCleanup.CLI.stats()'",
      "music.search": "run --no-halt -e 'MusicCleanup.CLI.search()'",
      "music.init": "run --no-halt -e 'MusicCleanup.CLI.init()'"
    ]
  end
end
