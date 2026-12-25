`fixtures/keyboard.bin` is the CONTROLLER_DATA payload (SDK protocol 6) that the packaged OpenRGB 1.1 server sends
for its "Debug Keyboard" virtual device (`OpenRGB.json`: `{"DebugDevices": {"devices": [{"type": "keyboard", "keyboard": true}]}}`).

The other tests need no hardware either. They start a private bus that stands in for both the session and the system
bus, a fake OpenRGB server (`FakeServer.vala`) with made-up devices, and fake `pw-dump`, `pw-record`, `pw-link` and
`flatpak` programs. Without `dbus-daemon` they are skipped, and the window tests also without a display.
