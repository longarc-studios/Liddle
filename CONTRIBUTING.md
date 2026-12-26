# Working on Liddle

You can fork Liddle and change it under the [MIT license](LICENSE). Only
repository collaborators can open pull requests here.

Run these checks from the repository root before sharing a build or patch.

```sh
./script/test.sh
./script/build_and_run.sh --build-only
xcrun swift-format lint --strict --recursive Sources Tests Package.swift script/icon.swift
```

The tests use substitute power and display tools. Add a regression test for
each change to the guards or recovery. Record real device results separately
and name the build you tested.

Keep personal logs and preferences out of issues. See [Security](SECURITY.md)
for private reporting and recovery.
