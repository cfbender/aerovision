import Config

config :aerovision, AeroVisionWeb.Endpoint,
  # Dual-stack IPv6 + IPv4; keep in sync with rpi0_2.exs.
  http: [
    ip: {0, 0, 0, 0, 0, 0, 0, 0},
    port: 80,
    thousand_island_options: [transport_options: [ipv6_v6only: false]]
  ],
  check_origin: false,
  server: true,
  secret_key_base: "production_secret_that_should_be_generated_with_mix_phx_gen_secret"
