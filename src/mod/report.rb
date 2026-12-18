# ruby-version-min: 1.8.7
# @type self: singleton(Imports::Report)

CONTEXT = import 'context'

class << self
  def error_type(exception)
    name = if exception.is_a?(CONTEXT::IsolatedError)
             exception.original_class
           elsif exception
             exception.class.name
           end

    # Anonymous module paths contain process-specific addresses, not stable type names.
    return 'unknown' unless name && /\A[A-Z][A-Za-z0-9_]*(?:::[A-Z][A-Za-z0-9_]*)*\z/ =~ name

    String.new(name)
  end

  # RubyGems supplies candidates and requirements independently of its message.
  # A matching version can still be unusable because of its platform or an
  # incomplete installation. Never turn private gem names or paths into tags.
  def error_detail(exception)
    if defined?(Gem::MissingSpecVersionError) && exception.is_a?(Gem::MissingSpecVersionError)
      matching = exception.specs.select { |spec| exception.requirement.satisfied_by?(spec.version) }
      return 'gem.version_unavailable' if matching.empty?
      return 'gem.platform_mismatch' unless matching.any? { |spec| Gem::Platform.match_spec?(spec) }
      'gem.spec_unusable'
    elsif defined?(Gem::MissingSpecError) && exception.is_a?(Gem::MissingSpecError)
      'gem.spec_missing'
    elsif defined?(Gem::ConflictError) && exception.is_a?(Gem::ConflictError)
      'gem.activation_conflict'
    elsif defined?(Gem::LoadError) && exception.is_a?(Gem::LoadError)
      'gem.load'
    end
  rescue StandardError, ::LoadError
    # Diagnostic access must not replace the failure being reported.
    nil
  end

  def class_of(reason)
    case reason

    # safety
    when nil                             then nil

    # abort reasons
    when /^runtime\./                    then 'incompatible_runtime'
    when /^fs\./                         then 'incompatible_environment'
    when 'rubygems.version'              then 'incompatible_component'
    when 'bundler.version'               then 'incompatible_component'
    when 'bundler.unbundled'             then 'unsupported_binary'
    when 'bundler.active'                then 'incompatible_environment'
    when 'bundler.state'                 then 'incompatible_environment'
    when 'bundler.unlocked'              then 'incompatible_component'
    when 'bundler.vendored'              then 'incompatible_environment'
    when 'bundler.version.simulated'     then 'incompatible_environment'

    # error reasons
    when 'bundler.inject'                then 'incompatible_dependency'

    # fallback
    else                                      'unknown'
    end
  end

  def text_for(reason, value=nil)
    case reason

    # safety
    when nil
      nil

    # abort reasons
    when 'runtime.parser'
      "The Ruby runtime language parser cannot parse the injected code (expected:2.4+ actual:#{value})"
    when 'runtime.version'
      "The Ruby runtime language version is insufficient to execute the injected code (expected:2.6+ actual:#{value})"
    when 'runtime.engine'
      "The Ruby runtime engine (#{value}) is not compatible"
    when 'runtime.forkless'
      'The Ruby runtime does not support forking'
    when 'rubygems.version'
      "The Ruby runtime 'rubygems' component version in use is out of range (expected:[3.4+,<5.0] actual:#{value})"
    when 'bundler.version'
      "The Ruby runtime 'bundler' component version in use is out of range (expected:[2.4+,<5.0] actual:#{value})"
    when 'bundler.version.simulated'
      "Bundler is configured to simulate an incompatible version (expected:<5.0 actual:#{value})"
    when 'bundler.unbundled'
      'The Ruby process is not running in a bundle (no Gemfile found)'
    when 'bundler.active'
      'Bundler has already set up or restricted this process'
    when 'bundler.state'
      'Bundler state cannot be qualified for replacing the selected bundle'
    when 'bundler.unlocked'
      'The Ruby process has no dependency lock (no Gemfile.lock found)'
    when 'bundler.vendored'
      'Bundler is configured to ignore gems out of the vendored path'
    when 'fs.readonly'
      'The Gemfile directory is read-only'

    # error reasons
    when 'bundler.inject'
      'A dependency was found to be incompatible'

    # fallback
    else
      "Reason: '#{reason}'"
    end
  end

  def aborted(result)
    reason_class = result.size == 1 ? class_of(result.fetch(0)[:reason]) : 'multiple_reasons'
    reason_text = result.map { |r| text_for(r[:reason], r[:value]) }.compact.join(', ')

    { :result => 'abort', :result_reason => reason_text, :result_class => reason_class }
  end

  def cached
    { :result => 'success', :result_reason => 'Successfully reused previous datadog injection', :result_class => 'success_cached' }
  end

  def errored(err)
    { :result => 'error', :result_reason => text_for(err), :result_class => class_of(err) }
  end

  def raised(exc)
    { :result => 'error', :result_reason => 'An internal exception was caught during injection', :result_class => 'internal_error' }
  end

  def completed(injected)
    { :result => 'success', :result_reason => 'Successfully configured datadog for injection', :result_class => 'success' }
  end
end
