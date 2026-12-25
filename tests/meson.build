test_env = [
    'FIXTURES=' + meson.current_source_dir() / 'fixtures',
    'LIGHTING_SCHEMAS=' + meson.project_source_root() / 'data' / 'app',
    'GSETTINGS_BACKEND=memory',
    'NO_AT_BRIDGE=1',
]

test_lighting = executable('test-lighting', [daemon_lib_sources, spectrum_sources, files('TestLighting.vala')],
                           dependencies: daemon_deps, build_by_default: false)
test('lighting', test_lighting, env: test_env)

