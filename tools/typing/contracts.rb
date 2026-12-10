# @type self: singleton(Imports::Report)

# Guard records carry a name even though result reporting only reads the reason.
with_value = [
  { :name => 'ruby.version', :reason => 'runtime.version', :value => '2.5.0' },
] #: Array[{ name: String, reason: String, value: String }]

without_value = [
  { :name => 'runtime.fork', :reason => 'runtime.forkless' },
] #: Array[{ name: String, reason: String }]

report = import 'report'
report.aborted(with_value)
report.aborted(without_value)

context = import 'context'
boot = context.boot #: bundle_boot_context
marker = boot[:bundler_setup_marker] #: bool
inherited = boot[:inherited][:injector] #: String?
captured = context.eval[:boot] #: bundle_boot_context
carried = context.eval(boot)[:boot] #: bundle_boot_context
required = context.eval[:inject][:ruby][:selection_required] #: bool
guard = import 'guard'
entry = context.entry(boot) #: injection_entry_context
entry_failures = guard.entry(entry)
report.aborted(entry_failures + guard.intent(:unrequested))
if failures = guard.call(context.eval)
  report.aborted(failures)
end
status = context.eval
bundler = import('bundler')
memfd = import('memfd')
payload = {
  :gemfile_path => '/app/Gemfile',
  :lockfile_path => '/app/Gemfile.lock',
  :gemfile_content => "source 'https://rubygems.org'\n",
  :lockfile_content => "GEM\n",
  :original_gemfile_content => "source 'https://rubygems.org'\n",
  :original_lockfile_content => "GEM\n",
  :context => '',
  :evaluation => '',
} #: bundle_payload
bundler.activate(payload, status)
bundler.fingerprint(status)
memfd.create(payload)
memfd.read(nil)
