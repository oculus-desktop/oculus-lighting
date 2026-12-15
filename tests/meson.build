test_lighting = executable('test-lighting', [daemon_lib_sources, spectrum_sources, files('TestLighting.vala')],
                           dependencies: daemon_deps)
test('lighting', test_lighting, env: ['FIXTURES=' + meson.current_source_dir() / 'fixtures'])
