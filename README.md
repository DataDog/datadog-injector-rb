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

## License

Copyright (c) Datadog, Inc. See `LICENSE` file.
