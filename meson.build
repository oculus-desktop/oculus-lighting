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
