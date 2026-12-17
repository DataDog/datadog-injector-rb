#!/usr/bin/env ruby

def load_memfd
  Module.new.tap do |mod|
    path = File.expand_path('../../src/mod/memfd.rb', __dir__)
    mod.module_eval(File.read(path), path)
  end
end

def assert(message)
  raise message unless yield
end

producer = load_memfd
consumer = load_memfd
content = "gem \"example\"\n" * 100_000
payload = {
  :gemfile_path => '/app/Gemfile',
  :lockfile_path => '/app/Gemfile.lock',
  :gemfile_content => content,
  :lockfile_content => "GEM\n",
  :original_gemfile_content => "gem \"rack\"\n",
  :original_lockfile_content => "GEM\n",
  :context => "context-v2",
  :evaluation => "evaluation",
}

fd = producer.create(payload)
raise producer.error.inspect unless fd

unavailable = load_memfd
unavailable.define_singleton_method(:syscall_number) { raise NotImplementedError, 'syscall unavailable' }
assert('unsupported syscall escaped the optional cache') { unavailable.create(payload).nil? && unavailable.error.is_a?(NotImplementedError) }

unsupported = load_memfd
unsupported.define_singleton_method(:sealed?) { |_| raise NotImplementedError, 'fcntl unavailable' }
assert('unsupported seal lookup escaped the optional cache') { unsupported.read(fd.to_s, true).nil? && unsupported.error.is_a?(NotImplementedError) }
assert('unsupported lookup closed an unrecognised descriptor') { IO.new(fd, 'rb', :autoclose => false).stat.file? }

interrupted = load_memfd
interrupted.define_singleton_method(:sealed?) { |_| raise Interrupt, 'stop cache validation' }
propagated = begin
  interrupted.read(fd.to_s)
  false
rescue Interrupt
  true
end
assert('cache validation swallowed an interrupt') { propagated }

warning_probe = <<~'RUBY'
  mod = Module.new
  mod.module_eval(File.read(ARGV[0]), ARGV[0])
  payload = Hash[mod.const_get(:FIELDS).map { |field| [field, 'test'] }]
  verbose = $VERBOSE
  raise 'cache creation failed' unless mod.create(payload)
  raise 'verbosity changed after cache creation' unless $VERBOSE == verbose
  mod.close!
  Kernel.singleton_class.send(:remove_method, :syscall)
  Kernel.define_singleton_method(:syscall) { |*_| raise NotImplementedError, 'syscall unavailable' }
  raise 'unsupported syscall was accepted' unless mod.create(payload).nil?
  raise 'verbosity changed after syscall failure' unless $VERBOSE == verbose
RUBY
warnings = ['-w']
major, minor = RUBY_VERSION.split('.').map(&:to_i)
warnings << '-W:deprecated' if major > 2 || major == 2 && minor >= 7
warnings.each do |flag|
  rd, wr = IO.pipe
  pid = Process.spawn(RbConfig.ruby, flag, '-e', warning_probe,
                      File.expand_path('../../src/mod/memfd.rb', __dir__),
                      :out => File::NULL, :err => wr)
  wr.close
  stderr = rd.read
  rd.close
  assert("memfd creation failed under #{flag}") { Process.waitpid2(pid).last.success? }
  assert("memfd syscall wrote warnings under #{flag}: #{stderr}") do
    stderr.lines.none? { |line| line.include?('syscall') || line.include?('literal string') }
  end
end

assert('payload did not round-trip') { consumer.read(fd.to_s) == payload }
assert('consumer did not duplicate the borrowed descriptor') { consumer.fd != fd }
fd = consumer.fd
assert('payload is not close-on-exec after validation') do
  IO.new(fd, 'rb', :autoclose => false).close_on_exec?
end
assert('payload is not fully sealed') do
  IO.new(fd, 'rb', :autoclose => false).fcntl(1034) & 15 == 15
end
assert('sealed payload accepted a write') do
  begin
    IO.new(fd, 'wb', :autoclose => false).syswrite('x')
    false
  rescue Errno::EPERM
    true
  end
end

script = 'io = IO.new(ENV.fetch("FD").to_i, "rb", :autoclose => false); io.fcntl(1034)'
pid = Process.spawn(
  { 'FD' => fd.to_s },
  RbConfig.ruby,
  '-e',
  "begin; #{script}; exit 1; rescue Errno::EBADF; exit 0; end",
  { :close_others => false }
)
_, status = Process.waitpid2(pid)
assert('payload descriptor leaked into an unrelated child') { status.success? }

args = [
  RbConfig.ruby,
  '-e',
  'io = IO.new(ENV.fetch("FD").to_i, "rb", :autoclose => false); exit(io.fcntl(1034) & 15 == 15 ? 0 : 1)',
  { :close_others => true },
]
consumer.preserve_exec!(args)
pid = Process.spawn({ 'FD' => fd.to_s }, *args)
_, status = Process.waitpid2(pid)
assert('payload descriptor did not survive exec') { status.success? }

adopt_probe = <<~'RUBY'
  mod = Module.new
  mod.module_eval(File.read(ARGV[0]), ARGV[0])
  fd = ARGV[1].to_i
  raise 'adoption failed' unless mod.read(fd.to_s, true) && mod.fd == fd
  mod.close!
  begin
    IO.new(fd, 'rb', autoclose: false).stat
    raise 'inherited descriptor leaked after deactivation'
  rescue Errno::EBADF
  end
RUBY
pid = Process.spawn(RbConfig.ruby, '-e', adopt_probe,
                    File.expand_path('../../src/mod/memfd.rb', __dir__), fd.to_s,
                    fd => fd, :close_others => true)
assert('exec adoption did not release incoming descriptor') { Process.waitpid2(pid).last.success? }

reject_probe = adopt_probe.sub(
  "raise 'adoption failed' unless mod.read(fd.to_s, true) && mod.fd == fd",
  "raise 'rejection failed' unless mod.read(fd.to_s, true).nil? && mod.error"
)
malformed = load_memfd
malformed.define_singleton_method(:encode) { |_| "DDRBMFD\x03broken" }
malformed_fd = malformed.create(payload)
raise malformed.error.inspect unless malformed_fd
[[fd, 'true'], [malformed_fd, nil]].each do |incoming, disabled|
  pid = Process.spawn({ 'DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD' => disabled },
                      RbConfig.ruby, '-e', reject_probe,
                      File.expand_path('../../src/mod/memfd.rb', __dir__), incoming.to_s,
                      incoming => incoming, :close_others => true)
  assert('rejected inherited descriptor leaked') { Process.waitpid2(pid).last.success? }
end
malformed.close!

args = [
  RbConfig.ruby,
  '-e',
  'begin; IO.new(ENV.fetch("FD").to_i).fcntl(1034); exit 1; rescue Errno::EBADF; exit 0; end',
  { :close_others => false },
]
consumer.close_exec!(args)
pid = Process.spawn({ 'FD' => fd.to_s }, *args)
_, status = Process.waitpid2(pid)
assert('payload descriptor survived an explicit close mapping') { status.success? }

owner = load_memfd
owned_fd = owner.create(payload)
raise owner.error.inspect unless owned_fd
owner.close!
assert('closed payload descriptor remained open') do
  begin
    IO.new(owned_fd, 'rb', :autoclose => false).fcntl(1034)
    false
  rescue Errno::EBADF
    true
  end
end

rd, wr = IO.pipe
assert('pipe was accepted as a payload') { load_memfd.read(rd.fileno.to_s).nil? }
assert('pipe was adopted as a payload') { load_memfd.read(rd.fileno.to_s, true).nil? }
assert('rejected unrelated descriptor was closed') { rd.stat.pipe? }
rd.close
wr.close

%w[invalid -1 0 1 2 99999999999999999999999999].each do |value|
  reader = load_memfd
  assert('invalid descriptor was accepted') { reader.read(value).nil? }
  assert('invalid descriptor has no diagnostic') { reader.error }
end

reader = load_memfd
ENV['DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD'] = 'true'
assert('disabled cache was reused') { reader.read(fd.to_s).nil? && reader.error }
ENV.delete('DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD')

borrowed = producer.fd
consumer.close!
assert('closing consumer closed the borrowed producer descriptor') do
  producer.read(borrowed.to_s) == payload
end
producer.close!

puts 'memfd tests passed'
