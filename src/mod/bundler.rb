# ruby-version-min: 1.8.7

MEMFD = import 'memfd'
ENV_PREFIX = 'DD_INTERNAL_RUBY_INJECTOR_'

class << self
  def status
    require!

    {
      :rubygems => Gem::VERSION,
      :gem_path => Gem.path,
      :version => Bundler::VERSION,
      :simulate_version => Bundler.settings[:simulate_version],
      :gemfile => (Bundler.default_gemfile rescue nil),
      :gemdeps => gemdeps_path,
      :lockfile => (Bundler.default_lockfile rescue nil),
      :bundled => Bundler::SharedHelpers.in_bundle?,
      :locked => (Bundler.default_lockfile.exist? rescue nil),
      :frozen => Bundler.frozen_bundle?,
      :deployment => Bundler.settings[:deployment],
      :root => (Bundler.root rescue nil),
      :bundle_path => (Bundler.bundle_path rescue nil),
      :use_system_gems => Bundler.settings.path.use_system_gems?,
      :home => (Bundler.home rescue nil),
      :install_path => (Bundler.install_path rescue nil),
      :app_config_path => (Bundler.app_config_path rescue nil),
      :configuration => ((Bundler.settings.all - %w[gemfile lockfile bin_path]).sort.map { |key| [key, Bundler.settings[key]] } rescue nil),
      :settings => {
        :gem_home => ENV['GEM_HOME'],
        :gem_path => ENV['GEM_PATH'],
        :gemfile => Bundler.settings[:gemfile],
        :deployment => Bundler.settings[:deployment],
        :frozen => Bundler.settings[:frozen],
        :path => Bundler.settings[:path],
        :app_config => Bundler.settings[:app_config],
        :force_ruby_platform => Bundler.settings[:force_ruby_platform],
      },
    }
  end

  def fingerprint(context, evaluation = nil)
    package = context[:inject][:ruby][:package]
    bundler = context[:bundler]
    raise 'Bundler configuration unavailable for caching' unless bundler[:configuration]
    # Comparison only: never Marshal.load bytes received from a descriptor.
    Marshal.dump(cache_value([
      context[:ruby].sort_by { |key, _| key.to_s },
      bundler[:version], bundler[:rubygems], bundler[:configuration],
      bundler[:bundle_path], bundler[:gem_path],
      package.sort_by { |key, _| key.to_s },
      MEMFD.file_content(package[:lockfile]), context[:inject][:ruby][:resolution],
      evaluation,
    ]))
  end

  def evaluation(context)
    import('context').isolate do
      package_home = context[:inject][:ruby][:package][:gem_home]
      require!
      # Bundler loaded from a copy without an installed spec adds no gem home.
      bundler_spec = Gem.loaded_specs['bundler']
      bundler_home = bundler_spec && bundler_spec.base_dir
      Gem.paths = { 'GEM_PATH' => [package_home, context[:bundler][:bundle_path], bundler_home, ENV['GEM_PATH']].compact.join(':') }
      with_resolution_settings do
        builder = Bundler::Dsl.new
        builder.eval_gemfile(context[:bundler][:gemfile])
        signature(builder, builder.to_definition(context[:bundler][:lockfile], {}))
      end
    end
  end

  def with_resolution_settings
    # Preserve the unscoped root before relaxing deployment. Older validators
    # interpret relative temporary paths against Dir.pwd, not Bundler.root.
    path = Bundler.settings.path
    root = path.explicit_path && File.expand_path(path.explicit_path, Bundler.root)
    Bundler.settings.temporary(:deployment => false, :frozen => false,
                               :path => root, 'path.system' => path.system_path) { yield }
  end

  def signature(builder, definition)
    dependencies = builder.dependencies.map do |dependency|
      [dependency.name, dependency.requirement.to_s, dependency.groups,
       dependency.platforms, dependency.autorequire, dependency.should_include?]
    end
    specs = definition.specs.map do |spec|
      # RubyGems can label the same filesystem bytes UTF-8 or binary after loading.
      path = spec.full_gem_path.dup.force_encoding('BINARY')
      [spec.name, spec.version.to_s, spec.platform.to_s, path, spec.source.to_s]
    end.sort
    Marshal.dump([dependencies, specs])
  end

  def activate(payload, context, cached = false)
    require!
    raise 'Bundler is already set up; cannot safely replace its bundle' if Bundler.instance_variable_get(:@setup)
    raise 'Bundler changed since resolution' unless Bundler::VERSION == context[:bundler][:version]
    install!

    @environment = {}
    @applied = {}
    begin
      bundled = context[:bundler]
      @vendored = !bundled[:use_system_gems]
      package_home = context[:inject][:ruby][:package][:gem_home]
      paths = [package_home]
      paths << bundled[:bundle_path] if @vendored
      # Executable wrappers rediscover Bundler even after its code is loaded.
      bundler_spec = Gem.loaded_specs['bundler']
      paths << bundler_spec.base_dir if bundler_spec
      paths = (paths + bundled[:gem_path]).compact.uniq
      set_environment('GEM_PATH', paths.join(File::PATH_SEPARATOR))
      set_environment('GEM_HOME', bundled[:bundle_path]) if @vendored
      Gem.paths = ENV
      set_environment('BUNDLE_GEMFILE', payload[:gemfile_path])

      # RubyGems post-reset hooks can repopulate the old definition.
      # Invalidate after those lookups, before publishing any virtual state.
      Bundler.reset_paths!
      @settings = Bundler.settings
      @payload = Hash[payload.map { |key, value| [key, value.dup.freeze] }].freeze
      @cached = cached
      ENV[ENV_PREFIX + 'ORIGINAL_ENABLED'] = ENV[ENV_PREFIX.chop] ? 'v' + ENV[ENV_PREFIX.chop] : '-'
      set_environment(ENV_PREFIX.chop, 'false')
      ENV[ENV_PREFIX + 'BUNDLE'] = 'true'
      ENV[ENV_PREFIX + 'MEMFD'] = MEMFD.fd && MEMFD.fd.to_s
      ENV.delete(ENV_PREFIX + 'PATCH')
    rescue Exception
      deactivate!
      raise
    end
  end

  def active?
    return false unless @payload

    File.expand_path(Bundler::SharedHelpers.default_gemfile.to_s) == @payload[:gemfile_path] &&
      File.expand_path(Bundler::SharedHelpers.default_lockfile.to_s) == @payload[:lockfile_path]
  rescue StandardError
    false
  end

  def session?
    !!@payload
  end

  def cached?
    !!@cached && active?
  end

  def restoration_pending?
    %w[ORIGINAL_ENABLED ORIGINAL_GEM_HOME ORIGINAL_GEM_PATH].any? { |name| ENV.key?(ENV_PREFIX + name) }
  end

  # RubyGems exports its dependency file before calling setup. A new value
  # matching that export is checked without treating it as explicit; an
  # inherited selection or a different later choice remains authoritative.
  def gemdeps_selection?(inherited)
    gemfile = ENV['BUNDLE_GEMFILE']
    !gemfile.nil? && gemfile != inherited && gemfile == gemdeps_file
  end

  def restore_gemdeps_selection!(inherited)
    ENV.delete('BUNDLE_GEMFILE') if gemdeps_selection?(inherited)
  end

  def overrides?(settings)
    settings.equal?(@settings) && active?
  end

  def current_settings(settings)
    @settings = settings if active?
  end

  def vendored?
    @vendored
  end

  def deactivate!
    @payload = nil
    @cached = nil
    @settings = nil
    MEMFD.close!
    if @environment
      # Setup exports this logical path for descendants independently of SSI.
      @environment.delete('BUNDLE_GEMFILE') if defined?(Bundler) && Bundler.instance_variable_get(:@setup)
      @environment.each do |key, value|
        ENV[key] = value if ENV[key] == @applied[key]
      end
      Gem.paths = ENV
    end
    @environment = @applied = nil
    %w[BUNDLE MEMFD PATCH ORIGINAL_ENABLED ORIGINAL_GEM_HOME APPLIED_GEM_HOME ORIGINAL_GEM_PATH APPLIED_GEM_PATH].each do |key|
      ENV.delete(ENV_PREFIX + key)
    end
  end

  def restore_environment!
    original = ENV.delete(ENV_PREFIX + 'ORIGINAL_ENABLED')
    if original && ENV[ENV_PREFIX.chop] == 'false'
      ENV[ENV_PREFIX.chop] = original == '-' ? nil : original[1..-1]
    end
    changed = false
    %w[GEM_HOME GEM_PATH].each do |key|
      original = ENV.delete(ENV_PREFIX + 'ORIGINAL_' + key)
      applied = ENV.delete(ENV_PREFIX + 'APPLIED_' + key)
      next unless original && applied && ENV[key] == applied

      ENV[key] = original == '-' ? nil : original[1..-1]
      changed = true
    end
    Gem.paths = ENV if changed && defined?(Gem)
  end

  def with_unbundled_environment
    environment, applied = @environment, @applied
    yield
  ensure
    # Bundler restores its pre-block ENV even if reset destroyed our session.
    if environment && !session?
      environment.each { |key, value| ENV[key] = value if ENV[key] == applied[key] }
      deactivate!
      Gem.paths = ENV
    end
  end

  def virtual_file(file)
    return unless active?

    path = File.expand_path(file.to_s)
    return @payload[:gemfile_content].dup if path == @payload[:gemfile_path]
    return @payload[:lockfile_content].dup if path == @payload[:lockfile_path]
  end

  def definition_inputs(lockfile, gemfiles)
    return unless active?
    originals = [@payload[:gemfile_path], @payload[:lockfile_path]]
    inputs = ([lockfile] + Array(gemfiles)).compact.map { |file| File.expand_path(file.to_s) }
    originals unless (inputs & originals).empty?
  end

  def protected_file?(file, originals)
    return false unless file
    path = File.expand_path(file.to_s)
    (originals && originals.include?(path)) ||
      (active? && [@payload[:gemfile_path], @payload[:lockfile_path]].include?(path))
  end

  def prepare_child_environment!
    return unless active?
    rubyopt = ENV['RUBYOPT']
    return unless rubyopt
    match = rubyopt.match(%r{(?:\A|\s)(-r\s*\S*/(?:injector|host_inject|auto_inject)(?:\.rb)?)(?=\s|\z)})
    return unless match

    rest = rubyopt.sub(match[0], ' ').strip
    ENV['RUBYOPT'] = rest.empty? ? match[1] : "#{match[1]} #{rest}"
    ENV.delete('BUNDLER_SETUP')
  end

  private

  # Isolation copies strings independently. Marshal must not encode whether
  # equal values shared an object before crossing that boundary.
  def cache_value(value)
    case value
    when String
      String.new(value)
    when Array
      value.map { |item| cache_value(item) }
    when Hash
      Hash[value.map { |key, item| [cache_value(key), cache_value(item)] }]
    else
      value
    end
  end

  def set_environment(key, value)
    @environment[key] = ENV[key]
    @applied[key] = value.to_s
    if key == 'GEM_PATH' || key == 'GEM_HOME'
      ENV[ENV_PREFIX + 'ORIGINAL_' + key] = ENV[key] ? 'v' + ENV[key] : '-'
      ENV[ENV_PREFIX + 'APPLIED_' + key] = value.to_s
    end
    ENV[key] = value.to_s
  end

  def install!
    return if @installed
    require! 'bundler/cli'
    require! 'bundler/cli/exec'
    patcher = self

    settings_patch = Module.new do
      define_method(:[]) do |name|
        if patcher.overrides?(self)
          return false if name.to_s == 'frozen'
          return false if name.to_s == 'deployment' && patcher.vendored?
          return nil if name.to_s == 'path' && patcher.vendored?
        end
        super(name)
      end
      define_method(:path) do
        if patcher.overrides?(self) && patcher.vendored?
          ::Bundler::Settings::Path.new(nil, true)
        else
          super()
        end
      end
    end
    Bundler::Settings.prepend(settings_patch)

    definition = Bundler::Definition
    writer = definition.method_defined?(:write_lock) || definition.private_method_defined?(:write_lock) ? :write_lock : :lock
    visibility = definition.private_method_defined?(writer) ? :private : :public
    definition_patch = Module.new do
      define_method(:initialize) do |*args|
        # Keep protection with the definition even after the session is reset.
        @datadog_virtual_inputs = patcher.definition_inputs(args[0], args[6])
        super(*args)
      end
      define_method(writer) do |*args|
        return if patcher.protected_file?(args[0], @datadog_virtual_inputs)
        super(*args)
      end
      send(visibility, writer)
    end
    definition.prepend(definition_patch)

    bundler_patch = Module.new do
      define_method(:settings) do
        settings = super()
        patcher.current_settings(settings)
        settings
      end
      define_method(:read_file) do |file|
        patcher.virtual_file(file) || super(file)
      end
      define_method(:reset_paths!) do
        patcher.deactivate! if patcher.session?
        super()
      end
      define_method(:reset!) do
        patcher.deactivate! if patcher.session?
        super()
      end
      define_method(:reset_settings_and_root!) do
        if patcher.session? && !patcher.active?
          patcher.deactivate!
          reset_paths!
        end
        super()
      end
      define_method(:unbundled_env) do
        super().tap do |env|
          env.delete(ENV_PREFIX + 'BUNDLE')
          env.delete(ENV_PREFIX + 'MEMFD')
          env.delete(ENV_PREFIX + 'PATCH')
          env[ENV_PREFIX.chop] = 'false'
          env[ENV_PREFIX + 'UNBUNDLED'] = 'true'
          env.delete(ENV_PREFIX + 'ORIGINAL_ENABLED')
          %w[ORIGINAL_GEM_HOME APPLIED_GEM_HOME ORIGINAL_GEM_PATH APPLIED_GEM_PATH].each { |key| env.delete(ENV_PREFIX + key) }
        end
      end
      define_method(:with_unbundled_env) do |&block|
        patcher.with_unbundled_environment { super(&block) }
      end
      if ::Bundler.respond_to?(:unbundle_env!)
        define_method(:unbundle_env!) do
          patcher.deactivate!
          ENV[ENV_PREFIX.chop] = 'false'
          ENV[ENV_PREFIX + 'UNBUNDLED'] = 'true'
          super()
        end
      end
    end
    Bundler.singleton_class.prepend(bundler_patch)

    environment_patch = Module.new do
      define_method(:set_bundle_environment) do
        result = super()
        patcher.prepare_child_environment!
        result
      end
    end
    Bundler::SharedHelpers.singleton_class.prepend(environment_patch)
    exec_patch = Module.new do
      define_method(:kernel_exec) do |*args|
        if patcher.active?
          patcher.prepare_child_environment!
          MEMFD.preserve_exec!(args)
        end
        super(*args)
      end
    end
    Bundler::CLI::Exec.prepend(exec_patch)
    @installed = true
  end

  def bundler_launcher?
    paths = [$0]

    begin
      if File.respond_to?(:realpath)
        paths << File.realpath($0)
      else
        path = $0
        16.times do
          break unless File.symlink?(path)

          path = File.expand_path(File.readlink(path), File.dirname(path))
        end
        paths << path
      end
    rescue SystemCallError
      # Fall back to the invoked name when the target cannot be resolved.
    end

    paths.any? { |path| File.basename(path) =~ /\Abundler?(?:\d+(?:\.\d+)*)?\z/ }
  end

  def gemdeps_path
    return if ENV['BUNDLE_GEMFILE'] && !ENV['BUNDLE_GEMFILE'].empty?
    gemdeps_file
  end

  def gemdeps_file
    path = ENV['RUBYGEMS_GEMDEPS']
    return if !path || path.empty?
    path = discover_gemdeps if path == '-'
    File.expand_path(path) if path && File.file?(path)
  end

  def discover_gemdeps
    directory = File.expand_path(Dir.pwd)
    names = defined?(Gem::GEM_DEP_FILES) ? Gem::GEM_DEP_FILES : %w[gem.deps.rb gems.rb Gemfile Isolate]
    loop do
      names.each do |name|
        path = File.join(directory, name)
        return path if File.file?(path)
      end
      parent = File.expand_path('..', directory)
      return if parent == directory
      directory = parent
    end
  end

  def require!(feature = 'bundler')
    # require rubygems first, otherwise there may be a per-file mixup between
    # bundler versions (observed: stdlib vs gem home)
    require 'rubygems'

    unless defined?(@bundler_require_path)
      # Bundler can be loaded before the injector: a command-line
      # `-rbundler/setup` runs before RUBYOPT's `-r`, loading through RUBYLIB
      # or a direct executable path registers no gem spec, and Ruby
      # children of a `Bundler.setup` process require `BUNDLER_SETUP` as
      # RubyGems boots. Reuse that root before calling `gem('bundler')`, so
      # RubyGems cannot activate a different version alongside it. Ignore
      # unrelated helpers such as bootsnap/bundler.rb.
      loaded = $LOADED_FEATURES.find do |path|
        path =~ %r{/bundler\.rb\z} &&
          File.file?(File.join(File.dirname(path), 'bundler', 'version.rb'))
      end

      if loaded
        @bundler_require_path = File.dirname(loaded)
        # Register the installed spec for that code, if there is one, so that
        # `Gem.loaded_specs` and later `gem('bundler')` calls agree with it.
        if !Gem.loaded_specs['bundler'] && defined?(Bundler::VERSION)
          root = canonical(@bundler_require_path)
          # Default gems load from the stdlib, or from site_ruby after a
          # RubyGems update, which can leave an older, specless copy behind.
          default_dirs = RbConfig::CONFIG.values_at('rubylibdir', 'sitelibdir').compact.map { |dir| canonical(dir) }
          matching = Gem::Specification.find_all_by_name('bundler', "= #{Bundler::VERSION}").find do |candidate|
            candidate.full_require_paths.any? { |path| canonical(path) == root } ||
              (candidate.respond_to?(:default_gem?) && candidate.default_gem? && default_dirs.include?(root))
          end
          matching.activate if matching
        end
      else
        # RUBYOPT loads the injector before RubyGems' `bundle` wrapper can
        # activate Bundler. Activate it here so later CLI loads use one root.
        version = nil
        if bundler_launcher? && ARGV.first
          argument = ARGV.first
          argument = argument.dup.force_encoding('BINARY') if argument.respond_to?(:force_encoding)
          version = $1 if argument =~ /\A_(.*)_\z/ && Gem::Version.correct?($1)
        end

        version ? gem('bundler', version) : gem('bundler')

        spec = Gem.loaded_specs['bundler']
        @bundler_require_path = spec.full_require_paths.find do |path|
          File.file?(File.join(path, 'bundler.rb'))
        end
      end

      # Default-gem activation does not add full_require_paths to $LOAD_PATH.
      # Keep application requires on the same root as our absolute requires,
      # including when a full copy coexists with Bundler in site_ruby.
      # Bundler's own executable prepends its gem root, so preferring the
      # site_ruby copy instead would only move the conflict to CLI startup.
      if @bundler_require_path && !$LOAD_PATH.include?(@bundler_require_path)
        $LOAD_PATH.unshift(@bundler_require_path)
      end
    end

    if @bundler_require_path
      require File.join(@bundler_require_path, feature)
    else
      require feature
    end
  end

  # `$LOADED_FEATURES` holds resolved paths, while gem specs keep the paths
  # they were installed under, which may go through symlinks.
  def canonical(path)
    File.respond_to?(:realpath) ? File.realpath(path) : File.expand_path(path)
  rescue SystemCallError
    File.expand_path(path)
  end
end
