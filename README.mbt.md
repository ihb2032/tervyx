# ihb2032/tervyx

High-performance core extension library for [MoonBit](https://www.moonbitlang.com/),
bringing battle-tested data structures, SIMD-accelerated primitives, and
low-allocation utilities across `wasm`, `wasm-gc`, `js`, and `native` targets.

## Development

Enable the pre-commit hook:

```sh
git config core.hooksPath .githooks
```

Run the full quality gate locally:

```sh
moon check --deny-warn
moon fmt --check
moon info
moon test --target all
moon coverage analyze
moon bench
```

## License

Apache-2.0
