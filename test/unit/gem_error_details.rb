# ruby-version-min: 2.6

if RUBY_VERSION.to_f < 2.6
  puts 'Gem error detail checks require Ruby 2.6+'
  exit
end

require 'rubygems'
require 'tmpdir'
require 'fileutils'
require File.expand_path('../support/modules', File.dirname(__FILE__))

module GemErrorDetailsTest
  Report = TestModules.import('report')
  Injector = TestModules.import('injector')
  Requirement = Gem::Requirement.new('= 1.0.0')

  def self.spec(version, platform = 'ruby')
    Gem::Specification.new do |spec|
      spec.name = 'private_gem_name'
      spec.version = version
      spec.platform = platform
    end
  end

  def self.run
    missing = Gem::MissingSpecError.new('private_gem_name', Requirement)
    version = Gem::MissingSpecVersionError.new('private_gem_name', Requirement, [spec('2.0.0')])
    platform = Gem::MissingSpecVersionError.new('private_gem_name', Requirement, [spec('1.0.0', 'java')])
    # JRuby uses Java gems; choose an incompatible target there instead.
    platform = Gem::MissingSpecVersionError.new('private_gem_name', Requirement,
      [spec('1.0.0', 'x86_64-linux')]) if Gem::Platform.local.os == 'java'
    unusable = Gem::MissingSpecVersionError.new('private_gem_name', Requirement, [spec('1.0.0')])
    conflict = Gem::ConflictError.new(spec('1.0.0'), { spec('2.0.0') => [Gem::Dependency.new('private_gem_name', '= 2.0.0')] })
    [
      [nil, nil],
      [RuntimeError.new('private message'), nil],
      [LoadError.new('private path'), nil],
      [Gem::LoadError.new('private message'), 'gem.load'],
      [missing, 'gem.spec_missing'],
      [version, 'gem.version_unavailable'],
      [platform, 'gem.platform_mismatch'],
      [unusable, 'gem.spec_unusable'],
      [conflict, 'gem.activation_conflict'],
    ].each do |error, expected|
      TestModules.assert_equal(expected, Report.error_detail(error))
      next unless error
      wrapped = Injector::Patch::Injector::ResolutionError.new('resolution failed', error)
      result = Injector.send(:failure, 'bundler.inject.resolve', wrapped)
      TestModules.assert_equal(expected, result[5])
      TestModules.assert_equal(error.class.name, result[4])
      TestModules.assert_equal(result, Marshal.load(Marshal.dump(result)))
    end

    version.define_singleton_method(:specs) { raise IOError, 'unreadable diagnostic' }
    TestModules.assert_equal(nil, Report.error_detail(version))
    installed_candidates
    puts 'Gem error details: structured candidates, bounded classifications, wrappers, and diagnostic fallback passed'
  end

  # RubyGems can return lazy StubSpecifications, not just full gem specs.
  # Exercise the real lookup so the classification works without loading them.
  def self.installed_candidates
    home, paths = Gem.dir, Gem.path
    Dir.mktmpdir('gem-error-details-') do |dir|
      FileUtils.mkdir_p(File.join(dir, 'specifications'))
      gem = spec('2.0.0')
      File.write(File.join(dir, 'specifications', "#{gem.full_name}.gemspec"), gem.to_ruby)
      Gem.use_paths(dir, [dir])
      error = begin
        Gem::Dependency.new(gem.name, '= 1.0.0').to_specs
        raise 'fixture unexpectedly found the requested version'
      rescue Gem::MissingSpecVersionError => exception
        exception
      end
      TestModules.assert_equal('gem.version_unavailable', Report.error_detail(error))

      gem = spec('1.0.0', Gem::Platform.local.os == 'java' ? 'x86_64-linux' : 'java')
      gem.name = 'private_platform_gem'
      File.write(File.join(dir, 'specifications', "#{gem.full_name}.gemspec"), gem.to_ruby)
      Gem::Specification.reset
      error = begin
        Gem::Dependency.new(gem.name, '= 1.0.0').to_specs
        raise 'fixture unexpectedly found a compatible platform'
      rescue Gem::MissingSpecError => exception
        exception
      end
      # RubyGems filters this platform before populating the error candidates.
      # Do not invent a more specific diagnosis than the exception supports.
      TestModules.assert_equal(Gem::MissingSpecError, error.class)
      TestModules.assert_equal('gem.spec_missing', Report.error_detail(error))
    end
  ensure
    Gem.use_paths(home, paths)
  end
end

GemErrorDetailsTest.run
