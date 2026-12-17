# ruby-version-min: 2.6

if RUBY_VERSION.to_f < 2.6 || !Process.respond_to?(:fork)
  puts 'Bundler root checks require Ruby 2.6+ with fork'
  exit
end

require 'rubygems'
require 'tmpdir'
require 'fileutils'
require File.expand_path('../support/modules', File.dirname(__FILE__))

# RUBYLIB, a direct `exe/bundle` path, or a command-line `-rbundler/setup`
# can load Bundler's code before the injector runs, without RubyGems
# registering a spec for it. Meanwhile `BUNDLER_VERSION` or an application
# lockfile can name another installed Bundler, which `gem('bundler')` would
# then activate next to the loaded code.
module BundlerRootTest
  Loader = TestModules.import('bundler')

  def self.assert(message)
    raise message unless yield
  end

  # An installed Bundler, with the directory its code loads from. A default
  # gem updated with RubyGems lives in site_ruby, and can leave an older copy
  # without a spec in the stdlib: pair each spec with its own version.
  def self.installed
    Gem::Specification.find_all_by_name('bundler').sort_by(&:version).reverse_each do |spec|
      dirs = spec.full_require_paths
      dirs += RbConfig::CONFIG.values_at('sitelibdir', 'rubylibdir').compact if spec.respond_to?(:default_gem?) && spec.default_gem?
      root = dirs.find do |dir|
        version = File.join(dir, 'bundler', 'version.rb')
        File.file?(version) && File.read(version).include?(%("#{spec.version}"))
      end
      return [spec, root] if root
    end
    nil
  end

  # Install a Bundler that `BUNDLER_VERSION` selects instead. Its code must
  # never load: it only competes for activation.
  def self.compete(dir)
    home = File.join(dir, 'gems')
    lib = File.join(home, 'gems', 'bundler-99.0.0', 'lib')
    FileUtils.mkdir_p([File.join(home, 'specifications'), File.join(lib, 'bundler')])
    File.write(File.join(home, 'specifications', 'bundler-99.0.0.gemspec'),
      "Gem::Specification.new { |s| s.name='bundler'; s.version='99.0.0'; s.summary='Root test'; s.authors=['Test'] }\n")
    File.write(File.join(lib, 'bundler.rb'), "raise 'competing Bundler loaded'\n")
    File.write(File.join(lib, 'bundler', 'version.rb'), "raise 'competing Bundler loaded'\n")
    Gem.use_paths(Gem.dir, [home] + Gem.path)
    ENV['BUNDLER_VERSION'] = '99.0.0'
  end

  # Load from the load path, as RUBYLIB does, but without RubyGems' `require`:
  # it would register a default spec, or activate the competing gem for files
  # that older Bundler versions require by name.
  def self.preload(root)
    $LOAD_PATH.unshift(root)
    Kernel.module_eval do
      alias_method :rubygems_require, :require
      alias_method :require, :gem_original_require
    end
    begin
      require 'bundler'
    ensure
      Kernel.module_eval do
        alias_method :require, :rubygems_require
        private :require
      end
    end
    assert('Bundler spec registered before the injector ran') { !Gem.loaded_specs['bundler'] }
  end

  def self.check(name)
    pid = fork do
      Dir.mktmpdir('bundler-root-') do |dir|
        Dir.chdir(dir) { yield dir }
      end
      puts "PASS bundler root: #{name}"
    end
    Process.wait(pid)
    raise "FAILED bundler root: #{name}" unless $?.success?
  end

  def self.run
    spec, root = installed
    unless spec
      puts 'Bundler root checks require an installed Bundler'
      return
    end

    check('loaded code activates its installed spec') do |dir|
      compete(dir)
      preload(root)
      Loader.send(:require!)
      activated = Gem.loaded_specs['bundler']
      assert("activated #{activated && activated.version} for Bundler #{Bundler::VERSION}") do
        activated && activated.version.to_s == Bundler::VERSION && activated.version == spec.version
      end
      Loader.send(:require!, 'bundler/cli')
      roots = $LOADED_FEATURES.grep(%r{/bundler/(?:version|cli)\.rb\z}).map { |path| File.dirname(File.dirname(path)) }.uniq
      assert("Bundler loaded from multiple roots: #{roots.inspect}") { roots == [File.realpath(root)] }
    end

    # Ruby records resolved paths for loaded features, which must still match
    # a spec installed through a symlinked gem directory.
    check('loaded code matches a spec through symlinks') do |dir|
      store = File.join(dir, 'store')
      FileUtils.mkdir_p(File.join(store, 'lib'))
      FileUtils.cp_r([File.join(root, 'bundler.rb'), File.join(root, 'bundler')], File.join(store, 'lib'))
      home = File.join(dir, 'linked')
      FileUtils.mkdir_p([File.join(home, 'specifications'), File.join(home, 'gems')])
      File.write(File.join(home, 'specifications', "bundler-#{spec.version}.gemspec"),
        "Gem::Specification.new { |s| s.name='bundler'; s.version='#{spec.version}'; s.summary='Root test'; s.authors=['Test'] }\n")
      File.symlink(store, File.join(home, 'gems', "bundler-#{spec.version}"))
      compete(dir)
      Gem.use_paths(Gem.dir, [home] + Gem.path)
      preload(File.join(home, 'gems', "bundler-#{spec.version}", 'lib'))
      Loader.send(:require!)
      activated = Gem.loaded_specs['bundler']
      assert("activated #{activated && activated.loaded_from}") do
        activated && activated.loaded_from == File.join(home, 'specifications', "bundler-#{spec.version}.gemspec")
      end
    end

    # A root with no installed spec, e.g. a source checkout on RUBYLIB, stays
    # unregistered: a spec installed elsewhere does not describe that code.
    check('loaded code without a spec activates nothing') do |dir|
      copy = File.join(dir, 'checkout')
      FileUtils.mkdir_p(copy)
      FileUtils.cp_r([File.join(root, 'bundler.rb'), File.join(root, 'bundler')], copy)
      compete(dir)
      preload(copy)
      Loader.send(:require!)
      assert("activated #{Gem.loaded_specs['bundler'] && Gem.loaded_specs['bundler'].version}") { !Gem.loaded_specs['bundler'] }
    end
  end
end

BundlerRootTest.run
