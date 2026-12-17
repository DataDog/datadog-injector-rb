# Datadog Ruby Injector

A specialized Ruby library designed to inject Datadog monitoring capabilities into Ruby applications with minimal impact and maximum compatibility across different Ruby environments.

## Overview

The Datadog Ruby Injector is an unusual Ruby project that allows injecting telemetry and tracing capabilities into Ruby applications, engineered to be compatible with a wide range of Ruby versions (1.8.7 and newer) and implementations (including JRuby).

## What Makes This Project Unusual

This project differs from conventional Ruby applications:

1. **Custom Module System**: Instead of using Ruby's standard `require` mechanism, it implements a custom import system that creates isolated modules for each file to avoid any global namespace pollution.

2. **Broad Version Compatibility**: Designed to work with CRuby 1.8.7 to 3.4, as well as JRuby 9.2 to 9.4.

3. **Zero Global Footprint**: The injector is carefully designed to avoid creating any global variables or constants, making it completely unintrusive to the host application. Once the injection is done, most - ideally all - of it will be unreferenced and garbage-collected.

4. **No Gem Packaging**: Unlike most Ruby libraries that are packaged as gems, the injector is designed for direct inclusion via Ruby's `-r` option.

5. **Rich Testing Matrix**: The test suite uses a sophisticated matrix approach to test across the whole matrix of Ruby environments, bundler configurations, and application scenarios very quickly.

## Features

- Automatic detection of the Ruby runtime environment
- Safe injection mechanics with guards to prevent incompatible injections
- Telemetry emission for monitoring the injection process
- Support for various Ruby runtime contexts including Bundler-managed environments
- Compatibility with deployment, frozen, and hot (development-like) environments

## Requirements

- Ruby (MRI) version 1.8.7 or newer, or JRuby 9.2+
- For test running: docker
- For development: Nix package manager (project uses flakes)

## Usage

The injector is typically loaded via Ruby's `-r` option:

```
ruby -r/path/to/datadog-injector-rb/src/injector.rb your_application.rb
```

Note: Best behaviour is only guaranteed when the injector is loaded _first_.

Alternatively, using the `RUBYOPT` environment variable makes use of the injector automatic:

```
export RUBYOPT="-r/path/to/datadog-injector-rb/src/injector.rb"

# run as usual
ruby your_application.rb

# or using bundler
bundle exec ruby your_application.rb
```

## Bundler intent

Plain Ruby does not prepare a bundle, even in an application directory or with
inherited injector strings. Preparation waits for `Bundler.setup` or
`Bundler::CLI.start`. Module identity discovers Bundler without loading it;
targeted method-call traces leave its method tables and alias wrappers intact.
Unsupported tracing is an aggregated guard, not an application exception.

`bundler/inline` is not supported. Its `gemfile` builds a definition from a
Ruby block and sets it up through a runtime without a root, never calling
`Bundler.setup`. When that setup is the first Bundler request observed in the
process, it concludes `library_entrypoint.abort` with `reason:bundler.inline`
and result class `unsupported_binary`, as for `bundler.unrequested`, before
Bundler exports the inline bundle to children. Telemetry consumers previously
saw these processes as `bundler.unrequested`. This refusal does not probe the
working directory's Gemfile, which is unrelated to the inline graph, or start
a virtual session for it. An ordinary request observed earlier keeps the
ordinary route and its single conclusion. That includes `Bundler.setup` called
inside the inline block: Bundler then sets up the working directory's Gemfile
itself, and the injector may prepare a virtual bundle for it like any other
setup request.

Main owns one start and one conclusion per process for observed requests or
normal exit. Unrequested forks do not inherit a conclusion; a child requesting
setup owns its own lifecycle. A fork during another thread's preparation refuses
partial adoption. `exec`, `exit!`, signals, and abnormal termination can bypass
normal-exit reporting; no global process hooks are installed.

Inherited false flags and source metadata do not prove that a cached bundle is
safe to adopt. A deferred request attempts selection and uses the common live
defence. Already-restricted processes refuse replacement without undoing their
existing activation.

This CI-only trial uses the read-only virtual backend for deferred preparation.
Each eligible process activates an in-memory bundle, with an optional memfd
handoff to children. Application Gemfile inputs remain on disk unchanged;
there are no private copies, generated-file writes, or rename publication.
The standalone disk backend's staging path is superseded in this trial.

## Bundle selection

Boot context is captured before probing Bundler. It records loaded Bundler
state and the inherited injector, patch, and Gemfile strings without triggering
autoload or interpreting those strings as a valid inherited bundle.
Callers needing to restore an inherited environment can capture `Context.boot`
at entry and pass it to `Context.eval(boot)` without recapturing those facts.
These facts preserve evidence, not permission to restore: establish eligibility
before changing parent `ENV`, `Gem.path`, or caches, using isolated probing if
needed.
`Context.entry(boot)` gathers only actual boot, injector, Ruby, and runtime
facts. `Context.eval(boot)` adds the real isolated Bundler probe, process facts,
and filesystem facts. Eager callers keep the same `Guard.call(context)` API;
the deferred lifecycle can check entry facts without inventing probe results.

Preparing a new bundle is refused when Bundler has already restricted
RubyGems. A cleared `@setup` marker does not establish safety: grouped setup
does not set it, and resets can clear it without undoing gem activation.
Loaded specifications retaining Bundler source metadata are conservatively
treated as ambiguous, including when resolution ran without setup. Ordinary
`Bundler.load` without materialising specifications remains supported.
An unrecognised private-state representation refuses attempted selection; it
does not turn the legacy no-op route into an error.

The `selection_required` context field describes whether the existing main
route will attempt preparation. It does not authorise replacement or prove
reuse. The mutation boundary checks live state independently. Cached payloads
also require selection eligibility before environment restoration, cache
inspection, or cleanup. Status probing that needs the original environment
restores it only in an isolated process.

After eligibility, the virtual hand-off refreshes the gem environment and
invalidates stale Bundler path and definition caches before capturing settings
or publishing virtual inputs. No internal public reset follows publication.

These checks depend on Bundler's private state and are qualified by the real
Bundler tests in `test/unit/bundle_selection.rb`, not by a complete history
of calls made before the injector loaded.

### Explicitly unbundled children

Children launched with Bundler's unbundled environment do not inherit or
restart SSI injection. This preserves their requested isolation from the
parent's virtual bundle.

They report `library_entrypoint.abort` with `reason:bundler.unbundled.env`,
result `abort`, and result class `unbundled`, before probing or restoring a
bundle. This is distinct from `bundler.unbundled.gemfile`, meaning no Gemfile
was found. The missing-lockfile reason remains `bundler.unlocked`.

Puma's `prune_bundler` worker launch passes through this environment, so SSI
does not instrument those workers, even when Puma selects an application bundle
again afterwards. Supporting that launch mode would require a separate policy.

Before release, consumers filtering the exact legacy
`reason:bundler.unbundled` must be updated for the refined reasons. This trial
uses those refined reasons alongside the unchanged `bundler.unrequested`.

## Project Structure

- `/src`: Contains the main injector code
  - `injector.rb`: Entry point for the library
  - `/mod`: Module files that provide the core functionality
- `/test`: Test fixtures and utilities
  - `/fixtures`: Different application environments for testing
  - `/unit`: Unit tests
  - `test.rb`: Main test runner

## Running Tests

The test suite is designed to validate the injector's behavior across multiple Ruby environments and application configurations. The testing framework employs a comprehensive test matrix approach to verify compatibility across different scenarios.

There are two kind of tests:

- Unit Tests: narrow and focused on strict, detailed guarantees
- Component Tests: behaviour oriented, aims to validate component contract

### Test Matrix

The test matrix evaluates the injector against:

- **Ruby Implementations**: MRI Ruby (1.8.7 through 3.4) and JRuby (9.2 through 9.4)
- **Environment Types**:
  - `hot`: Standard Bundler environment
  - `deployment`: Bundler deployment mode
  - `frozen`: Bundler with frozen dependencies
  - `unbundled`: Ruby environment without Bundler

### Running Tests

To run the full test suite:

```bash
ruby test.rb
```

To run specific tests (TODO):

```bash
# Run tests for a specific Ruby version
ruby test.rb "ruby:2.7"

# Run tests for a specific fixture
ruby test.rb "fixture:hot"

# Run tests for a specific combination
ruby test.rb "ruby:2.7 fixture:hot"
```

### Test Fixtures

The `/test/fixtures` directory contains different application environments used for testing:

- `hot`: Standard Bundler environment with a Gemfile
- `deployment`: Tests against Bundler deployment mode
- `frozen`: Tests with Bundler's frozen dependencies
- `unbundled`: Tests without Bundler integration (no Gemfile)

### Test Output

Test results show telemetry events and injection status for each scenario, validating:

1. Proper startup detection (`telemetry should include start`)
2. Correct decision-making based on the environment (proceed or abort)
3. Proper reason codes for abort when applicable
4. Successful completion in compatible environments

### Released RubyGems and Bundler versions

The injector's component guards accept RubyGems 3.4 to below 5 and Bundler
2.4 to below 5. RubyGems and Bundler 4.1.1 are tested together and independently
against the canonical Ruby 4.0 container, without changing its installed
versions or the host's gems:

```bash
nix develop --command ruby test/bin/components.rb 4.1.1 4.1.1 --smoke
nix develop --command ruby test/bin/components.rb 4.0.19 4.1.1 --smoke
nix develop --command ruby test/bin/components.rb 4.1.1 4.0.19 --smoke
```

The runner builds a local, disposable image from
`ghcr.io/datadog/images-rb/engines/ruby:4.0-centos`, verifies the selected
versions, and runs the existing hot, force-Ruby, vendored, deployment,
frozen, binary, and partial-install fixtures. Each invocation uses separate
application gem volumes and a copy of the package manifests.
It removes its image, volumes, and package copy afterwards. Existing
`--filter` options also apply. Omit `--smoke` to run the complete Ruby 4.0
fixture matrix, or use `4.0.19 4.0.19` for the unchanged-component control.

Injection preserves the selected Bundler's installation directory when
changing gem paths. Otherwise a separately installed Bundler can disappear
from discovery and be replaced by RubyGems' default version.

Bundler 4.1 may include a Ruby-source fallback alongside a gem's native
variants in the lockfile. The binary-resolution check requires the
application's native variants to survive injection; it does not reject
that fallback. The binary fixture also checks that the selected native
version and platform belong to the application's original lockfile.

These profiles do not qualify Git sources: the canonical image currently
ships Git 1.8.3.1, below modern Bundler's minimum. They do not change the
runtime image policy or the packaged tracer versions.

Native Nokogiri loading is also outside these profiles: the current
precompiled gem requires glibc 2.28, newer than the canonical CentOS image.
The binary fixture tests resolution and activation, not that extension's
ABI compatibility.

## Development

This project optionally uses Nix for simple development environment management. To set up a development environment:

1. [Install Nix](https://nixos.org/download/) if you haven't already
2. Run `nix develop` (or its older incantation `nix-shell`)

The [RBS/Steep pilot](tools/typing/README.md) checks exception reporting and
snapshot contracts with development-only dependencies.

### Exceptions across process isolation

`context.isolate` transports successful values and failures in separate result
envelopes. Exceptions may reference classes loaded only in the child process,
so failures cross the pipe as plain strings, arrays, and hashes. The parent
raises a `context::IsolatedError`, a `StandardError` subclass within the imported
module, without trying to load the original exception classes.

The box exposes `original_class`, `original_ancestors`, `original_message`, and
the original backtrace. `causes` contains textual snapshots of nested exceptions.
Snapshots stop at a repeated exception or 16 exceptions in total;
`causes_truncated` records whether more of the chain was omitted. The displayed
message retains the `OriginalClass: message` format. Runtimes without `fork`
continue to execute the block directly.

Diagnostic access can itself raise. Capture therefore runs after leaving the
child's rescue and reads each diagnostic separately, so that one that raises
only replaces its own part: class `unknown`, no ancestors or backtrace, or the
message `Exception diagnostics could not be captured` followed by the failure's
class and, if readable, its message. The class, its name, and its ancestors are
read through unbound `Kernel` and `Module` methods, which overrides cannot
intercept. A cause chain that cannot be walked keeps the snapshots already taken
and is marked truncated.
Non-exception causes are omitted, with truncation recorded. Nil and other
string-convertible diagnostic messages are converted to plain strings.

Successful values are reduced to arrays, hashes, symbols, numbers, booleans,
nil, and strings. Strings, including the `to_s` of anything else, cross as plain
`String` copies, without a subclass, instance variables, or singleton methods.

### Exception types

Each `library_entrypoint.error` point also carries exactly one `error_type` tag,
without changing its existing reason or result metadata:

```text
reason:bundler.inject.resolve
error_type:Bundler::GemNotFound
```

The selection rule is:

- Unwrap the single `InjectionError` wrapper added by our injector, selecting
  its cause. Other exception wrappers keep their own type.
- For an `IsolatedError`, use the captured original class name.
- Otherwise, use the exception's class name without walking its causes.
- Use `unknown` for missing exceptions or names outside an ASCII Ruby constant
  path, including anonymous classes and module paths containing object addresses.

For example, `reason:exc.fatal` can now be accompanied by
`error_type:NoMethodError`. A third-party wrapper retains its own type.
Messages and backtraces are not included in tags. Start, abort, and completion
points do not carry `error_type`.

## License

Copyright (c) Datadog, Inc. See `LICENSE` file.
