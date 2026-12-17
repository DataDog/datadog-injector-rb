# ruby-version-min: 1.8.7

class << self
  def entry(status)
    result = []

    if status[:inject][:ruby][:selection_required]
      boot = status[:boot]
      if boot[:bundler_setup_marker] || boot[:bundler_rubygems_replaced]
        result << { :name => 'bundler.setup', :reason => 'bundler.active' }
      end
      if !boot[:bundler_state_known] || boot[:bundler_spec_sources]
        result << { :name => 'bundler.state', :reason => 'bundler.state' }
      end
    end

    if !status[:inject][:ruby][:force]['ruby.version'] && lower(status[:ruby][:version], 2, 4)
      result << { :name => 'ruby.version', :reason => 'runtime.parser', :value => status[:ruby][:version] }
    end

    if !status[:inject][:ruby][:force]['ruby.version'] && lower(status[:ruby][:version], 2, 6)
      result << { :name => 'ruby.version', :reason => 'runtime.version', :value => status[:ruby][:version] }
    end

    if !status[:inject][:ruby][:force]['ruby.version'] && status[:ruby][:prerelease]
      result << { :name => 'ruby.version', :reason => 'runtime.version', :value => status[:ruby][:version] }
    end

    if !status[:inject][:ruby][:force]['ruby.version'] && min(status[:ruby][:version], 4, 1, 0)
      result << { :name => 'ruby.version', :reason => 'runtime.version', :value => status[:ruby][:version] }
    end

    if !status[:inject][:ruby][:force]['ruby.engine'] && status[:ruby][:engine] != 'ruby'
      result << { :name => 'ruby.engine', :reason => 'runtime.engine', :value => status[:ruby][:engine] }
    end

    if !status[:inject][:ruby][:force]['runtime.fork'] && !status[:runtime][:fork]
      result << { :name => 'runtime.fork', :reason => 'runtime.forkless' }
    end

    result
  end

  def intent(observation)
    case observation
    when :unrequested
      [{ :name => 'bundler.requested', :reason => 'bundler.unrequested' }]
    when :inline
      [{ :name => 'bundler.inline', :reason => 'bundler.inline' }]
    when :unsupported
      [{ :name => 'runtime.observer', :reason => 'runtime.observer' }]
    when :interrupted
      [{ :name => 'bundler.preparation', :reason => 'bundler.state' }]
    else
      []
    end
  end

  def call(status)
    result = entry(status)

    if !status[:inject][:ruby][:force]['rubygems.version'] && lower(status[:bundler][:rubygems], 3, 4, 0)
      result << { :name => 'rubygems.version', :reason => 'rubygems.version', :value => status[:bundler][:rubygems] }
    end

    if !status[:inject][:ruby][:force]['bundler.version'] && lower(status[:bundler][:version], 2, 4, 0)
      result << { :name => 'bundler.version', :reason => 'bundler.version', :value => status[:bundler][:version] }
    end

    if !status[:inject][:ruby][:force]['rubygems.version'] && min(status[:bundler][:rubygems], 5, 0, 0)
      result << { :name => 'rubygems.version', :reason => 'rubygems.version', :value => status[:bundler][:rubygems] }
    end

    if !status[:inject][:ruby][:force]['bundler.version'] && min(status[:bundler][:version], 5, 0, 0)
      result << { :name => 'bundler.version', :reason => 'bundler.version', :value => status[:bundler][:version] }
    end

    if !status[:inject][:ruby][:force]['bundler.version.simulated'] && min(status[:bundler][:simulate_version], 5, 0, 0)
      result << { :name => 'bundler.version.simulated', :reason => 'bundler.version.simulated', :value => status[:bundler][:simulate_version] }
    end

    if !status[:inject][:ruby][:force]['bundler.bundled'] && !status[:bundler][:bundled]
      result << { :name => 'bundler.bundled', :reason => 'bundler.unbundled.gemfile' }
    end

    if !status[:inject][:ruby][:force]['bundler.locked'] && !status[:bundler][:locked]
      result << { :name => 'bundler.locked', :reason => 'bundler.unlocked' }
    end

    if status[:inject][:ruby][:selection_required] && status[:bundler][:gemdeps] && status[:bundler][:gemdeps] != status[:bundler][:gemfile].to_s
      result << { :name => 'bundler.gemdeps', :reason => 'bundler.gemdeps' }
    end

    result unless result.empty?
  end

  def lower(str, exp_maj, exp_min=0, exp_patch=0)
    act_maj, act_min, act_patch = str.to_s.split('.').take(3).map(&:to_i)

    act_maj   ||= 0
    act_min   ||= 0
    act_patch ||= 0

    return true if act_maj < exp_maj
    return true if act_maj == exp_maj && act_min < exp_min
    return true if act_maj == exp_maj && act_min == exp_min && act_patch < exp_patch

    false
  end

  def min(str, exp_maj, exp_min=0, exp_patch=0)
    act_maj, act_min, act_patch = str.to_s.split('.').take(3).map(&:to_i)

    act_maj   ||= 0
    act_min   ||= 0
    act_patch ||= 0

    return true if act_maj > exp_maj
    return true if act_maj == exp_maj && act_min > exp_min
    return true if act_maj == exp_maj && act_min == exp_min && act_patch >= exp_patch

    false
  end
end
