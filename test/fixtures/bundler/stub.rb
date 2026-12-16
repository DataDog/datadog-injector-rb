require_relative 'bootsnap/bundler'
require 'bundler' if ENV['PRELOAD_BUNDLER'] == 'true'

# The normal context probe is isolated. Exercise the same loader in this VM
# after an unrelated library has required its own bundler.rb helper.
entrypoint = ENV.fetch('RUBYOPT').sub(/\A-r/, '')
path = File.join(File.dirname(entrypoint), 'mod/bundler.rb')
loader = Module.new
loader.module_eval(File.read(path), path)
loader.send(:require!)
raise 'Bundler was not loaded' unless defined?(Bundler::VERSION)
raise 'Foreign Bundler root selected' if $LOAD_PATH.include?(File.join(__dir__, 'bootsnap'))

loader.send(:require!, 'bundler/cli')
raise 'Bundler feature could not be loaded' unless defined?(Bundler::CLI)

# Applications then require Bundler features by name. With restricted gem
# paths, activating the default spec leaves its root off $LOAD_PATH, and a
# plain require would load site_ruby's copy alongside the loader's.
require 'bundler/cli'
roots = $LOADED_FEATURES.grep(%r{/bundler/(?:version|cli)\.rb\z}).map do |feature|
  File.dirname(File.dirname(feature))
end.uniq
raise "Bundler loaded from multiple roots: #{roots.inspect}" unless roots.size == 1

puts "Bundler #{Bundler::VERSION} ignores unrelated helpers"
