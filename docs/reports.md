# External implementation reports

`reports/` measures each moxml runtime against official external conformance
suites and publishes the numbers as generated, versioned artifacts. Results
are honest: every scored case is pass/fail, known gaps are broken down by
kind, and suites that are not wired are listed as `not_yet_wired` rather than
reported with invented numbers.

The generated summary lives in [`reports/README.md`](../reports/README.md);
the machine-readable form is [`reports/latest.json`](../reports/latest.json).
Both are written by `reports/harness.rb` — do not edit them by hand.

## Files

| Path | Purpose |
| --- | --- |
| `reports/suites.json` | Pinned suite sources (URL + SHA-256), implementation pins, not-wired list. |
| `reports/harness.rb` | Downloads/verifies suites, runs the wired runners, scores results, writes `latest.json` + summary + full failing-case sets. |
| `reports/lib/` | Suite catalog resolvers (`xmlts.rb`, `html5lib.rb`, `xsd.rb`), cache, scoring, summary renderer. |
| `reports/runners/` | `ruby_xmlts.rb`, `ruby_html5lib.rb`, `ruby_xsd.rb` and the Rust workspace (`rust-xmlts`, `rust-html5lib`, `rust-xsd`) depending on crates.io `moxml = "=0.1.19"`. |
| `reports/latest.json` | Machine-readable report, schema version 1: suite metadata, per-implementation metrics, failure buckets, bounded failure samples. |
| `reports/baseline.json` | Committed regression baseline: pass counts, scored/total counts, and the full failing-case allowlist. |
| `reports/regression_gate.rb` | Fails when a previously passing case regresses, the scored/total set shrinks, or a suite is missing; `--update-baseline` updates explicitly. |
| `.github/workflows/reports.yml` | Schedule / push / PR / dispatch workflow: installs the Ruby reference gem and Rust toolchain, runs the harness and gate, uploads artifacts. |

Suite files are downloaded into `reports/.cache/` (git-ignored), verified
against the pinned SHA-256, and never committed.

## Pinned suites

| Suite id | Source | Pin |
| --- | --- | --- |
| `xmlts` | W3C XML Conformance Test Suite | `xmlts20130923.tar.gz`, sha256 `9b61db9f…cf6fc1f` |
| `html5lib-tree-construction` | html5lib tree-construction `*.dat` | `html5lib-tests@9329e64694e7835d0dcff9811e22856ef6ad16f9`, sha256 `37d2a061…cc5b57` |
| `xsd` | W3C XML Schema Test Suite, XSD 1.0 sets | `xsdtests@7bc3365c652a322f3d762021b3879eb92dae7e30`, sha256 `2aeff935…b603ab` |

The html5lib pin is the last commit of `html5lib/html5lib-tests` carrying
`tree-construction/` before those tests moved to web-platform-tests. The XSD
run covers the XSD 1.0 contributor sets (`common`, `nistMeta`, `sunMeta`,
`msMeta`, `boeingMeta`, `wgMeta`); XSD 1.1-only contributor sets are listed
as not yet wired.

## Coverage matrix

| Suite | moxml-ruby | moxml-rs |
| --- | --- | --- |
| xmlts | yes (`Moxml.parse`) | yes (`Document::parse_with` with `allow_doctype: true`) |
| html5lib tree-construction | yes (`Context#parse_html` / `parse_html_fragment`) | yes (`Document::parse_html` / `parse_html_fragment_with`) |
| XSD 1.0 | yes (`Context#xsd_file` / `#xsd_set` + `Schema#validate`) | yes (`Schema::compile_file` / `compile_set` + `Schema::validate`) |

Implementation versions are recorded from the runtime itself (the Ruby lane
reports `Moxml::VERSION`; the Rust runners pin `moxml = "=0.1.19"`). A
`pin_match` flag in `latest.json` notes whether the measured version matches
the pin in `reports/suites.json`.

## Scoring rules

Every suite's rules live in `reports/lib/scoring.rb`:

- **xmlts — well-formedness agreement.** The processor is a well-formedness
  parser, not a DTD validator. `valid` and `error` tests must be accepted;
  `not-wf` tests must be rejected. `invalid` tests are well-formed but
  DTD-invalid: DTD validity is not evaluated, so they are counted as not
  scored (N/A), not as passes. The 9 catalog entries whose files are absent
  from the tarball (`hst-bh-001`–`hst-bh-006`, `hst-lhs-007`–`hst-lhs-009`)
  are reported as missing and excluded from the pass rate.
- **html5lib tree-construction — exact tree match.** The runner parses each
  `.dat` input, serializes the resulting tree in html5lib's tree-dump format,
  and compares the full tree string exactly. HTML elements are compared in
  the void-namespace form (`<div>`, matching moxml's model where HTML
  elements carry no XML namespace); foreign elements carry their namespace
  prefix (`<svg svg>`, `<math math>`). Parser errors are not compared (the
  HTML faces do not expose the error list). Tests marked `#script-on` (no
  scripting flag is exposed) and fragment contexts not exposed by an
  implementation's fragment API are reported as `unsupported`, not scored.
- **XSD 1.0 — schema compile + instance validity.** A `schemaTest` passes when
  compilation accepts a schema expected valid or rejects a schema expected
  invalid. An `instanceTest` passes when validation's valid/invalid verdict
  matches the catalog. Tests in version-specific groups use the XSD 1.0
  expectation; instances of a schema expected invalid under XSD 1.0 are
  reported as `not_applicable`. Groups without a `schemaTest` and schema
  tests with no XSD 1.0 expectation are reported as `not_scored`. XSD
  1.1-only groups (`version="1.1"`) are skipped.

## Known gaps (covered by the report's failure buckets)

The generated summary lists failure buckets and bounded samples for every
suite/implementation; the full failing-case allowlist is in
`reports/baseline.json`. The current measured shape of the gaps:

- **xmlts, both runtimes.** Most `not-wf` failures are malformed DTD internal
  subsets (`ATTLIST`/conditional-section/entity-declaration syntax) accepted
  by the parsers because moxml does not implement a DTD grammar validator;
  external/parameter entities are not resolved; non-UTF-8 encodings are not
  decoded. Both runtimes also reject or accept some XML 1.1 / encoding
  cases. The current not-wf acceptance count is the dominant xmlts gap for
  both runtimes.
- **html5lib, moxml-rs.** The arena conversion in `Document::parse_html`
  drops the DOCTYPE (681 of the 933 failures at moxml-rs 0.1.19), and
  template/foster-parenting/adoption-agency tree shapes differ in the
  remaining tree-mismatch bucket. Foreign (`svg …` / `math …`) fragment
  contexts and `#script-on` are unsupported.
- **html5lib, moxml-ruby.** The wrapper preserves DOCTYPE and tracks the
  WHATWG tree much more closely (85.93% document exact match at 0.6.88);
  remaining failures are adoption-agency / tokenizer edge cases, a few
  DOCTYPE serialization shapes, inputs Ruby rejects (e.g. NUL bytes), and
  fragment contexts outside the `:body` + table contexts exposed by
  `Context#parse_html_fragment` (33 unsupported contexts in addition to the
  63 foreign contexts).
- **XSD 1.0, moxml-ruby vs moxml-rs.** Both pass ~90% of scored cases with
  different failure profiles. moxml-ruby accepts every schema the catalog
  expects invalid (3,329 schema failures) while validating instances more
  strictly; moxml-rs rejects 571 valid schemas, accepts 2,140 invalid ones,
  and consequently blocks 479 instances of schemas it failed to compile.
  Both have instance false-valid/false-invalid failures (see the schema and
  instance failure buckets in the summary).

## Regression gate

```bash
ruby reports/regression_gate.rb reports/latest.json reports/baseline.json
```

The gate compares the fresh report and full failing-case set (written by the
harness to `reports/.cache/run/latest-full.json`, uploaded as a CI artifact)
against `reports/baseline.json`. It fails when:

- a suite or implementation in the baseline is missing from the fresh report;
- the baseline's scored/total case count shrinks;
- the pass count drops, or a failing case is not in the baseline allowlist
  (a previously passing case regressed);
- the fresh report has a suite not covered by the baseline.

`--update-baseline` rewrites the baseline explicitly. If an update would lower
a pass count, shrink the scored set, or add new failing cases, it refuses
unless `--allow-regression --reason "…"` is passed; the justification is
recorded in the baseline entry.

## Not yet wired

These suites are deliberately listed in `latest.json` and the summary with
`status: not_yet_wired` and a reason; no results are fabricated for them:

- W3C XML Schema Test Suite XSD 1.1 contributor sets (`saxonMeta`,
  `ibmMeta`, `oracleMeta`);
- RELAX NG test suite;
- W3C XSLT suite;
- W3C XML Signature interoperability vectors;
- external C14N known-answer vectors (the internal `tests/moxml-conformance.json`
  `c14n` family is the model contract, not an external suite run).

## Reproduce

```bash
ruby reports/harness.rb --out reports/latest.json --summary reports/README.md
ruby reports/regression_gate.rb reports/latest.json reports/baseline.json
```

Prerequisites: Ruby (the reference lane requires `gem install moxml -v 0.6.88`
or `MOXML_PATH` pointing at a moxml-ruby checkout), Rust/Cargo (the harness
builds the runner workspace with `cargo build --release`), and `curl`/`tar`
for the pinned suite archives.

Current measured numbers are in [`reports/README.md`](../reports/README.md).
