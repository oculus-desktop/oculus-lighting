# Lighting

RGB lighting control for Oculus Desktop: a System Settings page, the Lighting app (Flatpak) and the system service
behind them.

```
Lighting app ┐
Settings page┴─ system D-Bus ─> oculus-lightingd ── unix socket ──> openrgb --server ── hidraw / i2c
                                       ^
          oculus-lighting-audio (user) ┘  band levels of the chosen audio (default: what is playing)
```

The hardware is driven by OpenRGB 1.1 (`packages/specs/oculus-openrgb`), run as its own unprivileged user. A device
is left as its maker set it until the user changes it.

## Building

    meson setup build --prefix=/usr
    ninja -C build
    meson test -C build

`-Dservices`, `-Dplug` and `-Dapp` pick what is built. The Flatpak app alone:

    flatpak-builder --force-clean build-flatpak com.oculusdesktop.Lighting.yml

## Trying it without hardware

Give the server virtual devices (`OpenRGB.json` in its `--config` directory:
`{"DebugDevices": {"devices": [{"type": "keyboard", "keyboard": true}]}}`), then run the service on the session bus:

    openrgb --server --server-host unix:/tmp/openrgb.sock --noautoconnect --config /tmp/openrgb-config
    oculus-lightingd --test --socket /tmp/openrgb.sock --state /tmp/lighting-state
    OCULUS_LIGHTING_TEST=1 com.oculusdesktop.Lighting

`--test` skips the polkit check, so never use it on a system bus.
