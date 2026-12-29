project(
    'com.oculusdesktop.Lighting',
    'vala', 'c',
    version: '27.0',
    meson_version: '>= 0.61'
)

i18n = import('i18n')

prefix = get_option('prefix')
libexecdir = prefix / get_option('libexecdir')
datadir = prefix / get_option('datadir')

add_project_arguments(
    '-DGETTEXT_PACKAGE="@0@"'.format(meson.project_name()),
    '-DG_LOG_DOMAIN="oculus-lighting"',
    language: 'c'
)
add_project_arguments(
    '--vapidir', meson.current_source_dir() / 'vapi',
    language: 'vala'
)

cc = meson.get_compiler('c')
valac = meson.get_compiler('vala')
m_dep = cc.find_library('m', required: false)

common_deps = [
    dependency('glib-2.0', version: '>=2.74'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
    dependency('json-glib-1.0', version: '>=1.6'),
    m_dep,
]

common_sources = files(
    'src/common/AudioSources.vala',
    'src/common/Colors.vala',
    'src/common/Effects.vala',
    'src/common/LevelQueue.vala',
    'src/common/Model.vala',
    'src/common/Palettes.vala',
    'src/common/Settings.vala',
    'src/common/Wire.vala',
)

subdir('po')
subdir('src')
if get_option('services')
    subdir('data')
    subdir('tests')
endif
if get_option('app')
    subdir('data/app')
endif
if get_option('plug') or get_option('app')
    subdir('data/icons')
endif

# The other tests are declared here rather than in tests/: each compiles program sources of its own, and reaching them
# through "../" would give two tests the same generated C file.
if get_option('services')
    # Everything below talks over a private bus to fake hardware, and exits 77 where there is no dbus-daemon
    support = files('tests/Support.vala')
    backend = files('tests/FakeServer.vala', 'tests/FakeBackend.vala') + daemon_lib_sources + files('src/daemon/Service.vala')
    client_source = files('src/ui/Client.vala')

    test_daemon = executable('test-daemon', [support, backend, client_source, files('tests/FakeDaemon.vala', 'tests/TestDaemon.vala')],
                             dependencies: daemon_deps, build_by_default: false)
    daemon_binary = meson.project_build_root() / 'src' / 'oculus-lightingd'
    test('daemon', test_daemon, env: test_env + ['LIGHTINGD=' + daemon_binary], timeout: 120,
         depends: lightingd)

    test_listener = executable('test-listener',
                               [support, spectrum_sources, files('tests/TestListener.vala', 'src/audio/Listener.vala',
                                                                 'src/common/AudioSources.vala')],
                               dependencies: common_deps + [valac.find_library('posix')], build_by_default: false)
    test('listener', test_listener, env: test_env, timeout: 90)

    # The windows: these also exit 77 without a display. They talk to the built service, run as its own process.
    if get_option('plug') or get_option('app')
        widget_sources = [support, client_source,
                          files('tests/FakeDaemon.vala', 'tests/FakeServer.vala', 'tests/Widgets.vala',
                                'src/daemon/Protocol.vala', 'src/ui/ColorRow.vala', 'src/ui/EffectControls.vala',
                                'src/ui/PaletteRow.vala'),
                          common_sources, config_vala]
    endif

    if get_option('app')
        test_app = executable('test-app',
                              [widget_sources, files('tests/TestApp.vala', 'src/app/DeviceCanvas.vala',
                                                     'src/app/DevicePane.vala', 'src/app/FindEndDialog.vala',
                                                     'src/app/MainWindow.vala')],
                              dependencies: ui_deps + app_toolkit + [dependency('gio-unix-2.0'), dependency('libadwaita-1'), valac.find_library('posix')], build_by_default: false)
        test('app', test_app,
             env: test_env + ['LIGHTINGD=' + daemon_binary,
                              'LIGHTING_APP=' + meson.project_build_root() / 'src' / meson.project_name()],
             timeout: 120, depends: [lightingd, lighting_app])
    endif

    if get_option('plug')
        test_plug = executable('test-plug',
                               [widget_sources, files('tests/TestPlug.vala', 'src/plug/AppInstaller.vala',
                                                      'src/plug/DevicePage.vala', 'src/plug/DevicesView.vala',
                                                      'src/plug/Plug.vala')],
                               dependencies: ui_deps + plug_toolkit + [
                                   dependency('gio-unix-2.0'),
                                   valac.find_library('posix'),
                                   dependency('gee-0.8'),
                                   dependency('libadwaita-1'),
                                   switchboard_dep,
                               ], build_by_default: false)
        test('plug', test_plug, env: test_env + ['LIGHTINGD=' + daemon_binary], timeout: 120, depends: lightingd)
    endif
endif
