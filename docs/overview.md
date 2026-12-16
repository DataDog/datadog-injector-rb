Ruby SSI makes Datadog part of the application's bundle without requiring the user to change the application.

Ruby gems don't have separate dependency namespaces: the application and Datadog share the same activated gems. Adding a directory to `$LOAD_PATH` isn't sufficient, because Bundler controls which gems RubyGems can expose. We therefore ask Bundler to construct a compatible combined bundle, rather than load Datadog around or underneath its restrictions.

## Isolation first

The application process isn't a scratchpad for deciding whether injection will work. We strive to leave its state, classes, and constants untouched until we deliberately establish the augmented bundle. Ideally, if we bail out, it's as though injection never happened.

Two mechanisms serve different parts of that goal:

- **Forks isolate side-effectful evaluation.** Gemfiles are executable Ruby: they can require files, define constants, or monkey-patch classes. We evaluate them and perform resolution in forked helpers, bringing back results rather than their process state.
- **Module imports isolate the injector's own definitions.** Bootstrap files are evaluated inside dynamically created modules, with dependencies obtained through imports. Injector classes and constants live in those namespaces rather than the application's top-level namespace.

Namespacing protects against our own definitions leaking; forking protects against arbitrary code run during inspection. Neither substitutes for the other.

## Gather, guard, inject

The launcher puts the injector in `RUBYOPT`, so Ruby loads it before the application's entrypoint.

1. **Gather:** establish the starting state: runtime, selected bundle, Bundler configuration, whether Bundler has already activated gems, and whether this VM inherits an earlier injection.
2. **Guard:** decide whether injection is applicable and safe. Unsupported or unsafe cases leave the application alone. Selecting a different bundle is only safe before Bundler has activated the original one.
3. **Inject:** establish the augmented bundle in this VM, either by preparing it or by restoring an inherited injection.

## Preparing the augmented bundle

We use a modified `Bundler::Injector`, the machinery behind `bundle add`.

The input is the application's bundle plus the Datadog dependencies. The output must be one consistent dependency graph, not two independent bundles sharing a process.

That requires evaluating the Gemfile with its lockfile and configuration. Groups, platforms, settings, and arbitrary Ruby can affect the dependencies selected; neither parsing the Gemfile nor reading the lockfile alone answers that question.

We reuse dependencies already supplied by the application and resolve the additions against locally available gems. If the combined requirements can't be satisfied safely, we don't inject.

Once prepared, the augmented bundle is selected for the application's subsequent Bundler setup, without changing its original dependency declarations.

## The activation boundary

`Bundler::Runtime#setup` commits the VM to the selected bundle: it checks consistency, restricts RubyGems, activates the chosen specs, and locks the resulting definition.

The injector must establish its selection before that boundary. Changing which bundle is selected afterwards doesn't undo already-activated gems.

Making the bundle available and loading instrumentation are separate steps. The injected dependency carries `require: 'datadog/single_step_instrument'`, so the application's usual `Bundler.require` loads auto-instrumentation.

## Re-entry after exec

Environment variables survive `Kernel.exec`; Ruby objects and patches don't. A fresh Ruby VM therefore loads the injector again through `RUBYOPT`.

This re-entry pass restores the effective bundle and any process-local overrides. It can reuse a previous preparation when that result remains valid; otherwise preparation must happen again.

There is no second bootstrap when `bundle exec` uses its `kernel_load` optimisation for a Ruby script: the script runs in the existing VM and retains its state. Either route can subsequently launch Ruby children, so child-environment preparation must preserve the ordering: injector first, Bundler setup afterwards.
