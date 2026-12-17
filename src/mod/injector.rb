# ruby-version-min: 1.8.7
# @type self: singleton(InjectorScope)

LOG = import 'log'
CONTEXT = import 'context'
BUNDLER = import 'bundler'
REPORT = import 'report'
MEMFD = import 'memfd'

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
        #
        # When @original_gemfile_content is set, the gemfile content is provided
        # in-memory and eval'd directly, avoiding a filesystem read of
        # gemfile_path. The gemfile_path is still used for path context
        # (e.g. relative path resolution in the Gemfile DSL).
        begin
          if @original_gemfile_content
            builder.eval_gemfile(gemfile_path, @original_gemfile_content)
          else
            builder.eval_gemfile(gemfile_path)
          end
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

        begin
          sources = original_definition.send(:sources)
          @cacheable = ENV['DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD'] != 'true' &&
            original_definition.respond_to?(:gemfiles) &&
            original_definition.gemfiles.map { |path| File.expand_path(path.to_s) }.uniq == [File.expand_path(gemfile_path.to_s)] &&
            sources.path_sources.empty? && sources.git_sources.empty?
          @evaluation = BUNDLER.signature(builder, original_definition) if @cacheable
        rescue StandardError
          @cacheable = false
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

        begin
          @captured_gemfile_content = @original_gemfile_content
          if @deps.any?
            gem_lines = build_gem_lines(@options[:conservative_versioning])
            @captured_gemfile_content += "\n" + gem_lines + "\n"
          end
        rescue StandardError => e
          raise GemfileWriteError.new("Failed to build patched gemfile content", e)
        end

        begin
          register_package_checksums(package_locked, package_lockfile)
          content = @definition.to_lock
          content += "\n" unless content.end_with?("\n")
          @captured_lockfile_content = content
        rescue StandardError => e
          raise LockfileWriteError.new("Failed to generate lockfile content", e)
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
  def call(context, cached_payload = nil)
    # Recheck at the mutation boundary as well as reporting the boot facts
    # through the context guard. Direct callers must not replace live state.
    boot = CONTEXT.boot
    if !boot[:bundler_state_known] || boot[:bundler_setup_marker] ||
        boot[:bundler_rubygems_replaced] || boot[:bundler_spec_sources]
      raise 'Bundler selection cannot be replaced in this process'
    end

    prepare(context, cached_payload)
  end

  def prepare(context, cached_payload)
    inherited = ENV['DD_INTERNAL_RUBY_INJECTOR'] == 'false' && ENV['DD_INTERNAL_RUBY_INJECTOR_BUNDLE'] == 'true'
    descriptor = ENV['DD_INTERNAL_RUBY_INJECTOR_MEMFD']
    legacy = inherited && !ENV.key?('DD_INTERNAL_RUBY_INJECTOR_ORIGINAL_ENABLED')
    # Restoration also refreshes discovery paths; retain the selected loader first.
    BUNDLER.send(:require!) if BUNDLER.restoration_pending? || BUNDLER.session?
    BUNDLER.deactivate! if BUNDLER.session?
    BUNDLER.restore_environment!
    if inherited
      %w[BUNDLE MEMFD PATCH].each { |name| ENV.delete('DD_INTERNAL_RUBY_INJECTOR_' + name) }
      ENV.delete('DD_INTERNAL_RUBY_INJECTOR') if legacy && ENV['DD_INTERNAL_RUBY_INJECTOR'] == 'false'
      cached_payload ||= cached_bundle(context, descriptor)
    end
    return activate(cached_payload, context, true) if cached_payload
    LOG.info { 'injector:call' }

    # TODO: check if nested injection (maybe very early too)
    # TODO: check if injection already performed

    package_gem_home = context[:inject][:ruby][:package][:gem_home]
    package_lockfile = context[:inject][:ruby][:package][:lockfile]

    # TODO: capture stdout+stderr
    gemfile, original_gemfile_content, original_lockfile_content, gemfile_content, lockfile_content, err, msg, cause, error_type, cacheable, evaluation = CONTEXT.isolate do
      # Select Bundler before replacing discovery paths: its installed version
      # need not be RubyGems' default, nor live in the app or injector bundle.
      BUNDLER.send(:require!)
      # Bundler loaded from a copy without an installed spec adds no gem home.
      bundler_spec = Gem.loaded_specs['bundler']
      bundler_gem_home = bundler_spec && bundler_spec.base_dir
      Gem.paths = { 'GEM_PATH' => [package_gem_home, context[:bundler][:bundle_path], bundler_gem_home, ENV['GEM_PATH']].compact.join(':') }

      # pinpoint app gemfile and lockfile
      app_gemfile  = context[:bundler][:gemfile]
      app_lockfile = context[:bundler][:lockfile]

      # Read original gemfile content into memory
      begin
        raise TypeError, 'No Gemfile selected' unless app_gemfile
        raise TypeError, 'No lockfile selected' unless app_lockfile
        original_gemfile_content = MEMFD.file_content(app_gemfile).force_encoding('UTF-8')
        original_lockfile_content = MEMFD.file_content(app_lockfile)
      rescue StandardError => e
        next resolution_failure('fs.read', e)
      end

      # TODO: this could be gathered in context
      # list gems packaged for injection
      package_locked = Bundler::LockfileParser.new(Bundler.read_file(package_lockfile))

      gems = package_locked.specs.map { |spec| Bundler::Dependency.new(spec.name, spec.version.to_s, options_for(spec)) }.uniq

      # TODO: this implementation hits sources to build a stable and consistent dependency graph but we only want to ever use local gems
      injector = Bundler::Injector.new(gems)
      injector.singleton_class.prepend(Patch::Injector)

      # Enable in-memory mode: pass original gemfile content so that inject
      # captures patched gemfile and lockfile content without filesystem writes.
      # The app_gemfile path is still used for DSL path context (relative path
      # resolution etc.) and the app_lockfile is read from disk during
      # resolution by Definition.initialize via Bundler.read_file.
      injector.instance_variable_set(:@original_gemfile_content, original_gemfile_content)

      begin
        injector.inject(
          Pathname.new(app_gemfile),
          Pathname.new(app_lockfile),
          package_locked,
          package_lockfile
        )

        [
          app_gemfile.to_s,
          original_gemfile_content,
          original_lockfile_content,
          injector.instance_variable_get(:@captured_gemfile_content),
          injector.instance_variable_get(:@captured_lockfile_content),
          nil, nil, nil, nil,
          injector.instance_variable_get(:@cacheable),
          injector.instance_variable_get(:@evaluation)
        ] #: bundle_resolution_success
      rescue Patch::Injector::GemfileEvalError => e
        resolution_failure('bundler.inject.gemfile.eval', e)
      rescue Patch::Injector::GemfileInjectError => e
        resolution_failure('bundler.inject.gemfile.inject', e)
      rescue Patch::Injector::ResolutionError => e
        resolution_failure('bundler.inject.resolve', e)
      rescue Patch::Injector::GemfileWriteError => e
        resolution_failure('bundler.inject.gemfile.write', e)
      rescue Patch::Injector::LockfileWriteError => e
        resolution_failure('bundler.inject.lockfile.write', e)
      rescue Patch::Injector::InjectionError => e
        resolution_failure('bundler.inject', e)
      rescue StandardError => e
        resolution_failure('bundler.inject.unknown', e)
      end
    end

    if err
      LOG.debug { "injector:error code:#{err} msg:#{msg.inspect} cause:#{cause.inspect}"}
      return [nil, err, error_type]
    end

    return [false, nil] unless gemfile

    payload = {
      :gemfile_path => File.expand_path(gemfile.to_s),
      :lockfile_path => File.expand_path(context[:bundler][:lockfile].to_s),
      :gemfile_content => gemfile_content,
      :lockfile_content => lockfile_content,
      :original_gemfile_content => original_gemfile_content,
      :original_lockfile_content => original_lockfile_content,
      :context => '',
      :evaluation => evaluation || '',
    } #: bundle_payload

    ENV.delete('DD_INTERNAL_RUBY_INJECTOR_GEMFILE_CONTENT')
    ENV.delete('DD_INTERNAL_RUBY_INJECTOR_LOCKFILE_CONTENT')
    if cacheable
      begin
        payload[:context] = BUNDLER.fingerprint(context)
        MEMFD.create(payload)
      rescue StandardError => e
        MEMFD.close!
        LOG.debug { "injector:cache fingerprint unavailable type:#{e.class}" }
      end
      if (error = MEMFD.error)
        LOG.debug { "injector:memfd unavailable exc:#{error.class}:#{error.message}" }
      end
    else
      MEMFD.close!
      LOG.debug { 'injector:memfd disabled for additional Gemfiles or mutable sources' }
    end

    activate(payload, context)
  rescue Exception
    BUNDLER.deactivate! if BUNDLER.session?
    MEMFD.close!
    raise
  end
  private :prepare

  def activate(payload, context, cached = false)
    BUNDLER.activate(payload, context, cached)
    [true, nil]
  end

  def cached_bundle(context, descriptor)
    payload = MEMFD.read(descriptor, true)
    unless payload
      if (error = MEMFD.error)
        LOG.info { "inject:cache miss exc:#{error.class}:#{error.message}" }
      end
      return
    end

    unless MEMFD.matches?(payload, context[:bundler][:gemfile], context[:bundler][:lockfile], BUNDLER.fingerprint(context))
      LOG.info { 'inject:cache miss reason:bundle_mismatch' }
      MEMFD.close!
      return
    end
    unless payload[:evaluation] == BUNDLER.evaluation(context)
      LOG.info { 'inject:cache miss reason:evaluation_mismatch' }
      MEMFD.close!
      return
    end
    payload
  rescue StandardError => error
    MEMFD.close!
    LOG.info { "inject:cache miss reason:validation_unavailable type:#{error.class}" }
    nil
  end
  private :cached_bundle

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

  def resolution_failure(reason, exception)
    _, code, message, cause, type = failure(reason, exception)
    [nil, nil, nil, nil, nil, code, message, cause, type, false, nil]
  end
  private :resolution_failure

  def original_exception(exception)
    exception.is_a?(Patch::Injector::InjectionError) ? exception.cause : exception
  end
  private :original_exception
end
