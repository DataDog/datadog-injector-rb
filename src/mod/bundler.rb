# ruby-version-min: 1.8.7

class << self
  def status
    require!

    {
      :rubygems                => Gem::VERSION,
      :gem_path                => Gem.path,
      :version                 => Bundler::VERSION,
      :simulate_version        => Bundler.settings[:simulate_version],
      :gemfile                 => (Bundler.default_gemfile rescue nil),
      :lockfile                => (Bundler.default_lockfile rescue nil),
      :bundled                 => Bundler::SharedHelpers.in_bundle?,
      :locked                  => (Bundler.default_lockfile.exist? rescue nil),
      :frozen                  => Bundler.frozen_bundle?,
      :deployment              => Bundler.settings[:deployment],
      :root                    => (Bundler.root rescue nil),
      :bundle_path             => (Bundler.bundle_path rescue nil),
      :use_system_gems         => (Bundler.settings.path.use_system_gems? rescue nil),
      :home                    => (Bundler.home rescue nil),
      :install_path            => (Bundler.install_path rescue nil),
      :app_config_path         => (Bundler.app_config_path rescue nil),
      :settings => {
        :gem_home                => ENV['GEM_HOME'],
        :gem_path                => ENV['GEM_PATH'],
        :gemfile                 => Bundler.settings[:gemfile],
        :deployment              => Bundler.settings[:deployment],
        :frozen                  => Bundler.settings[:frozen],
        :path                    => Bundler.settings[:path],
        :app_config              => Bundler.settings[:app_config],
        :force_ruby_platform     => Bundler.settings[:force_ruby_platform],
      },
    }
  end

  def patch!
    require!

    # Patch Bundler::Settings to neutralize deployment and vendored mode
    # restrictions so that Bundler doesn't complain about gemfile/lockfile
    # changes made by the injector or restrict gem activation.
    #
    # Two things need patching:
    #
    # 1. Settings#[] — intercepted for :deployment and :path.
    #
    #    :deployment (BOOL_KEYS) is returned as false so Bundler doesn't
    #    enforce frozen gemfile/lockfile checks at runtime.
    #
    #    :path (STRING_KEYS) is returned as nil so any direct readers
    #    (e.g. Bundler.settings[:path]) see no explicit path configured.
    #    However, Settings#[] alone is NOT sufficient for :path because
    #    Settings#path (the method) reads from config hashes directly via
    #    value_for(), bypassing #[]. That's why we also need (2).
    #
    # 2. Settings#path (the method) — overridden to return Path.new(nil, true).
    #
    #    Bundler.bundle_path is derived from settings.path via
    #    Bundler.configured_bundle_path. The original Settings#path iterates
    #    over config levels (temporary, local, env, global) using value_for()
    #    to find the "path" setting, and falls back to "vendor/bundle" when
    #    deployment mode is on:
    #
    #    - https://github.com/ruby/rubygems/blob/v3.6.2/bundler/lib/bundler/settings.rb#L252-L265
    #
    #    By returning Path.new(nil, true) (no explicit_path, system_path=true),
    #    Path#use_system_gems? returns true, and Path#base_path falls through
    #    to Bundler.rubygems.gem_dir (i.e. Gem.dir), which is governed by
    #    GEM_HOME/GEM_PATH that we've already set up in injector.rb to include
    #    both the package gem home and the app's bundle path.
    mod = Module.new do
      def [](name)
        return false if name == :deployment
        return nil if name == :path

        super
      end

      def path
        ::Bundler::Settings::Path.new(nil, true)
      end
    end

    ::Bundler::Settings.prepend mod

    patch_environment!
  end

  def patch_environment!
    return if @environment_patched
    # Direct preparation can hand off without loading Bundler in the parent.
    return unless Object.const_defined?(:Bundler) && !Object.autoload?(:Bundler) && Bundler.respond_to?(:reset_paths!)

    # Both `bundle exec` and Bundler.setup prepare the environment for child
    # processes. Let Bundler save the original values for with_unbundled_env,
    # but don't let RubyGems run setup before the child's injector can patch it.
    mod = Module.new do
      def set_bundle_environment
        super.tap do
          injector = %r{(?:\A|\s+)(-r\s*\S+/(?:injector|host_inject|auto_inject)(?:\.rb)?)(?=\s|\z)}.match(ENV['RUBYOPT'])
          if injector
            ENV.delete('BUNDLER_SETUP')
            unless injector.pre_match.empty?
              ENV['RUBYOPT'] = "#{injector[1]} #{injector.pre_match}#{injector.post_match}"
            end
          end
        end
      end
    end

    ::Bundler::SharedHelpers.singleton_class.prepend mod
    @environment_patched = true
  end

  private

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
