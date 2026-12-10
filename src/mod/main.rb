# ruby-version-min: 1.8.7

# Main module
#
# This module gets evaluated immediately

telemetry = import 'telemetry'
process = import 'process'

# Emit start immediately
telemetry.emit([{ :name => 'library_entrypoint.start' }])

log = import 'log'
report = import 'report'
bundler = import 'bundler'

# TODO: config

# stage 1: gather context
context = import 'context'

context_status = if ENV['DD_INTERNAL_RUBY_INJECTOR_UNBUNDLED'] == 'true'
                   log.info { 'inject:abort reason:bundler.unbundled.env' }
                   telemetry.emit([
                     { :name => 'library_entrypoint.abort', :tags => ['reason:bundler.unbundled.env'] },
                   ], { :result => report.unbundled })
                   nil
                 else
                   begin
                     boot = context.boot
                     cache_expected = boot[:inherited][:injector] == 'false' && ENV['DD_INTERNAL_RUBY_INJECTOR_BUNDLE'] == 'true'
                     status = if Process.respond_to?(:fork) && (bundler.restoration_pending? || bundler.session?)
                                context.isolate do
                                  bundler.deactivate! if bundler.session?
                                  bundler.restore_environment!
                                  context.eval(boot)
                                end
                              else
                                context.eval(boot)
                              end
                     status[:boot] = boot
                     status[:inject][:ruby][:selection_required] = true if cache_expected
                     status
                   rescue StandardError => e
                     log.info { "inject:fatal at:context exc:#{e.class.name},#{e.message.inspect},#{e.backtrace.first.inspect}" }

                     telemetry.emit([
                       { :name => 'library_entrypoint.error', :tags => ["reason:exc.fatal", "error_type:#{report.error_type(e)}"] },
                     ], { :result => report.raised(e) })

                     nil # NOOP: falls through to end
                   end
                 end

unless context_status.nil?
  # stage 2: check context against requirements

  log.info { "context: #{context_status.merge(:bundler => context_status[:bundler].reject { |key, _| key == :configuration }).inspect}" }

  guard = import 'guard'

  result = begin
             guard.call(context_status)
           rescue StandardError => e
             log.info { "inject:fatal at:guard exc:#{e.class.name},#{e.message.inspect},#{e.backtrace.first.inspect}" }

             telemetry.emit([
               { :name => 'library_entrypoint.error', :tags => ["reason:exc.fatal", "error_type:#{report.error_type(e)}"] },
             ], { :result => report.raised(e) })

             :exc
           end

  case result
  when :exc
    # NOOP, falls through to end
  when Array
    log.info { "guard:call result:#{result.inspect}" }

    tags = result.map { |r| "reason:#{r[:reason]}" }

    telemetry.emit([
      { :name => 'library_entrypoint.abort', :tags => tags },
    ], { :result => report.aborted(result) })

  else
    # stage 3: inject

    log.info { 'inject:proceed' }

    injector = import 'injector'

    if !context_status[:inject][:ruby][:selection_required]
      log.info { 'inject:skip' }

      telemetry.emit([
        { :name => 'library_entrypoint.complete', :tags => ["reason:internal.skip"] },
      ], { :result => report.cached })
    else
      injected, err, error_type = begin
                                   injector.call(context_status)
                                 rescue LoadError, StandardError => e
                                   log.info { "inject:fatal at:injector exc:#{e.class.name},#{e.message.inspect},#{e.backtrace.first.inspect}" }

                                   telemetry.emit([
                                     { :name => 'library_entrypoint.error', :tags => ["reason:exc.fatal", "error_type:#{report.error_type(e)}"] },
                                   ], { :result => report.raised(e) })

                                   [nil, :exc]
                                 end

      case err
      when :exc
        # NOOP, falls through to end
      when String
        log.info { "inject:error err:#{err.inspect}" }

        telemetry.emit([
          { :name => 'library_entrypoint.error', :tags => ["reason:#{err}", "error_type:#{error_type || 'unknown'}"] },
        ], { :result => report.errored(err) })
      else
        log.info { 'inject:complete' }

        telemetry.emit([
          { :name => 'library_entrypoint.complete' },
        ], { :result => bundler.cached? ? report.cached : report.completed(injected) })
      end
    end
  end
end
