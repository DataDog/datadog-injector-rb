# ruby-version-min: 2.6

require File.expand_path('../support/native_resolutions', File.dirname(__FILE__))

# `bundle install` loads this probe from RUBYOPT, before deferred activation.
# Observe the inputs once the installer receives its definition instead.
# Older refusal fixtures parse this file too; avoid a top-level `return`.
waiting = ENV['DD_TEST_INSTALL_PROBE'] == 'true' && !defined?(INSTALL_PROBE)
if waiting
  INSTALL_PROBE = TracePoint.new(:call) do |event|
    next unless event.method_id == :install && Module === event.self && event.self.name == 'Bundler::Installer'

    INSTALL_PROBE.disable
    load __FILE__
  end
  INSTALL_PROBE.enable
end

if !waiting && ENV.key?('DD_TEST_EXPECTED_GEMFILE')
  selected = Bundler.default_gemfile.to_s rescue ''
  puts "injector-probe:gemdeps_selection_matches=#{File.basename(selected) == ENV['DD_TEST_EXPECTED_GEMFILE']}"
  injected = Gem.loaded_specs.key?('datadog')
  puts "injector-probe:gemdeps_instrumentation_matches=#{injected.to_s == ENV['DD_TEST_EXPECTED_DATADOG']}"
end

if !waiting && (closed_fd = ENV['DD_TEST_CLOSED_MEMFD'])
  closed = begin
             IO.new(closed_fd.to_i, 'rb', :autoclose => false).fcntl(1034)
             false
           rescue SystemCallError
             true
           end
  puts "injector-probe:memfd_closed=#{closed}"
end

if !waiting && defined?(Bundler) && ENV['DD_INTERNAL_RUBY_INJECTOR_BUNDLE'] == 'true'
  puts "injector-probe:native_exec=#{ENV['DD_TEST_NATIVE_EXEC']}" if ENV.key?('DD_TEST_NATIVE_EXEC')
  gemfile_path = Bundler.default_gemfile.to_s
  lockfile_path = Bundler.default_lockfile.to_s
  gemfile_disk = File.read(gemfile_path)
  gemfile_mem = Bundler.read_file(gemfile_path)
  lockfile_disk = File.read(lockfile_path)
  lockfile_mem = Bundler.read_file(lockfile_path)

  ffi = lockfile_mem.lines.grep(/^    ffi/)
  datadog_pattern = /^    datadog \(([^)]+)\)/
  app_datadog = lockfile_disk.lines.grep(datadog_pattern).map { |line| line[datadog_pattern, 1] }
  injected_datadog = lockfile_mem.lines.grep(datadog_pattern).map { |line| line[datadog_pattern, 1] }
  specs = lockfile_mem[/^GEM\n.*?^  specs:\n(.*?)(?=^\S|\z)/m, 1]
  checksum_section = lockfile_mem[/^CHECKSUMS\n(.*?)(?=^\S|\z)/m, 1]
  expected_checksums = specs.to_s.lines.map { |line| line[/^ {4}(\S+ \([^)]+\))$/, 1] }.compact
  checksums = checksum_section.to_s.lines.map { |line| line[/^ {2}(\S+ \([^)]+\)) sha256=[0-9a-f]{64}$/, 1] }.compact
  transitive_versions_preserved = %w[ffi msgpack].all? do |name|
    pattern = /^    #{name} \(([^)]+)\)/
    lockfile_disk.lines.grep(pattern).map { |line| line[pattern, 1] }.sort ==
      lockfile_mem.lines.grep(pattern).map { |line| line[pattern, 1] }.sort
  end
  fd = ENV['DD_INTERNAL_RUBY_INJECTOR_MEMFD']
  seals = IO.new(fd.to_i, 'rb', :autoclose => false).fcntl(1034) rescue nil
  close_on_exec = IO.new(fd.to_i, 'rb', :autoclose => false).close_on_exec? rescue nil

  # Observe installer inputs before the command installs missing application gems.
  unless ENV['DD_TEST_INSTALL_PROBE'] == 'true'
    require 'json'
    graph = Bundler.load.specs.map { |spec| [spec.name, spec.version.to_s, spec.platform.to_s, spec.full_gem_path] }.sort
    puts "injector-probe:graph=#{JSON.generate(graph)}"
    if (expected = ENV['DD_TEST_EXPECTED_GRAPH'])
      matches = graph == JSON.parse(expected)
      puts "injector-probe:child_graph_matches=#{matches}"
      raise "child graph mismatch: expected #{expected}, got #{JSON.generate(graph)}" unless matches
    end
  end

  # Setup comes from inherited RUBYOPT; require the bundle as an application would.
  Bundler.require if ENV['DD_TEST_BUNDLE_CHILD'] && !ENV['DD_TEST_BUNDLE_CHILD'].start_with?('unbundled')

  puts "injector-probe:gemfile_patched=#{gemfile_disk != gemfile_mem}"
  puts "injector-probe:lockfile_patched=#{lockfile_disk != lockfile_mem}"
  puts "injector-probe:gemfile_datadog=#{gemfile_mem.include?('gem "datadog"')}"
  puts "injector-probe:gemfile_datadog_count=#{gemfile_mem.lines.grep(/^gem [\"']datadog[\"']/).size}"
  puts "injector-probe:gemfile_did_you_mean=#{gemfile_mem.lines.grep(/^gem [\"']did_you_mean[\"']/).one?}"
  puts "injector-probe:lockfile_datadog=#{lockfile_mem.include?(' datadog ')}"
  puts "injector-probe:datadog_require=#{gemfile_mem =~ /gem \"datadog\".*(?::require\s*=>\s*|require:\s*)\"datadog\/single_step_instrument\"/ ? true : false}"
  puts "injector-probe:ffi_app_version=#{ffi.any? && ffi.all? { |line| line =~ /\(1\.17\.\d+.*\)/ } ? true : false}"
  puts "injector-probe:nokogiri_binary=#{NativeResolutions.preserved?('nokogiri', lockfile_disk, lockfile_mem)}"
  puts "injector-probe:checksum_mode_preserved=#{lockfile_disk.include?("\nCHECKSUMS\n") == lockfile_mem.include?("\nCHECKSUMS\n")}"
  puts "injector-probe:checksums_complete=#{checksum_section && (expected_checksums - checksums).empty? ? true : false}"
  puts "injector-probe:datadog_version_preserved=#{app_datadog.any? && app_datadog == injected_datadog}"
  puts "injector-probe:transitive_gems_absent=#{gemfile_mem.lines.grep(/^gem [\"'](?:ffi|msgpack)[\"']/).empty?}"
  puts "injector-probe:transitive_versions_preserved=#{transitive_versions_preserved}"
  puts "injector-probe:memfd_sealed=#{seals && seals & 15 == 15 ? true : false}"
  puts "injector-probe:memfd_close_on_exec=#{close_on_exec}" if fd
  puts "injector-probe:gem_home_matches=#{Gem.dir == ENV['GEM_HOME']}"
  puts "injector-probe:legacy_env=#{!!(ENV['DD_INTERNAL_RUBY_INJECTOR_GEMFILE_CONTENT'] || ENV['DD_INTERNAL_RUBY_INJECTOR_LOCKFILE_CONTENT'])}"
  puts "injector-probe:bundler_setup_eager=#{!!ENV['BUNDLER_SETUP']}"
  puts "injector-probe:instrumentation_required=#{$LOADED_FEATURES.any? { |path| path.end_with?('/datadog/single_step_instrument.rb') }}"
  puts "injector-probe:gemdeps_selected=#{File.basename(Bundler.default_gemfile.to_s) == 'gem.deps.rb'}"

  if (launch = ENV['DD_TEST_BUNDLE_CHILD']) && ENV['DD_TEST_BUNDLE_CHILD_PHASE'] != 'true'
    puts "injector-probe:child_launch=#{launch}"
    child_env = {
      'DD_TEST_BUNDLE_CHILD_PHASE' => 'true',
      'DD_TEST_EXPECTED_GRAPH' => JSON.generate(graph),
    }
    unbundled_env = {
      'DD_TEST_BUNDLE_CHILD_PHASE' => 'true',
      'DD_TEST_CLOSED_MEMFD' => fd,
    }
    script = File.expand_path($0)
    success = case launch
              when 'plain'
                system child_env, RbConfig.ruby, script
              when 'nested-bundle-exec'
                system child_env, 'bundle', 'exec', RbConfig.ruby, script
              when 'original-env'
                Bundler.with_original_env do
                  system child_env, RbConfig.ruby, '-e', 'require "bundler/setup"; Bundler.require; load ARGV.shift', script
                end
              when 'reset-child'
                Bundler.reset!
                system child_env, RbConfig.ruby, '-e', 'require "bundler/setup"; Bundler.require; load ARGV.shift', script
              when 'close-others'
                system child_env, RbConfig.ruby, script, :close_others => true
              when 'cache-hit'
                raise 'cache-hit control needs a sealed memfd' unless seals && seals & 15 == 15
                system child_env, RbConfig.ruby, script, fd.to_i => fd.to_i
              when 'cache-disabled'
                child_env['DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD'] = 'true'
                options = fd ? { fd.to_i => fd.to_i } : {}
                system child_env, RbConfig.ruby, script, options
              when 'invalid-descriptor'
                child_env['DD_INTERNAL_RUBY_INJECTOR_MEMFD'] = 'not-a-descriptor'
                system child_env, RbConfig.ruby, script, fd.to_i => fd.to_i
              when 'context-path'
                raise 'context-change control needs a sealed memfd' unless seals && seals & 15 == 15
                installed = JSON.parse(ENV.fetch('DD_TEST_CONTEXT_GRAPH'))
                expected = graph.map { |spec| installed.find { |app| app.first == spec.first } || spec }.sort
                changed = expected != graph
                versions_preserved = expected.map { |spec| spec.first(3) } == graph.map { |spec| spec.first(3) }
                puts "injector-probe:context_graph_changed=#{changed}"
                puts "injector-probe:context_versions_preserved=#{versions_preserved}"
                raise 'context-change control must change paths, not versions' unless changed && versions_preserved
                child_env['BUNDLE_PATH'] = '/bundle/child'
                child_env['DD_TEST_EXPECTED_GRAPH'] = JSON.generate(expected)
                system child_env, RbConfig.ruby, script, fd.to_i => fd.to_i
              when 'unbundled'
                Bundler.unbundled_system(unbundled_env, RbConfig.ruby, script)
              when 'unbundled-hash'
                system Bundler.unbundled_env.merge(unbundled_env), RbConfig.ruby, script
              when 'unbundled-block'
                Bundler.with_unbundled_env { system unbundled_env, RbConfig.ruby, script }
              when 'unbundled-inplace'
                Bundler.unbundle_env!
                system unbundled_env, RbConfig.ruby, script
              when 'unbundled-away'
                Bundler.with_unbundled_env { system unbundled_env, RbConfig.ruby, '-C/', script }
              end
    raise "child launch failed: #{launch}" unless success
  end

  if ENV['DD_TEST_BUNDLE_CHILD'] == 'context-path' && ENV['DD_TEST_BUNDLE_CHILD_PHASE'] == 'true'
    puts "injector-probe:context_bundle_path_matches=#{Gem.dir == File.join('/bundle/child', 'ruby', RbConfig::CONFIG['ruby_version'])}"
  end
end
