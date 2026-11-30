import Config

config :music_cleanup, MusicCleanup.Review.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  server: false,
  pubsub_server: MusicCleanup.Review.PubSub,
  render_errors: [formats: [html: MusicCleanup.Review.ErrorHTML], layout: false],
  live_view: [signing_salt: "review-tool"],
  secret_key_base: "placeholder-overridden-at-runtime-by-CLI-review-0123456789abcdefghijklmnop",
  http: [ip: {127, 0, 0, 1}, port: 4040]
