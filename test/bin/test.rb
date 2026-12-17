INJECTION_DIR = File.expand_path(File.join(__dir__, '..', '..'))

# Idealised syntax
#
# fixture:unbundled
#   for ruby:1.8..3.4 jruby:9.2..9.4
#     telemetry should include start
#     injection should abort
#     abort reason should include bundler.unbundled.gemfile
#
# for fixture:deployment fixture:hot,env:BUNDLER_DEPLOYMENT=true
#   for ruby:1.8..3.4 jruby:9.2..9.4
#     telemetry should include start
#     injection should abort
#     abort reason should include bundler.deployment
#
# for fixture:frozen fixture:hot,env:BUNDLER_FROZEN=true
#   for ruby:1.8..3.4 jruby:9.2..9.4
#     telemetry should include start
#     injection should abort
#     abort reason should include bundler.frozen
#
# fixture:[hot,deployment,frozen],bundle:unlocked
#   for ruby:1.8..3.4 jruby:9.2..9.4
#     telemetry should include start
#     injection should abort
#     abort reason should include bundler.unlocked
#
# for fixture:hot fixture:unbundled,env:BUNDLE_GEMFILE=../hot/Gemfile
#   for ruby:1.8..2.3
#     telemetry should include start
#     telemetry should include runtime.parser
#
#   for ruby:1.8..2.5
#     telemetry should include start
#     telemetry should include runtime.version
#
#   for jruby:9.2..9.4
#     telemetry should include start
#     telemetry should include runtime.engine
#     telemetry should include runtime.forkless
#
#   for ruby:2.6..3.4
#     injection should start
#       telemetry should include start
#     injection should proceed
#       telemetry should include start
#     injection should succeed
#       telemetry should include complete

SUITE = [
  { fixture: 'bundler' } => {
    [{}, { env: 'PRELOAD_BUNDLER=true' }, { env: ['GEM_HOME=/tmp/gh', 'GEM_PATH=/tmp/gh'] }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include start',
        'injection should abort',
        'telemetry should not include error',
      ],
    },
  },
  [
    { fixture: 'hot', bundle: 'unlocked' },
    { fixture: 'deployment', bundle: 'unlocked' },
    { fixture: 'frozen', bundle: 'unlocked' },
    { fixture: 'vendored', bundle: 'unlocked' },
    { fixture: 'unbundled' },
  ] => {
    [
      { engine: 'ruby', version: '1.8' },
      { engine: 'ruby', version: '1.9' },
      { engine: 'ruby', version: '2.0' },
      { engine: 'ruby', version: '2.1' },
      { engine: 'ruby', version: '2.2' },
      { engine: 'ruby', version: '2.3' },
      { engine: 'ruby', version: '2.4' },
      { engine: 'ruby', version: '2.5' },
      { engine: 'ruby', version: '2.6' },
      { engine: 'ruby', version: '2.7' },
      { engine: 'ruby', version: '3.0' },
      { engine: 'ruby', version: '3.1' },
      { engine: 'ruby', version: '3.2' },
      { engine: 'ruby', version: '3.3' },
      { engine: 'ruby', version: '3.4' },
      { engine: 'ruby', version: '3.5' },
      { engine: 'ruby', version: '4.0' },
      { engine: 'jruby', version: '9.2' },
      { engine: 'jruby', version: '9.3' },
      { engine: 'jruby', version: '9.4' },
      { engine: 'jruby', version: '10.0' },
    ] => [
      'telemetry should include metadata.tracer_version',
      'telemetry should include start',
      'injection should abort',
      'abort reason should include bundler.unlocked',
      'telemetry start should not include result report',
      'telemetry conclusion should include result report',
      'reported result type should be abort',
    ],
  },

  { fixture: 'unbundled' } => {
    [
      { engine: 'ruby', version: '1.8' },
      { engine: 'ruby', version: '1.9' },
      { engine: 'ruby', version: '2.0' },
      { engine: 'ruby', version: '2.1' },
      { engine: 'ruby', version: '2.2' },
      { engine: 'ruby', version: '2.3' },
      { engine: 'ruby', version: '2.4' },
      { engine: 'ruby', version: '2.5' },
      { engine: 'ruby', version: '2.6' },
      { engine: 'ruby', version: '2.7' },
      { engine: 'ruby', version: '3.0' },
      { engine: 'ruby', version: '3.1' },
      { engine: 'ruby', version: '3.2' },
      { engine: 'ruby', version: '3.3' },
      { engine: 'ruby', version: '3.4' },
      { engine: 'ruby', version: '3.5' },
      { engine: 'ruby', version: '4.0' },
      { engine: 'jruby', version: '9.2' },
      { engine: 'jruby', version: '9.3' },
      { engine: 'jruby', version: '9.4' },
      { engine: 'jruby', version: '10.0' },
    ] => [
      'telemetry should include metadata.tracer_version',
      'telemetry should include start',
      'injection should abort',
      'abort reason should include bundler.unbundled.gemfile',
      'telemetry start should not include result report',
      'telemetry conclusion should include result report',
      'reported result type should be abort',
    ],
  },

  { bundle: 'locked' } => [
    [{ fixture: 'vendored', env: 'BUNDLE_DEPLOYMENT=true', packaged: true }, { fixture: 'deployment', env: 'BUNDLE_PATH=/bundle', packaged: true }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should proceed',
        'injection should succeed',
        'telemetry should include complete',
        'abort reason should be empty',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'deployment', packaged: true }, { fixture: 'hot', env: 'BUNDLE_DEPLOYMENT=true', packaged: true }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should proceed',
        'injection should succeed',
        'telemetry should include complete',
        'abort reason should be empty',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'frozen', packaged: true }, { fixture: 'hot', env: 'BUNDLE_FROZEN=true', packaged: true }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should proceed',
        'injection should succeed',
        'telemetry should include complete',
        'abort reason should be empty',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'vendored' }, { fixture: 'hot', env: 'BUNDLE_PATH=/bundle' }] => {
      [
        { engine: 'ruby', version: '1.8' },
        { engine: 'ruby', version: '1.9' },
        { engine: 'ruby', version: '2.0' },
        { engine: 'ruby', version: '2.1' },
        { engine: 'ruby', version: '2.2' },
        { engine: 'ruby', version: '2.3' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should abort',
        'abort reason should include runtime.parser',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be abort',
      ],
      [
        { engine: 'ruby', version: '1.8' },
        { engine: 'ruby', version: '1.9' },
        { engine: 'ruby', version: '2.0' },
        { engine: 'ruby', version: '2.1' },
        { engine: 'ruby', version: '2.2' },
        { engine: 'ruby', version: '2.3' },
        { engine: 'ruby', version: '2.4' },
        { engine: 'ruby', version: '2.5' },
        { engine: 'ruby', version: '3.5' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should abort',
        'abort reason should include runtime.version',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be abort',
      ],
      [
        { engine: 'jruby', version: '9.2' },
        { engine: 'jruby', version: '9.3' },
        { engine: 'jruby', version: '9.4' },
        { engine: 'jruby', version: '10.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should abort',
        'abort reason should include runtime.engine',
        'abort reason should include runtime.forkless',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be abort',
      ],
      [
        { engine: 'ruby', version: '2.6', packaged: true },
        { engine: 'ruby', version: '2.7', packaged: true },
        { engine: 'ruby', version: '3.0', packaged: true },
        { engine: 'ruby', version: '3.1', packaged: true },
        { engine: 'ruby', version: '3.2', packaged: true },
        { engine: 'ruby', version: '3.3', packaged: true },
        { engine: 'ruby', version: '3.4', packaged: true },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version', packaged: true },
        { engine: 'ruby', version: '4.0', packaged: true },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should proceed',
        'injection should succeed',
        'telemetry should include complete',
        'abort reason should be empty',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    { fixture: 'hot' } => {
      [
        { engine: 'ruby', version: '1.8' },
        { engine: 'ruby', version: '1.9' },
        { engine: 'ruby', version: '2.0' },
        { engine: 'ruby', version: '2.1' },
        { engine: 'ruby', version: '2.2' },
        { engine: 'ruby', version: '2.3' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should abort',
        'abort reason should include runtime.parser',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be abort',
      ],
      [
        { engine: 'ruby', version: '1.8' },
        { engine: 'ruby', version: '1.9' },
        { engine: 'ruby', version: '2.0' },
        { engine: 'ruby', version: '2.1' },
        { engine: 'ruby', version: '2.2' },
        { engine: 'ruby', version: '2.3' },
        { engine: 'ruby', version: '2.4' },
        { engine: 'ruby', version: '2.5' },
        { engine: 'ruby', version: '3.5' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should abort',
        'abort reason should include runtime.version',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be abort',
      ],
      [
        { engine: 'jruby', version: '9.2' },
        { engine: 'jruby', version: '9.3' },
        { engine: 'jruby', version: '9.4' },
        { engine: 'jruby', version: '10.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should abort',
        'abort reason should include runtime.engine',
        'abort reason should include runtime.forkless',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be abort',
      ],
      [
        { engine: 'ruby', version: '2.6', packaged: true },
        { engine: 'ruby', version: '2.7', packaged: true },
        { engine: 'ruby', version: '3.0', packaged: true },
        { engine: 'ruby', version: '3.1', packaged: true },
        { engine: 'ruby', version: '3.2', packaged: true },
        { engine: 'ruby', version: '3.3', packaged: true },
        { engine: 'ruby', version: '3.4', packaged: true },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version', packaged: true },
        { engine: 'ruby', version: '4.0', packaged: true },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include start',
        'injection should proceed',
        'injection should succeed',
        'telemetry should include complete',
        'abort reason should be empty',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },

    [{ resolution: :local }] => [

    { fixture: 'frozen', inject: true, injector: 'datadog', packaged: true } => {
      { checksums: false } => {
        [
          { engine: 'ruby', version: '2.6' },
          { engine: 'ruby', version: '2.7' },
          { engine: 'ruby', version: '3.0' },
          { engine: 'ruby', version: '3.1' },
          { engine: 'ruby', version: '3.2' },
          { engine: 'ruby', version: '3.3' },
          { engine: 'ruby', version: '3.4' },
          { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
          { engine: 'ruby', version: '4.0' },
        ] => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include complete',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
          'virtual gemfile should be available',
          'virtual lockfile should be available',
          'virtual gemfile should include datadog',
          'virtual lockfile should include datadog',
          'virtual lockfile should preserve checksum mode',
          'gem datadog should have require option',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be success',
        ],
      },
      { checksums: true } => {
        [
          { engine: 'ruby', version: '3.1' },
          { engine: 'ruby', version: '3.2' },
          { engine: 'ruby', version: '3.3' },
          { engine: 'ruby', version: '3.4' },
          { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
          { engine: 'ruby', version: '4.0' },
        ] => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include complete',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
          'virtual gemfile should be available',
          'virtual lockfile should be available',
          'virtual gemfile should include datadog',
          'virtual lockfile should include datadog',
          'virtual lockfile should preserve checksum mode',
          'virtual lockfile should have complete checksums',
          'gem datadog should have require option',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be success',
        ],
      },
    },
    [{ fixture: 'force_ruby', inject: true, injector: 'datadog', packaged: true }, { fixture: 'hot', force_ruby_platform: true, inject: true, injector: 'datadog', packaged: true }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'app gemfile should not include datadog',
        'app lockfile should not include datadog',
        'virtual gemfile should be available',
        'virtual lockfile should be available',
        'virtual gemfile should include datadog',
        'virtual lockfile should include datadog',
        'gemfile should be patched in memory',
        'lockfile should be patched in memory',
        'gem datadog should have require option',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    { fixture: 'hot', inject: true, injector: 'datadog', packaged: true } => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'app gemfile should not include datadog',
        'app lockfile should not include datadog',
        'virtual gemfile should be available',
        'virtual lockfile should be available',
        'virtual gemfile should include datadog',
        'virtual lockfile should include datadog',
        'gemfile should be patched in memory',
        'lockfile should be patched in memory',
        'gem datadog should have require option',
        'memfd should be sealed',
        'memfd should be reused',
        'payload content should not be stored in environment',
        'generated bundle files should not exist',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'hot', env: 'DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD=true', inject: true, injector: 'datadog', memfd: 'fallback', packaged: true }, { fixture: 'vendored', env: 'DD_INTERNAL_RUBY_INJECTOR_DISABLE_MEMFD=true', inject: true, injector: 'datadog', memfd: 'fallback', packaged: true }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '3.4' },
      ] => [
        'telemetry should include complete',
        'gemfile should be patched in memory',
        'lockfile should be patched in memory',
        'datadog should be loaded after fallback',
        'missing memfd should re-resolve',
        'child should resolve the expected graph',
        'child should load datadog',
        'vendored Gem.dir should match GEM_HOME',
        'payload content should not be stored in environment',
        'reported result type should be success',
      ],
    },
    { fixture: 'hot', inject: true, injector: 'datadog', launch: 'direct-setup', packaged: true } => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '3.4' },
      ] => [
        'telemetry should include complete',
        'datadog should be loaded after fallback',
        'datadog instrumentation should be required',
        'memfd should be sealed',
        'bundler setup should not remain eager',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'hot' }, { fixture: 'vendored' }] => {
      { inject: true, injector: 'datadog', launch: 'native-entrypoint', packaged: true } => {
        [{ startup: 'exec' }, { startup: 'load' }, { startup: 'forced-exec' }] => {
          [
            { engine: 'ruby', version: '2.6' },
            { engine: 'ruby', version: '2.7' },
            { engine: 'ruby', version: '3.4' },
          ] => [
            'telemetry should include complete',
            'native entrypoint should exercise the selected launch path',
            'child should resolve the expected graph',
            'child should load datadog',
            'memfd should be close-on-exec',
            'bundler setup should not remain eager',
            'telemetry should not include error',
            'reported result type should be success',
          ],
        },
      },
    },
    { fixture: 'hot', inject: true, injector: 'datadog', launch: 'gemdeps', packaged: true } => {
      [
        { engine: 'ruby', version: '3.4', env: ['RUBYGEMS_GEMDEPS=-', 'BUNDLE_GEMFILE=gem.deps.rb'] },
        { engine: 'ruby', version: '3.4', env: ['RUBYGEMS_GEMDEPS=gem.deps.rb', 'BUNDLE_GEMFILE=gem.deps.rb'] },
      ] => [
        'telemetry should include complete',
        'datadog should be loaded after fallback',
        'datadog instrumentation should be required',
        'memfd should be sealed',
        'bundler setup should not remain eager',
        'RubyGems gemdeps should select its dependency file',
        'reported result type should be success',
      ],
    },
    { fixture: 'hot', inject: true, injector: 'datadog', launch: 'gemdeps-precedence', packaged: true, env: 'RUBYGEMS_GEMDEPS=-' } => {
      [
        { dependency_files: 'both', startup: 'bundler' },
        { dependency_files: 'both', startup: 'gemdeps' },
        { dependency_files: 'both', startup: 'bundler', env: 'RUBYGEMS_GEMDEPS=gem.deps.rb' },
        { dependency_files: 'both', startup: 'gemdeps', env: 'RUBYGEMS_GEMDEPS=gem.deps.rb' },
        { dependency_files: 'gemdeps', startup: 'gemdeps' },
      ] => {
        [{ engine: 'ruby', version: '2.6' }, { engine: 'ruby', version: '3.4' }] => [
          'injection should abort',
          'abort reason should include bundler.gemdeps',
          'gemdeps boot mode should preserve its dependency file',
          'gemdeps boot mode should preserve instrumentation eligibility',
          'telemetry should not include error',
          'reported result type should be abort',
        ],
      },
      { dependency_files: 'gemdeps', startup: 'bundler' } => {
        [{ engine: 'ruby', version: '2.6' }, { engine: 'ruby', version: '3.4' }] => [
          'injection should abort',
          'abort reason should include bundler.unrequested',
          'gemdeps boot mode should preserve its dependency file',
          'gemdeps boot mode should preserve instrumentation eligibility',
          'telemetry should not include error',
          'reported result type should be abort',
        ],
      },
      [
        { dependency_files: 'gemfile', startup: 'bundler' },
        { dependency_files: 'gemfile', startup: 'gemdeps' },
        { dependency_files: 'both', startup: 'bundler', env: 'BUNDLE_GEMFILE=gem.deps.rb' },
        { dependency_files: 'both', startup: 'gemdeps', env: 'BUNDLE_GEMFILE=gem.deps.rb' },
      ] => {
        [{ engine: 'ruby', version: '2.6' }, { engine: 'ruby', version: '3.4' }] => [
          'telemetry should include complete',
          'gemdeps boot mode should preserve its dependency file',
          'gemdeps boot mode should preserve instrumentation eligibility',
          'telemetry should not include error',
          'reported result type should be success',
        ],
      },
    },
    # Eager preparation used to complete here for the fixture's own Gemfile.
    # Deferred, such a completion would describe a bundle inline never uses.
    { fixture: 'hot', inject: true, injector: 'datadog', launch: 'inline', packaged: true } => {
      [
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_INLINE=sequential' },
      ] => [
        'injection should abort',
        'abort reason should include bundler.inline',
        'telemetry should conclude once',
        'inline definition should remain separate',
        'telemetry should not include error',
        'reported result type should be abort',
      ],
      # The block's own `Bundler.setup` is an ordinary request for the fixture's
      # Gemfile, observed before inline reaches its runtime.
      { engine: 'ruby', version: '3.4', env: 'DD_TEST_INLINE=nested-setup' } => [
        'telemetry should include complete',
        'telemetry should conclude once',
        'setup inside inline should keep the ordinary route',
        'generated bundle files should not exist',
        'telemetry should not include error',
        'reported result type should be success',
      ],
    },
    { fixture: 'hot', inject: true, injector: 'datadog', launch: 'log-context', packaged: true } => {
      { engine: 'ruby', version: '3.4' } => [
        'configuration credentials should not appear in logs',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'hot', inject: true, injector: 'datadog', launch: 'child', packaged: true }, { fixture: 'vendored', inject: true, injector: 'datadog', launch: 'child', packaged: true }] => {
      { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=cache-hit' } => [
        'telemetry should include complete',
        'memfd should be reused',
        'child should resolve the expected graph',
        'child should load datadog',
        'memfd should be sealed',
        'memfd should be close-on-exec',
        'vendored Gem.dir should match GEM_HOME',
        'bundler setup should not remain eager',
        'reported result type should be success',
      ],
      [
        { engine: 'ruby', version: '2.6', env: 'DD_TEST_BUNDLE_CHILD=plain' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=plain' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=nested-bundle-exec' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=close-others' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=invalid-descriptor' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=cache-disabled' },
        { engine: 'ruby', version: '2.6', env: 'DD_TEST_BUNDLE_CHILD=original-env' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=original-env' },
        { engine: 'ruby', version: '4.0', env: 'DD_TEST_BUNDLE_CHILD=original-env' },
        { engine: 'ruby', version: '2.6', env: 'DD_TEST_BUNDLE_CHILD=reset-child' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=reset-child' },
        { engine: 'ruby', version: '4.0', env: 'DD_TEST_BUNDLE_CHILD=reset-child' },
      ] => [
        'telemetry should include complete',
        'bundle child should re-resolve',
        'child should resolve the expected graph',
        'child should load datadog',
        'memfd should be sealed',
        'memfd should be close-on-exec',
        'vendored Gem.dir should match GEM_HOME',
        'bundler setup should not remain eager',
        'reported result type should be success',
      ],
    },
    { fixture: 'hot', inject: true, injector: 'datadog', launch: 'child', packaged: true } => {
      { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=context-path' } => [
        'telemetry should include complete',
        'bundle child should re-resolve',
        'child should resolve the expected graph',
        'changed bundle path should use the installed app graph',
        'child should load datadog',
        'memfd should be sealed',
        'memfd should be close-on-exec',
        'vendored Gem.dir should match GEM_HOME',
        'bundler setup should not remain eager',
        'reported result type should be success',
      ],
    },
    { fixture: 'hot', inject: true, injector: 'datadog', launch: 'unbundled-child', packaged: true } => {
      [
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=unbundled' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=unbundled-hash' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=unbundled-block' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=unbundled-inplace' },
        { engine: 'ruby', version: '3.4', env: 'DD_TEST_BUNDLE_CHILD=unbundled-away' },
      ] => [
        'telemetry should include complete',
        'unbundled child should not inherit virtual bundle',
        'unbundled child should close memfd',
        'unbundled child should report explicit environment abort',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'vendored', inject: true, injector: 'datadog', packaged: true }, { fixture: 'hot', env: 'BUNDLE_PATH=/bundle', inject: true, injector: 'datadog', packaged: true }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'app gemfile should not include datadog',
        'app lockfile should not include datadog',
        'virtual gemfile should be available',
        'virtual lockfile should be available',
        'virtual gemfile should include datadog',
        'virtual lockfile should include datadog',
        'gemfile should be patched in memory',
        'lockfile should be patched in memory',
        'gem datadog should have require option',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    [{ fixture: 'vendored', env: 'BUNDLE_DEPLOYMENT=true', inject: true, injector: 'datadog', packaged: true }, { fixture: 'deployment', env: 'BUNDLE_PATH=/bundle', inject: true, injector: 'datadog', packaged: true }] => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'app gemfile should not include datadog',
        'app lockfile should not include datadog',
        'virtual gemfile should be available',
        'virtual lockfile should be available',
        'virtual gemfile should include datadog',
        'virtual lockfile should include datadog',
        'gemfile should be patched in memory',
        'lockfile should be patched in memory',
        'gem datadog should have require option',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    { fixture: 'deployment', inject: true, injector: 'datadog', packaged: true } => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'app gemfile should not include datadog',
        'app lockfile should not include datadog',
        'virtual gemfile should be available',
        'virtual lockfile should be available',
        'virtual gemfile should include datadog',
        'virtual lockfile should include datadog',
        'gemfile should be patched in memory',
        'lockfile should be patched in memory',
        'gem datadog should have require option',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    { fixture: 'vendored', inject: true, injector: 'datadog', packaged: true, engine: 'ruby', script: 'nested.rb' } => {
      [{ version: '2.7' }, { version: '3.4' }] => {
        [{ entrypoint: 'src/injector.rb' }, { entrypoint: 'test/bin/auto_inject' }] => {
          [{}, { command: 'load' }, { command: 'load', env: 'BUNDLE_DISABLE_EXEC_LOAD=true' }] => [
            'telemetry should include complete',
            'telemetry should not include error',
          ],
        },
      },
    },
    { fixture: 'git', isolated: true, inject: true, injector: 'datadog', packaged: true } => {
      [
        { env: 'BUNDLE_PATH=vendor/git' },
        { env: ['BUNDLE_PATH=vendor/git', 'BUNDLE_DEPLOYMENT=true'] },
        { env: 'BUNDLE_DEPLOYMENT=true' },
        { env: 'BUNDLE_APP_CONFIG=config/deployment' },
        { env: ['BUNDLE_APP_CONFIG=config/path', 'BUNDLE_PATH=vendor/unused', 'BUNDLE_DEPLOYMENT=true'] },
      ] => {
        [{ command: 'ruby' }, { command: 'load' }, {},
         { command: 'subdirectory', env: 'BUNDLE_PATH_RELATIVE_TO_CWD=true' }] => {
          [
            { engine: 'ruby', version: '2.6' },
            { engine: 'ruby', version: '2.7' },
            # Bundler 4 requires newer Git than the canonical images provide.
            { engine: 'ruby', version: '3.0' },
            { engine: 'ruby', version: '3.1' },
          ] => [
            'telemetry should include complete',
            'telemetry should not include error',
            'app gemfile should not include datadog',
            'app lockfile should not include datadog',
            'virtual gemfile should include datadog',
            'virtual lockfile should include datadog',
            'virtual lockfile should preserve checksum mode',
            'reported result type should be success',
          ],
        },
      },
    },
    { inject: true, injector: 'datadog', packaged: true, reselect: true } => {
      [{ fixture: 'hot' }, { fixture: 'vendored' }, { fixture: 'deployment' }] => {
        [
          { engine: 'ruby', version: '2.6' },
          { engine: 'ruby', version: '3.4' },
          { engine: 'ruby', version: '4.0' },
        ] => [
          'telemetry should include complete',
          'telemetry should not include error',
          'reselection should keep the selected gemfile',
          'reselection should not rewrite the selected gemfile',
          'reselection should keep the selected lockfile',
        ],
      },
    },
    { fixture: 'partial', isolated: true, inject: true, injector: 'datadog', packaged: true } => {
      [
        { install: false, command: 'install', env: 'BUNDLE_PATH=vendor/partial' },
        { env: 'BUNDLE_PATH=vendor/partial' },
        { env: 'BUNDLE_DEPLOYMENT=true' },
      ] => {
        [
          { engine: 'ruby', version: '2.6' },
          { engine: 'ruby', version: '3.4' },
          { engine: 'ruby', version: '4.0' },
        ] => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include complete',
          'telemetry should not include error',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
          'virtual gemfile should be available',
          'virtual lockfile should be available',
          'virtual gemfile should include datadog',
          'virtual lockfile should include datadog',
          'gem datadog should have require option',
          'generated bundle files should not exist',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be success',
        ],
      },
    },
    { fixture: 'inactive', isolated: true, env: 'BUNDLE_PATH=vendor/inactive', inject: true, injector: 'datadog', packaged: true, engine: 'ruby', version: '2.6' } => {
      [{}, { install: false, command: 'install' }] => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'telemetry should not include error',
        'virtual gemfile should include did_you_mean',
        'generated bundle files should not exist',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    },
    { inject: true, injector: 'datadog', packaged: true } => {
      [
        { engine: 'ruby', version: '2.6' },
        { engine: 'ruby', version: '2.7' },
        { engine: 'ruby', version: '3.0' },
        { engine: 'ruby', version: '3.1' },
        { engine: 'ruby', version: '3.2' },
        { engine: 'ruby', version: '3.3' },
        { engine: 'ruby', version: '3.4' },
        { engine: 'ruby', version: '3.5', env: 'DD_INTERNAL_RUBY_INJECTOR_FORCE=ruby.version' },
        { engine: 'ruby', version: '4.0' },
      ] => {
        { fixture: 'binary' } => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include complete',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
          'virtual gemfile should be available',
          'virtual lockfile should be available',
          'virtual gemfile should include datadog',
          'virtual lockfile should include datadog',
          'gemfile should be patched in memory',
          'lockfile should be patched in memory',
          'gem datadog should have require option',
          'gem nokogiri should have binary resolutions',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be success',
        ],
        { fixture: 'common' } => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include complete',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
          'virtual gemfile should be available',
          'virtual lockfile should be available',
          'virtual gemfile should include datadog',
          'virtual lockfile should include datadog',
          'gemfile should be patched in memory',
          'lockfile should be patched in memory',
          'gem datadog should have require option',
          'gem ffi should have version from app',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be success',
        ],
        { fixture: 'conflict' } => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include error',
          'error reason should include bundler.inject.resolve',
          'error type should be Bundler::SolveFailure',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
        # TODO: disabled due to race condition on naive deletion
        # 'new gemfile should not exist',
        # 'new lockfile should not exist',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be error',
          'telemetry should not include complete',
        ],
        { fixture: 'group' } => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include complete',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
          'virtual gemfile should be available',
          'virtual lockfile should be available',
          'virtual gemfile should include datadog',
          'virtual lockfile should include datadog',
          'gemfile should be patched in memory',
          'lockfile should be patched in memory',
          'gem datadog should have require option',
          'gem ffi should have version from app',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be success',
        ],
        [{ fixture: 'transitive' }, { fixture: 'transitive', isolated: true, env: 'BUNDLE_PATH=vendor/transitive' }] => [
          'telemetry should include metadata.tracer_version',
          'telemetry should include complete',
          'telemetry should not include error',
          'app gemfile should not include datadog',
          'app lockfile should not include datadog',
          'virtual gemfile should be available',
          'virtual lockfile should be available',
          'virtual gemfile should include datadog',
          'virtual lockfile should include datadog',
          'gem datadog should have require option',
          'virtual gemfile should not include transitive gems',
          'transitive gems should have versions from app',
          'telemetry start should not include result report',
          'telemetry conclusion should include result report',
          'reported result type should be success',
        ]
      }
    },
    { inject: true, injector: 'datadog', packaged: true, engine: 'ruby', version: '4.0' } => {
      { fixture: 'direct_datadog' } => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'telemetry should not include error',
        'app gemfile should include datadog',
        'app lockfile should include datadog',
        'virtual gemfile should include one datadog',
        'virtual lockfile should include datadog',
        'gem datadog should not have require option',
        'gem datadog should have version from app',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
      { fixture: 'transitive_datadog' } => [
        'telemetry should include metadata.tracer_version',
        'telemetry should include complete',
        'telemetry should not include error',
        'app gemfile should not include datadog',
        'app lockfile should include datadog',
        'virtual gemfile should include one datadog',
        'virtual lockfile should include datadog',
        'gem datadog should have require option',
        'gem datadog should have version from app',
        'telemetry start should not include result report',
        'telemetry conclusion should include result report',
        'reported result type should be success',
      ],
    }

    ]
  ]
]

def merge_dimensions(inherited, local)
  inherited.merge(local) do |key, left, right|
    key == :env ? Array(left) + Array(right) : right
  end
end

def flatten(val, ele=nil, acc=nil)
  ele ||= {}
  acc ||= []

  case val
  when String, Symbol
    acc << ele.merge(:test => val)
  when Array
    val.each { |v| flatten(v, ele, acc) }
  when Hash
    val.each do |k, v|
      case k
      when Symbol, String
        flatten(v, ele.merge(k => true), acc)
      when Array
        k.each { |kv| flatten(v, merge_dimensions(ele, kv), acc) }
      when Hash
        flatten(v, merge_dimensions(ele, k), acc)
      end
    end
  end

  acc
end

def environment(group)
  Array(group[:env]).each_with_object({}) do |assignment, env|
    key, value = assignment.split('=', 2)
    env[key] = value
  end
end

EXAMPLES = {}

def example(desc, &block)
  EXAMPLES[desc] = block
end

example 'telemetry should include metadata.tracer_version' do |context|
  context.telemetry.all? { |e| e['metadata']['tracer_version'] == '1.2.3' }
end

example 'telemetry should include start' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.start' } }
end

example 'injection should abort' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' } }
end

example 'abort reason should include runtime.version' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:runtime.version') } }
end

example 'abort reason should include runtime.parser' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:runtime.parser') } }
end

example 'abort reason should include bundler.deployment' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:bundler.deployment') } }
end

example 'abort reason should include bundler.unbundled.gemfile' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:bundler.unbundled.gemfile') } }
end

example 'abort reason should include bundler.gemdeps' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:bundler.gemdeps') } }
end

example 'abort reason should include bundler.unrequested' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:bundler.unrequested') } }
end

example 'abort reason should include bundler.inline' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:bundler.inline') } }
end

example 'telemetry should conclude once' do |context|
  context.telemetry.count { |e| e['metadata'].key?('result') } == 1
end

example 'abort reason should include bundler.unlocked' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:bundler.unlocked') } }
end

example 'abort reason should include bundler.vendored' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:bundler.vendored') } }
end

example 'abort reason should include runtime.engine' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:runtime.engine') } }
end

example 'abort reason should include runtime.forkless' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.abort' && p['tags'].include?('reason:runtime.forkless') } }
end

example 'telemetry start should not include result report' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.start' } && !e['metadata'].key?('result') }
end

example 'telemetry conclusion should include result report' do |context|
  context.telemetry.any? { |e| e['points'].none? { |p| p['name'] == 'library_entrypoint.start' } && e['metadata'].key?('result') }
end

example 'reported result type should be success' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result'] == 'success' } }
end

example 'reported result type should be abort' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result'] == 'abort' } }
end

example 'reported result type should be error' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result'] == 'error' } }
end

example 'reported result class should be success' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result_class'] == 'success' } }
end

example 'reported result class should be success_cached' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result_class'] == 'success_cached' } }
end

example 'reported result class should be incompatible_component' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result_class'] == 'incompatible_component' } }
end

example 'reported result class should be incompatible_dependency' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result_class'] == 'incompatible_dependency' } }
end

example 'reported result class should be internal_error' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| e['metadata']['result_class'] == 'internal_error' } }
end

example 'injection should proceed' do |context|
  # TODO: do it with logs
  true
end

example 'injection should succeed' do |context|
  # TODO: do it with logs
  true
end

example 'telemetry should include complete' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.complete' } }
end

example 'abort reason should be empty' do |context|
  context.telemetry.all? { |e| e['points'].all? { |p| p['name'] != 'library_entrypoint.abort' } }
end

example 'telemetry should include error' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.error' } }
end

example 'telemetry should not include error' do |context|
  context.telemetry.none? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.error' } }
end

# Children of a failed injection, such as the process `bundle exec` starts, must
# not take the inherited marker for a completed one and report cached success.
example 'telemetry should not include complete' do |context|
  context.telemetry.none? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.complete' } }
end

example 'error reason should include bundler.inject.resolve' do |context|
  context.telemetry.any? { |e| e['points'].any? { |p| p['name'] == 'library_entrypoint.error' && p['tags'].include?('reason:bundler.inject.resolve') } }
end

example 'error type should be Bundler::SolveFailure' do |context|
  points = context.telemetry.flat_map { |event| event['points'] }.select { |point| point['name'] == 'library_entrypoint.error' }
  !points.empty? && points.all? { |point| point['tags'].grep(/^error_type:/) == ['error_type:Bundler::SolveFailure'] }
end

example 'app gemfile should not include datadog' do |context|
  gemfile = File.join(context.path, 'Gemfile')
  !File.read(gemfile).include?('gem "datadog"') rescue nil
end

example 'app gemfile should include datadog' do |context|
  gemfile = File.join(context.path, 'Gemfile')
  File.readlines(gemfile).grep(/^gem ["']datadog["']/).one? rescue nil
end

example 'app lockfile should not include datadog' do |context|
  lockfile = File.join(context.path, 'Gemfile.lock')
  !File.read(lockfile).include?(' datadog ') rescue nil
end

example 'app lockfile should include datadog' do |context|
  lockfile = File.join(context.path, 'Gemfile.lock')
  File.readlines(lockfile).grep(/^\s{4}datadog \(/).one? rescue nil
end

example 'virtual gemfile should include datadog' do |context|
  context.stdout.include?('injector-probe:gemfile_datadog=true')
end

example 'virtual lockfile should include datadog' do |context|
  context.stdout.include?('injector-probe:lockfile_datadog=true')
end

example 'virtual gemfile should include one datadog' do |context|
  context.stdout.include?('injector-probe:gemfile_datadog_count=1')
end

example 'virtual lockfile should preserve checksum mode' do |context|
  context.stdout.include?('injector-probe:checksum_mode_preserved=true')
end

example 'virtual lockfile should have complete checksums' do |context|
  context.stdout.include?('injector-probe:checksums_complete=true')
end

example 'gem datadog should have require option' do |context|
  context.stdout.include?('injector-probe:datadog_require=true')
end

example 'gem datadog should not have require option' do |context|
  context.stdout.include?('injector-probe:datadog_require=false')
end

example 'gem datadog should have version from app' do |context|
  context.stdout.include?('injector-probe:datadog_version_preserved=true')
end

example 'virtual gemfile should include did_you_mean' do |context|
  context.stdout.include?('injector-probe:gemfile_did_you_mean=true')
end

example 'gem ffi should have version from app' do |context|
  context.stdout.include?('injector-probe:ffi_app_version=true')
end

example 'virtual gemfile should not include transitive gems' do |context|
  context.stdout.include?('injector-probe:transitive_gems_absent=true')
end

example 'transitive gems should have versions from app' do |context|
  context.stdout.include?('injector-probe:transitive_versions_preserved=true')
end

example 'gem nokogiri should have binary resolutions' do |context|
  context.stdout.include?('injector-probe:nokogiri_binary=true')
end

example 'reselection should keep the selected gemfile' do |context|
  !File.exist?(File.join(context.path, 'datadog.gemfile')) &&
    File.binread(File.join(context.path, 'Gemfile')) == File.binread(File.join(context.path, 'selected.gemfile'))
rescue StandardError
  nil
end

example 'reselection should not rewrite the selected gemfile' do |context|
  File.mtime(File.join(context.path, 'Gemfile')) == File.mtime(File.join(context.path, 'selected.gemfile'))
rescue StandardError
  nil
end

example 'reselection should keep the selected lockfile' do |context|
  !File.exist?(File.join(context.path, 'datadog.gemfile.lock')) &&
    File.binread(File.join(context.path, 'Gemfile.lock')) == File.binread(File.join(context.path, 'selected.gemfile.lock')) &&
    File.mtime(File.join(context.path, 'Gemfile.lock')) == File.mtime(File.join(context.path, 'selected.gemfile.lock'))
rescue StandardError
  nil
end

example 'virtual gemfile should be available' do |context|
  context.stdout.include?('injector-probe:gemfile_patched=true')
end

example 'virtual lockfile should be available' do |context|
  context.stdout.include?('injector-probe:lockfile_patched=true')
end

example 'new gemfile should not exist' do |context|
  gemfile = File.join(context.path, 'datadog.gemfile')
  !File.exist?(gemfile)
end

example 'new lockfile should not exist' do |context|
  lockfile = File.join(context.path, 'datadog.gemfile.lock')
  !File.exist?(lockfile)
end

example 'gemfile should be patched in memory' do |context|
  context.stdout.include?('injector-probe:gemfile_patched=true')
end

example 'lockfile should be patched in memory' do |context|
  context.stdout.include?('injector-probe:lockfile_patched=true')
end

example 'memfd should be sealed' do |context|
  context.stdout.include?('injector-probe:memfd_sealed=true')
end

example 'memfd should be close-on-exec' do |context|
  values = context.stdout.scan(/^injector-probe:memfd_close_on_exec=(.*)$/).flatten
  values.any? && values.all? { |value| value == 'true' }
end

example 'vendored Gem.dir should match GEM_HOME' do |context|
  values = context.stdout.scan(/^injector-probe:gem_home_matches=(.*)$/).flatten
  values.size >= 2 && values.all? { |value| value == 'true' }
end

example 'memfd should be reused' do |context|
  classes = context.telemetry.map { |event| event['metadata']['result_class'] }.compact
  cached = context.stdout.include?('injector-probe:child_launch=cache-hit') ? 2 : 1
  classes.count('success') == 1 && classes.count('success_cached') >= cached
end

example 'missing memfd should re-resolve' do |context|
  context.telemetry.count { |event| event['metadata']['result_class'] == 'success' } >= 2
end

example 'datadog should be loaded after fallback' do |context|
  context.stdout.include?("stub:#{File.basename(context.path)} datadog:true")
end

example 'datadog instrumentation should be required' do |context|
  context.stdout.include?('injector-probe:instrumentation_required=true')
end

example 'bundler setup should not remain eager' do |context|
  context.stdout.include?('injector-probe:bundler_setup_eager=false')
end

example 'RubyGems gemdeps should select its dependency file' do |context|
  context.stdout.include?('injector-probe:gemdeps_selected=true')
end

example 'gemdeps boot mode should preserve its dependency file' do |context|
  context.stdout.include?('injector-probe:gemdeps_selection_matches=true')
end

example 'gemdeps boot mode should preserve instrumentation eligibility' do |context|
  context.stdout.include?('injector-probe:gemdeps_instrumentation_matches=true')
end

example 'bundle child should re-resolve' do |context|
  classes = context.telemetry.map { |event| event['metadata']['result_class'] }.compact
  cached = context.stdout.include?('injector-probe:child_launch=nested-bundle-exec') ? 2 : 1
  classes.count('success') >= 2 && classes.count('success_cached') >= cached
end

example 'child should resolve the expected graph' do |context|
  context.stdout.include?('injector-probe:child_graph_matches=true')
end

example 'native entrypoint should exercise the selected launch path' do |context|
  classes = context.telemetry.map { |event| event['metadata']['result_class'] }.compact
  cached = context.stdout.include?('injector-probe:native_exec=true') ? 1 : 0
  classes.count('success') == 2 && classes.count('success_cached') == cached
end

example 'changed bundle path should use the installed app graph' do |context|
  context.stdout.include?('injector-probe:context_graph_changed=true') &&
    context.stdout.include?('injector-probe:context_versions_preserved=true') &&
    context.stdout.include?('injector-probe:context_bundle_path_matches=true')
end

example 'child should load datadog' do |context|
  context.stdout.scan("stub:#{File.basename(context.path)} datadog:true").size == 2 &&
    context.stdout.scan('injector-probe:instrumentation_required=true').size == 2
end

# The fixture's own Gemfile is unrelated to the inline graph: refusal neither
# adds Datadog to the inline graph nor leaves a virtual session for children.
example 'inline definition should remain separate' do |context|
  context.stdout.include?('injector-probe:inline_datadog=false') &&
    context.stdout.include?('injector-probe:inline_session=false')
end

example 'setup inside inline should keep the ordinary route' do |context|
  context.stdout.include?('injector-probe:inline_datadog=true') &&
    context.telemetry.none? { |e| e['points'].any? { |p| (p['tags'] || []).include?('reason:bundler.inline') } }
end

example 'configuration credentials should not appear in logs' do |context|
  context.stderr.include?('context:') &&
    !context.stderr.include?('test-user:do-not-log-secret') &&
    !context.stdout.include?('test-user:do-not-log-secret')
end

example 'unbundled child should not inherit virtual bundle' do |context|
  context.stdout.scan('stub:hot datadog:true').size == 1
end

example 'unbundled child should close memfd' do |context|
  context.stdout.include?('injector-probe:memfd_closed=true')
end

example 'unbundled child should report explicit environment abort' do |context|
  events = context.telemetry.select { |event| event['metadata']['result_class'] == 'unbundled' }
  events.size == 1 && events.all? do |event|
    event['points'] == [{
      'name' => 'library_entrypoint.abort', 'tags' => ['reason:bundler.unbundled.env'],
    }] &&
      event['metadata']['result'] == 'abort' &&
      event['metadata']['result_reason'] == "The Ruby process was deliberately started outside the application's bundle"
  end
end

example 'payload content should not be stored in environment' do |context|
  context.stdout.include?('injector-probe:legacy_env=false')
end

example 'generated bundle files should not exist' do |context|
  !File.exist?(File.join(context.path, 'datadog.gemfile')) &&
    !File.exist?(File.join(context.path, 'datadog.gemfile.lock'))
end

RUNTIMES = {
  'ruby' => {
    '1.8' => { tag: '1.8-centos-gcc', arch: ['x86_64'] },
    '1.9' => { tag: '1.9-centos-gcc', arch: ['x86_64'] },
    '2.0' => { tag: '2.0-centos-gcc', arch: ['x86_64'] },
    '2.1' => { tag: '2.1-centos-gcc', arch: ['x86_64'] },
    '2.2' => { tag: '2.2-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '2.3' => { tag: '2.3-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '2.4' => { tag: '2.4-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '2.5' => { tag: '2.5-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '2.6' => { tag: '2.6-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '2.7' => { tag: '2.7-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '3.0' => { tag: '3.0-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '3.1' => { tag: '3.1-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '3.2' => { tag: '3.2-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '3.3' => { tag: '3.3-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '3.4' => { tag: '3.4-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '3.5' => { tag: '3.5-centos-gcc', arch: ['aarch64', 'x86_64'] },
    '4.0' => { tag: '4.0-centos-gcc', arch: ['aarch64', 'x86_64'] },
  },
  'jruby' => {
    '9.2' => { tag: '9.2-gnu', arch: ['aarch64', 'x86_64'] },
    '9.3' => { tag: '9.3-gnu', arch: ['aarch64', 'x86_64'] },
    '9.4' => { tag: '9.4-gnu', arch: ['aarch64', 'x86_64'] },
    '10.0' => { tag: '10.0-gnu', arch: ['aarch64', 'x86_64'] },
  }
}

# TODO: these are sane-ish defaults
PLATFORM_ARCH = {
  /^x86_64-linux/  => ['x86_64'],
  /^x86_64-darwin/ => ['x86_64'],
  /^aarch64-linux/ => ['aarch64'],
  /^arm64-darwin/  => ['aarch64', 'x86_64'],
}

def arches_for_platform
  PLATFORM_ARCH.find { |k, _| RUBY_PLATFORM =~ k }&.last
end

def resolve_arch(runtime_arches)
  arches_for_platform.find { |arch| runtime_arches.include?(arch) }
end

# Wrap a command so it runs under devtoolset-10 (gcc 10) when the image ships it.
#
# CentOS-based images (e.g. Ruby 4.0) compile Ruby with devtoolset-10 but leave the
# old system gcc (4.8) as the runtime default. Native gem builds then fail on the
# gcc-10 warnflags baked into Ruby's CFLAGS (e.g. -Wduplicated-cond). Sourcing the
# SCL enable script puts gcc 10 on PATH; it's a no-op where the script is absent.
#
# TODO: remove once images-rb defaults the runtime toolchain to devtoolset-10.
def with_toolchain(*args)
  ['sh', '-c', 'if [ -f /opt/rh/devtoolset-10/enable ]; then . /opt/rh/devtoolset-10/enable; fi; exec "$@"', 'sh', *args]
end

def package_root(group)
  runtime = RUNTIMES.fetch(group[:engine]).fetch(group[:version])
  File.join(runtime.fetch(:packages, "#{INJECTION_DIR}/test/packages"), group[:injector] || 'datadog')
end

def run(*args, engine: nil, version: nil, arch: nil, title: nil, network: true, isolated: false, readonly: false)
  env = args.first.is_a?(Hash) ? args.shift : {}

  runtime = RUNTIMES[engine][version] if engine && version
  env = runtime.fetch(:env, {}).merge(env) if runtime
  if runtime && runtime[:rubyopt]
    env['RUBYOPT'] = [env['RUBYOPT'], runtime[:rubyopt]].compact.join(' ')
  end

  cmd = []

  env = {
    'DD_TELEMETRY_FORWARDER_PATH' => "#{INJECTION_DIR}/test/bin/forwarder.rb",
    'BUNDLE_APP_CONFIG' => "#{Dir.pwd}/.bundle",
  }.merge(env)

  if runtime
    tag = runtime[:tag]
    arch ||= resolve_arch(runtime[:arch])

    # TODO: what if arch is still nil now

    cmd += %W[
      docker run --rm
    ]

    cmd += %W[
      --interactive --tty
    ] if $stdout.isatty

    cmd += %W[
      --network none
    ] unless network

    cmd += %W[
      --volume datadog-injector-rb-bundle-shared-#{engine}-#{tag}-#{arch}:/usr/local/bundle:rw
      --volume datadog-injector-rb-bundle-deployment-#{engine}-#{tag}-#{arch}:#{Dir.pwd}/vendor/bundle:rw
      --volume datadog-injector-rb-bundle-path-#{engine}-#{tag}-#{arch}:/bundle:rw
    ] unless isolated

    cmd += %W[
      --volume #{INJECTION_DIR}:#{INJECTION_DIR}:rw
      --volume #{Dir.pwd}:#{Dir.pwd}:#{readonly ? 'ro' : 'rw'}
      --workdir #{Dir.pwd}
      --platform linux/#{arch}
    ]

    cmd += env.keys.map { |e| %W[ --env #{e} ] }.flatten

    cmd += %W[ --env DD_INTERNAL_RUBY_INJECTOR_LOG_LEVEL ]

    cmd << (runtime[:image] || "ghcr.io/datadog/images-rb/engines/#{engine}:#{tag}")
    cmd += ['timeout', '--signal=TERM', '--kill-after=5s', network ? '300s' : '60s']
  end

  cmd += args

  out_r, out_w = IO.pipe
  err_r, err_w = IO.pipe
  stdout = +''
  stderr = +''

  out_thr = Thread.new do
    mark = true

    loop do
      io = out_r

      if io.eof?
        break
      end

      data = io.read(1)
      stdout << data

      if mark
        $stderr.write("┃ ")
        mark = false
      end

      $stderr.write(data)

      mark = true if data == "\n"
    end
  end

  err_thr = Thread.new do
    mark = true

    loop do
      io = err_r

      if io.eof?
        break
      end

      data = io.read(1)
      stderr << data

      if mark
        $stderr.write("┇ ")
        mark = false
      end

      $stderr.write(data)

      mark = true if data == "\n"
    end
  end

  $stdout.write("┏━ #{title || cmd.first}\n")

  if false
    $stdout.write("┋ #{cmd.inspect}\n")
    $stdout.write("┣━ \n")
  end

  pid = spawn(env, *cmd, :out => out_w, :err => err_w)

  _pid, status = Process.waitpid2(pid).tap do
    out_w.close
    err_w.close
  end

  [_pid, status, stdout, stderr]
ensure
  $stdout.write("┗━ ")
  if status
    $stdout.write("#{status}\n")
  else
    $stdout.write("#{status}\n")
  end

  out_thr.join
  err_thr.join
end

class Context
  attr_reader :telemetry, :path, :stdout, :stderr

  def initialize(telemetry:, path:, stdout:, stderr:)
    @telemetry = telemetry
    @path = path
    @stdout = stdout
    @stderr = stderr
  end
end

def main(argv, fixtures: nil)
  keep = false
  filter = []

  loop do
    arg = argv.shift

    case arg
    when '-k', '--keep'
      keep = true
    when '-f', '--filter'
      f = argv.shift
      raise ArgumentError if f.nil?
      filter << f
    when nil
      break
    else
      next
    end
  end

  err = []
  miss = []
  fail = []

  matrix = flatten(SUITE)

  # TODO: matrix should be NOOP-explorable from the command line

  rows = matrix.uniq
  rows = rows.select { |row| fixtures.include?(row[:fixture]) } if fixtures

  filter.each do |f|
    rows = rows.select { |e| f.split(',').map { |f| k, v = f.split(':'); e[k.to_sym] == (%w[true false nil].include?(v) ? eval(v) : v) }.reduce(:&) }
  end

  groups = rows.group_by { |e| e.slice(*(e.keys - [:test])) }

  require 'fileutils'
  require 'securerandom'
  require 'json'

  start = Time.now

  groups.each do |group, rows|
    uuid = SecureRandom.uuid

    puts "╭─────┈┄╌"
    puts "│ run: #{group.inspect} uuid: #{uuid}"
    puts "╰─────┈┄╌"

    tmp = "#{INJECTION_DIR}/test/tmp/run/#{group[:fixture]}-#{uuid}"
    FileUtils.mkdir_p(tmp)
    begin
      fixture = group[:fixture]
      FileUtils.cp_r "test/fixtures/#{fixture}", tmp

      lock = group[:bundle] == 'locked'
      packaged = group[:packaged]

      if packaged
        # TODO: reorganise package tree to remove `+0`
        package_basepath = package_root(group)
        package_gem_home = "#{package_basepath}/ruby/#{group[:version]}.0" + (group[:version] == '3.5' ? '+0' : '')

        env = { 'BUNDLE_GEMFILE' => "#{package_gem_home}/Gemfile", 'GEM_HOME' => package_gem_home, 'BUNDLE_PATH' => package_basepath, 'BUNDLE_APP_CONFIG' => '/nowhere' }
        pid, status = run env, *with_toolchain('bundle', 'install'), engine: group[:engine], version: group[:version], title: 'package injection gems'
        if status.exitstatus != 0
          puts "╭─────┈┄╌"
          puts "│ ERR: #{group.inspect} uuid: #{uuid}"
          puts "╰─────┈┄╌"

          err << group
          next
        end
      end

      Dir.chdir tmp do
        Dir.chdir fixture do
          if File.file?('setup.rb')
            pid, status = run 'ruby', 'setup.rb', engine: group[:engine], version: group[:version],
                              isolated: group[:isolated], network: false, title: 'prepare fixture'
            if status.exitstatus != 0
              err << group
              next
            end
          end

          if lock
            # ignore fixture config, notably development/frozen which would prevent lock
            env = { 'BUNDLE_APP_CONFIG' => '/nowhere' }
            env['BUNDLE_FORCE_RUBY_PLATFORM'] = 'true' if group[:force_ruby_platform]
            env['BUNDLE_LOCKFILE_CHECKSUMS'] = group[:checksums].to_s if group.key?(:checksums)
            pid, status = run env, *with_toolchain('bundle', 'lock'), engine: group[:engine], version: group[:version], isolated: group[:isolated], title: 'lock fixture'
            if status.exitstatus != 0
              puts "╭─────┈┄╌"
              puts "│ ERR: #{group.inspect} uuid: #{uuid}"
              puts "╰─────┈┄╌"

              err << group
              next
            end

            env = environment(group)
            env['BUNDLE_FORCE_RUBY_PLATFORM'] = 'true' if group[:force_ruby_platform]
            env['BUNDLE_LOCKFILE_CHECKSUMS'] = group[:checksums].to_s if group.key?(:checksums)
            if group[:install] != false
              pid, status = run env, *with_toolchain('bundle', 'install'), engine: group[:engine], version: group[:version], isolated: group[:isolated], title: 'install fixture'
              if status.exitstatus != 0
                puts "╭─────┈┄╌"
                puts "│ ERR: #{group.inspect} uuid: #{uuid}"
                puts "╰─────┈┄╌"

                err << group
                next
              end
            end

            if environment(group)['DD_TEST_BUNDLE_CHILD'] == 'context-path'
              env = { 'BUNDLE_PATH' => '/bundle/child', 'BUNDLE_APP_CONFIG' => '/nowhere' }
              pid, status = run env, *with_toolchain('bundle', 'install'), engine: group[:engine], version: group[:version], title: 'install child fixture'
              unless status.success?
                err << group
                next
              end

              graph = 'require "json"; puts JSON.generate(Bundler.load.specs.map { |s| [s.name, s.version.to_s, s.platform.to_s, s.full_gem_path] }.sort)'
              pid, status, stdout = run env, 'bundle', 'exec', 'ruby', '-e', graph,
                engine: group[:engine], version: group[:version], network: false, readonly: true,
                title: 'resolve installed child graph'
              unless status.success?
                err << group
                next
              end
              context_graph = JSON.generate(JSON.parse(stdout))
            end
          end

          env = environment(group)
          env['BUNDLE_FORCE_RUBY_PLATFORM'] = 'true' if group[:force_ruby_platform]
          env['BUNDLE_LOCKFILE_CHECKSUMS'] = group[:checksums].to_s if group.key?(:checksums)
          env = { 'DD_TELEMETRY_FORWARDER_LOG' => "#{tmp}/forwarder.log" }.merge(env)

          # Historically a deliberate shortcut: groups needing no package
          # stopped after guard evaluation. Deferred setup now selects on any
          # request despite it, so groups expecting completion are `packaged`.
          env['DD_INTERNAL_RUBY_INJECTOR'] = 'false' unless group[:inject]

          # HACK: default to 'datadog' package for stored metadata (version) to be picked up
          env['DD_INTERNAL_RUBY_INJECTOR_BASEPATH'] = package_root(group)

          # test with local resolution by default
          env['DD_INTERNAL_RUBY_INJECTOR_RESOLUTION'] = 'remote' if group[:resolution] == :remote

          env['RUBYOPT'] = "-r#{INJECTION_DIR}/#{group.fetch(:entrypoint, 'src/injector.rb')}"
          env['EXPECTED_RUBYOPT'] = env['RUBYOPT'] if group[:entrypoint]
          env['DD_TEST_MEMFD_PROBE'] = "#{INJECTION_DIR}/test/bin/memfd_probe.rb"
          if group[:launch] == 'native-entrypoint'
            bootstrap = File.join(tmp, 'datadog-apm-library-ruby', '2.48.0')
            FileUtils.mkdir_p(File.dirname(bootstrap))
            FileUtils.cp_r(File.join(INJECTION_DIR, 'src'), bootstrap)
            File.rename(File.join(bootstrap, 'injector.rb'), File.join(bootstrap, 'auto_inject.rb'))
            env['RUBYOPT'] = "-r#{bootstrap}/auto_inject"
            env['DD_TEST_BUNDLE_CHILD'] = 'plain'
            env['DD_TEST_NATIVE_EXEC'] = (group[:startup] != 'load').to_s
            env['BUNDLE_DISABLE_EXEC_LOAD'] = 'true' if group[:startup] == 'forced-exec'
            File.write('stub.rb', "#!/usr/bin/env ruby\n" + File.read('stub.rb'))
            File.chmod(0755, 'stub.rb')
          end
          if group[:command] == 'install'
            env['DD_TEST_INSTALL_PROBE'] = 'true'
            env['RUBYOPT'] += " -r#{env['DD_TEST_MEMFD_PROBE']}"
          end
          if group[:launch] == 'log-context'
            env['BUNDLE_RUBYGEMS__ORG'] = 'test-user:do-not-log-secret'
            env['DD_INTERNAL_RUBY_INJECTOR_LOG_LEVEL'] = 'INFO'
          end
          env['DD_TEST_BUNDLE_CHILD'] = 'cache-disabled' if group[:memfd] == 'fallback'
          env['DD_TEST_CONTEXT_GRAPH'] = context_graph if env['DD_TEST_BUNDLE_CHILD'] == 'context-path'

          if group[:launch] == 'gemdeps' || group[:launch] == 'gemdeps-precedence'
            FileUtils.cp('Gemfile.lock', 'gem.deps.rb.lock') unless File.exist?('gem.deps.rb.lock')
          end
          if group[:launch] == 'gemdeps-precedence'
            File.unlink('gem.deps.rb') if group[:dependency_files] == 'gemfile'
            File.rename('Gemfile', 'Gemfile.unused') if group[:dependency_files] == 'gemdeps'
            selected = group[:startup] == 'gemdeps' ? 'gem.deps.rb' : 'Gemfile'
            selected = 'Gemfile' if group[:dependency_files] == 'gemfile'
            selected = '' if group[:dependency_files] == 'gemdeps' && group[:startup] == 'bundler'
            env['DD_TEST_EXPECTED_GEMFILE'] = env['BUNDLE_GEMFILE'] || selected
            eligible = group[:dependency_files] == 'gemfile' || env.key?('BUNDLE_GEMFILE')
            env['DD_TEST_EXPECTED_DATADOG'] = eligible.to_s
          end

          network = group[:resolution] == :remote

          pid, status, stdout, stderr = if group[:command] == 'install'
                          run env, *with_toolchain('bundle', 'install'),
                              engine: group[:engine], version: group[:version],
                              isolated: group[:isolated],
                              network: true,
                              title: 'install fixture with injection'
                        elsif group[:command] == 'subdirectory'
                          run env, *%W[ ruby -Csub ../stub.rb ],
                              engine: group[:engine], version: group[:version],
                              isolated: group[:isolated], network: network, readonly: !!group[:inject],
                              title: 'run fixture from a subdirectory'
                        elsif group[:command] == 'ruby' || group[:command] == 'load'
                          # Ruby's exec path starts a fresh VM and can hide stale
                          # RubyGems state. Exercise setup in the injected VM too.
                          command = (group[:command] == 'ruby' ? %W[ ruby ] : %w[ bundle exec ]) << "./#{group[:script] || 'stub.rb'}"
                          run env, *command,
                              engine: group[:engine], version: group[:version],
                              isolated: group[:isolated],
                              network: network,
                              readonly: !!group[:inject],
                              title: 'run fixture in injected process'
                        elsif group[:launch] == 'native-entrypoint'
                          script = group[:script] || 'stub.rb'
                          command = %W[ bundle exec ] +
                            (group[:startup] == 'exec' ? %W[ ruby #{script} ] : %W[ ./#{script} ])
                          run env, *command, engine: group[:engine], version: group[:version],
                              network: network, readonly: true, title: 'run native injector entrypoint'
                        elsif group[:launch] == 'gemdeps-precedence'
                          setup = group[:startup] == 'gemdeps' ? 'Gem.use_gemdeps' : 'begin; require "bundler/setup"; rescue Bundler::GemfileNotFound; end'
                          run env, *['ruby', '-e', setup + '; load "./stub.rb"'],
                              engine: group[:engine], version: group[:version],
                              network: network, readonly: true,
                              title: 'run dependency-file precedence probe'
                        elsif group[:launch] == 'direct-setup'
                          run env, *['ruby', '-e', 'require "bundler/setup"; Bundler.require; load "./stub.rb"'],
                              engine: group[:engine], version: group[:version],
                              network: network,
                              readonly: !!group[:inject],
                              title: 'run direct Bundler setup'
                        elsif group[:launch] == 'gemdeps'
                          run env, *['ruby', '-e', 'Gem.use_gemdeps; Bundler.require; load "./stub.rb"'],
                              engine: group[:engine], version: group[:version],
                              network: network,
                              readonly: !!group[:inject],
                              title: 'run RubyGems gemdeps setup'
                        elsif group[:launch] == 'inline'
                          run env, 'ruby', "#{INJECTION_DIR}/test/bin/inline_probe.rb",
                              engine: group[:engine], version: group[:version],
                              network: network,
                              readonly: !!group[:inject],
                              title: 'run inline Bundler setup'
                        elsif lock
                          run env, *%W[ bundle exec ruby #{group[:script] || 'stub.rb'} ],
                              engine: group[:engine], version: group[:version],
                              isolated: group[:isolated],
                              network: network,
                              readonly: !!group[:inject],
                              title: 'run fixture stub'
                        else
                          # These fixtures must request setup to exercise the
                          # actual unlocked/unbundled guards, not normal exit.
                          code = "begin; require 'bundler'; Bundler.setup; rescue StandardError, ScriptError; end; load './stub.rb'"
                          run env, *%W[ ruby -e #{code} ],
                              engine: group[:engine], version: group[:version],
                              isolated: group[:isolated],
                              network: network,
                              readonly: !!group[:inject],
                              title: 'run fixture stub'
                        end

          if status.exitstatus != 0
            puts "╭─────┈┄╌"
            puts "│ ERR: #{group.inspect} uuid: #{uuid}"
            puts "╰─────┈┄╌"

            err << group
            next
          end

          if group[:command] == 'install' && File.file?('installed.rb')
            # Verify the original bundle in a fresh process without injection;
            # telemetry alone cannot establish where bundle install put gems.
            installed_env = environment(group).merge('RUBYOPT' => nil)
            pid, status = run installed_env, *%W[ bundle exec ruby installed.rb ],
                              engine: group[:engine], version: group[:version],
                              isolated: group[:isolated], network: false, title: 'verify installation destination'
            if status.exitstatus != 0
              err << group
              next
            end
          end

          # Virtual selection keeps the original logical path. Pin that input
          # without a parent marker; there is no generated file to select.
          if group[:reselect]
            FileUtils.cp('Gemfile', 'selected.gemfile', preserve: true)
            FileUtils.cp('Gemfile.lock', 'selected.gemfile.lock', preserve: true)
            pinned = env.merge('BUNDLE_GEMFILE' => File.expand_path('Gemfile'))
            2.times do
              pid, status = run pinned, *%W[ bundle exec ruby stub.rb ],
                                engine: group[:engine], version: group[:version],
                                isolated: group[:isolated],
                                network: network, readonly: !!group[:inject],
                                title: 'reselect fixture stub'
              break if status.exitstatus != 0
            end

            if status.exitstatus != 0
              puts "╭─────┈┄╌"
              puts "│ ERR: #{group.inspect} uuid: #{uuid} reselection"
              puts "╰─────┈┄╌"

              err << group
              next
            end
          end

          if File.exist? "#{tmp}/forwarder.log"
            telemetry = File.open("#{tmp}/forwarder.log") { |f| f.each_line.map { |l| JSON.parse(l) } }

            puts "╭─────┈┄╌"
            rows.each do |row|
              puts "│ test: #{row[:test].inspect}"

              test = EXAMPLES[row[:test]]

              context = Context.new(
                telemetry: telemetry,
                path: Dir.pwd,
                stdout: stdout,
                stderr: stderr,
              )

              if test.nil?
                puts "| ╰── MISS"
                miss << row[:test]
                next
              end

              res = begin
                test.call(context)
              rescue StandardError => e
                puts "| ╰── ERR: #{e.class.name}(#{e.message.inspect})"
                err << row
                next
              end

              if res
                puts "| ╰── OK"
              else
                puts "| ╰── FAIL"
                fail << row
              end
            end
            puts "╰─────┈┄╌"

          else
            puts "╭─────┈┄╌"
            puts "│ ERR: #{group.inspect} uuid: #{uuid} forwarder: 'no log'"
            puts "╰─────┈┄╌"

            err << group
            next
          end
        end
      end
    ensure
      FileUtils.rm_rf tmp unless keep
    end
  end

  delta = Time.now - start

  if fail.count > 0
    puts "\n!!! failed: #{fail.count}"
    fail.uniq.each do |f|
      puts "!!! -- #{f.inspect}"
    end
  end

  if err.count > 0
    puts "\n!!! errors: #{err.count}"
    err.uniq.each do |e|
      puts "!!! -- #{e.inspect}"
    end
  end

  if miss.count > 0
    puts "\n!!! missing: #{miss.uniq.count}"
    miss.uniq.each { |m| puts "!!! -- #{m}" }
  end

  puts "\n=== ran:#{rows.count} fail:#{fail.count} miss:#{miss.uniq.count} err:#{err.count} time:#{delta}"

  exit 1 if fail.count + miss.count + err.count > 0
end

main(ARGV.dup) if $0 == __FILE__
