#!/usr/bin/env ruby

require 'tmpdir'
require 'fileutils'
require_relative '../support/modules'

def assert(message)
  raise message unless yield
end

def load_adapter
  directory = File.expand_path('../../src/mod', __dir__)
  memfd = Module.new
  path = File.join(directory, 'memfd.rb')
  memfd.module_eval(File.read(path), path)
  adapter = Module.new
  adapter.define_singleton_method(:import) do |name|
    raise "unexpected import: #{name}" unless name == 'memfd'
    memfd
  end
  path = File.join(directory, 'bundler.rb')
  adapter.module_eval(File.read(path), path)
  [adapter, memfd]
end

def with_bundle
  ENV.keys.each do |key|
    ENV.delete(key) if key.start_with?('BUNDLE_', 'BUNDLER_', 'DD_INTERNAL_RUBY_INJECTOR')
  end
  ENV.delete('RUBYGEMS_GEMDEPS')
  ENV.delete('RUBYOPT')
  Dir.mktmpdir('virtual-bundle-', '/tmp') do |directory|
    Dir.chdir(directory) do
      ENV['BUNDLE_GEMFILE'] = File.join(directory, 'Gemfile')
      ENV['BUNDLE_APP_CONFIG'] = File.join(directory, 'config')
      ENV['BUNDLE_USER_HOME'] = File.join(directory, 'home')
      ENV['BUNDLE_IGNORE_CONFIG'] = 'true'
      ENV['BUNDLE_FROZEN'] = 'true'
      require 'rubygems'
      require 'bundler'
      Bundler.reset!
      gemfile = ENV.fetch('BUNDLE_GEMFILE')
      lockfile = gemfile + '.lock'
      File.write(gemfile, "source 'https://rubygems.org'\n")
      definition = Bundler::Dsl.evaluate(gemfile, nil, {})
      definition.add_platform(Gem::Platform.local)
      lock = definition.to_lock
      File.write(lockfile, lock)
      other = File.join(directory, 'other')
      Dir.mkdir(other)
      File.write(File.join(other, 'Gemfile'), "# unrelated bundle\nsource 'https://rubygems.org'\n")
      File.write(File.join(other, 'Gemfile.lock'), lock)
      paths = [gemfile, lockfile, File.join(other, 'Gemfile'), File.join(other, 'Gemfile.lock')]
      # An old timestamp makes even a same-content FileUtils.touch observable.
      paths.each { |path| File.utime(Time.at(1_600_000_000), Time.at(1_600_000_000), path) }
      originals = paths.map { |path| [path, File.binread(path), File.mtime(path)] }
      adapter, memfd = load_adapter
      context = {
        :ruby => { :version => RUBY_VERSION, :platform => RUBY_PLATFORM },
        :bundler => adapter.status,
        :inject => { :ruby => {
          :package => { :gem_home => Gem.dir, :lockfile => lockfile },
          :resolution => {},
        } },
      }
      assert('fixture must use system gems') { context[:bundler][:use_system_gems] }
      payload = {
        :gemfile_path => gemfile,
        :lockfile_path => lockfile,
        :gemfile_content => File.binread(gemfile) + "# virtual Gemfile\n",
        :lockfile_content => lock + "\n# virtual lockfile\n",
        :original_gemfile_content => File.binread(gemfile),
        :original_lockfile_content => lock,
        :context => adapter.fingerprint(context, 'test evaluation'),
        :evaluation => 'test evaluation',
      }
      begin
        yield adapter, memfd, payload, context, other
      ensure
        adapter.deactivate!
        changed = originals.map do |path, content, mtime|
          path unless File.file?(path) && File.binread(path) == content && File.mtime(path) == mtime
        end.compact
        assert("fixture bytes or mtime changed: #{changed.join(', ')}") { changed.empty? }
      end
    end
  end
end

def activate(adapter, memfd, payload, context)
  fd = memfd.create(payload)
  assert("memfd creation failed: #{memfd.error}") { fd }
  adapter.activate(payload, context)
  assert('adapter did not activate') { adapter.active? }
  assert('descriptor metadata missing') { ENV['DD_INTERNAL_RUBY_INJECTOR_MEMFD'] == fd.to_s }
end

def assert_deactivated(adapter, memfd, payload)
  assert('adapter remained active') { !adapter.active? }
  assert('memfd remained owned') { memfd.fd.nil? }
  metadata = %w[BUNDLE MEMFD PATCH ORIGINAL_ENABLED ORIGINAL_GEM_HOME APPLIED_GEM_HOME ORIGINAL_GEM_PATH APPLIED_GEM_PATH]
  assert('injector fd/environment metadata survived') do
    metadata.none? { |key| ENV.key?('DD_INTERNAL_RUBY_INJECTOR_' + key) }
  end
  assert('virtual Gemfile survived deactivation') do
    Bundler.read_file(payload[:gemfile_path]) == payload[:original_gemfile_content]
  end
  assert('virtual lockfile survived deactivation') do
    Bundler.read_file(payload[:lockfile_path]) == payload[:original_lockfile_content]
  end
end

def write_definition(definition, method, path)
  if method == :write_lock
    definition.send(:write_lock, path, true)
  else
    original = Bundler::Definition.instance_method(:lock)
    original = original.super_method until original.owner == Bundler::Definition
    # Older Bundlers require a path; newer ones accept a preserve flag only.
    if original.parameters.first.last == :file
      definition.lock(path, true)
    else
      definition.lock(true)
    end
  end
end

cases = {
  'cache fingerprints compare string values across context isolation' => proc do |adapter, _, _, context, _|
    version = String.new(RUBY_VERSION)
    context[:ruby].merge!(:version => version, :engine_version => version)
    expected = adapter.fingerprint(context)
    context[:ruby] = TestModules.import('context').isolate { context[:ruby] }
    assert('isolation must copy the shared strings') do
      !context[:ruby][:version].equal?(context[:ruby][:engine_version])
    end
    assert('string sharing changed the cache fingerprint') { adapter.fingerprint(context) == expected }
    context[:ruby][:engine_version] += '.changed'
    assert('changed string values reused the cache fingerprint') { adapter.fingerprint(context) != expected }
  end,
  'cache signatures compare filesystem bytes independently of path encoding' => proc do |adapter, _, payload, _, _|
    builder = Bundler::Dsl.new
    builder.eval_gemfile(payload[:gemfile_path])
    definition = builder.to_definition(payload[:lockfile_path], {})
    spec = definition.specs.find { |item| item.name == 'bundler' }
    path = spec.full_gem_path
    encoding = 'UTF-8'
    spec.define_singleton_method(:full_gem_path) { path.dup.force_encoding(encoding) }
    expected = adapter.signature(builder, definition)
    encoding = 'BINARY'
    assert('equivalent path encodings changed the cache signature') do
      adapter.signature(builder, definition) == expected
    end
    path += '/changed'
    assert('changed path bytes reused the cache signature') do
      adapter.signature(builder, definition) != expected
    end
  end,
  'resolution settings keep the selected root when called from a subdirectory' => proc do |adapter, _, payload, _, _|
    root = File.dirname(payload[:gemfile_path])
    directory = File.join(root, 'subdirectory')
    Dir.mkdir(directory)
    ENV['BUNDLE_PATH'] = 'vendor/gems'
    ENV['BUNDLE_PATH_RELATIVE_TO_CWD'] = 'true'
    ENV['BUNDLE_DEPLOYMENT'] = 'true'
    expected = File.join(root, 'vendor/gems', 'ruby', RbConfig::CONFIG['ruby_version'])
    Dir.chdir(directory) do
      Bundler.reset!
      adapter.with_resolution_settings do
        assert('resolution moved the selected bundle path to the working directory') { Bundler.bundle_path.to_s == expected }
        assert('resolution kept deployment frozen') { !Bundler.frozen_bundle? }
      end
    end
  end,
  'input read failure returns through child cleanup without resuming the child application' => proc do |adapter, memfd, _, context, _|
    log = Object.new
    %w[info debug error].each { |name| log.define_singleton_method(name) { |*_| } }
    imports = { 'bundler' => adapter, 'memfd' => memfd, 'log' => log, 'ruby' => Object.new, 'runtime' => Object.new }
    %w[process context report injector].each do |name|
      mod = Module.new
      mod.define_singleton_method(:import) { |key| imports.fetch(key) }
      path = File.expand_path("../../src/mod/#{name}.rb", __dir__)
      mod.module_eval(File.read(path), path)
      imports[name] = mod
    end
    error = IOError.new('cannot read application input')
    cause = RuntimeError.new('input unavailable')
    error.define_singleton_method(:cause) { cause }
    memfd.define_singleton_method(:file_content) { |_| raise error }
    pid = Process.pid
    result = imports.fetch('injector').call(context)
    assert('read failure resumed application code in the resolver child') { Process.pid == pid }
    assert('read failure lost its structured reason or type') { result == [nil, 'fs.read', 'IOError'] }
    reaped = begin
      Process.waitpid(-1, Process::WNOHANG)
      false
    rescue Errno::ECHILD
      true
    end
    assert('resolver child survived the read failure') { reaped }
  end,
  'gemdeps discovery never changes Bundler selection or an explicit Gemfile' => proc do |adapter, _, payload, context, _|
    path = File.join(File.dirname(payload[:gemfile_path]), 'gem.deps.rb')
    File.write(path, payload[:original_gemfile_content])
    ENV.delete('BUNDLE_GEMFILE')
    ['-', 'gem.deps.rb', payload[:gemfile_path]].each do |value|
      ENV['RUBYGEMS_GEMDEPS'] = value
      Bundler.reset!
      status = adapter.status
      assert('gemdeps rewrote BUNDLE_GEMFILE during status') { !ENV.key?('BUNDLE_GEMFILE') }
      assert('gemdeps overrode Bundler discovery') { status[:gemfile].to_s == payload[:gemfile_path] }
      expected = value == payload[:gemfile_path] ? value : path
      assert('RubyGems candidate was not recorded') { status[:gemdeps] == expected }
    end
    ENV['BUNDLE_GEMFILE'] = path
    Bundler.reset!
    status = adapter.status
    assert('explicit Gemfile was not authoritative') { status[:gemfile].to_s == path && status[:gemdeps].nil? }
    ENV['BUNDLE_GEMFILE'] = payload[:gemfile_path]
  end,
  'new dependency-file selections are checked without the RubyGems export' => proc do |adapter, _, payload, _, _|
    path = File.join(File.dirname(payload[:gemfile_path]), 'gem.deps.rb')
    File.write(path, payload[:original_gemfile_content])
    ENV['RUBYGEMS_GEMDEPS'] = '-'
    observed = nil
    inherited = nil
    # Let RubyGems make its own assignment; the deferred check runs at setup.
    Bundler.singleton_class.send(:define_method, :setup) do
      observed = [ENV['BUNDLE_GEMFILE'], adapter.gemdeps_selection?(inherited)]
    end
    [[nil, nil, path, true], [path, path, path, false],
     [payload[:gemfile_path], nil, payload[:gemfile_path], false],
     [path, nil, path, true]].each do |selected, boot, gemfile, exported|
      ENV.delete('BUNDLE_GEMFILE')
      ENV['BUNDLE_GEMFILE'] = selected if selected
      inherited = boot
      observed = nil
      Gem.use_gemdeps
      assert("dependency-file selection #{selected.inspect} from #{boot.inspect} was misattributed") { observed == [gemfile, exported] }
    end
    ENV['BUNDLE_GEMFILE'] = path
    ENV.delete('RUBYGEMS_GEMDEPS')
    assert('selection without dependency-file mode was attributed to RubyGems') { !adapter.gemdeps_selection?(nil) }
    ENV['RUBYGEMS_GEMDEPS'] = '-'
    adapter.restore_gemdeps_selection!(path)
    assert('inherited selection was removed') { ENV['BUNDLE_GEMFILE'] == path }
    adapter.restore_gemdeps_selection!(nil)
    Bundler.reset!
    status = adapter.status
    assert('restored view kept the RubyGems export') { !ENV.key?('BUNDLE_GEMFILE') }
    assert('restored view hid the dependency-file conflict') do
      status[:gemdeps] == path && status[:gemfile].to_s == payload[:gemfile_path]
    end
    ENV['BUNDLE_GEMFILE'] = payload[:gemfile_path]
  end,
  'single dependency-file discovery remains mutation-free' => proc do |adapter, _, payload, _, _|
    ENV.delete('BUNDLE_GEMFILE')
    ENV['RUBYGEMS_GEMDEPS'] = '-'
    %w[Gemfile gem.deps.rb].each do |name|
      Dir.mktmpdir('gemdeps-', '/tmp') do |directory|
        path = File.join(directory, name)
        File.write(path, payload[:original_gemfile_content])
        Dir.chdir(directory) do
          Bundler.reset!
          status = adapter.status
          assert('single-file status changed BUNDLE_GEMFILE') { !ENV.key?('BUNDLE_GEMFILE') }
          expected = name == 'Gemfile' ? path : nil
          assert('single-file status changed Bundler discovery') { status[:gemfile]&.to_s == expected }
          assert('single-file status changed RubyGems discovery') { status[:gemdeps] == path }
        end
      end
    end
    ENV['BUNDLE_GEMFILE'] = payload[:gemfile_path]
    Bundler.reset!
  end,
  'deactivation restores the injection sentinel without overwriting caller changes' => proc do |adapter, memfd, payload, context, _|
    [nil, 'true'].each do |value|
      ENV['DD_INTERNAL_RUBY_INJECTOR'] = value
      activate(adapter, memfd, payload, context)
      assert('active session has no suppression sentinel') { ENV['DD_INTERNAL_RUBY_INJECTOR'] == 'false' }
      adapter.deactivate!
      assert('internal sentinel survived deactivation') { ENV['DD_INTERNAL_RUBY_INJECTOR'] == value }
    end
    activate(adapter, memfd, payload, context)
    ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'caller choice'
    adapter.deactivate!
    assert('deactivation overwrote caller sentinel') { ENV['DD_INTERNAL_RUBY_INJECTOR'] == 'caller choice' }
  end,
  'exec bootstrap restores the original injection flag before Bundler snapshots it' => proc do |adapter, memfd, payload, context, _|
    [nil, 'true'].each do |value|
      ENV['DD_INTERNAL_RUBY_INJECTOR'] = value
      activate(adapter, memfd, payload, context)
      adapter.restore_environment!
      assert('exec bootstrap kept the internal sentinel') { ENV['DD_INTERNAL_RUBY_INJECTOR'] == value }
      assert('exec bootstrap kept original-flag metadata') { !ENV.key?('DD_INTERNAL_RUBY_INJECTOR_ORIGINAL_ENABLED') }
      adapter.deactivate!
    end
  end,
  'reset after setup preserves the selected bundle for children outside the application' => proc do |adapter, memfd, payload, context, _|
    ENV.delete('BUNDLE_GEMFILE')
    Bundler.reset!
    context[:bundler] = adapter.status
    activate(adapter, memfd, payload, context)
    Bundler.setup
    Bundler.reset!
    assert_deactivated(adapter, memfd, payload)
    assert('reset erased Bundler-owned Gemfile selection') { ENV['BUNDLE_GEMFILE'] == payload[:gemfile_path] }
    assert('reset retained the internal sentinel') { !ENV.key?('DD_INTERNAL_RUBY_INJECTOR') }
    probe = 'require "bundler/setup"; abort "wrong child bundle" unless Bundler.default_gemfile.to_s == ARGV[0]'
    pid = Process.spawn({ 'RUBYOPT' => nil, 'BUNDLER_SETUP' => nil }, RbConfig.ruby, '-e', probe,
                        payload[:gemfile_path], :chdir => '/')
    assert('child lost bundle selection outside the app') { Process.waitpid2(pid).last.success? }
  end,
  'child bootstrap preserves trailing RUBYOPT entries and one Bundler source root' => proc do |adapter, memfd, payload, context, _|
    activate(adapter, memfd, payload, context)
    %w[injector.rb host_inject.rb auto_inject.rb auto_inject].each do |name|
      ['-r', '-r '].each do |option|
        entry = option + '/opt/datadog-packages/datadog-apm-library-ruby/2.48.0/' + name
        ENV['RUBYOPT'] = "-rhead #{entry} -rtail"
        ENV['BUNDLER_SETUP'] = '/opt/bundler/setup'
        adapter.prepare_child_environment!
        assert('child bootstrap dropped or reordered unrelated requires') do
          ENV['RUBYOPT'].split == (entry + ' -rhead -rtail').split
        end
        assert('child bootstrap retained eager setup') { !ENV.key?('BUNDLER_SETUP') }
      end
    end
    ENV['RUBYOPT'] = '-r/opt/injector/auto_injector.rb -rtail'
    ENV['BUNDLER_SETUP'] = '/opt/bundler/setup'
    adapter.prepare_child_environment!
    assert('lookalike entrypoint changed the child bootstrap') do
      ENV['RUBYOPT'] == '-r/opt/injector/auto_injector.rb -rtail' && ENV['BUNDLER_SETUP'] == '/opt/bundler/setup'
    end
    root = File.dirname($LOADED_FEATURES.find { |path| path.end_with?('/bundler.rb') })
    %w[bundler/cli.rb bundler/cli/exec.rb].each do |feature|
      assert("CLI feature loaded outside activated Bundler: #{feature}") do
        $LOADED_FEATURES.grep(%r{/#{Regexp.escape(feature)}\z}) == [File.join(root, feature)]
      end
    end
  end,
  'cache signature failure inside the resolver leaves in-memory injection usable' => proc do |adapter, memfd, payload, _, _|
    injector_module = Module.new
    imports = { 'bundler' => adapter, 'memfd' => memfd, 'context' => Object.new, 'log' => Object.new, 'report' => Object.new }
    injector_module.define_singleton_method(:import) { |name| imports.fetch(name) }
    path = File.expand_path('../../src/mod/injector.rb', __dir__)
    injector_module.module_eval(File.read(path), path)
    adapter.define_singleton_method(:signature) { |*_| raise IOError, 'signature failed' }
    [nil, 'true'].each do |disabled|
      ENV['DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD'] = disabled
      injector = Bundler::Injector.new([])
      injector.singleton_class.prepend(injector_module.const_get(:Patch).const_get(:Injector))
      injector.instance_variable_set(:@original_gemfile_content, payload[:original_gemfile_content])
      package = Bundler::LockfileParser.new(payload[:original_lockfile_content])
      injector.inject(Pathname.new(payload[:gemfile_path]), Pathname.new(payload[:lockfile_path]), package, payload[:lockfile_path])
      assert('signature failure disabled injection instead of caching') { injector.instance_variable_get(:@captured_lockfile_content) }
      assert('failed signature remained cacheable') { !injector.instance_variable_get(:@cacheable) }
    end
  end,
  'both original input destinations are protected regardless of calling definition' => proc do |adapter, memfd, payload, context, other|
    activate(adapter, memfd, payload, context)
    own = Bundler.definition
    unrelated = Bundler::Definition.build(File.join(other, 'Gemfile'), File.join(other, 'Gemfile.lock'), nil)
    writer = own.respond_to?(:write_lock, true) ? :write_lock : :lock
    [own, unrelated].each do |definition|
      [payload[:gemfile_path], payload[:lockfile_path]].each { |path| definition.send(writer, path, true) }
    end
    adapter.deactivate!
    [payload[:gemfile_path], payload[:lockfile_path]].each { |path| own.send(writer, path, true) }
  end,
  'virtual Gemfile definitions retain protection with alternate or absent locks' => proc do |adapter, memfd, payload, context, other|
    activate(adapter, memfd, payload, context)
    definitions = [nil, File.join(other, 'Gemfile.lock')].map do |lockfile|
      Bundler::Definition.build(payload[:gemfile_path], lockfile, {})
    end
    Bundler.reset!
    Bundler.settings.temporary(:frozen => false) do
      definitions.each do |definition|
        writer = definition.respond_to?(:write_lock, true) ? :write_lock : :lock
        [payload[:gemfile_path], payload[:lockfile_path]].each { |path| definition.send(writer, path, true) }
      end
    end
  end,
  'conditional dependencies change the fingerprint even when files and Bundler settings do not' => proc do |adapter, memfd, payload, context, _|
    gemfile = payload[:gemfile_path]
    source = "source 'https://rubygems.org'\ngem 'bundler', '= #{Bundler::VERSION}', require: false if ENV['APP_FEATURE'] == 'yes'\n"
    evaluate = proc do
      builder = Bundler::Dsl.new
      builder.eval_gemfile(gemfile, source)
      definition = builder.to_definition(payload[:lockfile_path], {})
      adapter.signature(builder, definition)
    end
    Bundler.settings.temporary(:frozen => false) do
      ENV['APP_FEATURE'] = 'yes'
      first = adapter.fingerprint(context, evaluate.call)
      ENV['APP_FEATURE'] = 'no'
      second = adapter.fingerprint(context, evaluate.call)
      assert('conditional dependency was absent from cache identity') { first != second }
    end
    ENV.delete('APP_FEATURE')
  end,
  'reset inside an unbundled block cannot resurrect the discarded session' => proc do |adapter, memfd, payload, context, _|
    before = ENV.to_h
    activate(adapter, memfd, payload, context)
    Bundler.with_unbundled_env { Bundler.reset! }
    assert_deactivated(adapter, memfd, payload)
    %w[GEM_PATH GEM_HOME BUNDLE_GEMFILE].each do |key|
      assert("unbundled reset restored stale #{key}") { ENV[key] == before[key] }
    end
    assert('RubyGems paths diverged after the block') { Gem.dir == ENV['GEM_HOME'] || ENV['GEM_HOME'].nil? }
  end,
  'cache fingerprint failure does not prevent fresh activation' => proc do |adapter, memfd, payload, context, _|
    isolated = Object.new
    result = [payload[:gemfile_path], payload[:original_gemfile_content], payload[:original_lockfile_content],
               payload[:gemfile_content], payload[:lockfile_content], nil, nil, nil, nil, true, 'evaluation']
    isolated.define_singleton_method(:isolate) { |&_| result }
    isolated.define_singleton_method(:boot) { TestModules.import('context').boot }
    log = Object.new
    log.define_singleton_method(:info) { |&_| }
    log.define_singleton_method(:debug) { |&_| }
    injector = Module.new
    imports = { 'bundler' => adapter, 'memfd' => memfd, 'context' => isolated, 'log' => log, 'report' => Object.new }
    injector.define_singleton_method(:import) { |name| imports.fetch(name) }
    path = File.expand_path('../../src/mod/injector.rb', __dir__)
    injector.module_eval(File.read(path), path)
    ENV['BUNDLE_HTTP_PROXY'] = 'unused'
    Bundler.reset!
    # Fail while collecting cache-only metadata, before fingerprinting begins.
    settings = Bundler.settings
    settings.define_singleton_method(:all) { raise ArgumentError, 'invalid optional setting' }
    context[:bundler] = adapter.status
    assert('unavailable configuration remained cacheable') { context[:bundler][:configuration].nil? }
    [nil, 'true'].each do |disabled|
      ENV['DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD'] = disabled
      assert('cache failure stopped injection') { injector.call(context) == [true, nil] }
      assert('fresh result was not activated') { adapter.active? && memfd.fd.nil? }
      adapter.deactivate!
    end
  end,
  'activation failure restores injector-owned environment and closes transport' => proc do |adapter, memfd, payload, context, _|
    fd = memfd.create(payload)
    before = ENV.to_h
    broken = payload.merge(:gemfile_content => Object.new)
    object = broken[:gemfile_content]
    object.define_singleton_method(:dup) { raise 'injected payload copy failure' }
    error = begin
      adapter.activate(broken, context)
      nil
    rescue RuntimeError => exception
      exception
    end
    assert('failure was not injected') { error && error.message == 'injected payload copy failure' }
    assert('failed activation retained state') { !adapter.active? && memfd.fd.nil? }
    assert('failed activation changed environment') { ENV.to_h == before }
    assert('transport was not originally created') { fd }
  end,
  'same-bundle settings refresh retains overrides; bundle switch removes them' => proc do |adapter, memfd, payload, context, other|
    activate(adapter, memfd, payload, context)
    Bundler.reset_settings_and_root!
    assert('same-bundle settings refresh lost the session') { adapter.active? && Bundler.settings[:frozen] == false }
    ENV['BUNDLE_GEMFILE'] = File.join(other, 'Gemfile')
    Bundler.reset_settings_and_root!
    assert_deactivated(adapter, memfd, payload)
    assert('bundle switch retained settings overrides') { Bundler.settings[:frozen] == true }
  end,
  'unbundled hash and block discard metadata without changing parent fd flags' => proc do |adapter, memfd, payload, context, _|
    activate(adapter, memfd, payload, context)
    fd = memfd.fd
    io = IO.new(fd, 'rb', :autoclose => false)
    env = Bundler.unbundled_env
    assert('unbundled hash kept transport key') { !env.key?('DD_INTERNAL_RUBY_INJECTOR_MEMFD') }
    assert('asking for environment disabled the parent') { adapter.active? && io.close_on_exec? }
    probe = 'begin; io=IO.new(ARGV[0].to_i, "rb", autoclose:false); exit(io.fcntl(1034) == 15 ? 1 : 0); rescue SystemCallError; exit 0; end'
    pid = Process.spawn(env, RbConfig.ruby, '-e', probe, fd.to_s, :close_others => false)
    assert('hash-launched child inherited memfd') { Process.waitpid2(pid).last.success? }
    Bundler.with_unbundled_env do
      pid = Process.spawn(RbConfig.ruby, '-e', probe, fd.to_s, :close_others => false)
      assert('block-launched child inherited memfd') { Process.waitpid2(pid).last.success? }
    end
    assert('unbundled block did not restore parent session') { adapter.active? && io.close_on_exec? }
  end,
  'activation, fingerprint, virtual reads, and scoped frozen settings' => proc do |adapter, memfd, payload, context, _|
    assert('fingerprint is not stable') { adapter.fingerprint(context, 'test evaluation') == payload[:context] }
    assert('fixture is not frozen') { context[:bundler][:frozen] && Bundler.settings[:frozen] }
    activate(adapter, memfd, payload, context)
    assert('main settings stayed frozen') { Bundler.settings[:frozen] == false && !Bundler.frozen_bundle? }
    assert('auxiliary settings lost ENV frozen') { Bundler::Settings.new[:frozen] == true }
    assert('activation changed BUNDLE_FROZEN') { ENV['BUNDLE_FROZEN'] == 'true' }
    assert('Gemfile read is not virtual') { Bundler.read_file(payload[:gemfile_path]) == payload[:gemfile_content] }
    assert('lockfile read is not virtual') { Bundler.read_file(payload[:lockfile_path]) == payload[:lockfile_content] }
    assert('definition did not consume virtual lockfile') do
      Bundler.definition.instance_variable_get(:@lockfile_contents) == payload[:lockfile_content]
    end
  end,
  'activation refuses a bundle already set up' => proc do |adapter, _, payload, context, _|
    Bundler.setup
    before = ENV.to_h
    error = begin
      adapter.activate(payload, context)
      nil
    rescue RuntimeError => exception
      exception
    end
    assert('activation did not refuse an already set-up bundle') { error && error.message.match?(/already set up/i) }
    assert('refused activation changed ENV') { ENV.to_h == before }
    assert('refused activation became active') { !adapter.active? }
  end,
  'CLI::Check never writes or touches the original lockfile' => proc do |adapter, memfd, payload, context, _|
    activate(adapter, memfd, payload, context)
    require 'bundler/cli/check'
    Bundler::CLI::Check.new({}).run
    assert('CLI::Check deactivated the adapter') { adapter.active? }
  end,
  'unrelated definition delegates to the original writer' => proc do |adapter, memfd, payload, context, other|
    activate(adapter, memfd, payload, context)
    path = File.join(other, 'Gemfile.lock')
    definition = Bundler::Definition.build(File.join(other, 'Gemfile'), path, nil)
    writer = definition.respond_to?(:write_lock, true) ? :write_lock : :lock
    calls = []
    # Replace only the underlying writer, below the adapter's prepend, in this child.
    Bundler::Definition.send(:define_method, writer) do |*args|
      calls << [self, args]
      :delegated
    end
    [[path], [path, true]].each do |args|
      result = definition.send(writer, *args)
      assert('unrelated writer was swallowed or arguments changed') do
        result == :delegated && calls.last == [definition, args]
      end
    end
  end,
  'changing selected Gemfile disables virtual reads and frozen overrides' => proc do |adapter, memfd, payload, context, other|
    activate(adapter, memfd, payload, context)
    ENV['BUNDLE_GEMFILE'] = File.join(other, 'Gemfile')
    assert('adapter remained active for another Gemfile') { !adapter.active? }
    assert('frozen override leaked to another bundle') { Bundler.settings[:frozen] == true && Bundler.frozen_bundle? }
    assert('old Gemfile still reads virtual content') { Bundler.read_file(payload[:gemfile_path]) == payload[:original_gemfile_content] }
    assert('old lockfile still reads virtual content') { Bundler.read_file(payload[:lockfile_path]) == payload[:original_lockfile_content] }
    assert('selected Gemfile was replaced') { Bundler.read_file(ENV['BUNDLE_GEMFILE']) == File.binread(ENV['BUNDLE_GEMFILE']) }
    adapter.deactivate!
    assert('deactivation overwrote caller-selected Gemfile') { ENV['BUNDLE_GEMFILE'] == File.join(other, 'Gemfile') }
  end,
  'unbundle_env! preserves in-place Bundler semantics' => proc do |adapter, memfd, payload, context, _|
    unless Bundler.respond_to?(:unbundle_env!)
      puts 'SKIP: this Bundler has no unbundle_env! method'
      next
    end
    original = Bundler.method(:unbundle_env!)
    before = ENV.to_h
    ENV['VIRTUAL_BUNDLE_SENTINEL'] = 'current, not original'
    expected_return = original.call
    expected = ENV.to_h
    ENV.replace(before)
    activate(adapter, memfd, payload, context)
    ENV['VIRTUAL_BUNDLE_SENTINEL'] = 'current, not original'
    result = Bundler.unbundle_env!
    expected['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
    expected['DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED'] = 'true'
    assert('unbundle_env! changed its return semantics') { result.equal?(expected_return) && result.equal?(ENV) }
    assert('unbundle_env! did not preserve the current environment') { ENV.to_h == expected }
    assert_deactivated(adapter, memfd, payload)
  end,
}

[:lock, :write_lock].each do |method|
  [false, true].each do |unchanged|
    cases["Definition##{method} protects #{unchanged ? 'unchanged' : 'virtual'} lockfile bytes and mtime"] = proc do |adapter, memfd, payload, context, _|
      activate(adapter, memfd, payload, context)
      definition = Bundler.definition
      if method == :write_lock && !definition.respond_to?(:write_lock, true)
        puts 'SKIP: this Bundler has no separate write_lock method'
        next
      end
      if unchanged
        content = definition.instance_variable_get(:@lockfile_contents)
        definition.define_singleton_method(:to_lock) { content }
      end
      write_definition(definition, method, payload[:lockfile_path])
    end
  end
end

[:deactivate!, :reset!, :reset_paths!].each do |reset|
  cases["#{reset} clears overrides and protects stale definitions"] = proc do |adapter, memfd, payload, context, _|
    activate(adapter, memfd, payload, context)
    definition = Bundler.definition
    definition.define_singleton_method(:to_lock) { payload[:lockfile_content] }
    fd = memfd.fd
    reset == :deactivate! ? adapter.deactivate! : Bundler.public_send(reset)
    assert_deactivated(adapter, memfd, payload)
    assert('frozen settings were not restored') { Bundler.settings[:frozen] == true }
    closed = begin
      IO.new(fd, 'rb', :autoclose => false).stat
      false
    rescue Errno::EBADF
      true
    end
    assert('reset did not close the descriptor') { closed }
    # Frozen mode must not hide a stale-definition persistence bug.
    Bundler.settings.temporary(:frozen => false) do
      write_definition(definition, :lock, payload[:lockfile_path])
      write_definition(definition, :write_lock, payload[:lockfile_path]) if definition.respond_to?(:write_lock, true)
    end
  end
end

failures = cases.count do |name, test|
  pid = fork do
    $stdout.sync = $stderr.sync = true
    begin
      with_bundle(&test)
      puts "PASS: #{name} (Ruby #{RUBY_VERSION}, Bundler #{Bundler::VERSION})"
      exit! 0
    rescue Exception => error
      warn "FAIL: #{name}: #{error.class}: #{error.message}"
      warn error.backtrace.first(8).join("\n")
      exit! 1
    end
  end
  _, status = Process.waitpid2(pid)
  !status.success?
end

puts "#{cases.size - failures}/#{cases.size} virtual bundle regression cases passed"
exit(failures.zero? ? 0 : 1)
