require 'bundler/setup'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

module TypeCheck
  ROOT = File.expand_path('../..', __dir__)
  Mutation = Struct.new(:name, :path, :before, :after, :diagnostic)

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
      ':message => String.new(exception.message),',
      ':message => 123,',
      'Ruby::ArgumentTypeMismatch'
    ),
  ].freeze

  def self.check(directory)
    env = {
      'BUNDLE_GEMFILE' => File.join(ROOT, 'tools/typing/Gemfile'),
    }
    Open3.capture2e(env, RbConfig.ruby, Gem.bin_path('steep', 'steep'),
      'check', '--no-daemon', '-j', '1', '--steepfile', File.join(directory, 'Steepfile'),
      chdir: directory, binmode: true)
  end

  def self.regressions
    FileUtils.mkdir_p(File.join(ROOT, 'tmp'))
    MUTATIONS.each do |mutation|
      Dir.mktmpdir('typing-', File.join(ROOT, 'tmp')) do |directory|
        # Check the full production files, changing only the defect under test.
        %w[src sig Steepfile].each { |path| FileUtils.cp_r(File.join(ROOT, path), directory) }
        path = File.join(directory, mutation.path)
        source = File.binread(path)
        unless source.scan(mutation.before).length == 1
          abort "Update the regression mutation for #{mutation.name}: source changed"
        end
        File.binwrite(path, source.sub(mutation.before, mutation.after))

        output, status = check(directory)
        diagnostics = output.scan(/Diagnostic ID: (\S+)/).flatten
        unless status.exitstatus == 1 && diagnostics == [mutation.diagnostic] && output.include?(mutation.path)
          warn output
          abort "Unexpected type-check result for #{mutation.name}"
        end
        puts "Rejected: #{mutation.name} (#{mutation.diagnostic})"
        puts output.lines.grep(/\[error\]/)
      end
    end
  end

  def self.run(arguments)
    abort 'Usage: ruby tools/typing/check.rb [--regression]' unless [[], ['--regression']].include?(arguments)

    output, status = check(ROOT)
    puts output
    exit(status.exitstatus || 1) unless status.success?
    regressions if arguments == ['--regression']
  end
end

TypeCheck.run(ARGV)
