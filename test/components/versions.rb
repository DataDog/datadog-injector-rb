verify = proc do
  abort "Wrong RubyGems: #{Gem::VERSION}" unless Gem::VERSION == ENV.fetch('EXPECTED_RUBYGEMS_VERSION')
  if spec = Gem.loaded_specs['bundler']
    abort "Wrong Bundler: #{spec.version}" unless spec.version.to_s == ENV.fetch('BUNDLER_VERSION')
  end
  if defined?(Bundler::VERSION)
    abort "Wrong loaded Bundler: #{Bundler::VERSION}" unless Bundler::VERSION == ENV.fetch('BUNDLER_VERSION')
  end
end

at_exit(&verify)
TracePoint.new(:call) do |point|
  if point.method_id == :inject && point.path.end_with?('/src/mod/injector.rb')
    verify.call
    point.disable
  end
end.enable
