# ruby-version-min: 1.8.7

require 'tempfile'
require File.expand_path('../support/modules', File.dirname(__FILE__))

module MemfdInputTest
  Memfd = TestModules.import('memfd')

  def self.run
    file = Tempfile.new('injector-input')
    begin
      TestModules.assert_equal('', Memfd.file_content(file.path))
      file.write("source 'https://rubygems.org'\n")
      file.flush
      TestModules.assert_equal("source 'https://rubygems.org'\n", Memfd.file_content(file.path))
    ensure
      file.close!
    end
    puts 'Memory bundle inputs: empty and nonempty regular files preserved'
  end
end

MemfdInputTest.run
