# ruby-version-min: 1.8.7

module NativeResolutions
  def self.preserved?(name, original, injected)
    native = /^ {4}#{Regexp.escape(name)} \([^)\n]+-[^)\n]+\)$/
    expected = original.split("\n").grep(native)
    # A Ruby fallback may coexist with native variants, but cannot replace them.
    !expected.empty? && (expected - injected.split("\n").grep(native)).empty?
  end
end
