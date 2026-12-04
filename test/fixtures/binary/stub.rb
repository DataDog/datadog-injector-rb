stub = File.basename(File.dirname(File.expand_path(__FILE__)))

puts "stub:#{stub} start"

at_exit { puts "stub:#{stub} exit" }

require 'rubygems' unless defined?(Gem)

puts "stub:#{stub} GEM_PATH:#{ENV['GEM_PATH'].inspect}"
puts "stub:#{stub} Gem.path:#{Gem.path.inspect}"
puts "stub:#{stub} deps:#{Gem.loaded_specs.map { |name, spec| [name, spec.version.to_s] }.inspect}"

spec = Gem.loaded_specs.fetch('nokogiri')
raise 'Nokogiri did not select a native variant' if spec.platform == Gem::Platform::RUBY
locked = Bundler::LockfileParser.new(File.read('Gemfile.lock')).specs
unless locked.any? { |original| original.name == spec.name && original.version == spec.version && original.platform == spec.platform }
  raise 'Selected Nokogiri variant was not in the original lockfile'
end

if Gem.loaded_specs['datadog']
  require 'datadog'
  puts "stub:#{stub} datadog:#{!!defined?(Datadog)}"
end

load ENV['DD_TEST_MEMFD_PROBE'] if ENV['DD_TEST_MEMFD_PROBE']
