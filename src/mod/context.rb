# ruby-version-min: 1.8.7
# @type self: singleton(Imports::Context)

PROCESS = import 'process'
BUNDLER = import 'bundler'
RUBY = import 'ruby'
RUNTIME = import 'runtime'

class IsolatedError < StandardError
  # @dynamic original_class, original_ancestors, original_message, causes, causes_truncated
  MAX_CHAIN_LENGTH = 16
  UNREADABLE = 'Exception diagnostics could not be captured'
  CLASS_METHOD = Kernel.instance_method(:class)
  NAME_METHOD = Module.instance_method(:name)
  ANCESTORS_METHOD = Module.instance_method(:ancestors)
  TO_S_METHOD = Module.instance_method(:to_s)

  attr_reader :original_class, :original_ancestors, :original_message, :causes, :causes_truncated

  def self.capture(exception)
    # @type var exception: Exception?
    # @type var exceptions: Array[exception_snapshot]
    exceptions = []
    seen = [] #: Array[Exception]

    while exception.is_a?(Exception) && exceptions.length < MAX_CHAIN_LENGTH && !seen.any? { |previous| previous.equal?(exception) }
      seen << exception
      exceptions << snapshot(exception)
      exception = exception.respond_to?(:cause) ? exception.cause : nil
    end

    { :exceptions => exceptions, :truncated => !!exception }
  rescue Exception
    # Walking the chain runs user code too. Keep the snapshots already taken.
    if exceptions.empty?
      exceptions << { :class_name => 'unknown', :ancestors => [], :message => UNREADABLE, :backtrace => nil }
    end
    { :exceptions => exceptions, :truncated => true }
  end

  # Diagnostic methods are user code and any of them can raise. Read each one
  # separately, so that a failure only replaces its own part with fixed text.
  # Unbound methods keep an overridden `class`, `name`, or `ancestors` out of
  # the way. Copy strings too: subclasses and instance variables can reference
  # child-only objects.
  def self.snapshot(exception)
    type = CLASS_METHOD.bind(exception).call
    {
      :class_name => diagnostic { name_of(type) } || 'unknown',
      :ancestors => diagnostic { ANCESTORS_METHOD.bind(type).call.map { |ancestor| name_of(ancestor) } } || [],
      :message => message_of(exception),
      :backtrace => diagnostic { (backtrace = exception.backtrace) && backtrace.map { |line| String.new(line.to_s) } },
    }
  end

  def self.diagnostic
    yield
  rescue Exception
    nil
  end

  def self.name_of(type)
    String.new(NAME_METHOD.bind(type).call || TO_S_METHOD.bind(type).call)
  end

  # An unreadable message is replaced by why it could not be read.
  def self.message_of(exception)
    error = begin
              return String.new(exception.message.to_s)
            rescue Exception => e
              e
            end

    # Leave rescue before reading the failure, as `isolate` does.
    type = diagnostic { name_of(CLASS_METHOD.bind(error).call) } || 'unknown'
    text = diagnostic { String.new(error.message.to_s) }
    reason = text ? "#{type}: #{text}" : type
    "#{UNREADABLE} (#{reason})"
  end

  private_class_method :snapshot, :diagnostic, :name_of, :message_of

  def initialize(data)
    original = data[:exceptions].fetch(0)
    @original_class = original[:class_name]
    @original_ancestors = original[:ancestors]
    @original_message = original[:message]
    @causes = data[:exceptions].drop(1)
    @causes_truncated = data[:truncated]
    super("#{@original_class}: #{@original_message}")
    backtrace = original[:backtrace]
    set_backtrace(backtrace) if backtrace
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

  # Copy strings: a subclass, instance variable, or singleton method may fail
  # to dump in the child, name a class the parent lacks, or run code as the
  # parent loads it.
  def primitive(val)
    case val
    when String
      String.new(val)
    when Symbol, Integer, Float, TrueClass, FalseClass, NilClass
      val
    when Array
      val.map { |v| primitive(v) }
    when Hash
      Hash[val.map { |k, v| [primitive(k), primitive(v)] }]
    else
      String.new(val.to_s)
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
    force = {} #: Hash[String, bool]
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
