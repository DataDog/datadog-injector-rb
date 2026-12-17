# ruby-version-min: 2.6

if RUBY_VERSION.to_f < 2.6 || !Process.respond_to?(:fork)
  puts 'Intent coordination checks require Ruby 2.6+ with fork'
  exit
end

require 'thread'
require 'timeout'
require File.expand_path('../support/modules', File.dirname(__FILE__))

module IntentCoordinationTest
  def self.assert(message)
    raise message unless yield
  end

  def self.run
    cases = {
      'a targeted hook that fires keeps observing Bundler' => proc do |intent, bundler|
        calls = 0
        bundler.define_singleton_method(:setup) { calls += 1 }
        outcomes = []
        intent.defer { |observation, error| outcomes << [observation, error] }
        assert('a firing hook was refused') { outcomes.empty? }
        bundler.setup
        assert('setup was not observed') { outcomes == [[:requested, nil]] && calls == 1 }
      end,
      'a targeted hook that never fires falls back at once' => proc do |intent, bundler|
        # Accepts every target and delivers nothing, as JRuby 10.0.8.1 does
        # without --debug, rather than raising like runtimes without targets.
        enabled = []
        silent = Class.new do
          define_method(:initialize) { |*events| }
          define_method(:enable) { |*options| enabled << options; true }
          define_method(:disable) { enabled << :disabled; false }
        end
        intent.const_set(:TracePoint, silent)
        calls = 0
        bundler.define_singleton_method(:setup) { calls += 1 }
        outcomes = []
        intent.defer { |observation, error| outcomes << [observation, error] }
        assert('a silent hook was trusted') { outcomes == [[:unsupported, nil]] }
        assert('the probe was not targeted and disabled') do
          enabled.size == 2 && Method === enabled[0][0][:target] && enabled[1] == :disabled
        end
        bundler.setup
        assert('the fallback kept observing') { outcomes == [[:unsupported, nil]] && calls == 1 }
      end,
      'competing callers wait until preparation returns' => proc do |intent, bundler|
        entered = Queue.new
        release = Queue.new
        attempted = Queue.new
        calls = []
        bundler.define_singleton_method(:setup) { calls << :setup }
        outcomes = []
        intent.defer do |observation, error|
          outcomes << [observation, error]
          entered << true
          release.pop
        end
        first = Thread.new { bundler.setup }
        entered.pop
        second = Thread.new { attempted << true; bundler.setup }
        attempted.pop
        Timeout.timeout(5) { Thread.pass until second.status == 'sleep' }
        assert('application setup ran ahead of preparation') { calls.empty? }
        release << true
        [first, second].each { |thread| thread.value }
        assert('preparation ran more than once') { outcomes == [[:requested, nil]] }
        assert('a setup call was lost') { calls.size == 2 }
      end,
      'same-execution re-entry does not deadlock' => proc do |intent, bundler|
        calls = 0
        bundler.define_singleton_method(:setup) { calls += 1 }
        outcomes = []
        intent.defer do |observation, error|
          outcomes << [observation, error]
          bundler.setup
        end
        Timeout.timeout(5) { bundler.setup }
        assert('re-entry repeated preparation') { outcomes == [[:requested, nil]] }
        assert('re-entry lost the original setup') { calls == 2 }
      end,
      'application exceptions remain application exceptions' => proc do |intent, bundler|
        bundler.define_singleton_method(:setup) { raise ArgumentError, 'application setup failure' }
        outcomes = []
        intent.defer { |observation, error| outcomes << [observation, error] }
        error = begin
          bundler.setup
          nil
        rescue ArgumentError => exception
          exception
        end
        assert('observer swallowed or replaced the application error') { error && error.message == 'application setup failure' }
        assert('application failure was reported as injector failure') { outcomes == [[:requested, nil]] }
      end,
      'only a rootless runtime setup is observed as inline' => proc do |intent, bundler|
        calls = []
        runtime = Class.new do
          define_method(:initialize) { |root| @root = root }
          define_method(:setup) { calls << @root; self }
        end
        bundler.const_set(:Runtime, runtime)
        outcomes = []
        intent.defer { |observation, error| outcomes << [observation, error] }
        runtime.new('/application').setup
        assert('a rooted runtime was taken for inline') { outcomes.empty? }
        runtime.new(nil).setup
        runtime.new(nil).setup
        assert('inline was not concluded exactly once') { outcomes == [[:inline, nil]] }
        assert('a runtime setup was lost') { calls == ['/application', nil, nil] }
      end,
      'a runtime loaded after deferral is discovered without autoload' => proc do |intent, bundler|
        outcomes = []
        bundler.autoload(:Runtime, '/nonexistent/runtime.rb')
        intent.defer { |observation, error| outcomes << [observation, error] }
        assert('an autoload was resolved to arm the observer') { bundler.autoload?(:Runtime) }
        bundler.send(:remove_const, :Runtime)
        bundler.module_eval <<-RUBY
          class Runtime
            def initialize(root); @root = root; end
            def setup; self; end
          end
        RUBY
        bundler.const_get(:Runtime).new(nil).setup
        assert('a late runtime was not observed') { outcomes == [[:inline, nil]] }
      end,
      'inline setup exceptions remain application exceptions' => proc do |intent, bundler|
        runtime = Class.new do
          define_method(:initialize) { |root| @root = root }
          define_method(:setup) { raise ArgumentError, 'application inline failure' }
        end
        bundler.const_set(:Runtime, runtime)
        outcomes = []
        intent.defer { |observation, error| outcomes << [observation, error] }
        error = begin
          runtime.new(nil).setup
          nil
        rescue ArgumentError => exception
          exception
        end
        assert('observer swallowed or replaced the application error') { error && error.message == 'application inline failure' }
        assert('inline failure was reported as injector failure') { outcomes == [[:inline, nil]] }
      end,
      'a rejected runtime target falls back like other observer failures' => proc do |intent, bundler|
        # Method targets work, so the probe qualifies, but this runtime
        # refuses the unbound instance method that inline discovery needs.
        real = TracePoint
        picky = Class.new do
          define_method(:initialize) { |*events, &block| @trace = real.new(*events, &block) }
          define_method(:disable) { @trace.disable }
        end
        # Ruby 1.8 and 1.9 still parse this file, so the keyword splat is
        # compiled only on the runtimes that run it.
        picky.class_eval <<-RUBY
          def enable(options = {})
            raise ArgumentError, 'unsupported target' if UnboundMethod === options[:target]
            @trace.enable(**options)
          end
        RUBY
        intent.const_set(:TracePoint, picky)
        runtime = Class.new do
          define_method(:initialize) { |root| @root = root }
          define_method(:setup) { self }
        end
        bundler.const_set(:Runtime, runtime)
        outcomes = []
        intent.defer { |observation, error| outcomes << [observation, error] }
        runtime.new(nil).setup
        assert('a rejected target escaped or was not reported once') { outcomes == [[:unsupported, nil]] }
      end,
      'an observed setup also retires the inline observer' => proc do |intent, bundler|
        bundler.define_singleton_method(:setup) {}
        runtime = Class.new do
          define_method(:initialize) { |root| @root = root }
          define_method(:setup) { self }
        end
        bundler.const_set(:Runtime, runtime)
        outcomes = []
        intent.defer { |observation, error| outcomes << [observation, error] }
        bundler.setup
        runtime.new(nil).setup
        assert('inline was concluded after an observed request') { outcomes == [[:requested, nil]] }
      end,
      'fork during another thread preparation refuses partial adoption' => proc do |intent, bundler|
        entered = Queue.new
        release = Queue.new
        bundler.define_singleton_method(:setup) {}
        events = []
        original_pid = Process.pid
        intent.defer do |observation, error|
          events << [observation, error]
          if Process.pid == original_pid
            entered << true
            release.pop
          end
        end
        worker = Thread.new { bundler.setup }
        entered.pop
        reader, writer = IO.pipe
        pid = fork do
          reader.close
          Class.new.class_eval { class << self; end }
          Timeout.timeout(5) { bundler.setup }
          Marshal.dump(events.last, writer)
          writer.close
          exit! 0
        end
        writer.close
        observation = Marshal.load(reader)
        reader.close
        Process.wait(pid)
        assert('child inherited a dead lock or preparation authorisation') { $?.success? && observation == [:interrupted, nil] }
        release << true
        worker.value
      end,
    }
    cases.each do |name, test|
      pid = fork do
        Object.send(:remove_const, :Bundler) if Object.const_defined?(:Bundler)
        bundler = Object.const_set(:Bundler, Module.new)
        intent = TestModules.import('intent')
        test.call(intent, bundler)
        puts "PASS intent coordination: #{name}"
        exit! 0
      end
      Process.wait(pid)
      raise "FAILED intent coordination: #{name}" unless $?.success?
    end
  end
end

$stdout.sync = true
IntentCoordinationTest.run
