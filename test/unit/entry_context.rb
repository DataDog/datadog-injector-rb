# ruby-version-min: 1.8.7

require File.expand_path('../support/modules', File.dirname(__FILE__))

context = TestModules.import('context')
guard = TestModules.import('guard')
bundler = TestModules.import('bundler')
def bundler.status
  raise 'entry context probed Bundler'
end
boot = context.boot
status = context.entry(boot)
TestModules.assert_equal(%w[boot inject ruby runtime], status.keys.map { |key| key.to_s }.sort)
TestModules.assert_equal(true, status[:boot].equal?(boot))

status[:ruby][:version] = '2.3.0'
status[:ruby][:engine] = 'unsupported'
status[:runtime][:fork] = false
status[:inject][:ruby][:force].clear
reasons = guard.entry(status).map { |item| item[:reason] }
%w[runtime.parser runtime.version runtime.engine runtime.forkless].each do |reason|
  TestModules.assert_equal(true, reasons.include?(reason))
end
TestModules.assert_equal(['bundler.unrequested'], guard.intent(:unrequested).map { |item| item[:reason] })
TestModules.assert_equal(['bundler.inline'], guard.intent(:inline).map { |item| item[:reason] })
TestModules.assert_equal(['runtime.observer'], guard.intent(:unsupported).map { |item| item[:reason] })
TestModules.assert_equal([], guard.intent(:requested))
puts 'PASS entry context: real facts without Bundler probing or placeholder fields'
