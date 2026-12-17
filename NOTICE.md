# Notices

Gnoframe is MIT licensed (see `LICENSE`). It builds on the work below.

## openui-lang (MIT)

The parser, evaluator and runtime in `gno/p/gnoframe/openui` are a port to
Gno of the Rust crate [openui-lang](https://crates.io/crates/openui-lang)
0.1.1, Copyright (c) 2026 Vinod Ponmanadiyil, MIT licensed. Its licence is
in `licenses/openui-lang-LICENSE`.

That crate in turn ports OpenUI's `lang-core`, Copyright (c) 2011-2024
Thesys Inc., MIT licensed. Its licence is in `licenses/openui-LICENSE`.

## OpenUI conformance fixtures (MIT)

`testdata/openui-1.0` is a copy of `spec/fixtures/1.0` from
[thesysdev/openui](https://github.com/thesysdev/openui), Copyright (c)
2011-2024 Thesys Inc., MIT licensed (`testdata/openui-1.0/LICENSE`). The
generated file `gno/p/gnoframe/conformance/z_fixtures_test.gno` holds the
same fixtures.

## gno.land

Gnoframe runs on [gno.land](https://gno.land). It copies no code from the
`gnolang/gno` repository and imports only Gno's standard library. The gno
repository is under the GNO Network General Public License, which asks
interfaces built on it to show a link to gno.land: this README and the
realm page do. This note is not legal advice.
