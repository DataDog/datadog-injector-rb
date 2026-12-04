# ruby-version-min: 1.8.7

MAGIC = "DDRBMFD\x03"
FIELDS = [:gemfile_path, :lockfile_path, :gemfile_content, :lockfile_content,
          :original_gemfile_content, :original_lockfile_content, :context, :evaluation]
HEADER_SIZE = MAGIC.bytesize + FIELDS.size * 4
MAX_PAYLOAD_SIZE = 64 * 1024 * 1024

MFD_CLOEXEC = 0x0001
MFD_ALLOW_SEALING = 0x0002

F_ADD_SEALS = 1033
F_GET_SEALS = 1034
F_SEAL_SEAL = 0x0001
F_SEAL_SHRINK = 0x0002
F_SEAL_GROW = 0x0004
F_SEAL_WRITE = 0x0008
REQUIRED_SEALS = F_SEAL_SEAL | F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_WRITE

class << self
  attr_reader :error

  def create(payload)
    @error = nil
    close!
    if ENV['DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD'] == 'true'
      @error = RuntimeError.new('memfd transport is disabled')
      return
    end

    data = encode(payload)
    return unless data

    fd = syscall(syscall_number, 'dd-ruby-injector'.dup, MFD_CLOEXEC | MFD_ALLOW_SEALING)
    begin
      io = IO.new(fd, 'w+b')
      written = io.write(data)
      raise IOError, 'short write to memfd' unless written == data.bytesize

      io.flush
      io.fcntl(F_ADD_SEALS, REQUIRED_SEALS)
      raise IOError, 'memfd is not sealed' unless sealed?(io)
      @io = io
      fd
    rescue Exception
      if io
        io.close unless io.closed?
      else
        # IO wrapping failed after the syscall allocated a descriptor.
        syscall(syscall_number == 319 ? 3 : 57, fd)
      end
      raise
    end
  rescue StandardError, NotImplementedError => e
    @error = e
    nil
  end

  def read(value, adopt = false)
    @error = nil
    raise ArgumentError, 'missing or invalid memfd descriptor' unless value && value =~ /\A\d+\z/ && value.to_i >= 3

    fd = value.to_i
    io = if @io && !@io.closed? && @io.fileno == fd
           @io
         else
           IO.new(fd, 'rb', :autoclose => false)
         end
    raise IOError, 'descriptor is not a sealed regular file' unless io.stat.file? && sealed?(io)
    # Recognise our inherited transport before rejecting its version or framing.
    # Never adopt an unrelated descriptor named by an untrusted environment.
    if adopt && io != @io && io.pread(MAGIC.bytesize - 1, 0) == MAGIC[0...-1]
      io.close_on_exec = true
      io.autoclose = true
      close!
      @io = io
    end
    raise ArgumentError, 'memfd transport is disabled' if ENV['DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD'] == 'true'
    raise IOError, 'memfd payload is too large' if io.stat.size > MAX_PAYLOAD_SIZE

    data = io.pread(io.stat.size, 0)
    payload = decode(data)
    raise ArgumentError, 'invalid memfd payload framing' unless payload

    # A fresh exec bootstrap owns an inherited descriptor. Other callers borrow
    # it, so duplicate instead of sharing ownership with their IO wrapper.
    if io != @io
      io = io.dup unless adopt
      io.autoclose = true
      close!
    end
    io.close_on_exec = true
    @io = io
    payload
  rescue StandardError, NotImplementedError => e
    close! if adopt && io && io == @io
    @error = e
    nil
  end

  def matches?(payload, gemfile, lockfile, context = nil)
    return false unless payload && gemfile && lockfile

    gemfile_path = File.expand_path(gemfile.to_s)
    lockfile_path = File.expand_path(lockfile.to_s)

    payload[:gemfile_path] == gemfile_path &&
      payload[:lockfile_path] == lockfile_path &&
      payload[:context] == context &&
      file_content(gemfile_path) == payload[:original_gemfile_content] &&
      file_content(lockfile_path) == payload[:original_lockfile_content]
  rescue StandardError
    false
  end

  def preserve_exec!(args)
    return args unless @io && !@io.closed?

    options = args.last.is_a?(Hash) ? args.pop.dup : {}
    options[@io.fileno] = @io.fileno
    args << options
  end

  def close_exec!(args)
    return args unless @io && !@io.closed?

    options = args.last.is_a?(Hash) ? args.pop.dup : {}
    options[@io.fileno] = :close
    args << options
  end

  def fd
    @io.fileno if @io && !@io.closed?
  end

  def close!
    @io.close if @io && !@io.closed?
  rescue IOError, SystemCallError => e
    @error = e
  ensure
    @io = nil
  end

  def file_content(path)
    File.open(path, File::RDONLY | File::NONBLOCK) do |file|
      stat = file.stat
      raise IOError, 'bundle input is not a regular file' unless stat.file?
      raise IOError, 'bundle input is too large' if stat.size > MAX_PAYLOAD_SIZE
      content = file.read(MAX_PAYLOAD_SIZE + 1) || ''
      raise IOError, 'bundle input grew beyond limit' if content.bytesize > MAX_PAYLOAD_SIZE
      binary(content)
    end
  end

  private

  def syscall(number, *args)
    verbose = $VERBOSE
    begin
      $VERBOSE = nil
      Kernel.send(:syscall, number, *args)
    ensure
      $VERBOSE = verbose
    end
  end

  def syscall_number
    case RUBY_PLATFORM
    when /x86_64-linux/
      319
    when /aarch64-linux/
      279
    else
      raise RuntimeError, "memfd_create is unsupported on #{RUBY_PLATFORM}"
    end
  end

  def encode(payload)
    parts = FIELDS.map { |field| binary(payload.fetch(field)) }

    size = HEADER_SIZE + parts.inject(0) { |sum, part| sum + part.bytesize }
    raise ArgumentError, 'memfd payload is too large' if size > MAX_PAYLOAD_SIZE

    binary(MAGIC) + parts.map { |part| part.bytesize }.pack('N*') + parts.join
  end

  def decode(data)
    return unless data && data.bytesize >= HEADER_SIZE
    return unless data.byteslice(0, MAGIC.bytesize) == binary(MAGIC)

    lengths = data.byteslice(MAGIC.bytesize, FIELDS.size * 4).unpack('N*')
    return unless HEADER_SIZE + lengths.inject(0) { |sum, length| sum + length } == data.bytesize

    offset = HEADER_SIZE
    parts = lengths.map do |length|
      part = data.byteslice(offset, length)
      offset += length
      part
    end

    {
      :gemfile_path => text(parts[0]),
      :lockfile_path => text(parts[1]),
      :gemfile_content => text(parts[2]),
      :lockfile_content => text(parts[3]),
      :original_gemfile_content => parts[4],
      :original_lockfile_content => parts[5],
      :context => parts[6],
      :evaluation => parts[7],
    }
  end

  def sealed?(io)
    io.fcntl(F_GET_SEALS) & REQUIRED_SEALS == REQUIRED_SEALS
  end

  def binary(string)
    string = string.dup
    string.force_encoding(Encoding::BINARY) if defined?(Encoding)
    string
  end

  def text(string)
    string.force_encoding(Encoding::UTF_8) if defined?(Encoding)
    string
  end

end
