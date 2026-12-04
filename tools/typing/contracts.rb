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
