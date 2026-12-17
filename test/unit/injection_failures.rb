# ruby-version-min: 2.6

if RUBY_VERSION.to_f < 2.6 || !Process.respond_to?(:fork)
  puts 'Injection failure routing requires Ruby 2.6+ with fork'
  exit
end

require 'rubygems'
require 'tmpdir'
require 'fileutils'
require 'pathname'
require File.expand_path('../support/modules', File.dirname(__FILE__))

# Control Bundler failures while exercising the actual injector and isolation boundary.
module Bundler
  VERSION = '2.6.0'
  Path = Struct.new(:explicit_path, :system_path)
  class GemNotFound < StandardError; end
  class SolveFailure < StandardError; end
  class << self
    attr_accessor :failure
    def settings; self; end
    def path; Path.new(nil, true); end
    def temporary(options); yield; end
    def read_file(path); File.read(path); end
    def reset_paths!; end
  end

  class LockfileParser
    def initialize(contents); end
    def specs
      [Gem::Specification.new do |spec|
        spec.name = 'datadog'
        spec.version = '1.0.0'
      end]
    end
  end

  Dependency = Struct.new(:name, :requirement, :options) do
    def force_ruby_platform; options['force_ruby_platform']; end
  end

  class Dsl
    def eval_gemfile(path, contents = nil)
      raise Errno::EACCES if Bundler.failure == :eval
    end

    def dependencies; []; end
    def to_definition(path, options); Definition.new; end
  end

  class Definition
    def specs
      raise SolveFailure, 'original conflict' if Bundler.failure == :original
      []
    end

    def sources; self; end
    def local_only!; end
    def resolve
      raise GemNotFound, 'injected dependency unavailable' if Bundler.failure == :injected
      raise NoMethodError, 'unexpected resolver error' if Bundler.failure == :unexpected
      []
    end

    def to_lock
      raise Errno::ENOSPC if Bundler.failure == :lock
      ''
    end
  end

  class Injector
    INJECTED_GEMS = 'injected gems'

    def initialize(deps)
      @deps = deps
      @options = { :conservative_versioning => true }
    end

    def build_gem_lines(conservative)
      raise Errno::EROFS if Bundler.failure == :gemfile && conservative
      ''
    end
  end
end

module InjectionFailuresTest
  Injector = TestModules.import('injector')
  class << Injector::BUNDLER
    def require!(feature = 'bundler')
      Gem.loaded_specs['bundler'] = Gem::Specification.new do |spec|
        spec.name = 'bundler'
        spec.version = Bundler::VERSION
      end
      false
    end
  end

  def self.run
    previous = ENV['DD_INTERNAL_RUBY_INJECTOR']
    Dir.mktmpdir do |path|
      File.open(File.join(path, 'Gemfile'), 'w') { |f| f.write('') }
      File.open(File.join(path, 'Gemfile.lock'), 'w') { |f| f.write('') }
      context = {
        :inject => { :ruby => { :package => { :gem_home => path, :lockfile => File.join(path, 'Gemfile.lock') } } },
        :bundler => { :bundle_path => path, :gemfile => File.join(path, 'Gemfile'), :lockfile => File.join(path, 'Gemfile.lock') },
        :fs => { :target => path },
      }

      # Building an empty addition would still add separator bytes.
      Bundler.failure = :gemfile
      original = "# no missing dependencies\n"
      empty = Bundler::Injector.new([])
      empty.singleton_class.prepend(Injector::Patch::Injector)
      empty.instance_variable_set(:@original_gemfile_content, original)
      TestModules.assert_equal([], empty.inject(Pathname.new(context[:bundler][:gemfile]), Pathname.new(context[:bundler][:lockfile])))
      TestModules.assert_equal(original, empty.instance_variable_get(:@captured_gemfile_content))

      [
        [:original, 'bundler.inject.resolve', 'Bundler::SolveFailure'],
        [:injected, 'bundler.inject.resolve', 'Bundler::GemNotFound'],
        [:unexpected, 'bundler.inject.resolve', 'NoMethodError'],
        [:eval, 'bundler.inject.gemfile.eval', 'Errno::EACCES'],
        [:gemfile, 'bundler.inject.gemfile.write', 'Errno::EROFS'],
        [:lock, 'bundler.inject.lockfile.write', 'Errno::ENOSPC'],
      ].each do |failure, reason, type|
        Bundler.failure = failure
        TestModules.assert_equal([nil, reason, type], Injector.call(context))
      end

      context[:bundler][:gemfile] = File.join(path, 'missing-Gemfile')
      TestModules.assert_equal([nil, 'fs.read', 'Errno::ENOENT'], Injector.call(context))

      context[:bundler][:gemfile] = path
      parent = Process.pid
      marker = File.join(path, 'child-at-exit')
      at_exit do
        File.open(marker, 'a') { |f| f.puts(Process.pid) } unless Process.pid == parent
      end
      descriptors = Dir['/proc/self/fd/*'].length if File.directory?('/proc/self/fd')

      3.times do
        TestModules.assert_equal([nil, 'fs.read', 'IOError'], Injector.call(context))
        TestModules.assert_equal(previous, ENV['DD_INTERNAL_RUBY_INJECTOR'])
        TestModules.assert_equal(false, File.exist?(marker))
        TestModules.assert_equal(descriptors, Dir['/proc/self/fd/*'].length) if descriptors
        begin
          child = Process.waitpid(-1, Process::WNOHANG)
          raise "Isolated child was not reaped: #{child.inspect}"
        rescue Errno::ECHILD
          # No child, live or zombie, remains after a completed isolated call.
        end
      end
    end
    puts 'Injection failures: reasons preserved; read failures reap children without fd leaks or at_exit'
  ensure
    previous ? ENV['DD_INTERNAL_RUBY_INJECTOR'] = previous : ENV.delete('DD_INTERNAL_RUBY_INJECTOR')
  end
end

InjectionFailuresTest.run
