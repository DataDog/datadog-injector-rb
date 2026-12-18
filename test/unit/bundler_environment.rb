# ruby-version-min: 2.0

if RUBY_VERSION.to_f < 2.0
  puts 'Bundler environment checks require Ruby 2.0+ for Module#prepend'
  exit
end

require File.expand_path('../support/modules', File.dirname(__FILE__))

# Stand-ins for the Bundler classes that the patch prepends modules to.
module Bundler
  class Settings; end

  module SharedHelpers
    def self.set_bundle_environment; end
  end
end

module BundlerEnvironmentTest
  Patcher = TestModules.import('bundler')

  # Loading Bundler itself is not needed to exercise the environment patch.
  def Patcher.require!(*); end

  def self.reorder(rubyopt)
    ENV['RUBYOPT'] = rubyopt
    ENV['BUNDLER_SETUP'] = '/bundler/setup'
    Bundler::SharedHelpers.set_bundle_environment
    [ENV['RUBYOPT'], ENV['BUNDLER_SETUP']]
  end

  def self.run
    saved = [ENV['RUBYOPT'], ENV['BUNDLER_SETUP']]
    Patcher.patch!

    [
      '-r/opt/dd/auto_inject',
      '-r /opt/dd/auto_inject',
      '-r/opt/dd/host_inject.rb',
      '-r/injector.rb',
      '-r /injector.rb',
      '-r/auto_inject',
    ].each do |injector|
      # The injector moves before Bundler's `-r`, and BUNDLER_SETUP is dropped.
      TestModules.assert_equal([injector + ' -rbundler/setup', nil], reorder('-rbundler/setup ' + injector))
      # Already first: RUBYOPT stays as is, and BUNDLER_SETUP is still dropped.
      TestModules.assert_equal([injector + ' -rbundler/setup', nil], reorder(injector + ' -rbundler/setup'))
    end

    # Without an injector, neither RUBYOPT nor BUNDLER_SETUP is touched.
    TestModules.assert_equal(['-rbundler/setup -rother/library', '/bundler/setup'], reorder('-rbundler/setup -rother/library'))

    puts 'Bundler environment: 14 cases passed'
  ensure
    ENV['RUBYOPT'], ENV['BUNDLER_SETUP'] = saved
  end
end

BundlerEnvironmentTest.run
