# ruby-version-min: 2.6

# Inline launches beside the fixture's own Gemfile. `DD_TEST_INLINE` selects a
# pure inline definition, two sequential ones, or a block that first calls
# `Bundler.setup`, which sets up the fixture's Gemfile before inline runs.

require 'bundler/inline'

case ENV['DD_TEST_INLINE']
when 'sequential'
  2.times do
    gemfile do
      source 'https://rubygems.org'
      gem 'rack'
    end
  end
when 'nested-setup'
  gemfile do
    Bundler.setup
    source 'https://rubygems.org'
    gem 'rack'
  end
else
  gemfile do
    source 'https://rubygems.org'
    gem 'rack'
  end
end

puts "injector-probe:inline_bundler=#{Bundler::VERSION}"
puts "injector-probe:inline_datadog=#{Gem.loaded_specs.key?('datadog')}"
puts "injector-probe:inline_session=#{ENV.key?('DD_INTERNAL_RUBY_INJECTOR_BUNDLE')}"
