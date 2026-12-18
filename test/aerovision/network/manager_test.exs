defmodule AeroVision.Network.ManagerTest do
  use ExUnit.Case, async: false

  # AeroVision.PubSub and AeroVision.Config.Store are started by the application
  # supervisor (target: :test in config/test.exs). Tests must NOT re-start them.

  alias AeroVision.Config.Store
  alias AeroVision.Network.Manager

  # ── setup ──────────────────────────────────────────────────────────────────
  # Subscribe to "network" BEFORE starting Manager so we catch any broadcast
  # emitted during init/1 (which runs synchronously in start_supervised!).

  setup do
    Store.reset()

    # Subscribe before starting Manager so we catch init broadcasts
    Phoenix.PubSub.subscribe(AeroVision.PubSub, "network")

    start_supervised!(Manager)
    :ok
  end

  # ── initial state ───────────────────────────────────────────────────────────

  test "with no credentials stored, mode is :ap on init" do
    # Store.reset() cleared credentials, so Manager should start in AP mode
    assert Manager.current_mode() == :ap
  end

  test "with no credentials, {:network, :ap_mode} is broadcast on init" do
    assert_receive {:network, :ap_mode}
  end

  test "with credentials stored, mode is :infrastructure on init" do
    # Stop Manager, set credentials, restart
    stop_supervised!(Manager)
    Store.put(:wifi_ssid, "MyNetwork")
    Store.put(:wifi_password, "secret123")

    # Drain any pending network messages
    receive do
      {:network, _} -> :ok
    after
      50 -> :ok
    end

    start_supervised!(Manager)

    assert Manager.current_mode() == :infrastructure
  end

  test "with credentials and wifi_force_ap enabled, mode is :ap on init" do
    stop_supervised!(Manager)
    Store.put(:wifi_ssid, "MyNetwork")
    Store.put(:wifi_password, "secret123")
    Store.put(:wifi_force_ap, true)

    start_supervised!(Manager)

    assert Manager.current_mode() == :ap
  end

  test "with credentials, no :ap_mode broadcast on init" do
    stop_supervised!(Manager)
    Store.put(:wifi_ssid, "MyNetwork")
    Store.put(:wifi_password, "secret123")

    # Drain previous ap_mode broadcast
    receive do
      {:network, :ap_mode} -> :ok
    after
      50 -> :ok
    end

    start_supervised!(Manager)
    refute_receive {:network, :ap_mode}, 100
  end

  # ── current_mode/0 ──────────────────────────────────────────────────────────

  test "current_mode/0 returns current mode atom" do
    mode = Manager.current_mode()
    assert mode in [:ap, :infrastructure, :disconnected]
  end

  # ── current_ip/0 ────────────────────────────────────────────────────────────

  test "current_ip/0 returns '127.0.0.1' on host" do
    ip = Manager.current_ip()
    # On host, fetch_ip returns "127.0.0.1"
    assert ip == "127.0.0.1"
  end

  test "setup_ap_ssid/0 uses AeroVision-Setup prefix" do
    assert String.starts_with?(Manager.setup_ap_ssid(), "AeroVision-Setup")
  end

  test "setup_ap_ssid/0 prefers configured runtime value" do
    previous = Application.get_env(:aerovision, :setup_ap_ssid)

    on_exit(fn ->
      if is_binary(previous) do
        Application.put_env(:aerovision, :setup_ap_ssid, previous)
      else
        Application.delete_env(:aerovision, :setup_ap_ssid)
      end
    end)

    Application.put_env(:aerovision, :setup_ap_ssid, "AeroVision-Setup-ABCD")

    assert Manager.setup_ap_ssid() == "AeroVision-Setup-ABCD"
  end

  test "setup_ap_ip/0 returns setup AP gateway" do
    assert Manager.setup_ap_ip() == "192.168.24.1"
  end

  # ── connect_wifi/2 ──────────────────────────────────────────────────────────

  test "connect_wifi/2 saves ssid to Config.Store" do
    Manager.connect_wifi("TestSSID", "password123")
    assert Store.get(:wifi_ssid) == "TestSSID"
  end

  test "connect_wifi/2 saves password to Config.Store" do
    Manager.connect_wifi("TestSSID", "password123")
    assert Store.get(:wifi_password) == "password123"
  end

  test "connect_wifi/2 returns :ok" do
    result = Manager.connect_wifi("TestSSID", "password123")
    assert result == :ok
  end

  test "connect_wifi/2 switches mode to :connecting" do
    # Start in AP mode (no credentials)
    assert Manager.current_mode() == :ap
    Manager.connect_wifi("TestSSID", "password123")
    assert Manager.current_mode() == :connecting
  end

  test "connect_wifi/2 clears wifi_force_ap flag" do
    Store.put(:wifi_force_ap, true)

    Manager.connect_wifi("TestSSID", "password123")

    assert Store.get(:wifi_force_ap) == false
  end

  # ── force_ap_mode/0 ─────────────────────────────────────────────────────────

  test "force_ap_mode/0 returns :ok (cast is async, returns :ok immediately)" do
    result = Manager.force_ap_mode()
    assert result == :ok
  end

  test "force_ap_mode/0 switches mode to :ap" do
    # First trigger a connecting state
    Manager.connect_wifi("TestSSID", "pass123")
    assert Manager.current_mode() == :connecting

    Manager.force_ap_mode()
    _ = Manager.current_mode()
    assert Manager.current_mode() == :ap
  end

  test "force_ap_mode/0 sets wifi_force_ap flag" do
    Store.put(:wifi_force_ap, false)

    Manager.force_ap_mode()
    _ = Manager.current_mode()

    assert Store.get(:wifi_force_ap) == true
  end

  test "force_ap_mode/0 broadcasts {:network, :ap_mode}" do
    # Drain the init broadcast
    receive do
      {:network, :ap_mode} -> :ok
    after
      100 -> :ok
    end

    Manager.connect_wifi("TestSSID", "pass123")
    # Drain :connecting broadcast
    receive do
      {:network, _} -> :ok
    after
      50 -> :ok
    end

    Manager.force_ap_mode()
    assert_receive {:network, :ap_mode}
  end

  # ── scan_networks/0 ─────────────────────────────────────────────────────────

  test "scan_networks/0 returns [] on host" do
    result = Manager.scan_networks()
    assert result == []
  end

  # ── config_changed messages ─────────────────────────────────────────────────

  test "{:config_changed, ...} messages are ignored — connections are explicit only" do
    # Saving credentials to the store must NOT trigger an automatic connection,
    # as that would tear down the AP during the setup wizard.
    Store.put(:wifi_ssid, "NewSSID")
    Store.put(:wifi_password, "secret123")

    Phoenix.PubSub.broadcast(
      AeroVision.PubSub,
      "config",
      {:config_changed, :wifi_ssid, "NewSSID"}
    )

    _ = Manager.current_mode()
    # Mode unchanged — still :ap, not :infrastructure or :connecting
    assert Manager.current_mode() == :ap
  end

  test "{:config_changed, :wifi_ssid, \"\"} with no password does not crash" do
    # No password set — credentials_present? returns false → no reconnect
    Phoenix.PubSub.broadcast(AeroVision.PubSub, "config", {:config_changed, :wifi_ssid, ""})
    _ = Manager.current_mode()
    # Should still be running fine
    assert Manager.current_mode() in [:ap, :infrastructure]
  end

  test "unrelated config changes are ignored without crash" do
    Phoenix.PubSub.broadcast(
      AeroVision.PubSub,
      "config",
      {:config_changed, :display_mode, :tracked}
    )

    _ = Manager.current_mode()
    # Process still alive
    assert is_pid(GenServer.whereis(Manager))
  end

  # ── VintageNet-format messages ───────────────────────────────────────────────

  test ":internet connection event switches mode to :infrastructure from :connecting" do
    assert Manager.current_mode() == :ap

    Manager.connect_wifi("TestSSID", "pass")
    assert Manager.current_mode() == :connecting

    pid = GenServer.whereis(Manager)
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :internet, %{}})

    assert Manager.current_mode() == :infrastructure
  end

  test ":internet connection event while in :ap mode is ignored" do
    assert Manager.current_mode() == :ap

    pid = GenServer.whereis(Manager)
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :internet, %{}})

    assert Manager.current_mode() == :ap
  end

  test ":internet connection event broadcasts {:network, :connected, ip}" do
    # Drain any init broadcast
    receive do
      {:network, _} -> :ok
    after
      100 -> :ok
    end

    pid = GenServer.whereis(Manager)

    # Must be in :connecting mode for the :internet event to broadcast :connected.
    # Simulate: connect_wifi sets mode to :connecting.
    Manager.connect_wifi("TestSSID", "pass")

    receive do
      {:network, :connecting, _} -> :ok
    after
      100 -> :ok
    end

    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :internet, %{}})

    assert_receive {:network, :connected, ip}
    assert is_binary(ip)
  end

  test ":lan connection event also switches mode to :infrastructure from :connecting" do
    Manager.connect_wifi("TestSSID", "pass")
    assert Manager.current_mode() == :connecting

    pid = GenServer.whereis(Manager)
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :lan, %{}})
    assert Manager.current_mode() == :infrastructure
  end

  test ":lan connection event while in :ap mode is ignored" do
    assert Manager.current_mode() == :ap

    pid = GenServer.whereis(Manager)
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :lan, %{}})
    assert Manager.current_mode() == :ap
  end

  @tag :capture_log
  test ":disconnected from :infrastructure sets :disconnected mode" do
    # First move to infrastructure from :connecting
    Manager.connect_wifi("TestSSID", "pass")
    assert Manager.current_mode() == :connecting

    pid = GenServer.whereis(Manager)
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :internet, %{}})
    assert Manager.current_mode() == :infrastructure

    # Now disconnect
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :disconnected, %{}})
    assert Manager.current_mode() == :disconnected
  end

  @tag :capture_log
  test ":reconnect_timeout on host re-attempts infrastructure (no AP fallback, no reboot)" do
    # Seed credentials so the host-path re-attempt has something to work with
    stop_supervised!(Manager)
    Store.put(:wifi_ssid, "MyNetwork")
    Store.put(:wifi_password, "secret123")
    start_supervised!(Manager)

    pid = GenServer.whereis(Manager)

    # Move to infrastructure
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :internet, %{}})
    assert Manager.current_mode() == :infrastructure

    # Disconnect (starts timer)
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :disconnected, %{}})
    assert Manager.current_mode() == :disconnected

    # Drain any prior network broadcasts
    receive do
      {:network, _} -> :ok
    after
      50 -> :ok
    end

    # Manually trigger the reconnect timeout
    send(pid, :reconnect_timeout)

    # Sync with a call to ensure the message was handled
    _ = Manager.current_mode()

    # On host: no reboot, no AP mode — mode stays :disconnected, no :ap_mode broadcast
    refute_receive {:network, :ap_mode}, 100
    assert Manager.current_mode() == :disconnected
  end

  test ":disconnected while in :ap mode takes no action" do
    assert Manager.current_mode() == :ap
    pid = GenServer.whereis(Manager)
    send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, :disconnected, %{}})
    # Mode should remain :ap, no crash
    assert Manager.current_mode() == :ap
  end

  # ── no IPv4 while the link is up (lost DHCP lease) ──────────────────────────
  # VintageNet keeps reporting :lan when the lease is lost but WiFi stays
  # associated. These run the Manager as if on target so the real reboot path
  # is taken, with Nerves.Runtime.reboot/0 stubbed to notify the test.

  describe "on target, link up without IPv4" do
    @describetag :capture_log
    @no_ipv4_timeout_ms 100

    setup do
      Mimic.set_mimic_global()
      test_pid = self()
      Mimic.stub(Nerves.Runtime, :reboot, fn -> send(test_pid, :rebooted) end)

      previous_target = Application.get_env(:aerovision, :target)
      Application.put_env(:aerovision, :target, :rpi0_2)
      Application.put_env(:aerovision, :no_ipv4_timeout_ms, @no_ipv4_timeout_ms)

      on_exit(fn ->
        Application.put_env(:aerovision, :target, previous_target)
        Application.delete_env(:aerovision, :no_ipv4_timeout_ms)
      end)

      stop_supervised!(Manager)
      Store.put(:wifi_ssid, "MyNetwork")
      Store.put(:wifi_password, "secret123")
      start_supervised!(Manager)

      %{pid: GenServer.whereis(Manager)}
    end

    defp connection(pid, value), do: send(pid, {VintageNet, ["interface", "wlan0", "connection"], nil, value, %{}})

    defp addresses(pid, addresses), do: send(pid, {VintageNet, ["interface", "wlan0", "addresses"], nil, addresses, %{}})

    @ipv4 %{family: :inet, address: {192, 168, 1, 50}, prefix_length: 24}
    @ipv6_link_local %{family: :inet6, address: {0xFE80, 0, 0, 0, 0, 0, 0, 1}, prefix_length: 64}

    test ":lan without an IPv4 address reboots after the timeout", %{pid: pid} do
      addresses(pid, [@ipv6_link_local])
      connection(pid, :lan)

      assert_receive {:network, :disconnected}
      assert Manager.current_mode() == :disconnected
      assert_receive :rebooted, @no_ipv4_timeout_ms * 5
    end

    test "losing the IPv4 address while connection stays :internet reboots", %{pid: pid} do
      addresses(pid, [@ipv4, @ipv6_link_local])
      connection(pid, :internet)
      assert_receive {:network, :connected, "192.168.1.50"}
      assert Manager.current_mode() == :infrastructure

      addresses(pid, [@ipv6_link_local])

      assert_receive {:network, :disconnected}
      assert_receive :rebooted, @no_ipv4_timeout_ms * 5
    end

    test ":lan and :internet events without IPv4 do not cancel the recovery", %{pid: pid} do
      connection(pid, :lan)
      connection(pid, :internet)
      connection(pid, :lan)

      assert_receive :rebooted, @no_ipv4_timeout_ms * 5
      assert Manager.current_mode() == :disconnected
    end

    test "an IPv4 lease arriving in time cancels the recovery", %{pid: pid} do
      connection(pid, :lan)
      addresses(pid, [@ipv4])

      assert_receive {:network, :connected, "192.168.1.50"}
      assert Manager.current_mode() == :infrastructure
      refute_receive :rebooted, @no_ipv4_timeout_ms * 3
    end

    test "no IPv4 while WiFi is down leaves recovery to the disconnect timer", %{pid: pid} do
      connection(pid, :disconnected)
      addresses(pid, [])

      refute_receive :rebooted, @no_ipv4_timeout_ms * 3
    end
  end
end
