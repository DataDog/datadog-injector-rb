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
        FileUtils.rm_f(env['INTENT_TELEMETRY'])
        Dir[File.join(app, 'datadog.gemfile*')].each { |path| FileUtils.rm_f(path) }
        File.write(lockfile, lock) unless options[:unlocked]
        FileUtils.rm_f(lockfile) if options[:unlocked]
        vars = env.merge(extra)
        vars['RUBYOPT'] = "-r#{SOURCE}" unless options[:manual]
        cwd = options[:unbundled] ? dir : app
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
          reasons = events.flat_map { |event| event['points'].flat_map { |point| point['tags'].to_a } }
          if expected == :active
            assert("selected dependency not active: #{data.inspect}\n#{events.inspect}") { data['active'] && data['required'] }
            assert('missing successful preparation') { events.any? { |event| event['metadata']['result_class'] == 'success' } }
          else
            assert("missing #{expected}: #{reasons.inspect}") { reasons.include?("reason:#{expected}") }
            assert('unexpected dependency activation') { !data['active'] }
            assert('refusal prepared a bundle') { Dir[File.join(app, 'datadog.gemfile*')].empty? }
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
