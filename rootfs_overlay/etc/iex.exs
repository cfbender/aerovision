# IEx configuration for Nerves target
NervesPack.setup()

if RingLogger in Application.get_env(:logger, :backends, []) do
  IO.puts("""

  RingLogger is collecting log messages from this boot.
  To see the messages, run:

    RingLogger.next()

  Notices, warnings, and errors from earlier boots (including reboot
  reasons) are kept on disk:

    File.read!("/data/aerovision/logs/aerovision.log") |> IO.puts()

  """)
end
