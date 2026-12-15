install_data('com.oculusdesktop.Lighting.gschema.xml', install_dir: datadir / 'glib-2.0' / 'schemas')

i18n.merge_file(
    input: 'com.oculusdesktop.Lighting.desktop.in',
    output: 'com.oculusdesktop.Lighting.desktop',
    type: 'desktop',
    po_dir: meson.project_source_root() / 'po',
    install: true,
    install_dir: datadir / 'applications'
)

i18n.merge_file(
    input: 'com.oculusdesktop.Lighting.metainfo.xml.in',
    output: 'com.oculusdesktop.Lighting.metainfo.xml',
    po_dir: meson.project_source_root() / 'po',
    install: true,
    install_dir: datadir / 'metainfo'
)

gnome = import('gnome')
gnome.post_install(glib_compile_schemas: true, gtk_update_icon_cache: true)

install_data('icons/com.oculusdesktop.Lighting.svg', install_dir: datadir / 'icons' / 'hicolor' / 'scalable' / 'apps')
