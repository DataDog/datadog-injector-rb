require 'bundler/setup'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

module TypeCheck
  ROOT = File.expand_path('../..', __dir__)
  Mutation = Struct.new(:name, :path, :before, :after, :diagnostic)
  Result = Struct.new(:output, :status) do
    def internal_error?
      output.match?(/Unexpected error|\bFATAL\b/)
    end

    def success?
      status.success? && !internal_error?
    end

    def exitstatus
      internal_error? ? 1 : status.exitstatus || 1
    end
  end

  MUTATIONS = [
    Mutation.new(
      'nil exception cause (#70)', 'src/mod/injector.rb',
      "    @cause = if e.respond_to?(:cause) && (cause = e.cause)\n               \"(\#{cause.class}): \#{cause.message}\"\n             end",
      '    @cause = e.respond_to?(:cause) ? "(#{e.cause.class}): #{e.cause.message}" : nil',
      'Ruby::NoMethod'
    ),
    Mutation.new(
      'missing failure tuple fields', 'src/mod/injector.rb',
      '[nil, error.code, error.message, error.cause, type]',
      '[nil, error.code, error.message]',
      'Ruby::MethodBodyTypeMismatch'
    ),
    Mutation.new(
      'non-string snapshot message', 'src/mod/context.rb',
      ':message => String.new(exception.message.to_s),',
      ':message => 123,',
      'Ruby::ArgumentTypeMismatch'
    ),
    Mutation.new(
      'unchecked optional cause traversal', 'src/mod/context.rb',
      'while exception.is_a?(Exception) && exceptions.length < MAX_CHAIN_LENGTH',
      'while exceptions.length < MAX_CHAIN_LENGTH',
      ['Ruby::ArgumentTypeMismatch', 'Ruby::NoMethod', 'Ruby::NoMethod', 'Ruby::NoMethod']
    ),
    Mutation.new(
      'unchecked optional wrapper cause', 'src/mod/injector.rb',
      '    type = REPORT.error_type(original_exception(exception))',
      "    original_exception(exception).backtrace\n    type = REPORT.error_type(original_exception(exception))",
      'Ruby::NoMethod'
    ),
    Mutation.new(
      'invalid exception field assignment', 'src/mod/injector.rb',
      '@message = e.message',
      '@message = 42',
      'Ruby::IncompatibleAssignment'
    ),
    Mutation.new(
      'undeclared exception field', 'src/mod/injector.rb',
      '@message = e.message',
      '@mesage = e.message',
      'Ruby::UnknownInstanceVariable'
    ),
    Mutation.new(
      'missing declared class method', 'src/mod/injector.rb',
      "  def to_s\n    @code\n  end",
      '',
      'Ruby::MethodDefinitionMissing'
    ),
    Mutation.new(
      'wrong import assignment', 'src/mod/injector.rb',
      "CONTEXT = import 'context'",
      "CONTEXT = import 'log'",
      'Ruby::IncompatibleAssignment'
    ),
    Mutation.new(
      'unparseable checked source', 'src/mod/context.rb',
      'MAX_CHAIN_LENGTH = 16',
      'MAX_CHAIN_LENGTH = (',
      'Ruby::SyntaxError'
    ),
    Mutation.new(
      'internal checker failure', 'src/mod/context.rb',
      'singleton(Imports::Context)',
      'singleton(MissingContextScope)',
      :internal_error
    ),
    Mutation.new(
      'invalid imported argument', 'src/mod/injector.rb',
      'REPORT.error_type(original_exception(exception))',
      'REPORT.error_type(exception.message)',
      'Ruby::ArgumentTypeMismatch'
    ),
    Mutation.new(
      'invalid imported implementation result', 'src/mod/report.rb',
      'String.new(name)',
      '123',
      'Ruby::MethodBodyTypeMismatch'
    ),
    Mutation.new(
      'incompatible imported implementation arity', 'src/mod/context.rb',
      'def isolate(&block)',
      'def isolate(required, &block)',
      'Ruby::MethodParameterMismatch'
    ),
    Mutation.new(
      'incorrect imported API', 'src/mod/injector.rb',
      'REPORT.error_type(original_exception(exception))',
      "import('context').error_type(original_exception(exception))",
      'Ruby::NoMethod'
    ),
    Mutation.new(
      'invalid result metadata', 'src/mod/report.rb',
      "{ :result => 'abort', :result_reason => reason_text, :result_class => reason_class }",
      "{ :result => 'aborted', :result_reason => reason_text, :result_class => reason_class }",
      'Ruby::MethodBodyTypeMismatch'
    ),
    Mutation.new(
      'unchecked optional bundle root', 'src/mod/injector.rb',
      'root = path.explicit_path && File.expand_path(path.explicit_path, Bundler.root)',
      'root = File.expand_path(path.explicit_path, Bundler.root)',
      'Ruby::ArgumentTypeMismatch'
    ),
    Mutation.new(
      'invalid temporary bundle path', 'src/mod/injector.rb',
      ":path => root, 'path.system' => path.system_path",
      ":path => 123, 'path.system' => path.system_path",
      'Ruby::ArgumentTypeMismatch'
    ),
    Mutation.new(
      'non-string inherited boot state', 'src/mod/context.rb',
      ":injector => ENV['DD_INTERNAL_RUBY_INJECTOR'],",
      ':injector => 123,',
      'Ruby::MethodBodyTypeMismatch'
    ),
    Mutation.new(
      'invalid imported boot-state use', 'tools/typing/contracts.rb',
      'marker = boot[:bundler_setup_marker]',
      'marker = boot[:bundler_setup_marker].upcase',
      'Ruby::NoMethod'
    ),
    Mutation.new(
      'invalid guard context', 'tools/typing/contracts.rb',
      'guard.call(context.eval)',
      'guard.call(boot)',
      'Ruby::ArgumentTypeMismatch'
    ),
    Mutation.new(
      'invalid cache descriptor argument', 'tools/typing/contracts.rb',
      'memfd.read(nil)',
      'memfd.read(123)',
      'Ruby::ArgumentTypeMismatch'
    ),
    Mutation.new(
      'invalid resolution cache marker', 'src/mod/injector.rb',
      '[nil, nil, nil, nil, nil, code, message, cause, type, false, nil]',
      '[nil, nil, nil, nil, nil, code, message, cause, type, "false", nil]',
      'Ruby::MethodBodyTypeMismatch'
    ),
    Mutation.new(
      'non-string virtual evaluation', 'tools/typing/contracts.rb',
      ":evaluation => '',",
      ':evaluation => 123,',
      'Ruby::FalseAssertion'
    ),
  ].freeze

  def self.check(directory)
    env = {
      'BUNDLE_GEMFILE' => File.join(ROOT, 'tools/typing/Gemfile'),
    }
    Result.new(*Open3.capture2e(env, RbConfig.ruby, Gem.bin_path('steep', 'steep'),
      'check', '--no-daemon', '-j', '1', '--steepfile', File.join(directory, 'Steepfile'),
      chdir: directory, binmode: true))
  end

  def self.regressions
    FileUtils.mkdir_p(File.join(ROOT, 'tmp'))
    MUTATIONS.each do |mutation|
      Dir.mktmpdir('typing-', File.join(ROOT, 'tmp')) do |directory|
        # Check the full production files, changing only the defect under test.
        %w[src sig Steepfile].each { |path| FileUtils.cp_r(File.join(ROOT, path), directory) }
        probe = 'tools/typing/contracts.rb'
        FileUtils.mkdir_p(File.join(directory, File.dirname(probe)))
        FileUtils.cp(File.join(ROOT, probe), File.join(directory, probe))
        path = File.join(directory, mutation.path)
        source = File.binread(path)
        unless source.scan(mutation.before).length == 1
          abort "Update the regression mutation for #{mutation.name}: source changed"
        end
        File.binwrite(path, source.sub(mutation.before, mutation.after))

        result = check(directory)
        diagnostics = result.output.scan(/Diagnostic ID: (\S+)/).flatten
        expected = if mutation.diagnostic == :internal_error
                     result.internal_error? && !result.success?
                   else
                     !result.internal_error? && result.status.exitstatus == 1 &&
                       diagnostics.sort == Array(mutation.diagnostic).sort &&
                       result.output.include?(mutation.path)
                   end
        unless expected
          warn result.output
          abort "Unexpected type-check result for #{mutation.name}"
        end
        puts "Rejected: #{mutation.name} (#{mutation.diagnostic})"
        puts result.output.lines.grep(/\[error\]|FATAL/)
      end
    end
  end

  def self.run(arguments)
    abort 'Usage: ruby tools/typing/check.rb [--regression]' unless [[], ['--regression']].include?(arguments)

    result = check(ROOT)
    puts result.output
    exit result.exitstatus unless result.success?
    regressions if arguments == ['--regression']
  end
end

TypeCheck.run(ARGV) if $PROGRAM_NAME == __FILE__
