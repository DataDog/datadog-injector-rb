require 'paint'

root = File.join(Dir.pwd, 'vendor/partial/')
path = Gem.loaded_specs.fetch('paint').full_gem_path
raise "Application gem installed outside the bundle: #{path}" unless path.start_with?(root)

puts 'Original application bundle loads from its configured installation path'
