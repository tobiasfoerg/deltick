## v0.1.1

- fix(linux): exclude Darwin listener calls before lowering (#3) (aa1bb705115c610ca841b1cf85249a774eab0a88)

## v0.1.0

- ci: test Deltick on Apple Silicon and gate release proposals and publication (c58e7ee5b0f36c54e40c5006fc3a903bbebfb25b)
- Rename the public package and CLI to Deltick, support legacy evidence and add the MIT license (2fb28e3dc225a215bbe3b26eb318dd4a1fdcfeed)
- Expose saved baselines, opt-in gates and offline Markdown and JUnit reports (a564702843dfab20fbbea77f7649e952f2adb8bb)
- Record host load and inherited counters, enforce pair parity and HTTP budgets (509d0cad4ae9d3f4f0a3592262ddf9749892b6cd)
- Drive typed HTTP scenarios with bounded completion and first-byte histograms (fc1ccd812a141a625a0599636c8f82e8a81dd841)
- Preserve raw command bytes and validate binary output without disclosing contents (ec234a33861c08b468656d551fe2f84b01f394b6)
- Separate paired and independent timing evidence with simultaneous median bounds (f4817c3aa87ea693c124ba9fdff7962d94aa28f0)
- Verify persistent HTTP loads and report opt-in macOS listener snapshots separately (01dad615a925eceabf288a4279eb0d41307a9f62)
- Validate streaming HTTP inputs per lane and reuse warmed connections within samples (7f877096b186bed47a295c7a6a3d018e1ddf0aaa)
- Run typed suites by default and calibrate paired microbenchmarks with std.perf (125896a88893c7af117a5ba3c701c559f5b86708)
- Define benchmarks in compiled Blood suites with scoped groups and typed fixtures (77f4e3b8a8e6cba15fba143c9cc782185f2fb729)
- Implement native Blood benchmark CLI, typed suites and paired reports (584971fcba5c2e19c1bfddead4664f61d4e5095c)
- docs: define the scope of blood-bench (41bb106639a6f5ad91ef6122504d116e5374710f)
