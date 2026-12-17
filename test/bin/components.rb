require 'fileutils'
require 'securerandom'
require_relative 'test'

rubygems, bundler = ARGV.shift(2)
unless [rubygems, bundler].all? { |version| version && /\A\d+\.\d+\.\d+\z/.match?(version) }
  abort 'Usage: ruby test/bin/components.rb RUBYGEMS_VERSION BUNDLER_VERSION [--smoke] [test options]'
end

smoke = ARGV.delete('--smoke')
fixtures = %w[hot force_ruby vendored deployment frozen binary partial] if smoke
puts "Component smoke fixtures: #{fixtures.join(', ')}" if fixtures

runtime = RUNTIMES.fetch('ruby').fetch('4.0')
arch = resolve_arch(runtime.fetch(:arch))
abort 'No supported Ruby 4.0 image architecture for this host' unless arch
id = "components-#{SecureRandom.hex(8)}"
image = "datadog-injector-rb-test:#{id}"
tag = runtime.fetch(:tag)
base = "ghcr.io/datadog/images-rb/engines/ruby:#{tag}"
directory = File.join(INJECTION_DIR, 'test/tmp', id)
packages = File.join(directory, 'packages')

begin
  FileUtils.mkdir_p(File.join(packages, 'datadog/ruby/4.0.0'))
  %w[version ruby/4.0.0/Gemfile ruby/4.0.0/Gemfile.lock].each do |file|
    FileUtils.cp(File.join(INJECTION_DIR, 'test/packages/datadog', file),
      File.join(packages, 'datadog', file))
  end

  # RubyGems updates include Bundler. Install the requested older Bundler too
  # for the independent RubyGems control; never change the canonical image.
  abort 'Could not build component runtime' unless system(
    'docker', 'build', '--platform', "linux/#{arch}",
    '--build-arg', "BASE_IMAGE=#{base}",
    '--build-arg', "RUBYGEMS_VERSION=#{rubygems}",
    '--build-arg', "BUNDLER_VERSION=#{bundler}",
    '--tag', image, File.join(INJECTION_DIR, 'test/components'))

  version_check = <<~RUBY
    gem 'bundler', #{bundler.inspect}
    require 'bundler'
    abort "Wrong Ruby: \#{RUBY_VERSION}" unless RUBY_VERSION.start_with?('4.0.')
    abort "Wrong RubyGems: \#{Gem::VERSION}" unless Gem::VERSION == #{rubygems.inspect}
    abort "Wrong Bundler: \#{Bundler::VERSION}" unless Bundler::VERSION == #{bundler.inspect}
    puts "Ruby \#{RUBY_VERSION}, RubyGems \#{Gem::VERSION}, Bundler \#{Bundler::VERSION}"
  RUBY
  abort 'Unexpected component versions' unless system(
    'docker', 'run', '--rm', '--network', 'none', image, 'ruby', '-e', version_check)

  runtime.merge!(
    :tag => id,
    :image => image,
    :packages => packages,
    :rubyopt => '-r/component_versions.rb',
    :env => { 'BUNDLER_VERSION' => bundler, 'BUNDLE_VERSION' => bundler })
  main(['--filter', 'engine:ruby', '--filter', 'version:4.0', *ARGV], :fixtures => fixtures)
ensure
  %w[shared deployment path].each do |kind|
    system('docker', 'volume', 'rm', "datadog-injector-rb-bundle-#{kind}-ruby-#{id}-#{arch}",
      :out => File::NULL, :err => File::NULL)
  end
  system('docker', 'image', 'rm', image, :out => File::NULL, :err => File::NULL)
  FileUtils.rm_rf(directory)
end
