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
      raise LoadError, 'original dependency cannot load' if Bundler.failure == :original_load
      raise Gem::MissingSpecError.new('original_missing', '>= 0') if Bundler.failure == :original_missing
      []
    end

    def sources; self; end
    def local_only!; end
    def resolve
      raise GemNotFound, 'injected dependency unavailable' if Bundler.failure == :injected
      raise NoMethodError, 'unexpected resolver error' if Bundler.failure == :unexpected
      raise LoadError, 'injected dependency cannot load' if Bundler.failure == :injected_load
      raise Gem::MissingSpecError.new('injected_missing', '>= 0') if Bundler.failure == :injected_missing
      raise Interrupt, 'interrupted resolution' if Bundler.failure == :interrupt
      raise SystemExit, 'exiting resolution' if Bundler.failure == :exit
      []
    end

    def lock
      raise Errno::ENOSPC if Bundler.failure == :lock
    end
  end

  class Injector
    INJECTED_GEMS = 'injected gems'

    def initialize(deps)
      @deps = deps
      @options = {}
    end

    def build_gem_lines(conservative); ''; end
    def append_to(path, lines)
      raise Errno::EROFS if Bundler.failure == :append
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

      [
        [:original, 'bundler.inject.resolve', 'Bundler::SolveFailure'],
        [:injected, 'bundler.inject.resolve', 'Bundler::GemNotFound'],
        [:unexpected, 'bundler.inject.resolve', 'NoMethodError'],
        [:original_load, 'bundler.inject.resolve', 'LoadError'],
        [:original_missing, 'bundler.inject.resolve', 'Gem::MissingSpecError'],
        [:injected_load, 'bundler.inject.resolve', 'LoadError'],
        [:injected_missing, 'bundler.inject.resolve', 'Gem::MissingSpecError'],
        [:eval, 'bundler.inject.gemfile.eval', 'Errno::EACCES'],
        [:append, 'bundler.inject.gemfile.write', 'Errno::EROFS'],
        [:lock, 'bundler.inject.lockfile.write', 'Errno::ENOSPC'],
      ].each do |failure, reason, type|
        Bundler.failure = failure
        detail = type == 'Gem::MissingSpecError' ? 'gem.spec_missing' : nil
        TestModules.assert_equal([nil, reason, type, detail], Injector.call(context))
      end

      # Isolation still transports control exceptions, but the resolver must
      # not relabel them as ordinary dependency failures.
      [:interrupt, :exit].each do |failure|
        Bundler.failure = failure
        begin
          Injector.call(context)
          raise 'control exception was swallowed'
        rescue Injector::CONTEXT::IsolatedError => error
          TestModules.assert_equal(failure == :interrupt ? 'Interrupt' : 'SystemExit', error.original_class)
        end
      end

      context[:fs][:target] = File.join(path, 'missing-directory')
      TestModules.assert_equal([nil, 'fs.write', 'Errno::ENOENT', nil], Injector.call(context))

      # A writable application directory does not make an existing output writable.
      context[:fs][:target] = path
      generated = File.join(path, 'datadog.gemfile')
      File.unlink(generated)
      Dir.mkdir(generated)
      parent = Process.pid
      marker = File.join(path, 'child-at-exit')
      at_exit do
        File.open(marker, 'a') { |f| f.puts(Process.pid) } unless Process.pid == parent
      end
      descriptors = Dir['/proc/self/fd/*'].length if File.directory?('/proc/self/fd')

      3.times do
        TestModules.assert_equal([nil, 'fs.write', 'Errno::EISDIR', nil], Injector.call(context))
        # A failed injection leaves the marker for children as it was.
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
    puts 'Injection failures: reasons preserved; copy failures reap children without fd leaks or at_exit'
  ensure
    previous ? ENV['DD_INTERNAL_RUBY_INJECTOR'] = previous : ENV.delete('DD_INTERNAL_RUBY_INJECTOR')
  end
end

InjectionFailuresTest.run
