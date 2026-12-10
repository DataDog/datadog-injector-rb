# ruby-version-min: 1.8.7
# @type self: singleton(Imports::Context)

PROCESS = import 'process'
BUNDLER = import 'bundler'
RUBY = import 'ruby'
RUNTIME = import 'runtime'

class IsolatedError < StandardError
  # @dynamic original_class, original_ancestors, original_message, causes, causes_truncated
  MAX_CHAIN_LENGTH = 16

  attr_reader :original_class, :original_ancestors, :original_message, :causes, :causes_truncated

  def self.capture(exception)
    # @type var exception: Exception?
    # @type var exceptions: Array[exception_snapshot]
    exceptions = []
    # @type var seen: Array[Exception]
    seen = []

    while exception.is_a?(Exception) && exceptions.length < MAX_CHAIN_LENGTH && !seen.any? { |previous| previous.equal?(exception) }
      seen << exception
      # Copy strings too: subclasses and instance variables can reference child-only objects.
      exceptions << {
        :class_name => String.new(exception.class.name || exception.class.to_s),
        :ancestors => exception.class.ancestors.map { |type| String.new(type.name || type.to_s) },
        :message => String.new(exception.message.to_s),
        :backtrace => (backtrace = exception.backtrace) && backtrace.map { |line| String.new(line.to_s) },
      }
      exception = exception.respond_to?(:cause) ? exception.cause : nil
    end

    { :exceptions => exceptions, :truncated => !!exception }
  rescue Exception
    # Diagnostic methods are user code too. Never let their exceptions cross Marshal.
    {
      :exceptions => [{
        :class_name => 'unknown',
        :ancestors => [],
        :message => 'Exception diagnostics could not be captured',
        :backtrace => nil,
      }],
      :truncated => true,
    }
  end

  def initialize(data)
    original = data[:exceptions].fetch(0)
    @original_class = original[:class_name]
    @original_ancestors = original[:ancestors]
    @original_message = original[:message]
    @causes = data[:exceptions].drop(1)
    @causes_truncated = data[:truncated]
    super("#{@original_class}: #{@original_message}")
    backtrace = original[:backtrace]
    backtrace ? set_backtrace(backtrace) : set_backtrace(nil)
  end
end

class << self
  def boot
    loaded = Object.const_defined?(:Bundler) && !Object.autoload?(:Bundler)
    marker = false
    replaced = false
    sources = false
    known = true

    if loaded
      bundler = Object.const_get(:Bundler)
      if Module === bundler
        marker = !!bundler.instance_variable_get(:@setup)
        if integration = bundler.instance_variable_get(:@rubygems)
          changes = integration.instance_variable_get(:@replaced_methods)
          if Hash === changes
            replaced = !changes.empty?
          else
            known = false
          end
        end

        if bundler.const_defined?(:Source) && !bundler.autoload?(:Source)
          source = bundler.const_get(:Source)
          if Module === source
            # reset! removes the marker and ledger but leaves loaded specs.
            # Resolution can leave this mark too; it is not completed setup.
            sources = Gem.loaded_specs.values.any? do |spec|
              source === spec.instance_variable_get(:@source)
            end
          else
            known = false
          end
        end
      else
        known = false
      end
    end

    {
      :bundler_loaded => !!loaded,
      :bundler_state_known => known,
      :bundler_setup_marker => marker,
      :bundler_rubygems_replaced => replaced,
      :bundler_spec_sources => sources,
      :inherited => {
        :injector => ENV['DD_INTERNAL_RUBY_INJECTOR'],
        :patch => ENV['DD_INTERNAL_RUBY_INJECTOR_PATCH'],
        :gemfile => ENV['BUNDLE_GEMFILE'],
      },
    }
  end

  def isolate(&block)
    # HACK: until context[:bundler] evaluation can be figured out for JRuby
    return block.call unless Process.respond_to?(:fork)

    outcome, value = PROCESS.child_eval do
      exception = nil
      result = begin
                 $stdout.reopen('/dev/null', 'w')
                 $stderr.reopen('/dev/null', 'w')

                 [:ok, primitive(block.call)]
               rescue Exception => e
                 exception = e
                 nil
               end

      # Leave rescue before reading diagnostics to avoid attaching implicit causes.
      exception ? [:error, IsolatedError.capture(exception)] : result
    end

    # Anonymous module classes cannot be marshalled. Box only in the parent.
    raise IsolatedError.new(value) if outcome == :error

    value
  end

  def primitive(val)
    case val
    when String, Symbol, Integer, Float, TrueClass, FalseClass, NilClass
      val
    when Array
      val.map { |v| primitive(v) }
    when Hash
      Hash[val.map { |k, v| [primitive(k), primitive(v)] }]
    else
      val.to_s
    end
  end
  private :primitive

  def package
    # TODO: extract to a package module

    package_basepath = ENV['DD_INTERNAL_RUBY_INJECTOR_BASEPATH'] || File.expand_path(File.join(File.dirname(__FILE__), '..'))
    package_gem_home = ENV['DD_INTERNAL_RUBY_INJECTOR_GEM_HOME'] || File.join(package_basepath, 'ruby', RUBY.api_version)
    package_lockfile = ENV['DD_INTERNAL_RUBY_INJECTOR_LOCKFILE'] || File.join(package_gem_home, 'Gemfile.lock')

    package_version_file = File.join(package_basepath, 'version')
    package_version = File.read(package_version_file).chomp if File.exist?(package_version_file)

    {
      :basepath => package_basepath,
      :gem_home => package_gem_home,
      :lockfile => package_lockfile,
      :version => package_version,
    }
  end

  def fs(bundler)
    target = (bundler[:gemfile] ? File.dirname(bundler[:gemfile]) : Dir.pwd)

    # TODO: make a list of candidate targets and whether they're writable or not
    # e.g this could work, unless the app's Gemfile has relative references...
    #
    #     if File.writable?(File.join(app_root, 'tmp'))
    #       targets << File.join(app_root, 'tmp', 'datadog')
    #     end

    {
      :target => target,
      :writable => File.writable?(target)
    }
  end
  private :fs

  def entry(boot_status = boot)
    # @type var force: Hash[String, bool]
    force = {}
    ENV['DD_INTERNAL_RUBY_INJECTOR_FORCE'].to_s.split(',').each { |name| force[name.strip] = true }
    preload = {} #: Hash[Symbol, untyped]

    {
      :boot => boot_status,
      :inject => {
        :preload => preload,
        :ruby => {
          :package => package,
          :force => force,
          :resolution => ENV['DD_INTERNAL_RUBY_INJECTOR_RESOLUTION'] == 'remote' ? :remote : :local,
          # This describes the existing main route, not a valid inherited
          # bundle. Suppression never authorises a later selection call.
          :selection_required => boot_status[:inherited][:injector] != 'false',
        },
      },
      :ruby => {
        :version => RUBY.version,
        :api_version => RUBY.api_version,
        :engine => RUBY.engine,
        :engine_version => RUBY.engine_version,
        :platform => RUBY.platform,
        :prerelease => RUBY.prerelease?,
      },
      :runtime => {
        :fork => Process.respond_to?(:fork),
        :spawn => Process.respond_to?(:spawn),
        :platform => RUNTIME.platform,
        :version => RUNTIME.version,
        :name => RUNTIME.name,
      },
    }
  end

  def eval(boot_status = boot)
    status = entry(boot_status)
    bundler = isolate { BUNDLER.status }
    {
      :boot => status[:boot],
      :inject => status[:inject],
      :ruby => status[:ruby],
      :runtime => status[:runtime],
      :process => {
        :exe => PROCESS.exe,
        :name => PROCESS.name,
        :args => PROCESS.args,
        :cmdline => PROCESS.cmdline,
        :wd => Dir.pwd,
      },
      :fs => fs(bundler),
      :bundler => bundler
    }
  end
end
