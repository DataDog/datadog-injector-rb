# RBS/Steep pilot

This pilot checks the actual production files, without executing the injector,
extracting methods, or maintaining a copied implementation:

- `src/mod/injector.rb`: `Err`, exception wrappers, failure tuple construction,
  and optional wrapper-cause selection.
- `src/mod/context.rb`: exception snapshots, `IsolatedError` construction,
  and the pre-mutation boot snapshot.
- `src/mod/report.rb`: exception-type selection and result metadata, using
  the same import contracts as the injector.

The read-only bundle extension also declares context records, virtual payloads,
the eleven-field resolver envelope, and the session/cache adapter APIs.
Bundler's provider implementation remains an explicit trusted boundary.

The current explicitly-unbundled `skip` outcome is awaiting schema consultation.
It deliberately fails the unchanged `result_report` contract at
`src/mod/report.rb#unbundled` with `Ruby::MethodBodyTypeMismatch`. No alternate
return record or diagnostic suppression is used. Until that mapping is agreed,
the integrated production check and its normal regression entry point remain
blocked, not green.

## Run

From the repository root, install the development-only tools:

```sh
nix develop -c env BUNDLE_GEMFILE=tools/typing/Gemfile \
  BUNDLE_PATH="$PWD/tmp/typing-gems" bundle install
```

Check the production source and verify the negative controls:

```sh
nix develop -c env BUNDLE_GEMFILE=tools/typing/Gemfile \
  BUNDLE_PATH="$PWD/tmp/typing-gems" \
  bundle exec ruby tools/typing/check.rb --regression
```

Omit `--regression` for a normal check. For editor integration, use the root
`Steepfile` with the same bundle. A root `Gemfile` is deliberately not created.
The lockfile pins Steep 2.1.0 and RBS 4.2.0; the tools require Ruby 3.3 or newer.
Shipped Ruby source still uses Ruby 1.8.7-compatible syntax.

The `Typecheck (pilot)` CI job runs once on Ruby 3.4, independently
of the Docker runtime matrix. It is also a dependency of `Test (complete)`.

## Anonymous module scopes

The runtime loader evaluates each `src/mod/*.rb` file in its own anonymous
module. Steep cannot discover that structure by running `module_eval`.

Each checked source file has its own `unreferenced!` target. Its local classes,
constants, and private helper signatures stay in that target. Shared records
and tuples live in `sig/types`; the public import contracts live in
`sig/imports`, loaded by the common `types` target.

`Imports::Loader` declares the literal import names once. For example,
`import 'context'` returns `singleton(Imports::Context)`, and `import 'report'`
returns `singleton(Imports::Report)`. Importing targets type their constants
with those same singleton types:

```rbs
CONTEXT: singleton(Imports::Context)
REPORT: singleton(Imports::Report)
```

The context and report source files identify their anonymous module bodies
with comment-only annotations:

```ruby
# @type self: singleton(Imports::Context)
```

Their implementations are therefore checked against the same method contracts
that type their callers, rather than separately maintained boundary methods.
The injector's local helper scope still uses `InjectorScope` and extends the
same `Imports::Loader` contract.

`tools/typing/contracts.rb` supplies checked caller probes, not copied provider
implementations. They use the guard's actual `{ name:, reason:, value: }` record
shape, with and without the optional value, to keep the reporting signature
compatible with its caller even while `main.rb` remains unchecked.

The context exception has one shared `IsolatedError` declaration, exposed as
`Imports::Context::IsolatedError` through an RBS class alias. Both the context
implementation and callers use that same class contract; there is no second
stub exception for imported accesses.

`unreferenced!` prevents target-local names from leaking between targets.
These are checker-only identities: no `Imports` modules or global exception
classes are created at runtime, and no core `Object` signatures are changed.
No production code is wrapped or generated for the checker.

## What is checked, and what is trusted

The exception parameters are `Exception`, never `untyped`. `Exception#cause`
comes from core RBS as `Exception?`; injector wrappers explicitly declare the
same optional result. String fields, nullable causes/backtraces, snapshot
records, and failure tuple fields are checked against their implementations.
`implicitly_returns_nil!` retains nilability for APIs such as `Array#first`.
The targets use Steep's strict diagnostic profile, with syntax errors,
unexpected checker errors, and missing method definitions promoted to errors.
Warnings and errors both fail the check.

The capture loop's local is annotated as `Exception?`, so reassigning a
nullable cause does not leave Steep assuming the previous non-nil type.
The injector unwraps one owned wrapper and declares the selected cause as
optional; it has no cause-walking loop. Negative controls exercise both the
capture guard and the optional selection result.

The `@dynamic` annotations name only readers generated by `attr_reader`;
Steep's missing-definition check otherwise expects explicit `def` nodes.
They do not suppress checking ordinary method bodies. Runtime tests still
verify those generated readers.

The isolated-error helpers share the snapshot contract. `diagnostic` preserves
its block's type or returns nil, and `name_of` accepts a `Module`. Unbound core
method calls still have dynamic return types in the library signatures.

The `boundaries.rbs` files intentionally leave the following dynamic parts
unchecked:

- Bundler dependency/specification/checksum objects, version-specific APIs,
  and captured resolver fields read through reflection,
  except the selected settings path and temporary overrides described below.
- Version-dependent Bundler settings values and the generic Marshal result
  protocol. Context and payload record shapes are declared, and the owned
  resolver tuples are checked before that transport boundary.
- The runtime loader and the implementations of the log, process, Bundler,
  Ruby, and runtime helper modules. Their imported APIs are declared once,
  but their bodies are not checked by this pilot.

The context and report method bodies now share their callers' contracts.
The boot record and selection-required flag have explicit shared types.
Caller probes check that the guard consumes this context and produces the
reporter's guard-record shape; the guard implementation remains unchecked.
Strict assignment diagnostics reject binding an imported constant to the
wrong declared module type; that diagnostic is only a hidden hint under
Steep's default profile. The import mapping still describes, rather than
verifies, what the actual loader returns at runtime.

Shared declarations also introduce names that exist only in the checker:
bare `IsolatedError` is visible to all targets, although the real class exists
only inside the context module. Using that bare name in report or injector
source can type-check but raise `NameError` at runtime; those files must use
`CONTEXT::IsolatedError`. Direct `Imports::Context` references have the same
limitation because no runtime `Imports` namespace exists. Target isolation
does not hide deliberately shared names.

Core signatures describe the modern checker runtime, not all supported Ruby
versions. RBS cannot prove that a string has no child-only instance variables,
or that a cause chain is acyclic. Runtime tests remain necessary. A passing
check is not whole-project type safety.

Missing definitions are errors for recognised class/module implementations.
That is not a completeness proof for the top-level anonymous scopes modelled
only by `@type self`; their declared methods can be used by callers even if
an implementation is absent.

## Bundler path contracts

The injector target declares the subset of Bundler settings it uses:

- `Bundler.settings` returns `Bundler::Settings`.
- `Settings#path` returns `Settings::Path`, with optional string
  `explicit_path` and optional boolean `system_path` readers.
- `Bundler::path_overrides` records the exact temporary override keys:
  boolean `deployment`/`frozen`, optional string `path`, and optional boolean
  `"path.system"`.
- `Settings#temporary` takes that record and preserves its block's return
  type. The injector implementation passes the selected root through this
  boundary before relaxing deployment.

`Bundler.root` returns `Pathname`. The additive RubyGems signature declares
the public `Gem::BasicSpecification#base_dir` method as returning `String`;
the injector reads it from the selected entry in `Gem.loaded_specs`.

These declarations check the injector's calls, not Bundler's implementations.
`src/mod/bundler.rb` has no Steep target: its settings patches, child-environment
hook, launcher detection, selected-root loader, and specification registration
remain runtime-tested provider behaviour. The private `require!` call through
`send` is also dynamic, not a statically verified provider call. Context and
payload record shapes, the shared boot record, and selection-required flag
are declared; the version-dependent provider values remain trusted.

The fresh resolver keeps path construction in checked `src/mod/injector.rb`,
where both path controls mutate real call sites. The cache-validation
counterpart, `with_resolution_settings` in `src/mod/bundler.rb`, remains an
unchecked provider implementation; those controls do not prove its body.

## Negative controls

`check.rb --regression` first checks the real checkout. It then copies the
production sources and signatures into disposable directories under `tmp/`
and introduces one defect at a time:

1. Restore #70's nil-cause dereference; require `Ruby::NoMethod`.
2. Remove fields from the failure tuple; require `Ruby::MethodBodyTypeMismatch`.
3. Put an integer in a snapshot message; require `Ruby::MethodBodyTypeMismatch`.
4. Remove the optional-cause guard; require the expected argument and
   missing-method diagnostics.
5. Dereference the optional wrapper result; require `Ruby::NoMethod`.
6. Assign an integer to the string message field; require
   `Ruby::IncompatibleAssignment`.
7. Misspell that field; require `Ruby::UnknownInstanceVariable`.
8. Remove `Err#to_s`; require `Ruby::MethodDefinitionMissing`.
9. Bind a context import to the log module; require
   `Ruby::IncompatibleAssignment`.
10. Introduce unparseable source; require `Ruby::SyntaxError`.
11. Trigger an internal checker failure; require the runner to reject it
    even when Steep's process exits successfully.
12. Pass a string to the imported exception-type method; require
   `Ruby::ArgumentTypeMismatch`.
13. Return an integer from that method's actual implementation; require
   `Ruby::MethodBodyTypeMismatch`.
14. Add a required argument to the actual context isolation implementation;
   require `Ruby::MethodParameterMismatch`.
15. Call the report API on a direct context import; require `Ruby::NoMethod`.
16. Return an invalid result kind from abort reporting; require
     `Ruby::MethodBodyTypeMismatch`.
17. Pass an optional bundle root to `File.expand_path` without its guard;
    require `Ruby::ArgumentTypeMismatch`.
18. Pass an integer as the temporary bundle path; require
    `Ruby::ArgumentTypeMismatch`.
19. Put an integer in the inherited injector string; require
    `Ruby::MethodBodyTypeMismatch`.
20. Call a string method on the imported setup-marker boolean; require
    `Ruby::NoMethod`.
21. Pass boot facts instead of the full guard context; require
    `Ruby::ArgumentTypeMismatch`.
22. Pass an integer instead of a descriptor string to the cache API; require
    `Ruby::ArgumentTypeMismatch`.
23. Put a string in the resolution cache-marker slot; require
    `Ruby::MethodBodyTypeMismatch`.
24. Put an integer in the virtual evaluation field; require
    `Ruby::FalseAssertion`.

For ordinary source defects, the runner requires exactly the expected source
diagnostics and failure exit status. A control may expect several diagnostics;
their order is immaterial. An accepted mutation, additional diagnostics, an
internal checker failure, or a changed mutation site fails that control.
The separate internal-failure control tests the fail-closed path.

Both plain checks and regression mode reject fatal or unexpected checker logs,
not just the exit status. This matters because Steep can exit successfully
without checking a source file after an internal failure. The working source
is never modified. The controls also detect weakened `untyped` contracts
when that makes a mutation pass silently.

## Source adjustments

The pilot adds local collection annotations and makes a few existing
contracts explicit:

- Assign checker-only names to the anonymous module bodies using comments.
- Build the failure tuple with explicit fields rather than splatting and
  appending to an array.
- Cache the optional backtrace before narrowing it.
- Fetch the required first snapshot explicitly, and branch for the overloaded
  `set_backtrace` method.
- Parse forced guardrail names with a direct hash-building loop instead of
  the `tap`/`break` expression, whose return Steep cannot infer.
- Fetch the sole abort reason explicitly after the one-element guard; Steep
  does not narrow `Array#first` from an array-length check.

The next useful extension would be precise nested context records and
additional checked providers, without treating runtime loader identity as
statically proven.
