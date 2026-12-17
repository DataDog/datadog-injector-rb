# ruby-version-min: 1.8.7

require File.expand_path('../support/modules', File.dirname(__FILE__))

module ErrorTelemetryTest
  Context = TestModules.import('context')
  Guard = TestModules.import('guard')
  Injector = TestModules.import('injector')
  Telemetry = TestModules.import('telemetry')
  Intent = TestModules.import('intent')

  class << self
    attr_accessor :stage, :events
  end

  def Context.eval(boot = nil)
    raise 'Inline refusal must not probe the bundle' if ErrorTelemetryTest.stage == :inline
    isolate { raise Errno::EACCES, 'private context details' } if ErrorTelemetryTest.stage == :context
    { :inject => { :ruby => { :selection_required => true } } }
  end

  def Intent.defer
    yield(ErrorTelemetryTest.stage == :inline ? :inline : :requested, nil)
  end

  def Guard.call(context)
    raise 'Inline refusal must not check the bundle' if ErrorTelemetryTest.stage == :inline
    raise NoMethodError, 'unexpected guard failure' if ErrorTelemetryTest.stage == :guard
    return [{ :reason => 'bundler.unbundled' }] if ErrorTelemetryTest.stage == :abort
    nil
  end

  def Injector.call(context)
    raise Errno::ENOENT, 'private injection details' if ErrorTelemetryTest.stage == :injector
    return [true, nil] if ErrorTelemetryTest.stage == :complete
    [nil, 'bundler.inject.resolve', 'Bundler::GemNotFound']
  end

  def Telemetry.emit(points, options = {})
    ErrorTelemetryTest.events << [points, options]
  end

  def self.run
    previous = ENV.delete('DD_INTERNAL_RUBY_INJECTOR')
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
    puts 'Error telemetry: one conclusion, existing reasons, metadata, and exception types passed'
  ensure
    ENV['DD_INTERNAL_RUBY_INJECTOR'] = previous if previous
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
