# ruby-version-min: 2.6

if RUBY_VERSION.to_f < 2.6 || !Process.respond_to?(:fork)
  puts 'Bundle selection checks require Ruby 2.6+ with fork'
  exit
end

require 'rubygems'
require 'tmpdir'
require 'fileutils'
require File.expand_path('../support/modules', File.dirname(__FILE__))

module BundleSelectionTest
  Context = TestModules.import('context')
  Guard = TestModules.import('guard')
  Injector = TestModules.import('injector')

  def self.assert(message)
    raise message unless yield
  end

  def self.state(directory)
    {
      :env => ENV.to_hash,
      :gems => Gem.path.dup,
      :load_path => $LOAD_PATH.dup,
      :specs => Gem.loaded_specs.map do |name, spec|
        source = spec.instance_variable_get(:@source)
        [name, spec.object_id, spec.version.to_s, source && source.object_id, spec.activated?]
      end,
      :files => Dir[File.join(directory, '*')].select { |path| File.file?(path) }.map do |path|
        [path, File.binread(path), File.mtime(path)]
      end,
    }
  end

  def self.fixture(load_parent = true)
    force = ENV['DD_INTERNAL_RUBY_INJECTOR_FORCE']
    ENV.keys.each do |key|
      ENV.delete(key) if key =~ /\ABUNDLE(?:R)?_/ || key =~ /\ADD_INTERNAL_RUBY_INJECTOR/
    end
    ENV.delete('RUBYGEMS_GEMDEPS')
    ENV.delete('RUBYOPT')
    # Qualify selection on prerelease images too, independently of support policy.
    ENV['DD_INTERNAL_RUBY_INJECTOR_FORCE'] = 'ruby.version'
    Dir.mktmpdir('bundle-selection-') do |dir|
      package = File.join(dir, 'package')
      home = File.join(package, 'ruby', RbConfig::CONFIG['ruby_version'])
      gem = File.join(home, 'gems/selection_extra-1.0.0')
      FileUtils.mkdir_p([File.join(home, 'specifications'), File.join(gem, 'lib')])
      File.write(File.join(home, 'specifications/selection_extra-1.0.0.gemspec'),
        "Gem::Specification.new { |s| s.name='selection_extra'; s.version='1.0.0'; s.summary='Selection test'; s.authors=['Test'] }\n")
      File.write(File.join(gem, 'lib/selection_extra.rb'), "module SelectionExtra; end\n")
      File.write(File.join(home, 'Gemfile.lock'),
        "GEM\n  specs:\n    selection_extra (1.0.0)\n\nPLATFORMS\n  ruby\n\nDEPENDENCIES\n  selection_extra\n")
      ENV['DD_INTERNAL_RUBY_INJECTOR_BASEPATH'] = package
      ENV['BUNDLE_APP_CONFIG'] = File.join(dir, 'config')
      ENV['BUNDLE_USER_HOME'] = File.join(dir, 'home')
      ENV['BUNDLE_LOCKFILE_CHECKSUMS'] = 'false'
      app = File.join(dir, 'app')
      FileUtils.mkdir_p(File.join(app, 'gem/lib'))
      File.write(File.join(app, 'gem/selection_probe.gemspec'),
        "Gem::Specification.new { |s| s.name='selection_probe'; s.version='1.0.0'; s.summary='Selection test'; s.authors=['Test'] }\n")
      gemfile = File.join(app, 'Gemfile')
      File.write(gemfile, "gem 'selection_probe', :path => #{File.join(app, 'gem').inspect}\n")
      ENV['BUNDLE_GEMFILE'] = gemfile

      # Use the injector's activated Bundler root. Selection is tested here;
      # disagreements between site_ruby and installed roots have separate tests.
      Injector::BUNDLER.send(:require!) if load_parent
      pid = fork do
        Injector::BUNDLER.send(:require!)
        File.write(gemfile + '.lock', Bundler.definition.to_lock)
      end
      Process.wait(pid)
      assert('could not prepare fixture lockfile') { $?.success? }
      Dir.chdir(app) { yield app }
    end
  ensure
    ENV['DD_INTERNAL_RUBY_INJECTOR_FORCE'] = force
  end

  def self.refuse(directory, reason)
    before = state(directory)
    context = Context.eval
    # A direct selection request is still unsafe even if the context's normal
    # route would suppress preparation.
    context[:inject][:ruby][:selection_required] = true
    reasons = Array(Guard.call(context)).map { |guard| guard[:reason] }
    assert("missing refusal #{reason}: #{reasons.inspect}") { reasons.include?(reason) }
    error = begin
      Injector.call(context)
      nil
    rescue RuntimeError => exception
      exception
    end
    assert('refusal changed application state') { state(directory) == before }
    assert('direct mutation boundary did not refuse') { error && error.message.include?('cannot be replaced') }
    assert('refusal created generated files') { Dir['datadog.gemfile*'].empty? }

    # All applicable guard reasons remain visible; the state guard is not an
    # early return that shadows runtime, bundle, or filesystem observations.
    context[:inject][:ruby][:force].delete('ruby.version')
    context[:ruby][:version] = '2.5.0'
    context[:bundler][:locked] = false
    context[:fs][:writable] = false
    reasons = Array(Guard.call(context)).map { |guard| guard[:reason] }
    assert('state refusal shadowed another guard') do
      [reason, 'runtime.version', 'bundler.unlocked'].all? { |item| reasons.include?(item) }
    end
    assert('virtual selection retained the filesystem-writability guard') { !reasons.include?('fs.readonly') }
  end

  def self.select(directory, load_runtime, grouped = false)
    old = Bundler.definition
    originals = %w[Gemfile Gemfile.lock].map { |name| File.binread(name) }
    Bundler.settings
    Bundler.root
    Bundler.load if load_runtime
    before = Context.boot
    assert('load-only was classified as activation') do
      before[:bundler_state_known] && !before[:bundler_setup_marker] &&
        !before[:bundler_rubygems_replaced] && !before[:bundler_spec_sources]
    end
    context = Context.eval
    assert('boot snapshot lost the selected original Gemfile') do
      context[:boot][:inherited][:gemfile] == File.join(directory, 'Gemfile')
    end
    assert('load-only failed the guards') { Guard.call(context).nil? }
    assert('bundle preparation did not succeed') { Injector.call(context) == [true, nil] }
    assert('preparation changed the original inputs') do
      %w[Gemfile Gemfile.lock].map { |name| File.binread(name) } == originals
    end
    assert('original definition remained cached') { !Bundler.definition.equal?(old) }
    assert('virtual preparation changed the logical Gemfile') { Bundler.default_gemfile.to_s == File.join(directory, 'Gemfile') }
    assert('virtual preparation wrote generated files') { Dir['datadog.gemfile*'].empty? }
    assert('new dependency absent from the selected definition') do
      Bundler.definition.dependencies.any? { |dependency| dependency.name == 'selection_extra' }
    end
    grouped ? Bundler.setup(:default) : Bundler.setup
    require 'selection_extra'
    assert('new dependency was not activated') { defined?(SelectionExtra) && Gem.loaded_specs.key?('selection_extra') }
    selected = Bundler.definition
    Bundler.setup
    assert('repeated setup changed selection') { Bundler.definition.equal?(selected) }
  end

  def self.main_refusal(directory, cached, reason)
    memfd = TestModules.import('memfd')
    payload = {
      :gemfile_path => ENV.fetch('BUNDLE_GEMFILE'),
      :lockfile_path => ENV.fetch('BUNDLE_GEMFILE') + '.lock',
      :gemfile_content => File.binread('Gemfile'),
      :lockfile_content => File.binread('Gemfile.lock'),
      :original_gemfile_content => File.binread('Gemfile'),
      :original_lockfile_content => File.binread('Gemfile.lock'),
      :context => '',
      :evaluation => '',
    }
    fd = memfd.create(payload) if cached == true
    assert('could not prepare cached refusal fixture') { fd } if cached == true
    ENV['DD_INTERNAL_RUBY_INJECTOR'] = cached ? 'false' : 'true'
    if cached
      ENV['DD_INTERNAL_RUBY_INJECTOR_BUNDLE'] = 'true'
      ENV['DD_INTERNAL_RUBY_INJECTOR_MEMFD'] = fd ? fd.to_s : 'invalid'
      ENV['DD_INTERNAL_RUBY_INJECTOR_PATCH'] = 'unverified inherited state'
    end

    # A premature restoration would visibly redirect the parent's gem paths.
    ENV['GEM_HOME'] ||= Gem.dir
    ENV['GEM_PATH'] ||= Gem.path.join(File::PATH_SEPARATOR)
    ENV['DD_INTERNAL_RUBY_INJECTOR_ORIGINAL_ENABLED'] = 'vprior'
    ENV['DD_INTERNAL_RUBY_INJECTOR_ORIGINAL_GEM_HOME'] = 'v' + File.join(directory, 'must-not-restore')
    ENV['DD_INTERNAL_RUBY_INJECTOR_APPLIED_GEM_HOME'] = ENV['GEM_HOME']
    ENV['DD_INTERNAL_RUBY_INJECTOR_ORIGINAL_GEM_PATH'] = 'v' + File.join(directory, 'must-not-restore')
    ENV['DD_INTERNAL_RUBY_INJECTOR_APPLIED_GEM_PATH'] = ENV['GEM_PATH']
    read = memfd.method(:read)
    close = memfd.method(:close!)
    adapter = Injector::BUNDLER
    restore = adapter.method(:restore_environment!)
    reads = 0
    closes = 0
    restorations = 0
    memfd.define_singleton_method(:read) do |*args|
      reads += 1
      read.call(*args)
    end
    memfd.define_singleton_method(:close!) do
      closes += 1
      close.call
    end
    adapter.define_singleton_method(:restore_environment!) do
      restorations += 1
      restore.call
    end
    events = []
    TestModules.import('telemetry').define_singleton_method(:emit) { |points, *options| events << [points, options.first] }
    before = state(directory)
    boot = Context.boot
    main = TestModules.import('main')
    main.call(boot, :requested)
    assert('main refusal changed parent environment, paths, specifications, or inputs') { state(directory) == before }
    assert('main refusal inspected or adopted the optional cache') { reads == 0 }
    assert('main refusal restored the parent environment before eligibility') { restorations == 0 }
    assert('main refusal cleaned up the optional cache before eligibility') { closes == 0 }
    assert('main refusal closed the inherited cache') { IO.new(fd, 'rb', :autoclose => false).stat.file? } if fd
    assert('main did not retain the shared guard refusal') do
      events.size == 2 && events.last[0].first[:name] == 'library_entrypoint.abort' &&
        events.last[0].first[:tags].include?('reason:' + reason)
    end

    context = Context.eval
    context[:inject][:ruby][:selection_required] = false
    error = begin
      Injector.call(context, payload)
      nil
    rescue RuntimeError => exception
      exception
    end
    assert('cached payload bypassed the unconditional live defence') { error && error.message.include?('cannot be replaced') }
    assert('direct refusal restored or discarded parent state') do
      state(directory) == before && reads == 0 && closes == 0 && restorations == 0
    end
  ensure
    memfd.close! if fd
  end

  def self.run
    pid = fork do
      before = Context.boot
      assert('fixture loaded Bundler in the parent') { !before[:bundler_loaded] }
      context = Context.eval
      assert('boot facts came from the status subprocess') { context[:boot] == before }
      assert('status probing loaded parent Bundler') { !Context.boot[:bundler_loaded] }
      puts 'PASS bundle selection: parent facts precede isolated status'
    end
    Process.wait(pid)
    raise 'FAILED bundle selection: parent snapshot' unless $?.success?

    pid = fork do
      Dir.mktmpdir('bundle-autoload-') do |dir|
        path = File.join(dir, 'bundler.rb')
        File.write(path, "raise 'Bundler autoload triggered'\n")
        Object.send(:remove_const, :Bundler) if Object.const_defined?(:Bundler)
        Object.autoload(:Bundler, path)
        before = state(dir)
        boot = Context.boot
        assert('snapshot treated an autoload as loaded Bundler') { !boot[:bundler_loaded] }
        assert('snapshot triggered Bundler autoload') { Object.autoload?(:Bundler) == path }
        assert('snapshot changed state') { state(dir) == before }
      end
      puts 'PASS bundle selection: snapshot does not trigger autoload'
    end
    Process.wait(pid)
    raise 'FAILED bundle selection: autoload snapshot' unless $?.success?

    [:autoload, :version_only].each do |mode|
      pid = fork do
        fixture(false) do |dir|
          Object.send(:remove_const, :Bundler) if Object.const_defined?(:Bundler)
          if mode == :autoload
            Object.autoload(:Bundler, 'bundler')
          else
            require 'bundler/version'
          end
          context = Context.eval
          assert('preparation failed without full parent Bundler') { Injector.call(context) == [true, nil] }
          assert('virtual handoff did not install its parent Bundler adapter') { Bundler.respond_to?(:reset_paths!) }
          assert('virtual handoff activated the new dependency before setup') { !Gem.loaded_specs.key?('selection_extra') }
          require 'bundler/setup'
          require 'selection_extra'
          assert('later setup did not use the selected bundle') { Gem.loaded_specs.key?('selection_extra') }
        end
        puts "PASS bundle selection: handoff preserves #{mode}"
      end
      Process.wait(pid)
      raise "FAILED bundle selection: handoff #{mode}" unless $?.success?
    end

    cases = {
      'cached definition' => proc { |dir| select(dir, false) },
      'load-only' => proc { |dir| select(dir, true) },
      'selection before grouped setup' => proc { |dir| select(dir, false, true) },
      'CLI loaded before setup' => proc do |dir|
        Injector::BUNDLER.send(:require!, 'bundler/cli')
        select(dir, false)
      end,
      'RubyGems refresh can repopulate the old selection' => proc do |dir|
        inside = false
        observed = []
        Gem.post_reset do
          unless inside
            inside = true
            begin
              definition = Bundler.definition
              extra = definition.dependencies.any? { |dependency| dependency.name == 'selection_extra' }
              observed << [ENV['BUNDLE_GEMFILE'], Injector::BUNDLER.session?, extra]
            ensure
              inside = false
            end
          end
        end
        select(dir, false)
        assert('refresh did not exercise an old-selection lookup') do
          observed.include?([File.join(dir, 'Gemfile'), false, false])
        end
      end,
      'inherited virtual bundles preserve their original inputs' => proc do |dir|
        files = lambda { %w[Gemfile Gemfile.lock].map { |name| [File.binread(name), File.stat(name).ino] } }
        originals = files.call
        assert('bundle preparation did not succeed') { Injector.call(Context.eval) == [true, nil] }
        assert('virtual preparation changed the original inputs') { files.call == originals }
        pid = fork do
          # A child establishes its own virtual session from the same inputs.
          assert('inherited selection did not succeed') { Injector.call(Context.eval) == [true, nil] }
          assert('inherited selection changed the original inputs') { files.call == originals }
          assert('inherited selection wrote generated files') { Dir['datadog.gemfile*'].empty? }
        end
        Process.wait(pid)
        assert('inherited selection failed') { $?.success? }

        ENV['BUNDLE_GEMFILE'] = File.join(dir, 'Gemfile')
        assert('application selection did not succeed') { Injector.call(Context.eval) == [true, nil] }
        assert('application selection changed the original inputs') { files.call == originals }
        assert('application selection wrote generated files') { Dir['datadog.gemfile*'].empty? }
      end,
      'default setup' => proc { |dir| Bundler.setup; refuse(dir, 'bundler.active') },
      'grouped setup' => proc { |dir| Bundler.setup(:default); refuse(dir, 'bundler.active') },
      'fresh main refusal precedes inherited environment restoration' => proc do |dir|
        Bundler.setup
        main_refusal(dir, false, 'bundler.active')
      end,
      'cached main refusal precedes adoption and environment restoration' => proc do |dir|
        Bundler.setup(:default)
        main_refusal(dir, true, 'bundler.active')
      end,
      'invalid cache metadata is untouched on unsafe refusal' => proc do |dir|
        Bundler.setup
        main_refusal(dir, :invalid, 'bundler.active')
      end,
      'unknown state refuses cached selection before cleanup' => proc do |dir|
        Bundler.instance_variable_set(:@rubygems, Object.new)
        main_refusal(dir, true, 'bundler.state')
      end,
      'main refusal preserves an already active virtual backend' => proc do |dir|
        select(dir, false)
        main_refusal(dir, true, 'bundler.active')
        assert('main refusal deactivated the existing virtual backend') { Injector::BUNDLER.active? }
      end,
      'forkless fresh refusal never restores the parent inline' => proc do |dir|
        Bundler.setup
        supported = Process.method(:respond_to?)
        Process.define_singleton_method(:respond_to?) { |name, *args| name == :fork ? false : supported.call(name, *args) }
        main_refusal(dir, false, 'bundler.active')
      end,
      'forkless cached refusal never restores the parent inline' => proc do |dir|
        Bundler.setup(:default)
        supported = Process.method(:respond_to?)
        Process.define_singleton_method(:respond_to?) { |name, *args| name == :fork ? false : supported.call(name, *args) }
        main_refusal(dir, true, 'bundler.active')
      end,
      'default setup then reset_paths!' => proc { |dir| Bundler.setup; Bundler.reset_paths!; refuse(dir, 'bundler.active') },
      'grouped setup then reset_paths!' => proc { |dir| Bundler.setup(:default); Bundler.reset_paths!; refuse(dir, 'bundler.active') },
      'default setup then reset!' => proc { |dir| Bundler.setup; Bundler.reset!; refuse(dir, 'bundler.state') },
      'grouped setup then reset!' => proc { |dir| Bundler.setup(:default); Bundler.reset!; refuse(dir, 'bundler.state') },
      'grouped setup with no application group then reset!' => proc do |dir|
        Bundler.setup(:unused)
        Bundler.reset!
        refuse(dir, 'bundler.state')
      end,
      'empty bundle setup then reset!' => proc do |dir|
        path = File.join(dir, 'empty')
        File.write(path, '')
        ENV['BUNDLE_GEMFILE'] = path
        Bundler.setup
        Bundler.reset!
        refuse(dir, 'bundler.state')
      end,
      'setup and full reset followed by load-only remains ambiguous' => proc do |dir|
        Bundler.setup(:default)
        Bundler.reset!
        Bundler.load
        refuse(dir, 'bundler.state')
      end,
      'resolved specifications without setup are ambiguous' => proc do |dir|
        Bundler.definition.specs
        refuse(dir, 'bundler.state')
      end,
      'resolved specifications then reset are indistinguishable from activation history' => proc do |dir|
        Bundler.definition.specs
        Bundler.reset!
        refuse(dir, 'bundler.state')
      end,
      'setup failure before entrypoint replacement remains replaceable' => proc do |dir|
        Bundler.definition.define_singleton_method(:specs_for) { |*_| raise 'early setup' }
        error = begin
          Bundler.setup
          nil
        rescue RuntimeError => exception
          exception
        end
        assert('early failure was not exercised') { error && error.message == 'early setup' }
        select(dir, false)
      end,
      'failed setup after RubyGems replacement' => proc do |dir|
        Bundler.rubygems.define_singleton_method(:replace_bin_path) { |*_| raise 'partial setup' }
        begin
          Bundler.setup
        rescue RuntimeError
        end
        assert('grouped/failed setup unexpectedly set the marker') { !Bundler.instance_variable_get(:@setup) }
        refuse(dir, 'bundler.active')
      end,
      'failed setup followed by full reset' => proc do |dir|
        Bundler.load.define_singleton_method(:lock) { |*_| raise 'late setup' }
        begin
          Bundler.setup
        rescue RuntimeError
          Bundler.reset!
        end
        refuse(dir, 'bundler.state')
      end,
      'partial setup then full reset remains ambiguous' => proc do |dir|
        Bundler.rubygems.define_singleton_method(:replace_bin_path) { |*_| raise 'partial setup' }
        begin
          Bundler.setup(:default)
        rescue RuntimeError
          Bundler.reset!
        end
        refuse(dir, 'bundler.state')
      end,
      'inherited markers do not authorise replacement after setup' => proc do |dir|
        Bundler.setup
        ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
        ENV['DD_INTERNAL_RUBY_INJECTOR_PATCH'] = 'not proof of a reusable bundle'
        refuse(dir, 'bundler.active')
      end,
      'suppression context cannot authorise a deferred selection' => proc do |dir|
        Bundler.setup(:default)
        ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
        ENV.delete('DD_INTERNAL_RUBY_INJECTOR_PATCH')
        context = Context.eval
        assert('suppression was classified as a new selection') { !context[:inject][:ruby][:selection_required] }
        assert('no-op introduced new state guard policy') { Guard.call(context).nil? }
        events = []
        telemetry = TestModules.import('telemetry')
        telemetry.define_singleton_method(:emit) { |points, *options| events << [points, options.first] }
        Context.define_singleton_method(:eval) { |*args| context }
        # The common no-op contract remains intact, but an observed request
        # attempts selection rather than treating suppression as adoption.
        ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'true'
        before = state(dir)
        main = TestModules.import('main')
        main.call(context[:boot], :requested)
        assert('refused deferred selection mutated the application') { state(dir) == before }
        assert('false marker authorised an active deferred selection') do
          events.size == 2 &&
            events.first[0].first[:name] == 'library_entrypoint.start' &&
            events.last[0].first[:name] == 'library_entrypoint.abort' &&
            events.last[0].first[:tags].include?('reason:bundler.active')
        end
        error = begin
          Injector.call(context)
          nil
        rescue RuntimeError => exception
          exception
        end
        assert('no-op context bypassed live selection refusal') { error && error.message.include?('cannot be replaced') }
        assert('refused direct call mutated no-op state') { state(dir) == before }
        context[:inject][:ruby][:force].delete('ruby.version')
        context[:ruby][:version] = '2.5.0'
        assert('no-op bypassed an existing runtime guard') do
          Array(Guard.call(context)).any? { |guard| guard[:reason] == 'runtime.version' }
        end
      end,
      'unexpected private state fails closed without mutation' => proc do |dir|
        Bundler.instance_variable_set(:@rubygems, Object.new)
        before = state(dir)
        assert('unexpected integration state was treated as known') { !Context.boot[:bundler_state_known] }
        assert('inspection changed state') { state(dir) == before }
        refuse(dir, 'bundler.state')
      end,
      'unknown state is not adopted after suppression' => proc do |dir|
        ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
        ENV['DD_INTERNAL_RUBY_INJECTOR_PATCH'] = 'raw patch value'
        Bundler.instance_variable_set(:@rubygems, Object.new)
        events = []
        telemetry = TestModules.import('telemetry')
        telemetry.define_singleton_method(:emit) { |points, *options| events << [points, options.first] }
        adapter = TestModules.import('bundler')
        patched = false
        adapter.define_singleton_method(:activate) { |*_| patched = true }
        context = Context.eval
        assert('common no-op guard contract changed') { Guard.call(context).nil? }
        before = state(dir)
        main = TestModules.import('main')
        main.call(context[:boot], :requested)
        assert('unknown state authorised re-entry patches') { !patched }
        assert('refusal mutated application state') { state(dir) == before }
        assert('unknown state authorised a deferred selection') do
          events.size == 2 && events.last[0].first[:name] == 'library_entrypoint.abort' &&
            events.last[0].first[:tags].include?('reason:bundler.state')
        end
      end,
      'boot snapshot remains raw across status probing' => proc do |dir|
        ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
        ENV['DD_INTERNAL_RUBY_INJECTOR_PATCH'] = 'not proof of a reusable bundle'
        before = Context.boot
        context = Context.eval
        assert('status probing changed boot facts') { context[:boot] == before }
        ENV['BUNDLE_GEMFILE'] = 'a different selection'
        assert('boot facts followed later environment changes') { context[:boot][:inherited][:gemfile] == File.join(dir, 'Gemfile') }
      end,
      'caller carries boot facts across restoration without recapturing them' => proc do |dir|
        Bundler.setup(:default)
        ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
        ENV['DD_INTERNAL_RUBY_INJECTOR_PATCH'] = 'raw patch value'
        boot = Context.boot
        Bundler.reset!
        ENV.delete('DD_INTERNAL_RUBY_INJECTOR')
        ENV.delete('DD_INTERNAL_RUBY_INJECTOR_PATCH')
        context = Context.eval(boot)
        assert('explicit boot facts were recaptured') { context[:boot].equal?(boot) }
        assert('raw inherited metadata was lost') do
          context[:boot][:inherited] == {
            :injector => 'false', :patch => 'raw patch value', :gemfile => File.join(dir, 'Gemfile')
          }
        end
        # A backend that restores/applies a cached payload is still selecting,
        # irrespective of the original process-suppression string.
        context[:inject][:ruby][:selection_required] = true
        assert('original restriction evidence was lost') do
          Array(Guard.call(context)).any? { |guard| guard[:reason] == 'bundler.active' }
        end
      end,
    }
    cases.each do |name, test|
      pid = fork do
        fixture { |dir| test.call(dir) }
        puts "PASS bundle selection: #{name}"
      end
      Process.wait(pid)
      raise "FAILED bundle selection: #{name}" unless $?.success?
    end
  end
end

BundleSelectionTest.run
