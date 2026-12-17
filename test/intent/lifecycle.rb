require 'rubygems'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'timeout'

module IntentTest
  ROOT = File.expand_path('../..', File.dirname(__FILE__))
  SOURCE = File.join(ROOT, 'src/injector.rb')

  def self.assert(message)
    raise message unless yield
  end

  def self.capture(env, code, directory)
    Open3.popen3(env, RbConfig.ruby, '-e', code, :chdir => directory, :pgroup => true) do |input, output, errors, child|
      input.close
      readers = [output, errors].map { |stream| Thread.new { stream.read } }
      begin
        status = Timeout.timeout(30) { child.value }
        [readers[0].value, readers[1].value, status]
      rescue Timeout::Error
        Process.kill('KILL', -child.pid)
        child.value
        raise
      ensure
        readers.each { |thread| thread.join }
      end
    end
  end

  def self.run
    Dir.mktmpdir('intent-') do |dir|
      app = File.join(dir, 'app')
      home = File.join(dir, 'package')
      FileUtils.mkdir_p([app, File.join(home, 'specifications'), File.join(home, 'gems/intent_extra-1.0.0/lib')])
      File.write(File.join(home, 'specifications/intent_extra-1.0.0.gemspec'),
        "Gem::Specification.new { |s| s.name='intent_extra'; s.version='1.0.0'; s.summary='Lifecycle test'; s.authors=['Test'] }\n")
      File.write(File.join(home, 'gems/intent_extra-1.0.0/lib/intent_extra.rb'), '$intent_extra = true')
      File.write(File.join(home, 'Gemfile.lock'),
        "GEM\n  specs:\n    intent_extra (1.0.0)\n\nPLATFORMS\n  ruby\n\nDEPENDENCIES\n  intent_extra\n")
      File.write(File.join(app, 'Gemfile'), '')
      lockfile = File.join(app, 'Gemfile.lock')
      lock = "GEM\n  specs:\n\nPLATFORMS\n  ruby\n\nDEPENDENCIES\n"
      File.write(lockfile, lock)
      forwarder = File.join(dir, 'forwarder')
      File.write(forwarder, <<~RUBY)
        #!#{RbConfig.ruby}
        require 'json'
        data = JSON.parse(STDIN.read)
        data['origin_pid'] = Process.ppid
        File.open(ENV.fetch('INTENT_TELEMETRY'), 'a') { |file| file.puts JSON.generate(data) }
      RUBY
      FileUtils.chmod(0755, forwarder)
      env = {}
      ENV.each_key do |key|
        env[key] = nil if key =~ /\ABUNDLE(?:R)?_/ || key =~ /\ADD_INTERNAL_RUBY_INJECTOR/
      end
      env.merge!(
        'RUBYOPT' => nil, 'RUBYGEMS_GEMDEPS' => nil,
        'BUNDLE_APP_CONFIG' => File.join(dir, 'config'),
        'DD_INTERNAL_RUBY_INJECTOR_GEM_HOME' => home,
        'DD_INTERNAL_RUBY_INJECTOR_LOCKFILE' => File.join(home, 'Gemfile.lock'),
        'DD_TELEMETRY_FORWARDER_PATH' => forwarder,
        'INTENT_TELEMETRY' => File.join(dir, 'telemetry'),
        'INTENT_SOURCE' => SOURCE,
        'INTENT_HOME' => home
      )
      # Qualify the lifecycle on prerelease images too, as the matrix does,
      # independently of support policy.
      env['DD_INTERNAL_RUBY_INJECTOR_FORCE'] = 'ruby.version' if RUBY_PATCHLEVEL == -1
      probe = <<~'RUBY'
        require 'json'
        puts JSON.generate(:active => Gem.loaded_specs.key?('intent_extra'),
          :required => !!$intent_extra, :gemfile => ENV['BUNDLE_GEMFILE'],
          :bundler => Gem.loaded_specs.key?('bundler'))
      RUBY
      activate = "Bundler.setup; require 'intent_extra'; #{probe}"
      failures = []
      count = 0
      check = lambda do |name, code, expected, extra = {}, options = {}|
        root = options[:app] || app
        FileUtils.rm_f(env['INTENT_TELEMETRY'])
        Dir[File.join(root, 'datadog.gemfile*')].each { |path| FileUtils.rm_f(path) }
        File.write(lockfile, lock) unless options[:unlocked]
        FileUtils.rm_f(lockfile) if options[:unlocked]
        vars = env.merge(extra)
        vars['RUBYOPT'] = "-r#{SOURCE}" unless options[:manual]
        cwd = options[:unbundled] ? dir : root
        out, err, status = capture(vars, code, cwd)
        events = File.exist?(env['INTENT_TELEMETRY']) ?
          File.readlines(env['INTENT_TELEMETRY']).map { |line| JSON.parse(line) } : []
        begin
          assert("application failed (#{status.exitstatus}): #{err}") { status.success? }
          data = JSON.parse(out.lines.last)
          groups = events.group_by { |event| event['origin_pid'] }
          assert("wrong process count: #{groups.keys.inspect}") { groups.size == (options[:processes] || 1) }
          groups.each_value do |messages|
            points = messages.flat_map { |event| event['points'] }
            assert("wrong event accounting: #{points.inspect}") do
              points.size == 2 && points.first['name'] == 'library_entrypoint.start' &&
                %w[library_entrypoint.abort library_entrypoint.error library_entrypoint.complete].include?(points.last['name'])
            end
          end
          if options[:each_success]
            assert("a process did not report its own preparation: #{events.inspect}") do
              groups.each_value.all? do |messages|
                messages.last['points'].last['name'] == 'library_entrypoint.complete' &&
                  messages.last['metadata']['result'] == 'success'
              end
            end
          end
          reasons = events.flat_map { |event| event['points'].flat_map { |point| point['tags'].to_a } }
          if expected == :active
            assert("selected dependency not active: #{data.inspect}\n#{events.inspect}") { data['active'] && data['required'] }
            assert('missing successful preparation') { events.any? { |event| event['metadata']['result_class'] == 'success' } }
          else
            assert("missing #{expected}: #{reasons.inspect}") { reasons.include?("reason:#{expected}") }
            assert('unexpected dependency activation') { !data['active'] }
            assert('refusal prepared a bundle') { Dir[File.join(root, 'datadog.gemfile*')].empty? }
          end
          puts "PASS intent: #{name}"
          count += 1
        rescue StandardError => error
          failures << name
          warn "FAIL intent: #{name}: #{error.message}\n#{out}\n#{err}"
        end
      end

      if RUBY_ENGINE != 'ruby' || RUBY_VERSION.to_f < 2.6
        reason = RUBY_ENGINE == 'ruby' ? 'runtime.version' : 'runtime.engine'
        check.call('unsupported runtime does not break plain Ruby', probe, reason)
        exit 1 unless failures.empty?
        return
      end

      check.call('plain Ruby leaves Bundler unloaded', probe, 'bundler.unrequested')
      check.call('requiring Bundler alone is not setup', "require 'bundler'; #{probe}", 'bundler.unrequested')
      check.call('overridden names cannot escape discovery', <<~RUBY, 'bundler.unrequested')
        class Resource; def self.name(value); raise 'name called'; end; end
        module Settings; def self.name; raise NotImplementedError; end; end
        20_000.times { Class.new.class_eval { class << self; end } }
        #{probe}
      RUBY
      [
        { 'DD_INTERNAL_RUBY_INJECTOR' => 'false' },
        { 'DD_INTERNAL_RUBY_INJECTOR_PATCH' => 'not evidence' },
        { 'BUNDLE_GEMFILE' => File.join(app, 'Gemfile') }
      ].each do |hints|
        check.call("unrequested hint #{hints.keys.first}", probe, 'bundler.unrequested', hints)
      end
      ["require 'bundler';", "autoload :Bundler, 'bundler';"].each do |boot|
        check.call("delayed setup #{boot}", "#{boot} #{activate}", :active)
      end
      check.call('setup feature and repeated/grouped setup', <<~RUBY, :active)
        require 'bundler/setup'
        Bundler.setup(:default)
        Bundler.setup
        require 'intent_extra'
        #{probe}
      RUBY
      check.call('alias wrapper does not recurse', <<~RUBY, :active)
        require 'bundler'
        class << Bundler
          alias_method :original_setup, :setup
          def setup(*groups); original_setup(*groups); end
        end
        #{activate}
      RUBY
      check.call('concurrent setup waits for preparation', <<~RUBY, :active)
        require 'bundler'
        threads = 4.times.map { Thread.new { Bundler.setup } }
        threads.each(&:value)
        require 'intent_extra'
        #{probe}
      RUBY
      check.call('plain forks do not inherit a conclusion', "3.times { fork {} }; Process.waitall; #{probe}", 'bundler.unrequested')
      check.call('requested fork owns a separate lifecycle', <<~RUBY, :active, {}, :processes => 2)
        pid = fork { require 'bundler'; #{activate} }
        Process.wait(pid)
        exit $?.exitstatus
      RUBY

      # Inline definitions come from a block, not the working directory's
      # Gemfile, so a pure inline process is refused without consulting it.
      inline = "require 'bundler/inline'; gemfile { }"
      check.call('inline beside an unrelated bundle is refused', "#{inline}; #{probe}", 'bundler.inline')
      check.call('inline without any Gemfile is refused', "#{inline}; #{probe}", 'bundler.inline', {}, :unbundled => true)
      check.call('sequential inline definitions conclude once', "#{inline}; #{inline}; #{probe}", 'bundler.inline')
      check.call('inline fork owns a separate lifecycle', <<~RUBY, 'bundler.inline', {}, :processes => 2)
        pid = fork { #{inline} }
        Process.wait(pid)
        exit $?.exitstatus unless $?.success?
        #{probe}
      RUBY
      check.call('refusal adds no block evaluations or input changes', <<~RUBY, 'bundler.inline')
        files = %w[Gemfile Gemfile.lock]
        originals = files.map { |path| File.binread(path) }
        code = "require 'bundler/inline'; $evaluations = 0; gemfile { $evaluations += 1 }"
        # Bundler's own plugin pass may already evaluate the block twice.
        expected = IO.popen({ 'RUBYOPT' => nil }, [RbConfig.ruby, '-e', code + '; print $evaluations'], &:read)
        eval(code)
        abort "\#{$evaluations} block evaluations, expected \#{expected}" unless $evaluations.to_s == expected
        abort 'inline refusal changed the working directory inputs' unless files.map { |path| File.binread(path) } == originals
        #{probe}
      RUBY
      app_datadog = File.join(dir, 'app_datadog')
      FileUtils.mkdir_p(File.join(app_datadog, 'lib'))
      File.write(File.join(app_datadog, 'datadog.gemspec'),
        "Gem::Specification.new { |s| s.name='datadog'; s.version='0.0.1'; s.summary='Application tracer'; s.authors=['Test']; s.files=['lib/datadog.rb'] }\n")
      File.write(File.join(app_datadog, 'lib/datadog.rb'), '$app_datadog = true')
      check.call('an inline Datadog declaration is left to the application', <<~RUBY, 'bundler.inline')
        require 'bundler/inline'
        gemfile { gem 'datadog', :path => #{app_datadog.inspect} }
        spec = Gem.loaded_specs['datadog']
        unless $app_datadog && spec && File.realpath(spec.full_gem_path) == File.realpath(#{app_datadog.inspect})
          abort "application Datadog was not the one loaded: \#{spec && spec.full_gem_path}"
        end
        #{probe}
      RUBY
      check.call('inline after an observed setup keeps one conclusion', <<~RUBY, :active)
        require 'bundler/setup'
        require 'intent_extra'
        #{inline}
        #{probe}
      RUBY
      # Bundler itself sets up the working directory's Gemfile when the block
      # calls `Bundler.setup`. That ordinary request is observed first and keeps
      # the ordinary route; it is deliberately not reported as inline.
      check.call('setup inside an inline block keeps the ordinary route', <<~RUBY, :active)
        require 'bundler/inline'
        gemfile { Bundler.setup; require 'intent_extra' }
        #{probe}
      RUBY

      # Vendored and deployment bundles are where children of an injected
      # process request setup again: the inherited patch puts the injector
      # ahead of `-rbundler/setup`. Their application gem lives in the bundle
      # path, so losing it from the generated Gemfile breaks the children.
      vendored = File.join(dir, 'vendored')
      gems = File.join(vendored, 'vendor/bundle/ruby', RbConfig::CONFIG['ruby_version'])
      FileUtils.mkdir_p([File.join(gems, 'specifications'), File.join(gems, 'gems/intent_app-1.0.0/lib')])
      File.write(File.join(gems, 'specifications/intent_app-1.0.0.gemspec'),
        "Gem::Specification.new { |s| s.name='intent_app'; s.version='1.0.0'; s.summary='Lifecycle test'; s.authors=['Test'] }\n")
      File.write(File.join(gems, 'gems/intent_app-1.0.0/lib/intent_app.rb'), '$intent_app = true')
      File.write(File.join(vendored, 'Gemfile'), "source 'https://rubygems.org'\ngem 'intent_app'\n")
      File.write(File.join(vendored, 'Gemfile.lock'),
        "GEM\n  remote: https://rubygems.org/\n  specs:\n    intent_app (1.0.0)\n\nPLATFORMS\n  ruby\n\nDEPENDENCIES\n  intent_app\n")
      inheritance = <<~RUBY
        require 'bundler/setup'
        files = %w[datadog.gemfile datadog.gemfile.lock]
        generated = files.map { |path| File.binread(path) }
        # Children inherit the generated bundle and select again. Nothing may
        # observe its files changed, let alone partly written.
        changed = []
        watching = true
        watcher = Thread.new do
          while watching
            current = files.map { |path| File.binread(path) }
            changed << current unless current == generated || changed.include?(current)
          end
        end
        child = "require 'bundler/setup'; require 'intent_app'; require 'intent_extra'"
        failed = Integer(ENV.fetch('INTENT_ROUNDS')).times.map do
          pids = Integer(ENV.fetch('INTENT_CHILDREN')).times.map { spawn(RbConfig.ruby, '-e', child) }
          pids.count { |pid| !Process.wait2(pid)[1].success? }
        end
        watching = false
        watcher.join
        unless failed.all?(&:zero?) && changed.empty?
          partial = changed.count { |gemfile, _| !gemfile.include?('intent_app') }
          abort "failed children per round: \#{failed.inspect}; " \\
            "\#{changed.size} changed generated states, \#{partial} without the application gem"
        end
        require 'intent_app'
        require 'intent_extra'
        #{probe}
      RUBY
      pinning = <<~RUBY
        require 'bundler/setup'
        files = %w[datadog.gemfile datadog.gemfile.lock]
        generated = files.map { |path| File.binread(path) }
        # Processes given only `BUNDLE_GEMFILE`, without the injector's
        # environment, select again with the generated Gemfile as their own.
        pinned = { 'BUNDLE_GEMFILE' => File.expand_path('datadog.gemfile') }
        # `bundle exec` replaces the CLI process, so both lifecycles report from
        # one PID; keep it out of the per-process telemetry accounting. It only
        # loads the package gem in this vendored bundle if both selections ran.
        unreported = pinned.merge('DD_TELEMETRY_FORWARDER_PATH' => nil)
        child = "require 'bundler/setup'; require 'intent_app'; require 'intent_extra'"
        Bundler.with_original_env do
          2.times do
            system(pinned, RbConfig.ruby, '-e', child) or abort 'pinned child failed'
            system(unreported, 'bundle', 'exec', RbConfig.ruby, '-e', child) or abort 'pinned bundle exec failed'
          end
        end
        abort 'pinned processes changed the generated bundle' unless files.map { |path| File.binread(path) } == generated
        require 'intent_app'
        require 'intent_extra'
        #{probe}
      RUBY
      { 'vendored' => { 'BUNDLE_PATH' => File.join(vendored, 'vendor/bundle') },
        'deployment' => { 'BUNDLE_DEPLOYMENT' => 'true' } }.each do |mode, settings|
        check.call("pinned #{mode} processes regenerate the bundle without changing it", pinning, :active,
          settings, :app => vendored, :processes => 3)
        check.call("#{mode} children regenerate the bundle without changing it", inheritance, :active,
          settings.merge('INTENT_CHILDREN' => '1', 'INTENT_ROUNDS' => '2'), :app => vendored, :processes => 3)
        check.call("concurrent #{mode} children never observe a partial bundle", inheritance, :active,
          settings.merge('INTENT_CHILDREN' => '8', 'INTENT_ROUNDS' => '3'), :app => vendored, :processes => 25)
      end

      # System and frozen bundles have no vendored settings to patch, yet their
      # children inherit `-rbundler/setup` all the same. A child that sets up
      # before its injector loads still runs the generated bundle, but cannot
      # observe its request and reports an unrequested exit instead.
      children = <<~RUBY
        require 'bundler/setup'
        child = "require 'intent_extra'; exit($intent_extra ? 0 : 1)"
        pids = 2.times.map { spawn(RbConfig.ruby, '-e', child) }
        abort 'child failed to load the injected gem' unless pids.all? { |pid| Process.wait2(pid)[1].success? }
        require 'intent_extra'
        #{probe}
      RUBY
      { 'system' => {}, 'frozen' => { 'BUNDLE_FROZEN' => 'true' } }.each do |mode, settings|
        check.call("#{mode} children observe their own setup", children, :active, settings,
          :processes => 3, :each_success => true)
      end

      check.call('an inherited false marker cannot authorise setup replacement', <<~RUBY, 'bundler.active', {}, :manual => true)
        require 'bundler/setup'
        ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
        load ENV.fetch('INTENT_SOURCE')
        Bundler.setup
        #{probe}
      RUBY
      check.call('entry facts survive application resets', <<~RUBY, 'bundler.active', {}, :manual => true)
        require 'bundler'
        Bundler.setup(:default)
        load ENV.fetch('INTENT_SOURCE')
        Bundler.reset!
        Bundler.setup
        #{probe}
      RUBY
      check.call('unlocked setup retains the lock guard', "require 'bundler'; Bundler.setup; #{probe}",
        'bundler.unlocked', {}, :unlocked => true)
      check.call('unbundled setup retains both bundle guards', <<~RUBY, 'bundler.unbundled', {}, :unbundled => true)
        require 'bundler'
        begin; Bundler.setup; rescue Bundler::GemfileNotFound; end
        #{probe}
      RUBY
      check.call('unsupported discovery does not escape into application', <<~RUBY, 'runtime.observer', {}, :manual => true)
        class << TracePoint
          alias_method :original_new, :new
          def new(*events, &block)
            raise ArgumentError, 'unsupported event' if events.include?(:end)
            original_new(*events, &block)
          end
        end
        load ENV.fetch('INTENT_SOURCE')
        #{probe}
      RUBY
      copy = File.join(dir, 'copy')
      FileUtils.cp_r(File.join(ROOT, 'src'), copy)
      check.call('late injector import failure leaves setup working', <<~RUBY, 'exc.fatal', {}, :manual => true)
        load #{File.join(copy, 'injector.rb').inspect}
        File.rename(#{File.join(copy, 'mod/guard.rb').inspect}, #{File.join(copy, 'mod/guard.hidden').inspect})
        require 'bundler/setup'
        #{probe}
      RUBY
      puts "Intent checks: #{count} passed, #{failures.size} failed"
      exit 1 unless failures.empty?
    end
  end
end

IntentTest.run
