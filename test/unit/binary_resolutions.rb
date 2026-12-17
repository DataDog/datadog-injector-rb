# ruby-version-min: 2.6

if RUBY_VERSION.to_f < 2.6 || !Process.respond_to?(:fork)
  puts 'Binary resolution checks require Ruby 2.6+ with fork'
  exit
end

require 'tmpdir'
require_relative '../bin/test'

native = "    nokogiri (1.19.7-x86_64-linux-gnu)\n"
other = "    nokogiri (1.19.7-arm64-darwin)\n"
fallback = "    nokogiri (1.19.7)\n"
check = EXAMPLES.fetch('gem nokogiri should have binary resolutions')

[
  ['native variants retained', native + other, native + other, true],
  ['ruby fallback added', native + other, native + other + fallback, true],
  ['native variant lost', native + other, native + fallback, false],
  ['source-only resolution', native, fallback, false],
  ['no native input', fallback, fallback, false],
  ['empty resolution', '', '', false],
].each do |name, app, injected, expected|
  Dir.mktmpdir('binary-resolutions-') do |directory|
    File.write(File.join(directory, 'Gemfile.lock'), app)
    File.write(File.join(directory, 'datadog.gemfile.lock'), injected)
    context = Context.new(:telemetry => [], :path => directory)
    raise name unless check.call(context) == expected
    puts "PASS #{name}"
  end
end
