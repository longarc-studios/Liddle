# Contributing to Liddle

The easiest changes to review are the ones that solve a clear problem with a
small, focused patch. When you open a pull request, explain what happens today,
what should happen instead, and how you checked the change.

## Run the development checks

Before opening a pull request, run the tests and build the app from the root of
the repository:

```sh
./script/test.sh
./script/build_and_run.sh --build-only
```

The tests use substitute power tools and displays, so they do not request
administrator access or change your Mac's power settings and brightness. The
build command creates a locally signed ZIP without installing the app or
stopping a running instance.

Use the repository's Swift formatting configuration before submitting a patch:

```sh
xcrun swift-format format --in-place --recursive Sources Tests Package.swift
```

## Test changes at the boundary they affect

Changes to power settings, administrator access, timers, or recovery need tests
for both the intended behavior and the ways it can fail. Keep real privileged
power commands out of automated tests, and describe any manual hardware checks
separately so a fixture result cannot be mistaken for a physical lid test.

The [architecture guide](docs/ARCHITECTURE.md) explains how the controller and
workers share responsibility, while the [verification guide](docs/VERIFICATION.md)
describes the current coverage and its limits.

## Keep personal information out of contributions

Before sharing a patch or issue, remove build output, credentials, personal
preferences, system logs, device identifiers, and screenshots that contain
private information. For sensitive security findings, follow the reporting
instructions in [SECURITY.md](SECURITY.md) rather than posting the details in a
public issue.
