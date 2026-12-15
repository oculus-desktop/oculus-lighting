unit = configuration_data()
unit.set('libexecdir', libexecdir)

configure_file(input: 'oculus-lightingd.service.in', output: 'oculus-lightingd.service', configuration: unit,
               install_dir: prefix / 'lib' / 'systemd' / 'system')
configure_file(input: 'oculus-lighting-audio.service.in', output: 'oculus-lighting-audio.service', configuration: unit,
               install_dir: prefix / 'lib' / 'systemd' / 'user')
install_data('com.oculusdesktop.Lighting1.service', install_dir: datadir / 'dbus-1' / 'system-services')
install_data('com.oculusdesktop.Lighting1.conf', install_dir: datadir / 'dbus-1' / 'system.d')
install_data('com.oculusdesktop.lighting.policy', install_dir: datadir / 'polkit-1' / 'actions')
install_data('oculus-lighting.sysusers', rename: 'oculus-lighting.conf', install_dir: prefix / 'lib' / 'sysusers.d')
