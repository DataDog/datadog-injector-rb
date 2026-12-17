# ruby-version-min: 1.8.7

TELEMETRY = import 'telemetry'
@started_pid = Process.pid
TELEMETRY.emit([{ :name => 'library_entrypoint.start' }])

REPORT = import 'report'
LOG = import 'log'
CONTEXT = import 'context'
BUNDLER = import 'bundler'

class << self
  def start
    return if @started_pid == Process.pid

    @started_pid = Process.pid
    TELEMETRY.emit([{ :name => 'library_entrypoint.start' }])
  end

  def conclude(name, tags, result)
    return if @concluded_pid == Process.pid

    @concluded_pid = Process.pid
    TELEMETRY.emit([{ :name => name, :tags => tags }], { :result => result })
  end

  def failed(exception)
    start
    LOG.info { "inject:fatal exc:#{exception.class}:#{exception.message} at:#{exception.backtrace.first}" }
    conclude('library_entrypoint.error',
      ['reason:exc.fatal', "error_type:#{REPORT.error_type(exception)}"],
      REPORT.raised(exception))
  end

  def prepare(status)
    injector = import 'injector'
    injected, reason, type = injector.call(status)
    if reason
      conclude('library_entrypoint.error',
        ["reason:#{reason}", "error_type:#{type || 'unknown'}"], REPORT.errored(reason))
    else
      result = BUNDLER.cached? ? REPORT.cached : REPORT.completed(injected)
      conclude('library_entrypoint.complete', [], result)
    end
  end

  def call(boot, observation, exception = nil)
    start
    return if @concluded_pid == Process.pid
    if ENV['DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED'] == 'true'
      return conclude('library_entrypoint.abort',
        ['reason:bundler.unbundled.env'], REPORT.unbundled)
    end
    return failed(exception) if exception

    begin
      guard = import 'guard'
      # Inline holds its graph in memory: probing would describe whichever
      # unrelated bundle the working directory happens to select.
      if observation == :unrequested || observation == :interrupted || observation == :inline
        status = CONTEXT.entry(boot)
        status[:inject][:ruby][:selection_required] = observation == :interrupted
        reasons = guard.entry(status)
      else
        # Probe a restored view in the child; eligibility must precede any
        # restoration or mutation in the parent. That view also drops a new
        # selection matching RubyGems' dependency-file export before judging
        # its precedence over Bundler's ordinary discovery.
        inherited = boot[:inherited][:gemfile]
        status = if Process.respond_to?(:fork) && (BUNDLER.restoration_pending? || BUNDLER.session? || BUNDLER.gemdeps_selection?(inherited))
                   CONTEXT.isolate do
                     BUNDLER.deactivate! if BUNDLER.session?
                     BUNDLER.restore_environment!
                     BUNDLER.restore_gemdeps_selection!(inherited)
                     CONTEXT.eval(boot)
                   end
                 else
                   CONTEXT.eval(boot)
                 end
        status[:boot] = boot
        status[:inject][:ruby][:selection_required] = true
        LOG.info { "context: #{status.merge(:bundler => status[:bundler].reject { |key, _| key == :configuration }).inspect}" }
        reasons = Array(guard.call(status))
      end
      reasons.concat(guard.intent(observation))
      if reasons.empty?
        prepare(status)
      else
        conclude('library_entrypoint.abort',
          reasons.map { |reason| "reason:#{reason[:reason]}" }, REPORT.aborted(reasons))
      end
    rescue StandardError, ScriptError => error
      failed(error)
    end
  end
end

begin
  if ENV['DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED'] == 'true'
    conclude('library_entrypoint.abort',
      ['reason:bundler.unbundled.env'], REPORT.unbundled)
  else
    boot = CONTEXT.boot
    boot[:inherited].each_value { |value| value.freeze if value }
    boot[:inherited].freeze
    boot.freeze
    intent = import 'intent'
    intent.defer { |observation, exception| call(boot, observation, exception) }
  end
rescue StandardError, ScriptError => error
  failed(error)
end
