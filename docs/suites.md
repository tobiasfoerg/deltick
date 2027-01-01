# Writing a Blood suite

The [compiled example](../examples/suite/main.blood) groups workloads with `describe`. `bench` takes a timed callback. `each` provides a nested scope and one typed value at a time:

```blood
priv fn define(mut s: deltick.Suite) {
    s.target_batch_ns = 100000
    s.describe("math") { b =>
        b.bench("simple") { std.u64.black_box(42u64).isqrt() }
        b.each([32u64, 1024u64]) { c, size =>
            let options = deltick.Fixture<u64, Vec<u64>, u64> {
                param: size, batch: 128, setup: range, validate: check_sum
            }
            c.fixture("sum", options) { values => sum(mut values) }
        }
    }
}

pub fn main() -> u8 {
    provide { std.sys.Host, std.sys.ProcSys, std.os.Libc, deltick.UsageSys } {
        deltick.cli(define)
    }
}
```

In another Blood project, include [lib](../lib) as a workspace member. Give the executable `ffi: Ffi {}` and add `Dep { name: "deltick", allow_ffi: true }` as in [package.blood](../package.blood). Use the same `main` and build that entry point as `deltick`. Discovery runs the function passed to `deltick.cli`. Rebuild after edits. There is no directory scan or runtime definition file.

IDs combine group names, the benchmark name and parameter labels, for example `math/sum/32`. Nested `describe` calls add path components. Duplicate IDs fail validation. `each` uses the Blood display value. Use `each_named` with a label function for records. Labels and declarations run during discovery and can run again in an isolated worker; keep them deterministic and free of side effects. Put expensive preparation in `setup`. Only the selected timed body and its fixtures run in a worker.

## Functions and fixtures

`bench` repeats a scoped operation and consumes its results. The default batch is 128 calls. Set `s.target_batch_ns` before registering simple benchmarks to opt into [warmup-based calibration](cli.md#comparisons-and-run-policy). Keep these operations repeatable and use `black_box` on predictable inputs to discourage constant folding.

For correctness checks or fixed custom batches use `fixture`. Its generic arguments are parameter, fixture and result types. In the example `range(move size: u64)` creates an owned vector, `sum` takes a mutable borrow and returns a `u64`, and `check_sum` reads the size, fixture and result. The compiler checks all three signatures together. Both `math/sum` and `math/reverse` use the same options and inputs. Filter by `/32` to see both alongside the copy benchmark.

The example also uses a typed record, a custom label and explicit teardown:

```blood
b.describe("vectors") { group =>
    group.each_named([Input { size: 32, fill: 7 }], size_label) { c, input =>
        c.fixture("copy", deltick.Fixture<Input, Vec<u64>, Vec<u64>> {
            param: input, batch: 128, setup: filled,
            validate: check_copy, teardown: .Some(teardown)
        }) { values => copy_values(mut values) }
    }
}
```

The library hashes typed inputs and `param` independently of the display label. Include fixture versions or expected data in your input when changes matter. The hash cannot detect changes hidden inside setup, captured values or validation code.

Setup takes ownership of a copy of the parameter and produces a fresh fixture per operation. The timed loop passes each fixture by mutable borrow to the callback, storing results in a preallocated vector. After timing, the harness hashes results, validates every result and calls optional teardown. Return an empty string on success or a public diagnostic. Fixtures drop automatically. Fixture batch size defaults to 128 (range 1–1000000); memory scales with it. Index and checksum barriers discourage optimization. Avoid constant operations and compare several batch sizes: time includes loop, barrier and result-storage overhead.

Blood 0.0.30 stores setup, validation and teardown as noncapturing function pointers. The [suite API](../lib/src/suite.blood) accepts the measured operation as a scoped closure that can borrow local values. It passes the closure directly to the [timing loop](../lib/src/native.blood). Each batch runs in a fresh copy of the suite executable. Launch and setup count against the timeout and stay outside the timed interval. Worker stdout is reserved for internal communication.

## Migrating from blood-bench

Change the dependency and namespace from `bench` to `deltick`, rebuild and update executable paths. Keep `.bench()` calls, case IDs and CLI flags unchanged. New JSON uses `deltick/<version>`, baselines use `deltick.baseline.v1`, and the default HTTP User-Agent is `deltick/0.1`. JUnit names use `deltick` as the prefix. `render` accepts compatible `blood-bench/0.1.0` reports and preserves their recorded producer. `--baseline` accepts `blood-bench.baseline.v1` with the original producer and all the usual compatibility checks. No file migration is required. Collect a new reference if the server responds differently to the new User-Agent.

For Deltick reports, `render` checks the exact producer version. Keep the matching executable for old reports and collect new baselines after upgrading.

[Back to Deltick](../README.md)
