defmodule MusicCleanup.MixProject do
  @moduledoc false
  use Mix.Project

  def project do
    [
      app: :music_cleanup,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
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

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:comn, github: "imsmith/comn"},
      {:ex_edn, github: "imsmith/ex_edn"},
      {:postgrex, "~> 0.19"},
      {:req, "~> 0.5"},
      {:jason, "~> 1.4"},
      {:exqlite, "~> 0.23"},
      {:phoenix, "~> 1.8"},
      {:phoenix_live_view, "~> 1.2"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_html, "~> 4.4"},
      {:bandit, "~> 1.15"}
    ]
  end

  defp aliases do
    [
      "music.scan": "run --no-halt -e 'MusicCleanup.CLI.scan()'",
      "music.stats": "run --no-halt -e 'MusicCleanup.CLI.stats()'",
      "music.search": "run --no-halt -e 'MusicCleanup.CLI.search()'",
      "music.init": "run --no-halt -e 'MusicCleanup.CLI.init()'",
      "music.discography": "run --no-halt -e 'MusicCleanup.CLI.discography()'",
      "music.fingerprint": "run --no-halt -e 'MusicCleanup.CLI.fingerprint()'",
      "music.identify": "run --no-halt -e 'MusicCleanup.CLI.identify()'",
      "music.dedup": "run --no-halt -e 'MusicCleanup.CLI.dedup()'",
      "music.tag": "run --no-halt -e 'MusicCleanup.CLI.tag()'",
      "music.undo": "run --no-halt -e 'MusicCleanup.CLI.undo()'",
      "music.review": "run --no-halt -e 'MusicCleanup.CLI.review()'"
    ]
  end
end
