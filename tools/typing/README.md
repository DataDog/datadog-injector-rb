# RBS/Steep pilot

This is a local pilot based on the exception-reporting stack, rebased onto
`d058cb6` (`lloeki/ssi-error-types`) on 4 December 2026. It checks the
actual production files, without executing the injector, extracting methods,
or maintaining a copied implementation:

- `src/mod/injector.rb`: `Err`, exception wrappers, failure tuple construction,
  and wrapper traversal.
- `src/mod/context.rb`: exception snapshots and `IsolatedError` construction.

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
These are the latest releases listed by RubyGems as of 4 December 2026.
Shipped Ruby source still uses Ruby 1.8.7-compatible syntax.

The prepared `Typecheck (pilot)` CI job runs once on Ruby 3.4, independently
of the Docker runtime matrix. It is also a dependency of `Test (complete)`.
No remote CI run is required to exercise its check command locally.

## Anonymous module scopes

The runtime loader evaluates each `src/mod/*.rb` file in its own anonymous
module. Steep cannot discover that structure by running `module_eval`.

Each checked source file therefore has its own `unreferenced!` target. Its RBS
declarations describe that file's local classes and constants at the target's
root. A comment-only `@type self` annotation gives the module body a static
name (`InjectorScope` or `ContextScope`) with typed singleton methods and an
`import` entry point. Those names do not become runtime constants, and no
methods are added to the core `Object` signatures. For example, the injector
target's `Err` describes the actual `class Err` in that file, and its `CONTEXT`
declaration is the trusted interface of an import.
The context target independently checks its own `IsolatedError` implementation.

`unreferenced!` prevents these local names and different module-body methods
from leaking between targets. Shared records and tuples live in `sig/types`.
No production code is wrapped or generated for the checker.

## What is checked, and what is trusted

The exception parameters are `Exception`, never `untyped`. `Exception#cause`
comes from core RBS as `Exception?`; injector wrappers explicitly declare the
same optional result. String fields, nullable causes/backtraces, snapshot
records, and failure tuple fields are checked against their implementations.
`implicitly_returns_nil!` retains nilability for APIs such as `Array#first`.
Warnings remain failures; there are no diagnostic suppressions or expectations
accepting existing errors.

The `boundaries.rbs` files intentionally leave the following dynamic parts
unchecked:

- Bundler dependency/specification/checksum objects and version-specific APIs.
- The nested environment/context hash and the generic Marshal result protocol.
- The runtime loader and the implementations of imported modules outside the
  two targets, including exception-type selection and result metadata.

Import signatures are trusted contracts, not verified links between runtime
module instances. Core signatures describe the modern checker runtime, not
all supported Ruby versions. RBS cannot prove that a string has no child-only
instance variables, or that a cause chain is acyclic. Runtime tests remain
necessary. A passing check is not whole-project type safety.

## Negative controls

`check.rb --regression` first checks the real checkout. It then copies the
production sources and signatures into disposable directories under `tmp/`
and introduces one defect at a time:

1. Restore #70's nil-cause dereference; require `Ruby::NoMethod`.
2. Remove fields from the failure tuple; require `Ruby::MethodBodyTypeMismatch`.
3. Put an integer in a snapshot message; require `Ruby::ArgumentTypeMismatch`.

The runner requires the expected source diagnostic and failure exit status.
An accepted mutation, additional diagnostics, a tool failure, or a changed
mutation site fails the check. The working source is never modified. This
also catches weakening these contracts to `untyped` if that makes a mutation
pass silently.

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

The next useful extension would be checking the report module against
the shared snapshot/tuple contracts, followed by a typed context record.
