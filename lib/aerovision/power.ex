defmodule AeroVision.Power do
  @moduledoc """
  Deliberate reboots. Every reboot logs its reason at `:notice` first, so the
  reason lands in the persisted log (see `config/rpi0_2.exs`) and survives the
  restart.
  """

  require Logger

  @doc "Log `reason` and reboot the device."
  def reboot(reason) do
    Logger.notice("[AeroVision] Rebooting: #{reason}")
    Nerves.Runtime.reboot()
  end
end
