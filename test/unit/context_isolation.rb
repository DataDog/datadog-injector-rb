# ruby-version-min: 1.8.7

require File.expand_path('../support/modules', File.dirname(__FILE__))

module ContextIsolationTest
  Context = TestModules.import('context')

  def self.error(&block)
    begin
      Context.isolate(&block)
    rescue Context::IsolatedError => e
      return e
    end
    raise 'Expected an isolated exception'
  end

  def self.run
    [nil, false, true, :error, [:error, { :exceptions => [] }], { :nested => ['value', 1] }].each do |value|
      TestModules.assert_equal(value, Context.isolate { value })
    end

    snapshot = Context::IsolatedError.capture(StandardError.new('not raised'))
    TestModules.assert_equal(nil, Context::IsolatedError.new(snapshot).backtrace)

    unless Process.respond_to?(:fork)
      original = RuntimeError.new('no fork')
      caught = false
      begin
        Context.isolate { raise original }
      rescue RuntimeError => e
        raise 'Non-forking execution changed the exception' unless e.equal?(original)
        caught = true
      end
      TestModules.assert_equal(true, caught)
      puts 'Context isolation: non-forking behaviour passed'
      return
    end

    # Results cross as plain strings, whatever string subclass or state the child returned.
    value = Context.isolate do
      Object.const_set(:ChildOnlyText, Class.new(String))
      text = ChildOnlyText.new('child text')
      text.instance_variable_set(:@unmarshallable, proc {})
      rendered = Object.new
      def rendered.to_s
        text = ChildOnlyText.new('rendered')
        def text.extra; end
        text
      end
      [text, { text => rendered }]
    end
    TestModules.assert_equal(false, Object.const_defined?(:ChildOnlyText))
    TestModules.assert_equal(['child text', { 'child text' => 'rendered' }], value)
    [value[0], value[1].keys.first, value[1].values.first].each do |text|
      TestModules.assert_equal(String, text.class)
      TestModules.assert_equal([], text.instance_variables)
    end

    boxed = error do
      # Neither the original class, its superclass, nor its cause exists in the parent.
      Object.const_set(:ChildOnlyErrors, Module.new)
      ChildOnlyErrors.const_set(:Base, Class.new(StandardError) { attr_accessor :cause })
      ChildOnlyErrors.const_set(:Failure, Class.new(ChildOnlyErrors::Base))
      ChildOnlyErrors.const_set(:Text, Class.new(String))
      cause = ChildOnlyErrors::Base.new('underlying failure')
      cause.set_backtrace(['cause.rb:2'])
      original = ChildOnlyErrors::Failure.new('original failure')
      original.cause = cause
      original.instance_variable_set(:@unmarshallable, proc {})
      def original.message
        text = ChildOnlyErrors::Text.new('original failure')
        text.instance_variable_set(:@unmarshallable, proc {})
        text
      end
      original.set_backtrace(['original.rb:1'])
      raise original
    end
    TestModules.assert_equal(false, Object.const_defined?(:ChildOnlyErrors))
    TestModules.assert_equal('ChildOnlyErrors::Failure', boxed.original_class)
    TestModules.assert_equal(['ChildOnlyErrors::Failure', 'ChildOnlyErrors::Base'], boxed.original_ancestors.take(2))
    TestModules.assert_equal('original failure', boxed.original_message)
    TestModules.assert_equal('ChildOnlyErrors::Failure: original failure', boxed.message)
    TestModules.assert_equal(['original.rb:1'], boxed.backtrace)
    TestModules.assert_equal(1, boxed.causes.length)
    TestModules.assert_equal('ChildOnlyErrors::Base', boxed.causes.first[:class_name])
    TestModules.assert_equal('underlying failure', boxed.causes.first[:message])
    TestModules.assert_equal(['cause.rb:2'], boxed.causes.first[:backtrace])
    TestModules.assert_equal('ChildOnlyErrors::Base', boxed.causes.first[:ancestors].first)
    TestModules.assert_equal(false, boxed.causes_truncated)
    TestModules.assert_equal(nil, boxed.cause) if boxed.respond_to?(:cause)

    [LoadError, SyntaxError].each do |type|
      boxed = error { raise type, 'load failed' }
      TestModules.assert_equal(type.name, boxed.original_class)
      TestModules.assert_equal([], boxed.causes)
    end

    [nil, :symbol_message, 42].each do |message|
      boxed = error do
        type = Class.new(StandardError)
        type.send(:define_method, :message) { message }
        raise type, 'original'
      end
      TestModules.assert_equal(message.to_s, boxed.original_message)
    end

    boxed = error do
      exception = StandardError.new('non-exception cause')
      def exception.cause; 'not an exception'; end
      raise exception
    end
    TestModules.assert_equal('StandardError', boxed.original_class)
    TestModules.assert_equal([], boxed.causes)
    TestModules.assert_equal(true, boxed.causes_truncated)

    [:message, :backtrace, :cause, :respond_to?, :class, :name, :ancestors].each do |method|
      block = proc do
        Object.const_set(:ChildDiagnosticErrors, Module.new)
        ChildDiagnosticErrors.const_set(:Failure, Class.new(StandardError))
        ChildDiagnosticErrors.const_set(:CaptureFailure, Class.new(Exception))
        type = ChildDiagnosticErrors::Failure
        target = if [:name, :ancestors].include?(method)
                   class << type; self; end
                 else
                   type
                 end
        target.send(:define_method, method) do |*args|
          raise ChildDiagnosticErrors::CaptureFailure, 'diagnostic access failed'
        end
        if method == :backtrace
          # Ruby 1.8 itself cannot raise an exception with a broken backtrace reader.
          exception = type.new('original failure')
          exception.set_backtrace(['original.rb:1'])
          Context::IsolatedError.capture(exception)
        else
          raise type, 'original failure'
        end
      end
      boxed = if method == :backtrace
                Context::IsolatedError.new(Context.isolate(&block))
              else
                error(&block)
              end
      TestModules.assert_equal(false, Object.const_defined?(:ChildDiagnosticErrors))
      # Only the part read through the raising method is replaced.
      TestModules.assert_equal('ChildDiagnosticErrors::Failure', boxed.original_class)
      TestModules.assert_equal(['ChildDiagnosticErrors::Failure', 'StandardError'], boxed.original_ancestors.take(2))
      message = if method == :message
                  'Exception diagnostics could not be captured (ChildDiagnosticErrors::CaptureFailure: diagnostic access failed)'
                else
                  'original failure'
                end
      TestModules.assert_equal(message, boxed.original_message)
      TestModules.assert_equal(method == :backtrace, boxed.backtrace.nil?)
      TestModules.assert_equal([], boxed.causes)
      TestModules.assert_equal([:cause, :respond_to?].include?(method), boxed.causes_truncated)
      TestModules.assert_equal(nil, boxed.cause) if boxed.respond_to?(:cause)
    end

    # Gemfile code can replace core readers after the bootstrap captured them.
    type = Class.new(StandardError)
    name = type.name || type.to_s
    boxed = error do
      [[Kernel, :class], [Module, :name], [Module, :ancestors], [Module, :to_s]].each do |owner, method|
        owner.send(:define_method, method) { raise 'core reader replaced' }
      end
      raise type, 'original failure'
    end
    TestModules.assert_equal(name, boxed.original_class)
    TestModules.assert_equal([name, 'StandardError'], boxed.original_ancestors.take(2))
    TestModules.assert_equal('original failure', boxed.original_message)
    TestModules.assert_equal(false, boxed.causes_truncated)

    # Failure to describe a broken message must not discard the original snapshot.
    boxed = error do
      Object.const_set(:ChildUnreadableNameErrors, Module.new)
      ChildUnreadableNameErrors.const_set(:Failure, Class.new(StandardError))
      ChildUnreadableNameErrors.const_set(:Original, Class.new(StandardError) { attr_accessor :cause })
      ChildUnreadableNameErrors::Original.send(:define_method, :message) do
        raise ChildUnreadableNameErrors::Failure, 'diagnostic access failed'
      end
      reader = Context::IsolatedError.method(:name_of)
      owner = class << Context::IsolatedError; self; end
      owner.send(:define_method, :name_of) do |type|
        raise 'failure class name unreadable' if type.equal?(ChildUnreadableNameErrors::Failure)
        reader.call(type)
      end
      original = ChildUnreadableNameErrors::Original.new('original failure')
      original.set_backtrace(['original.rb:1'])
      original.cause = StandardError.new('readable cause')
      raise original
    end
    TestModules.assert_equal('ChildUnreadableNameErrors::Original', boxed.original_class)
    TestModules.assert_equal(['ChildUnreadableNameErrors::Original', 'StandardError'], boxed.original_ancestors.take(2))
    TestModules.assert_equal('Exception diagnostics could not be captured (unknown: diagnostic access failed)', boxed.original_message)
    TestModules.assert_equal(['original.rb:1'], boxed.backtrace)
    TestModules.assert_equal(['readable cause'], boxed.causes.map { |cause| cause[:message] })
    TestModules.assert_equal(false, boxed.causes_truncated)

    # The reason for an unreadable message can be unreadable too.
    boxed = error do
      Object.const_set(:ChildMessageErrors, Module.new)
      ChildMessageErrors.const_set(:Unreadable, Class.new(StandardError))
      ChildMessageErrors::Unreadable.send(:define_method, :message) { raise ChildMessageErrors::Unreadable }
      raise ChildMessageErrors::Unreadable
    end
    TestModules.assert_equal('ChildMessageErrors::Unreadable', boxed.original_class)
    TestModules.assert_equal('Exception diagnostics could not be captured (ChildMessageErrors::Unreadable)', boxed.original_message)

    # A cause that cannot be walked keeps the snapshots already taken.
    boxed = error do
      type = Class.new(StandardError) { attr_accessor :cause }
      broken = type.new('broken link')
      def broken.cause; raise 'unwalkable'; end
      exception = type.new('outer')
      exception.cause = broken
      raise exception
    end
    TestModules.assert_equal('outer', boxed.original_message)
    TestModules.assert_equal(['broken link'], boxed.causes.map { |cause| cause[:message] })
    TestModules.assert_equal(true, boxed.causes_truncated)

    boxed = error do
      exception = StandardError.new('cycle')
      def exception.cause; self; end
      raise exception
    end
    TestModules.assert_equal([], boxed.causes)
    TestModules.assert_equal(true, boxed.causes_truncated)

    boxed = error do
      type = Class.new(StandardError) { attr_accessor :cause }
      exception = nil
      (Context::IsolatedError::MAX_CHAIN_LENGTH + 1).times do
        parent = type.new('nested')
        parent.cause = exception
        exception = parent
      end
      raise exception
    end
    TestModules.assert_equal(Context::IsolatedError::MAX_CHAIN_LENGTH - 1, boxed.causes.length)
    TestModules.assert_equal(true, boxed.causes_truncated)

    puts 'Context isolation: result envelopes, child-only exceptions, and bounded causes passed'
  end
end

ContextIsolationTest.run
