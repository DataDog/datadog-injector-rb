require_relative 'test'

engine, version = ARGV
raise ArgumentError, 'Expected engine and version' unless engine && version
raise ArgumentError, "Unknown runtime: #{engine}-#{version}" unless RUNTIMES.fetch(engine, {})[version]

_, status = run 'ruby', File.join(INJECTION_DIR, 'test/intent/lifecycle.rb'),
  engine: engine, version: version, network: false, isolated: true,
  title: 'Deferred Bundler lifecycle'
exit status.exitstatus
