# The Lighting icon, for the Settings page and for the app's placeholders (inside its Flatpak)
foreach size : ['16', '24', '32', '48', '64', '128']
    foreach scale : ['', '@2']
        theme_dir = '@0@x@0@@1@'.format(size, scale)
        install_data(
            'settings' / size + '.svg',
            install_dir: datadir / 'icons' / 'hicolor' / theme_dir / 'apps',
            rename: 'com.oculusdesktop.settings.lighting.svg'
        )
    endforeach
endforeach
