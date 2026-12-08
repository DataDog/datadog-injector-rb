# ruby-version-min: 1.8.7
# @type self: singleton(InjectorScope)

LOG = import 'log'
CONTEXT = import 'context'
BUNDLER = import 'bundler'
REPORT = import 'report'

module Patch
  module Injector
    # Custom exceptions for granular error reporting
    class InjectionError < StandardError
      # @dynamic cause
      attr_reader :cause

      def initialize(message, cause = nil)
        super(message)

        @cause = cause
      end
    end

    class ResolutionError < InjectionError; end
    class GemfileWriteError < InjectionError; end
    class LockfileWriteError < InjectionError; end
    class GemfileEvalError < InjectionError; end
    class GemfileInjectError < InjectionError; end

    def build_gem_lines(conservative_versioning)
      @deps.zip(super.split("\n")).map do |dependency, line|
        dependency.force_ruby_platform ? "#{line}, force_ruby_platform: true" : line
      end.join("\n")
    end
    private :build_gem_lines

    # - https://github.com/rubygems/rubygems/blob/v3.3.26/bundler/lib/bundler/injector.rb#L25
    # - https://github.com/rubygems/rubygems/blob/v3.5.6/bundler/lib/bundler/injector.rb#L25
    # - https://github.com/rubygems/rubygems/blob/v3.6.9/bundler/lib/bundler/injector.rb#L25
    def inject(gemfile_path, lockfile_path, package_locked = nil, package_lockfile = nil)
      # TODO: Bundler.definition is side-effectful
      # TODO: also it does not uses gempfile_path: report upstream?
      # Bundler.definition.ensure_equivalent_gemfile_and_lockfile(true)

      # Deployment supplies an implicit vendor/bundle path. Preserve Bundler's
      # selected path root, without its Ruby scope, before relaxing deployment.
      path = Bundler.settings.path
      # Older Bundler validates temporary relative paths against Dir.pwd.
      # Configured bundle roots are relative to the Gemfile, not the caller.
      root = path.explicit_path && File.expand_path(path.explicit_path, Bundler.root)
      Bundler.settings.temporary(:deployment => false, :frozen => false,
                                 :path => root, 'path.system' => path.system_path) do
        builder = Bundler::Dsl.new

        # Gemfile original contents: read, parse, evaluate
        begin
          builder.eval_gemfile(gemfile_path)
        rescue StandardError => e
          raise GemfileEvalError.new("Failed to evaluate original gemfile contents", e)
        end

        # Filter out dependencies already provided by the application. Keep the
        # Datadog root so Bundler applies the single-step require option.
        begin
          original_definition = builder.to_definition(lockfile_path, {})
          app_specs = begin
                        original_definition.specs
                      rescue Bundler::GemNotFound
                        # Installed variants take precedence when available. Otherwise,
                        # inspect the active lock graph without requiring installed gems.
                        resolved = original_definition.resolve
                        requested = original_definition.requested_dependencies

                        # SpecSet#for changed its second argument in Bundler 2.6.
                        if Gem::Requirement.new('< 2.6').satisfied_by? Gem::Version.new(Bundler::VERSION)
                          resolved.for(requested, false, [Bundler.local_platform])
                        else
                          resolved.for(requested, [Bundler.local_platform])
                        end
                      end
          app_spec_names = app_specs.map { |spec| spec.name }
        rescue StandardError => e
          raise ResolutionError.new("Failed to resolve original gemfile", e)
        end

        @deps.reject! do |dependency|
          builder.dependencies.any? { |dep| dep.name == dependency.name } ||
            dependency.name != 'datadog' && app_spec_names.include?(dependency.name)
        end

        # Inject remaining dependencies into Gemfile
        #
        # Aborts if a gem is added twice.
        #
        # `INJECTED_GEMS` is a magic value:
        # - https://github.com/ruby/rubygems/blob/v3.6.9/bundler/lib/bundler/injector.rb#L5
        # - https://github.com/ruby/rubygems/blob/v3.6.9/bundler/lib/bundler/dsl.rb#L272
        #
        # `build_gem_lines` receives `false` to sidestep conservative
        # versioning, it'll be enforced later.
        begin
          builder.eval_gemfile(Bundler::Injector::INJECTED_GEMS, build_gem_lines(false)) if @deps.any?
        rescue StandardError => e
          raise GemfileInjectError.new("Failed to inject gems into original gemfile", e)
        end

        @definition = builder.to_definition(lockfile_path, {})

        # Perform resolution, ensuring either a valid dependency set or a bail-out
        #
        # This will use the exact current configuration, including groups and such.
        #
        # Aborts when gems are incompatible
        begin
          # TODO: resolve only locally once we're confident (negative condition
          # is a bit ugly but the whole condition is due to be removed)
          if ENV['DD_INTERNAL_RUBY_INJECTOR_RESOLUTION'] != 'remote'
            # SourceList#local_only! appears to exist consistently so far
            # - https://github.com/ruby/rubygems/blob/v3.4.0/bundler/lib/bundler/source_list.rb#L143
            # - https://github.com/ruby/rubygems/blob/v4.0.4/bundler/lib/bundler/source_list.rb#L121
            # Definition#sources went public on 3.5.23
            # - https://github.com/ruby/rubygems/commit/0d1252078053879ebc8a69abc243397af46f218a
            @definition.send(:sources).local_only!
            @definition.resolve
          else
            # Remote resolution with local preference saw many iterations:
            # - SourceList#prefer_local! appeared on 2.6.4, ultimately replacing Definition#prefer_local!
            #   https://github.com/ruby/rubygems/commit/209b93ad3679edb79585f831ac4b0046b045ce49
            #   https://github.com/ruby/rubygems/commit/3df86cd9c640655ec6ec85c1a2280621b56e7b77
            #   https://github.com/ruby/rubygems/commit/c034f30aa925748cda0967c13e31e25fa73bc5f1
            # - Definition#prefer_local! appeared on 2.5.11, dropping Definition#resolution_mode=
            #   https://github.com/ruby/rubygems/commit/639f0b72f40979b552b4bae44a122cfd176115aa
            #   https://github.com/ruby/rubygems/commit/bed579a49a554b8b205d2b0b5b1e85d356636c2c
            # - Definition#resolution_mode= appeared on 2.4.4, replacing Definition#resolve_prefering_local!
            #   https://github.com/ruby/rubygems/commit/47136c6b97c3385a4aea12f0eb0af1ba864f1924
            #   https://github.com/ruby/rubygems/commit/f8333a735d4c1226261db6d457261567f1021aaa
            # - Definition#resolve_prefering_local! appeared on 2.3.20
            #   https://github.com/ruby/rubygems/commit/f0d6d4c57e68b8d6db8c6b979db2866d419c59bd
            #   https://github.com/ruby/rubygems/commit/9bc5ebeb95204ecfb73e0f5a6181e37742563a4a
            if Gem::Requirement.new('< 2.4.4').satisfied_by? Gem::Version.new(Bundler::VERSION)
              @definition.resolve_prefering_local!
            elsif Gem::Requirement.new('< 2.5.11').satisfied_by? Gem::Version.new(Bundler::VERSION)
              @definition.resolution_mode = { 'prefer-local' => true }
              @definition.resolve_remotely!
            elsif Gem::Requirement.new('< 2.6.4').satisfied_by? Gem::Version.new(Bundler::VERSION)
              @definition.prefer_local!
              @definition.resolve_remotely!
            else
              @definition.send(:sources).prefer_local!
              @definition.resolve_remotely!
            end
          end
        rescue StandardError => e
          raise ResolutionError.new("Failed to resolve injected gemfile", e)
        end

        # Append injected gem lines to Gemfile on disk
        #
        # Like Bundler's own injector, only when there is something to inject:
        # reselecting with a generated Gemfile finds every gem already there,
        # and an empty append still adds a blank separator each time.
        begin
          append_to(gemfile_path, build_gem_lines(@options[:conservative_versioning])) if @deps.any?
        rescue StandardError => e
          raise GemfileWriteError.new("Failed to append to gemfile", e)
        end

        # Dump dependency resolution as a lockfile on disk
        begin
          register_package_checksums(package_locked, package_lockfile)

          # Definition#lock changed signature on 2.5.6
          # - https://github.com/ruby/rubygems/commit/2e282343a88db4373bbecead5ece293b5802526c
          # - https://github.com/ruby/rubygems/commit/7f801a3ff424ac6ac91f68ad988df5b78cebf99b
          if Gem::Requirement.new('< 2.5.6').satisfied_by? Gem::Version.new(Bundler::VERSION)
            @definition.lock(lockfile_path)
          else
            @definition.lock
          end
        rescue StandardError => e
          raise LockfileWriteError.new("Failed to write new lockfile", e)
        end

        # Invalidate Bundler.definition
        # TODO: may be unneeded since it is now uncalled in this implementation
        Bundler.reset_paths!

        # Return injected dependencies
        @deps
      end
    end

    private

    def register_package_checksums(package_locked, package_lockfile)
      return unless @definition.respond_to?(:locked_checksums) && @definition.locked_checksums

      unless package_locked && package_locked.respond_to?(:checksums) && package_locked.checksums
        raise "Package lockfile does not contain checksums"
      end

      package_specs = {} #: Hash[String, untyped]
      package_locked.specs.each { |spec| package_specs[spec.lock_name] = spec }

      injected_names = {} #: Hash[String, bool]
      @deps.each { |dependency| injected_names[dependency.name] = true }

      @definition.resolve.each do |resolved_spec|
        next unless injected_names.key?(resolved_spec.name)
        next unless resolved_spec.source.respond_to?(:checksum_store)

        resolved_store = resolved_spec.source.checksum_store
        package_spec = package_specs[resolved_spec.lock_name]
        raise "Missing packaged specification #{resolved_spec.lock_name}" unless package_spec

        package_store = package_spec.source.checksum_store
        entry = package_store.to_lock(package_spec)
        encoded = entry[package_spec.lock_name.length..-1].to_s.strip
        raise "Missing packaged checksum #{package_spec.lock_name}" if encoded.empty?

        encoded.split(',').each do |value|
          checksum = Bundler::Checksum.from_lock(value, package_lockfile)
          resolved_store.register(resolved_spec, checksum)
        end
      end
    end
  end
end

class Err
  # @dynamic code, message, cause
  attr_reader :code, :message, :cause

  def initialize(code, e)
    @code = code
    @message = e.message
    @cause = if e.respond_to?(:cause) && (cause = e.cause)
               "(#{cause.class}): #{cause.message}"
             end
  end

  def to_s
    @code
  end

  def inspect
    @cause ? "#{@code}: #{@message} [caused by: #{@cause}]" : "#{@code}: #{@message}"
  end

  def to_a
    [code, message, cause]
  end
end

class << self
  def call(context)
    # Recheck at the mutation boundary as well as reporting the boot facts
    # through the context guard. Direct callers must not replace live state.
    boot = CONTEXT.boot
    if !boot[:bundler_state_known] || boot[:bundler_setup_marker] ||
        boot[:bundler_rubygems_replaced] || boot[:bundler_spec_sources]
      raise 'Bundler selection cannot be replaced in this process'
    end

    LOG.info { "injector:call context:#{context}" }

    # TODO: check if nested injection (maybe very early too)
    # TODO: check if injection already performed

    package_gem_home = context[:inject][:ruby][:package][:gem_home]
    package_lockfile = context[:inject][:ruby][:package][:lockfile]

    # determine output paths
    out = context[:fs][:target]

    # TODO: hash path + content to detect changes
    datadog_gemfile  = File.join(out, 'datadog.gemfile')
    datadog_lockfile = File.join(out, 'datadog.gemfile.lock')

    # pinpoint app gemfile and lockfile
    app_gemfile, app_lockfile = sources(context, datadog_gemfile)

    # Other processes may be using the generated files. Prepare private
    # copies and rename them into place, so that none sees them partly written.
    # @type var staged_gemfile: String?
    # @type var staged_lockfile: String?
    staged_gemfile  = "#{datadog_gemfile}.#{Process.pid}.#{Random.new_seed.to_s(36)}"
    staged_lockfile = "#{staged_gemfile}.lock"

    # TODO: capture stdout+stderr
    gemfile, err, msg, cause, error_type = CONTEXT.isolate do
      # Select Bundler before replacing discovery paths: its installed version
      # need not be RubyGems' default, nor live in the app or injector bundle.
      BUNDLER.send(:require!)
      # Bundler loaded from a copy without an installed spec adds no gem home.
      bundler_spec = Gem.loaded_specs['bundler']
      bundler_gem_home = bundler_spec && bundler_spec.base_dir
      Gem.paths = { 'GEM_PATH' => [package_gem_home, context[:bundler][:bundle_path], bundler_gem_home, ENV['GEM_PATH']].compact.join(':') }

      # TODO: this could be gathered in context
      # list gems packaged for injection
      package_locked = Bundler::LockfileParser.new(Bundler.read_file(package_lockfile))

      begin
        File.write(staged_gemfile, File.read(app_gemfile))
        File.write(staged_lockfile, File.read(app_lockfile))
      rescue StandardError => e
        # Return through the isolation envelope, rather than unwinding the child process.
        next failure('fs.write', e)
      end

      gems = package_locked.specs.map { |spec| Bundler::Dependency.new(spec.name, spec.version.to_s, options_for(spec)) }.uniq

      # TODO: this implementation hits sources to build a stable and consistent dependency graph but we only want to ever use local gems
      injector = Bundler::Injector.new(gems)
      injector.singleton_class.prepend(Patch::Injector)

      failed = begin
        injector.inject(
          Pathname.new(staged_gemfile),
          Pathname.new(staged_lockfile),
          package_locked,
          package_lockfile
        )

        nil
      rescue Patch::Injector::GemfileEvalError => e
        failure('bundler.inject.gemfile.eval', e)
      rescue Patch::Injector::GemfileInjectError => e
        failure('bundler.inject.gemfile.inject', e)
      rescue Patch::Injector::ResolutionError => e
        failure('bundler.inject.resolve', e)
      rescue Patch::Injector::GemfileWriteError => e
        failure('bundler.inject.gemfile.write', e)
      rescue Patch::Injector::LockfileWriteError => e
        failure('bundler.inject.lockfile.write', e)
      rescue Patch::Injector::InjectionError => e
        failure('bundler.inject', e)
      rescue StandardError => e
        failure('bundler.inject.unknown', e)
      end
      next failed if failed

      begin
        # Bundler reads a Gemfile before its lockfile. Publishing the lockfile
        # first means a reader never pairs the new Gemfile with an old lock.
        publish(staged_lockfile, datadog_lockfile)
        publish(staged_gemfile, datadog_gemfile)
      rescue StandardError => e
        next failure('fs.write', e)
      end

      [datadog_gemfile, nil]
    end

    ENV['DD_INTERNAL_RUBY_INJECTOR'] = 'false'

    if err
      LOG.debug { "injector:error code:#{err} msg:#{msg.inspect} cause:#{cause.inspect}"}
      return [nil, err, error_type]
    end

    return [false, nil] unless gemfile

    # Detect vendored or deployment mode.
    #
    # Vendored mode: BUNDLE_PATH is set (via env, .bundle/config, etc.),
    # causing Bundler to install and load gems from that specific directory
    # rather than the system gem path. This is the general case.
    #
    # Deployment mode: BUNDLE_DEPLOYMENT is set, which implies vendored mode
    # (Bundler defaults BUNDLE_PATH to "vendor/bundle") and additionally
    # freezes the Gemfile and lockfile.
    #
    # Vendored is checked last so it takes precedence: when both are set,
    # the explicit BUNDLE_PATH matters more than the deployment default.
    mode = :deployment if context[:bundler][:deployment]
    mode = :vendored if context[:bundler][:settings][:path]

    # In vendored or deployment mode, Bundler restricts gem loading to the
    # bundle path. The injected gems live in the package gem home, not in
    # the app's bundle path, so we must:
    #
    # 1. Set GEM_PATH to include both the package gem home (where injected
    #    gems are installed) and the app's bundle path (where app gems are
    #    installed), so RubyGems can find gems from both locations.
    #
    # 2. Set GEM_HOME to the app's bundle path so that any gem installation
    #    goes to the expected location.
    #
    # 3. Patch Bundler settings (via BUNDLER.patch!) to neutralize the
    #    deployment flag and the path setting, preventing Bundler from
    #    complaining about gemfile/lockfile changes or restricting gem
    #    activation to only the bundle path. See bundler.rb patch! for
    #    details on what gets patched.
    #
    # 4. Persist the mode and paths in DD_INTERNAL_RUBY_INJECTOR_PATCH so
    #    that child processes (e.g. via `bundle exec`) can re-apply the
    #    patch. See main.rb's re-entry path.
    if mode == :deployment || mode == :vendored
      # Keep the same Bundler discoverable to RubyGems' executable wrapper.
      BUNDLER.send(:require!)
      bundler_spec = Gem.loaded_specs['bundler']
      bundler_gem_home = bundler_spec && bundler_spec.base_dir
      app_bundle_path = context[:bundler][:bundle_path]

      ENV['DD_INTERNAL_RUBY_INJECTOR_PATCH'] = "mode=#{mode},path=#{package_gem_home}:#{app_bundle_path}"

      # Reset RubyGems' in-memory path state so gems from both locations are
      # discoverable in the current process. Gem.paths= calls clear_paths and
      # builds a new PathSupport from ENV.to_hash merged with the given hash.
      # PathSupport#split_gem_path splits GEM_PATH, appends GEM_HOME, and
      # deduplicates. Note: Gem.paths= does NOT modify ENV — it only sets
      # the in-memory @paths and updates Gem::Specification.dirs.
      Gem.paths = { 'GEM_PATH' => [package_gem_home, app_bundle_path, bundler_gem_home].compact.join(':') }

      # Persist the fully resolved Gem.path to ENV for child processes.
      # Gem.path may include additional entries beyond what we explicitly set
      # (e.g. the current GEM_HOME appended by PathSupport), so we read it
      # back rather than recomputing it.
      ENV['GEM_PATH'] = Gem.path.join(File::PATH_SEPARATOR)

      # Export the home for child VMs and refresh this VM before the Bundler
      # patch derives its bundle path from Gem.dir.
      ENV['GEM_HOME'] = app_bundle_path
      Gem.paths = { 'GEM_HOME' => ENV['GEM_HOME'], 'GEM_PATH' => ENV['GEM_PATH'] }

      BUNDLER.patch!
    else
      # Non-vendored mode: Bundler uses system gems (no BUNDLE_PATH set),
      # so we only need to prepend the package gem home to the existing
      # GEM_PATH. No GEM_HOME override is needed (system default is fine),
      # and no Bundler settings patch is needed since there are no
      # deployment/path restrictions to neutralize.
      Gem.paths = { 'GEM_PATH' => "#{package_gem_home}:#{Gem.path.join(File::PATH_SEPARATOR)}" }
      ENV['GEM_PATH'] = Gem.path.join(File::PATH_SEPARATOR)
    end

    ENV['BUNDLE_GEMFILE'] = gemfile
    ENV['DD_INTERNAL_RUBY_INJECTOR_APP_GEMFILE'] = app_gemfile.to_s
    ENV['DD_INTERNAL_RUBY_INJECTOR_APP_LOCKFILE'] = app_lockfile.to_s
    # Gem.paths refreshes can run post_reset hooks which read the old definition.
    # Invalidate after those lookups, before the caller consumes the new bundle.
    if Object.const_defined?(:Bundler) && !Object.autoload?(:Bundler) && Bundler.respond_to?(:reset_paths!)
      Bundler.reset_paths!
    end

    [true, nil]
  ensure
    # Only a failed or interrupted preparation leaves its private copies.
    [staged_gemfile, staged_lockfile].each { |path| File.unlink(path) if path && File.file?(path) }
  end

  # A process inheriting the generated bundle has it as its own Gemfile.
  # Generate from the application files it was derived from, recorded along
  # with it: copying the generated Gemfile would append to it again.
  def sources(context, generated)
    gemfile = ENV['DD_INTERNAL_RUBY_INJECTOR_APP_GEMFILE']
    lockfile = ENV['DD_INTERNAL_RUBY_INJECTOR_APP_LOCKFILE']
    if gemfile && lockfile && context[:bundler][:gemfile].to_s == generated &&
        File.join(File.dirname(gemfile), 'datadog.gemfile') == generated
      [gemfile, lockfile]
    else
      [context[:bundler][:gemfile], context[:bundler][:lockfile]]
    end
  end
  private :sources

  # Replace generated files by renaming, and only when they change: other
  # processes may be reading them.
  def publish(staged, path)
    if File.file?(path) && File.binread(path) == File.binread(staged)
      File.unlink(staged)
    else
      File.rename(staged, path)
    end
  end
  private :publish

  def options_for(spec)
    options = {} #: Hash[String, bool | String]
    options['force_ruby_platform'] = true if spec.platform == Gem::Platform::RUBY
    options['require'] = 'datadog/single_step_instrument' if spec.name == 'datadog'
    options
  end

  def failure(reason, exception)
    error = Err.new(reason, exception)
    type = REPORT.error_type(original_exception(exception))
    [nil, error.code, error.message, error.cause, type]
  end
  private :failure

  def original_exception(exception)
    exception.is_a?(Patch::Injector::InjectionError) ? exception.cause : exception
  end
  private :original_exception
end
