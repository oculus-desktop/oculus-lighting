config = configuration_data()
config.set_quoted('LOCALEDIR', prefix / get_option('localedir'))
config.set_quoted('GETTEXT_PACKAGE', meson.project_name())
config_vala = configure_file(input: 'Config.vala.in', output: 'Config.vala', configuration: config)

if get_option('services')
    spectrum_sources = files('audio/Spectrum.vala')

    daemon_lib_sources = common_sources + files(
        'daemon/Engine.vala',
        'daemon/Protocol.vala',
        'daemon/SdkClient.vala',
        'daemon/Store.vala',
    )
    daemon_deps = common_deps + [
        dependency('gio-unix-2.0'),
        dependency('gudev-1.0'),
        dependency('polkit-gobject-1'),
        valac.find_library('posix'),
    ]

    lightingd = executable('oculus-lightingd', daemon_lib_sources, files('daemon/Main.vala', 'daemon/Service.vala'),
               dependencies: daemon_deps, install: true, install_dir: libexecdir)

    executable('oculus-lighting-audio', [files('audio/Listener.vala', 'audio/Main.vala', 'common/AudioSources.vala'), spectrum_sources],
               dependencies: common_deps, install: true, install_dir: libexecdir)
endif

if get_option('plug') or get_option('app')
    ui_sources = common_sources + files(
        'ui/Client.vala',
        'ui/ColorRow.vala',
        'ui/EffectControls.vala',
        'ui/PaletteRow.vala',
    )
    ui_deps = common_deps + [
        dependency('gtk4', version: '>=4.14'),
    ]
    # The app is on Granite 9. The settings page stays on Granite 7 for as long as System Settings, which loads it, does.
    app_toolkit = [dependency('granite-9', version: '>=9.0.0', required: get_option('app')),
                   dependency('marble-9', required: get_option('app'))]
    plug_toolkit = [dependency('granite-9', version: '>=9.0.0', required: get_option('plug')),
                    dependency('marble-9', required: get_option('plug'))]
endif

if get_option('plug')
    switchboard_dep = dependency('orbylissettings')
    plugsdir = switchboard_dep.get_variable(
        pkgconfig: 'plugsdir',
        pkgconfig_define: ['libdir', prefix / get_option('libdir')]
    )

    shared_module(
        'lighting',
        ui_sources + files('plug/AppInstaller.vala', 'plug/DevicePage.vala', 'plug/DevicesView.vala', 'plug/Plug.vala'),
        config_vala,
        dependencies: ui_deps + plug_toolkit + [
            dependency('gio-unix-2.0'),
            dependency('gee-0.8'),
            dependency('libadwaita-1'),
            switchboard_dep,
        ],
        install: true,
        install_dir: plugsdir / 'hardware'
    )
endif

if get_option('app')
    lighting_app = executable(
        meson.project_name(),
        ui_sources + files('app/Application.vala', 'app/DeviceCanvas.vala', 'app/DevicePane.vala', 'app/FindEndDialog.vala', 'app/MainWindow.vala'),
        config_vala,
        dependencies: ui_deps + app_toolkit + [dependency('libadwaita-1')],
        install: true
    )
endif
