# ruby-version-min: 1.8.7

require File.expand_path('../support/native_resolutions', File.dirname(__FILE__))

native = "    nokogiri (1.19.7-x86_64-linux-gnu)\n"
other = "    nokogiri (1.19.7-arm64-darwin)\n"
fallback = "    nokogiri (1.19.7)\n"

[
  ['native variants retained', native + other, native + other, true],
  ['ruby fallback added', native + other, native + other + fallback, true],
  ['native variant lost', native + other, native + fallback, false],
  ['source-only resolution', native, fallback, false],
  ['no native input', fallback, fallback, false],
  ['empty resolution', '', '', false],
].each do |name, app, injected, expected|
  raise name unless NativeResolutions.preserved?('nokogiri', app, injected) == expected
  puts "PASS #{name}"
end
