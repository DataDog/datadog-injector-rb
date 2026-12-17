# ruby-version-min: 1.8.7

class << self
  def stop
    @discovery.disable if @discovery
    @calls.each { |target, method, trace| trace.disable } if @calls
  end

  def owner?
    @owner && @owner[0].equal?(Thread.current) && @owner[1].equal?(Fiber.current)
  end

  def after_fork
    return if @pid == Process.pid

    # A fork during preparation cannot inherit the other thread's lock or
    # safely adopt its partly changed environment.
    @interrupted = true if @owner
    @pid = Process.pid
    @mutex = Mutex.new
    @owner = nil
  end

  def run(observation)
    return if owner?

    after_fork
    observation = :interrupted if @interrupted
    return unless @pending

    owner = [Thread.current, Fiber.current]

    @mutex.synchronize do
      return unless @pending

      @owner = owner
      begin
        @callback.call(observation, nil)
      ensure
        @pending = false
        stop
        @owner = nil
      end
    end
  end

  def watch(target, name)
    return unless target.respond_to?(name)

    method = target.method(name)
    return if @calls.any? { |previous, entry, trace| previous.equal?(target) && entry == method }

    trace = TracePoint.new(:call) do |event|
      run(:requested) if event.self.equal?(target)
    end
    trace.enable(:target => method)
    @calls << [target, method, trace]
  end

  # Inline `gemfile` sets up the definition built from its block through a
  # runtime without a root, never calling `Bundler.setup`. Bundler itself has
  # no other rootless caller, so that setup identifies inline.
  def watch_inline(runtime)
    return unless runtime.method_defined?(:setup)

    method = runtime.instance_method(:setup)
    return if @calls.any? { |previous, entry, trace| previous.equal?(runtime) && entry == method }

    trace = TracePoint.new(:call) do |event|
      run(:inline) if event.self.instance_variable_get(:@root).nil?
    end
    trace.enable(:target => method)
    @calls << [runtime, method, trace]
  end

  def observe(target = nil)
    return unless @pending
    return if owner?

    after_fork
    return if @owner

    @mutex.synchronize do
      return unless @pending
      return unless Object.const_defined?(:Bundler) && !Object.autoload?(:Bundler)

      bundler = Object.const_get(:Bundler)
      return unless Module === bundler

      watch(bundler, :setup) if !target || bundler.equal?(target)
      if bundler.const_defined?(:Runtime, false) && !bundler.autoload?(:Runtime)
        runtime = bundler.const_get(:Runtime, false)
        watch_inline(runtime) if Class === runtime && (!target || runtime.equal?(target))
      end
      if bundler.const_defined?(:CLI, false) && !bundler.autoload?(:CLI)
        cli = bundler.const_get(:CLI, false)
        watch(cli, :start) if !target || cli.equal?(target)
      end
    end
  rescue StandardError, ScriptError
    run(:unsupported)
  end

  def probe_target
  end

  def defer(&callback)
    @callback = callback
    @pid = @initial_pid = Process.pid
    @pending = true
    @calls = []
    begin
      @mutex = Mutex.new
      # Target support is qualified before observing any application code. A
      # runtime can accept the target yet never deliver its events, which
      # would leave Bundler unobserved, so the probe has to fire.
      fired = false
      probe = TracePoint.new(:call) { fired = true }
      probe.enable(:target => method(:probe_target))
      begin
        probe_target
      ensure
        probe.disable
      end
      raise NotImplementedError, 'targeted call events are not delivered' unless fired
      require 'fiber' unless Fiber.respond_to?(:current)
      # Identity checks avoid user-defined Module#name and old Ruby's global
      # name search for anonymous singleton classes.
      @discovery = TracePoint.new(:end) { |event| observe(event.self) }
      @discovery.enable
      observe
    rescue StandardError, ScriptError
      @pending = false
      stop
      @callback.call(:unsupported, nil)
    end
    at_exit { run(:unrequested) if Process.pid == @initial_pid && @pending }
  end
end
