# ruby-version-min: 1.8.7

require File.expand_path('../support/modules', File.dirname(__FILE__))

module ErrorTelemetryTest
  Context = TestModules.import('context')
  Guard = TestModules.import('guard')
  Injector = TestModules.import('injector')
  Telemetry = TestModules.import('telemetry')
  Intent = TestModules.import('intent')
  Bundler = TestModules.import('bundler')

  class << self
    attr_accessor :stage, :events
  end

  def Context.eval(boot_status = boot)
    raise 'Explicitly unbundled children must not probe the bundle' if ErrorTelemetryTest.stage == :unbundled
    raise 'Inline refusal must not probe the bundle' if ErrorTelemetryTest.stage == :inline
    isolate { raise Errno::EACCES, 'private context details' } if ErrorTelemetryTest.stage == :context
    {
      :inject => { :ruby => { :selection_required => ErrorTelemetryTest.stage != :cached } },
      :bundler => { :configuration => nil },
    }
  end

  def Intent.defer
    yield(ErrorTelemetryTest.stage == :inline ? :inline : :requested, nil)
  end

  def Guard.call(context)
    raise 'Inline refusal must not check the bundle' if ErrorTelemetryTest.stage == :inline
    raise NoMethodError, 'unexpected guard failure' if ErrorTelemetryTest.stage == :guard
    return [{ :name => 'bundler.bundled', :reason => 'bundler.unbundled.gemfile' }] if ErrorTelemetryTest.stage == :abort
    nil
  end

  def Injector.call(context, cached_payload = nil)
    raise Errno::ENOENT, 'private injection details' if ErrorTelemetryTest.stage == :injector
    return [true, nil] if [:complete, :cached].include?(ErrorTelemetryTest.stage)
    [nil, 'bundler.inject.resolve', 'Bundler::GemNotFound']
  end

  def Bundler.cached?
    ErrorTelemetryTest.stage == :cached
  end

  def Telemetry.emit(points, options = {})
    ErrorTelemetryTest.events << [points, options]
  end

  def self.run
    previous = ENV.delete('DD_INTERNAL_RUBY_INJECTOR')
    previous_unbundled = ENV.delete('DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED')
    previous_gemfile = ENV['BUNDLE_GEMFILE']
    previous_force = ENV['DD_INTERNAL_RUBY_INJECTOR_FORCE']
    [
      [:context, 'exc.fatal', 'internal_error', 'Errno::EACCES'],
      [:guard, 'exc.fatal', 'internal_error', 'NoMethodError'],
      [:injector, 'exc.fatal', 'internal_error', 'Errno::ENOENT'],
      [:reported, 'bundler.inject.resolve', 'unknown', 'Bundler::GemNotFound'],
    ].each do |stage, reason, result_class, type|
      evaluate(stage)

      TestModules.assert_equal(2, events.length)
      TestModules.assert_equal('library_entrypoint.start', events.first[0].first[:name])
      TestModules.assert_equal([{
        :name => 'library_entrypoint.error', :tags => ["reason:#{reason}", "error_type:#{type}"],
      }], events.last[0])
      result = events.last[1][:result]
      TestModules.assert_equal('error', result[:result])
      TestModules.assert_equal(result_class, result[:result_class])
      expected_reason = stage == :reported ? "Reason: 'bundler.inject.resolve'" : 'An internal exception was caught during injection'
      TestModules.assert_equal(expected_reason, result[:result_reason])
    end

    [:abort, :complete].each do |stage|
      evaluate(stage)
      TestModules.assert_equal(2, events.length)
      TestModules.assert_equal("library_entrypoint.#{stage}", events.last[0].first[:name])
      events.each do |points, _|
        points.each do |point|
          TestModules.assert_equal([], (point[:tags] || []).grep(/^error_type:/))
        end
      end
    end

    ENV['DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED'] = 'true'
    ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'
    [nil, '/missing/application/Gemfile'].each do |gemfile|
      ENV['BUNDLE_GEMFILE'] = gemfile
      before = ENV.to_hash
      evaluate(:unbundled)
      TestModules.assert_equal(2, events.length)
      TestModules.assert_equal([{
        :name => 'library_entrypoint.abort', :tags => ['reason:bundler.unbundled.env'],
      }], events.last[0])
      TestModules.assert_equal({
        :result => 'abort',
        :result_class => 'unbundled',
        :result_reason => "The Ruby process was deliberately started outside the application's bundle",
      }, events.last[1][:result])
      TestModules.assert_equal(before, ENV.to_hash)
    end

    ENV.delete('DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED')
    evaluate(:cached)
    TestModules.assert_equal(2, events.length)
    TestModules.assert_equal([{
      :name => 'library_entrypoint.complete', :tags => [],
    }], events.last[0])
    TestModules.assert_equal('success_cached', events.last[1][:result][:result_class])

    # Only entry facts are checked; forcing them leaves inline as the reason.
    ENV['DD_INTERNAL_RUBY_INJECTOR_FORCE'] = 'ruby.version,ruby.engine,runtime.fork'
    evaluate(:inline)
    TestModules.assert_equal(2, events.length)
    TestModules.assert_equal([{
      :name => 'library_entrypoint.abort', :tags => ['reason:bundler.inline'],
    }], events.last[0])
    TestModules.assert_equal({
      :result => 'abort',
      :result_class => 'unsupported_binary',
      :result_reason => 'The Ruby process set up an inline Bundler definition, which is not supported',
    }, events.last[1][:result])

    report = TestModules.import('report')
    TestModules.assert_equal('unbundled', report.class_of('bundler.unbundled.env'))
    TestModules.assert_equal('unsupported_binary', report.class_of('bundler.unbundled.gemfile'))
    TestModules.assert_equal('incompatible_component', report.class_of('bundler.unlocked'))
    TestModules.assert_equal('The Ruby process is not running in a bundle (no Gemfile found)', report.text_for('bundler.unbundled.gemfile'))
    puts 'Error telemetry: one conclusion, existing reasons, metadata, and exception types passed'
  ensure
    ENV['DD_INTERNAL_RUBY_INJECTOR'] = previous
    ENV['DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED'] = previous_unbundled
    ENV['BUNDLE_GEMFILE'] = previous_gemfile
    ENV['DD_INTERNAL_RUBY_INJECTOR_FORCE'] = previous_force
  end

  def self.evaluate(stage)
    self.stage = stage
    self.events = []
    main = Module.new do
      def self.import(name); TestModules.import(name); end
    end
    path = File.expand_path('../../src/mod/main.rb', File.dirname(__FILE__))
    main.module_eval(File.read(path), path)
  end
end

ErrorTelemetryTest.run
