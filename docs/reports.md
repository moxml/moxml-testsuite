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
| `reports/suites.json` | Pinned suite sources (URL/tarball + SHA-256, or git repo + commit + content digest), implementation pins (moxml version + runtime engine pins), not-wired list. |
| `reports/thresholds.json` | Per-suite regression-gate thresholds: pass-rate floors per implementation, targets, and the allowed max pass-rate drop. |
| `reports/harness.rb` | Downloads/verifies suites, runs the wired runners, scores results, writes `latest.json` + summary + full failing-case sets, and appends a dated snapshot to `history.json`. |
| `reports/lib/` | Suite catalog resolvers (`xmlts.rb`, `html5lib.rb`, `wpt_html_parsing.rb`, `html_encoding.rb`, `dtd.rb`, `xsd.rb`, `schematron.rb`, `qt3.rb`, `xslt.rb`, `toml.rb`, `yaml.rb`, `json_tests.rb`, `c14n.rb`, `relaxng.rb`), cache, scoring, summary renderer, history store. |
| `reports/runners/` | Ruby runners (`ruby_*.rb`, including `ruby_dtd.rb`, `ruby_schematron.rb`, `ruby_qt3.rb`, `ruby_xslt.rb`, `ruby_html_encoding.rb`) and the Rust workspace (`rust-xmlts`, `rust-html5lib`, `rust-xsd`, `rust-toml`, `rust-yaml`, `rust-json`, `rust-json-jcs`, `rust-c14n`, `rust-relaxng`) depending on crates.io `moxml = "=0.1.23"` and `canon-rs = "=0.1.4"`. |
| `reports/latest.json` | Machine-readable report, schema version 1: suite metadata, per-implementation metrics, failure buckets, breakdown, scoring notes, embedded thresholds, bounded failure samples. |
| `reports/baseline.json` | Committed regression baseline: pass counts, scored/total counts, and the full failing-case allowlist. |
| `reports/history.json` | Dated report snapshots (commit, runtime/engine versions, per-suite pass counts and pass rates) for trend rendering. |
| `reports/regression_gate.rb` | Fails when a previously passing case regresses, the scored/total set shrinks, a suite is skipped or missing, or a pass rate is below its floor / drops too far; `--update-baseline` updates explicitly. |
| `reports/export_site.rb` | Exports `latest.json` + `history.json` as the website's generated `REPORTS` data file (metrics, breakdown, failure buckets, thresholds, history). |
| `.github/workflows/reports.yml` | Schedule / push / PR / dispatch workflow: installs the pinned Ruby gems and Rust toolchain, runs the harness and gate, uploads artifacts. |

Suite files are downloaded into `reports/.cache/` (git-ignored), verified
against the pinned source (tarball SHA-256, or the git commit plus a
content digest over the checked-out files), and never committed.

## Pinned suites

| Suite id | Source | Pin |
| --- | --- | --- |
| `xmlts` | W3C XML Conformance Test Suite | `xmlts20130923.tar.gz`, sha256 `9b61db9f…cf6fc1f` |
| `html5lib-tree-construction` | html5lib tree-construction `*.dat` (legacy snapshot) | `html5lib-tests@9329e64694e7835d0dcff9811e22856ef6ad16f9`, sha256 `37d2a061…cc5b57` |
| `wpt-html-parsing` | web-platform-tests `html/syntax/parsing/resources` tree-construction `.dat` (primary) | `wpt@2d0609126d9c957eb411405e1efe136d0d3fe338`, shallow sparse fetch, content sha256 `cecd9c33…4ca800` |
| `xsd` | W3C XML Schema Test Suite, XSD 1.0 sets | `xsdtests@7bc3365c652a322f3d762021b3879eb92dae7e30`, sha256 `2aeff935…b603ab` |
| `toml` | toml-lang/toml-test, TOML 1.0 file list | `toml-test@v2.2.0`, sha256 `fdab2779…63c232` |
| `yaml` | yaml-test-suite (data variant) | `yaml-test-suite@data-2022-01-17`, sha256 `ccae49c1…bb0256` |
| `json` | JSONTestSuite parsing corpus | `JSONTestSuite@1ef36fa01286573e846ac449e8683f8833c5b26a` (sparse `test_parsing/`), content sha256 `44ab5ae6…bfbd3e` |
| `json-jcs` | RFC 8785 JCS test vectors | `json-canonicalization@32a48195b9b20fe67b1795e39e4509f14d860b45`, sha256 `98240864…452cae` |
| `c14n` | W3C C14N / Exc-C14N / C14N 1.1 known-answer vectors | `libxml2@83ef3a465137a5cbddd9a41a3f426ffb105d6510`, sha256 `51e136be…341040` |
| `relaxng` | RELAX NG validation test suite | `libxml2@83ef3a465137a5cbddd9a41a3f426ffb105d6510`, sha256 `51e136be…341040` |
| `dtd-validation` | W3C XMLTS DTD validation corpus | `xmlts20130923.tar.gz`, sha256 `9b61db9f…cf6fc1f` |
| `xsd-1.1` (optional) | W3C XML Schema Test Suite, XSD 1.1 sets (`ibmMeta`, `oracleMeta`, `saxonMeta`) | `xsdtests@7bc3365c652a322f3d762021b3879eb92dae7e30`, sha256 `2aeff935…b603ab` |
| `schematron` (optional) | Schematron/schematron-test XSpec expectations | `schematron-test@efde643458073aa681b2dc4c3836b323af1da2ae`, sha256 `e58d887d…c09945` |
| `xpath-qt3` (optional) | W3C QT3 XPath 3.1 function-library subset | `qt3tests@201a6e466940cdfc727f4babfedcde5332b9f578`, sha256 `1b65f660…bd7b65` |
| `xslt` (optional) | W3C XSLT 3.0 `tests/insn/choose` + `tests/insn/element` assert-xml subset | `xslt30-test@fddf1cf920087e791f13315d68dfbe874d97dc56`, shallow sparse fetch |
| `html5lib-encoding` (optional) | html5lib-tests HTML encoding sniffing (`encoding/*.dat`) via `Moxml::HtmlEncoding.sniff` (Ruby) and `moxml::html_encoding::sniff` (Rust) (BOM > transport > 1024-byte meta prescan > windows-1252) | `html5lib-tests@9329e64694e7835d0dcff9811e22856ef6ad16f9`, sha256 `37d2a061…cc5b57` |
| `html5lib-serializer` (optional) | html5lib-tests token-stream serializer (`serializer/*.test`: core, options, whitespace, injectmeta, optionaltags) via `Moxml::HtmlSerializer.serialize` (Ruby) and `moxml::html_serializer` (Rust) | `html5lib-tests@9329e64694e7835d0dcff9811e22856ef6ad16f9`, sha256 `37d2a061…cc5b57` |
| `html5lib-tokenizer` (optional) | html5lib-tests tokenizer (`tokenizer/*.test`: entities, numericEntities, test1-4, domjs, contentModelFlags, escapeFlag, unicodeChars, xmlViolation) via `Moxml::HtmlTokenizer.tokenize` (Ruby) and `moxml::html_tokenizer::tokenize` (Rust) | `html5lib-tests@9329e64694e7835d0dcff9811e22856ef6ad16f9`, sha256 `37d2a061…cc5b57` |

Notes on the sources:

- The html5lib pin is the last commit of `html5lib/html5lib-tests` carrying
  `tree-construction/` before those tests moved to web-platform-tests. It is
  marked `role: "legacy_trend"` and kept only as a labelled historical trend
  line; it is not the primary HTML5 conformance denominator.
- `wpt-html-parsing` is the primary HTML5 tree-construction suite: the pinned
  web-platform-tests revision's `html/syntax/parsing/resources/*.dat`
  resources, fetched with a shallow sparse git checkout (`fetch.depth: 1`,
  verified by `content_sha256`). WPT `.dat` files may start a test with
  `#description` before `#data`; `wpt_html_parsing.rb` handles that extension
  and records the category `tree-construction`. The suite is wired into the
  default report run (and remains selectable with
  `--suites wpt-html-parsing`); its baseline/threshold entries come from the
  measured run recorded in `reports/latest.json`/`reports/baseline.json`.
  WPT is a huge repository, so the shallow fetch is deliberate. Suites for
  HTML tokenization, encoding sniffing, and fragment serialization were
  investigated at the pinned WPT commit: WPT's `html/syntax/parsing/resources`
  is the only `.dat` vector suite; WPT's `html/syntax/serializing-html-fragments`,
  `html/syntax/charset`, and `html/syntax/parsing-html-fragments` are browser
  DOM/JS tests, and `encoding/` tests the Encoding Standard API rather than
  HTML parsing. The standalone encoding (`encoding/*.dat`) and serializer
  (`serializer/*.test`, 230 tests) vectors from the frozen html5lib-tests
  repository are wired as optional suites against `Moxml::HtmlEncoding`,
  `Moxml::HtmlSerializer`, and `Moxml::HtmlTokenizer`. The tokenizer vectors
  (`tokenizer/*.test`, 14 files, 6810 vectors / 7036 state runs) are measured
  at 7036/7036 (100%) against `Moxml::HtmlTokenizer.tokenize`; the
  xmlViolation vectors run with the spec's optional XML infoset coercion and
  doubleEscaped fixtures are unescaped per the suite README.

  First measured WPT run (pinned commit `2d060912`): `moxml-ruby` 1806/1967
  scored (91.81%), `moxml-rs` 1801/1967 (91.56%), with 6 `#script-on` tests
  excluded per runtime as requiring host JavaScript execution. The runner
  tree-dump fixes also lifted the legacy html5lib snapshot from 1727/1792 to
  1737/1792 (Ruby) and 1722/1792 to 1732/1792 (Rust). Remaining WPT failures
  are engine gaps in the pinned libleptris HTML tokenizer/tree builder:
  processing-instruction syntax (84 cases per runtime; old WHATWG bogus-
  comment behavior), CDATA inside foreign content, script-context fragment
  parsing, and newer HTML tree-builder rules (select customization, template
  and form handling, table/fragment insertion modes). They belong to the
  engine repo, not the testsuite runner.
- The XSD run covers the XSD 1.0 contributor sets (`common`, `nistMeta`,
  `sunMeta`, `msMeta`, `boeingMeta`, `wgMeta`); XSD 1.1-only contributor
  sets are listed as not yet wired.
- `toml` is restricted to the official `tests/files-toml-1.0.0` file list
  (205 valid documents with their expected typed-JSON values, 474 invalid
  documents). TOML 1.1-only tests are outside this suite.
- `yaml` is the `data-2022-01-17` tag of `yaml/yaml-test-suite`'s `data`
  branch: 402 tests (`in.yaml`, `error` for invalid documents,
  `in.json` for JSON-representable expected trees, concatenated per
  document for multi-document streams).
- `json` fetches only the `test_parsing/` subtree of the pinned commit via
  a sparse git checkout (the repository's full archive also carries 166 MB
  of prebuilt third-party parser binaries that are not test data); the
  `content_sha256` digest covers the 318 checked-out files.
- `c14n` and `relaxng` use the corresponding directories of the pinned
  libxml2 test corpus (`test/c14n` + `result/c14n`; `test/relaxng` +
  `result/relaxng`). The C14N vectors are the W3C C14N 1.0 / Exclusive
  C14N 1.0 / C14N 1.1 interop vectors; the RELAX NG suite is libxml2's
  validator corpus with its expected verdicts.

## Runtime lanes and version pins

Each implementation runs every suite through one lane:

| Implementation | Lanes |
| --- | --- |
| `moxml-ruby` | XML/HTML/XSD/RELAX NG/C14N via the `moxml` gem (leptris adapter); YAML/JSON via `yeptris-ruby`; TOML via `teptris-ruby`; JCS via the `canon` gem. `moxml-ruby` 0.6.95 ships the YAML/JSON/TOML format faces over the same engines; the format lanes drive the engine family bindings directly. |
| `moxml-rs` | XML/HTML/XSD/RELAX NG/C14N via the `moxml` crate; YAML/JSON/TOML via `moxml`'s re-exported `yeptris`/`teptris` engines (`moxml::yaml`, `moxml::json`, `moxml::teptris`); JCS via `canon-rs`. |

Implementation versions are recorded from the runtime itself (the Ruby lane
reports `Moxml::VERSION`; the Rust runners pin `moxml = "=0.1.23"`).
`pin_match` in `latest.json` notes whether the measured moxml version
matches the pin in `reports/suites.json`.

Runtime engine pins (`engines` in `suites.json`; `engine_pins` and
`engine_pin_match` in `latest.json`):

- Ruby gems: `moxml 0.6.95`, `leptris 1.10.31.0`, `yeptris 0.6.124.0`,
  `teptris 0.3.42.0`, `canon 0.3.146`. The harness generates a prelude
  (`pins.rb`) and activates these exact gem versions in every Ruby runner
  process before the runner loads them, so local measurements match CI.
- Rust crates (locked by the committed `reports/runners/Cargo.lock`):
  `moxml 0.1.23`, `leptris 1.10.34`, `yeptris 0.6.126`, `teptris 0.4.9`,
  `canon-rs 0.1.4`. The runners report the vendored engine version strings
  they execute (`yeptris::version()`, `teptris::engine_version()`) under
  `runtime.engines`; Cargo.lock is the enforcement for the crate pins.

## Coverage matrix

| Suite | moxml-ruby | moxml-rs |
| --- | --- | --- |
| xmlts | yes (`Moxml.parse`) | yes (`Document::parse_with` with `allow_doctype: true`) |
| dtd-validation | yes (`Context#parse` + `Document#dtd_valid?`) | no DTD validator on the Rust runtime |
| html5lib tree-construction | yes (`Context#parse_html` / `parse_html_fragment`) | yes (`Document::parse_html` / `parse_html_fragment_with_options`) |
| wpt-html-parsing tree-construction | yes (same runner as html5lib) | yes (same runner as html5lib) |
| XSD 1.0 | yes (`Context#xsd_file` / `#xsd_set` + `Schema#validate`) | yes (`Schema::compile_file` / `compile_set` + `Schema::validate`) |
| XSD 1.1 (optional) | yes (`Context#xsd_file`/`#xsd_set` with `schema_version: "1.1"`) | runner not wired yet (requires 0.1.24 `compile_file_with_version`) |
| ISO Schematron (optional) | yes (`Context#schematron_file` + `Schema#validate`, main/next release) | runner not wired yet (native face exists; runner pending) |
| XPath 3.1 QT3 subset (optional) | yes (`Moxml::XPath2`) | runner not wired yet |
| XSLT 3.0 subset (optional) | yes (`Context#xslt_file` + `Stylesheet#apply_to_string`) | runner not wired yet |
| HTML encoding sniffing (optional) | yes (`Moxml::HtmlEncoding.sniff` / `.decode`, byte-oriented BOM/meta prescan) | yes (`moxml::html_encoding::sniff` / `.decode`, byte-oriented BOM/meta prescan; 75/82 vectors, same 7 legacy >1024-byte meta fixtures) |
| HTML token-stream serializer (optional) | yes (`Moxml::HtmlSerializer.serialize`, html5lib options + optional-tag/whitespace/meta filters) | yes (`moxml::html_serializer::serialize`, html5lib options + optional-tag/whitespace/meta filters; 230/230 vectors) |
| HTML tokenizer events (optional) | yes (`Moxml::HtmlTokenizer.tokenize`, WHATWG states + html5lib token shapes; 7036/7036 vectors) | yes (`moxml::html_tokenizer::tokenize`, WHATWG states + html5lib token shapes; 7036/7036 vectors) |
| TOML 1.0 | yes (`Teptris::TOML.load(..., strict: :toml_1_0)`) | yes (`teptris::Document::parse_with(..., LoadOptions::strict_toml_1_0(true))`) |
| YAML 1.2 | yes (`Yeptris::Document.parse(..., schema: :core_12)`) | yes (`moxml::yeptris::parse_stream`) |
| JSON (RFC 8259) | yes (`Yeptris::JSON.load`) | yes (`moxml::json::parse`) |
| JSON JCS | yes (`Canon::Json::JCS.canonicalize`) | yes (`canon_rs::jcs_canonicalize`) |
| C14N | yes (`Moxml::C14n`) | yes (`moxml::c14n` / `moxml::c14n_extra`) |
| RELAX NG | yes (`Context#relaxng_file` + `Schema#validate`) | yes (`moxml::relaxng::Schema`) |

## Scoring rules

Every suite's rules live in `reports/lib/scoring.rb`:

- **xmlts — well-formedness agreement.** The processor is a well-formedness
  parser, not a DTD validator. `valid` and `error` tests must be accepted;
  `not-wf` tests must be rejected. `invalid` tests are well-formed but
  DTD-invalid: DTD validity is not evaluated, so they are counted as not
  scored (N/A), not as passes. The 9 catalog entries whose files are absent
  from the tarball (`hst-bh-001`–`hst-bh-006`, `hst-lhs-007`–`hst-lhs-009`)
  are reported as missing and excluded from the pass rate. Applicability
  follows the suite's own metadata (`testcases.dtd`): tests whose `EDITION`
  does not include XML 1.0 5th edition (e.g. `"1 2 3 4"`) are excluded as
  legacy editions; `NAMESPACE="no"` tests are excluded because the runtimes
  are namespace-aware; and `not-wf` tests that require external entities or
  an external DTD subset are excluded because the runners are
  non-validating and do not read external resources (XMLTS explicitly
  permits accepting such tests in that case). The manifest records
  `edition`, `recommendation`, `namespace` and `external_subset` for each
  test. Each category in `metrics.categories` carries `total`, `accepted`,
  `rejected`, `scored`, `passed`, `failed`, `not_scored`,
  `not_applicable`, `skipped`, `pass_rate`, `expectation`, and (when
  non-empty) `exclusions` such as `"DTD validity not evaluated"`,
  `"legacy XML 1.0 edition (1-4)"`, `"NAMESPACE=no (namespace-unaware test)"`,
  `"external-entity not-wf (non-validating parser)"`,
  `"external-subset not-wf (non-validating parser)"` or `"missing file"`;
  `metrics.exclusions` aggregates those reasons. The Ruby runner opts into
  `require_declared_entities: true` when the pinned moxml release supports
  it so undeclared named entities in DTD-less documents are rejected;
  releases without the keyword keep the default entity-preservation
  behaviour and the failure is reported rather than hidden.
- **dtd-validation — DTD validity agreement.** Derived from the pinned XMLTS
  `invalid` category (well-formed, DTD-invalid documents; matching `xmllint
  --valid` parity scope): every instance must fail DTD validation. The
  manifest applies the same legacy-edition and `NAMESPACE="no"` exclusions as
  XMLTS; external subsets/entities are fixture-resolved relative to each
  document. Only the Ruby runtime ships a DTD validator, so this suite
  reports a Ruby-only baseline.
- **html5lib / wpt-html-parsing tree-construction — exact tree match.** The
  runner parses each `.dat` input, serializes the resulting tree in
  html5lib's tree-dump format, and compares the full tree string exactly.
  HTML elements are compared in the void-namespace form (`<div>`, matching
  moxml's model where HTML elements carry no XML namespace); foreign
  elements carry their namespace prefix (`<svg svg>`, `<math math>`);
  `<template>` children serialize under html5lib's `content` pseudo-node.
  Parser errors are not compared (the HTML faces do not expose the error
  list). `#script-on` tests parse with the scripting flag and all fragment
  contexts (including foreign `svg`/`math`, table and raw-text contexts) are
  scored; a case is excluded as `unsupported` only when the runtime runner
  reports it so. Results expose per-category `total`, `scored`, `passed`,
  `failed`, `skipped`, `unsupported`, `missing`, `pass_rate`, and
  `exclusions` (reason-bucket counts) alongside the legacy `by_kind`
  document/fragment table.
- **XSD 1.0 — schema compile + instance validity.** A `schemaTest` passes when
  compilation accepts a schema expected valid or rejects a schema expected
  invalid. An `instanceTest` passes when validation's valid/invalid verdict
  matches the catalog. Tests in version-specific groups use the XSD 1.0
  expectation; instances of a schema expected invalid under XSD 1.0 are
  reported as `not_applicable`. Groups without a `schemaTest` and schema
  tests with no XSD 1.0 expectation are reported as `not_scored`. XSD
  1.1-only groups (`version="1.1"`) are skipped by the XSD 1.0 suite and are
  covered by the optional `xsd-1.1` suite (`version: "1.1"` manifest,
  expected validity selected by the group's version/profile token, including
  Saxon's `full-xpath-in-CTA` profile).
- **XSD 1.1 (optional) — same schema/instance scoring as XSD 1.0.** Selected
  by the catalog's `@version` metadata (nil, `1.1`, or `full-xpath-in-CTA`)
  and `@expected` version/profile; uses `schema_version: "1.1"`. The Ruby
  runner runs with GC enabled: the leptris/leptris#2630 double-free in
  `leptris_xsd_free` across a sequence of XSD 1.1 schemas is fixed in
  leptris PR #2640, and the full 2,320-row XSD 1.1 manifest completes
  without abort under GC (the former `GC.disable`/`exit!` workaround has
  been removed).
  First measured baseline (moxml-ruby main 0.6.96 + leptris 1.10.31.0):
  1714/2319 scored (73.91%) — schema 789/1028, instances 925/1291; failures
  include facade XSD 1.0-only structural constraints rejecting valid XSD 1.1
  constructs and XSD 1.1 engine gaps. Measured with the leptris PR #2640
  engine and the XSD 1.1 facade acceptances on moxml-ruby main: 2198/2319
  scored (94.78%) — schema 956/1028, instances 1242/1291. With the pass-2
  fixes (leptris PR #2654 and moxml-ruby PR #999; facade PR #996 and engine
  PR #2640 already on main): 2296/2319 scored (99.01%) — schema 1020/1028,
  instances 1276/1291. With the final-pass fixes (leptris PR #2661 and
  moxml-ruby PR #1000) and the runner parsing each instance with its file
  path as `base_uri` (so `base-uri(.)`-dependent CTA tests see the instance
  document URI): 2319/2319 scored (100%) — schema 1028/1028, instances
  1291/1291. The Rust runner needs
  `compile_file_with_version` (0.1.24) and is not wired yet.
- **Schematron (optional) — XSpec expectation agreement.** The manifest is
  derived from the official `Schematron/schematron-test` XSpec files
  (`universalTests.xspec`, `universalTests-xslt2.xspec`): every
  `expect-assert`/`expect-report`/`expect-not-assert`/`expect-not-report`
  becomes a case with the expected finding id. The runner compiles the
  schema once, validates the context document, and checks failed-assert /
  successful-report ids. First measured baseline (moxml-ruby main 0.6.96 +
  leptris 1.10.31.0 native Schematron): 20/20 (100%) across both query
  bindings (`xslt`, `xslt2`). Rust runner not wired yet.
- **XPath QT3 subset (optional) — value equality against catalog assertions.**
  Manifest selects the first 20 self-contained direct-assertion cases per
  selected `fn` test file (no environment, no dependency; assert-eq /
  assert-true / assert-false / assert-string-value only). For `assert-eq` the
  expected expression is evaluated in the same context and compared
  semantically (numeric tolerance, booleans, strings). First measured
  baseline (moxml-ruby main 0.6.96): 275/280 (98.21%); the five failures are
  xs:double-to-string formatting (`E+308` vs canonical `E308`) in
  `concat.xml`. Complex env/variable/error-code QT3 cases remain outside the
  subset.
- **XSLT 3.0 subset (optional) — assert-xml equivalence.** Manifest selects
  single-stylesheet, single-source `assert-xml` cases from pinned
  `tests/insn/choose` and `tests/insn/element`; the result is parsed and
  canonicalized against the expected XML. First measured baseline (moxml-ruby
  main 0.6.96): 50/64 scored (78.12%) — choose 42/43, element 8/21; failures
  expose `xsl:where-populated` (XSLT 3.0) support, `xpath-default-namespace`
  on choose, non-`xsl:` instruction namespace prefix handling, base-URI
  resolution and element/namespace tests. Cases requiring packages, params,
  serialization options or error codes remain outside the subset.
- **TOML 1.0 — parsed value equality + validity.** A valid document passes
  when it parses under the engine's strict TOML 1.0 grammar and the parsed
  value equals the toml-test typed-JSON wire value, compared semantically
  (floats numerically including NaN/infinities and signed zero; datetime
  instants by UTC time + fraction, so `…56.6Z` equals `…56.600Z`; integers,
  strings and booleans exactly; tables recursively). An invalid document
  passes when the parser rejects it. The teptris-ruby binding materializes
  local times as their canonical string, so `time-local` values are compared
  by canonical text.
- **YAML 1.2 — parse validity + tree equality.** Every test is scored for
  parse validity under the YAML 1.2 core schema: valid tests must parse,
  invalid tests (empty `error` file) must be rejected. The 282 valid tests
  that carry `in.json` are additionally scored for tree equality: the parsed
  documents' data model (aliases expanded, tags unwrapped, mapping keys
  stringified) must equal the expected JSON documents (numbers compared by
  value; a multi-document stream's `in.json` is the concatenation of its
  documents, and an empty `in.json` means a zero-document stream). Event
  streams (`test.event`) are not compared.
- **JSON — RFC 8259 acceptance/rejection agreement.** `y_*` documents must be
  accepted, `n_*` documents must be rejected; `i_*` documents are
  implementation-defined and reported as not scored (35 of 318). Input must
  be valid UTF-8. The engine's default strictness is measured as-is — for
  example, duplicate object keys are rejected by the Ruby JSON face's
  default (json gem ≥ 3 semantics) and accepted by the Rust face, and appear
  in the failure buckets rather than being special-cased.
- **JCS — RFC 8785 canonical form equality.** Each vector input is
  canonicalized with the implementation's RFC 8785 JCS implementation and the
  canonical bytes are compared with the published expected output.
- **C14N — canonical form equality.** Each vector's canonical form is
  compared byte-for-byte with the expected output. Variant directories select
  the algorithm and comment handling (`without-comments` and `with-comments`
  are inclusive 1.0, `exc-without-comments` exclusive 1.0,
  `1-1-without-comments` inclusive 1.1). `.xpath` vectors evaluate the
  expression with its namespace context and canonicalize the selected
  node-set subset; `.ns` vectors carry the Exclusive C14N
  InclusiveNamespaces prefix list (`#default` or a prefix). A missing
  expected file denotes the empty output. The libxml2 driver parses the
  inputs with DTD attribute defaulting and entity substitution; moxml
  resolves no external entities, which surfaces as parse errors or output
  differences for the entity-bearing vectors.
- **RELAX NG — validation + schema compile verdict.** A valid instance must
  validate against its schema, an invalid instance must be rejected, and a
  `schema_error` case requires the schema to be rejected at compile time.
  The expected verdict comes from the corpus's `result/relaxng/*.err`
  trailing line (`validates` / `fails to validate`; anything else is a
  schema parser error). A schema that fails to compile fails all its
  valid/invalid instances.

Every suite shares the same `latest.json` metric shape: `total`, `scored`,
`passed`, `failed`, `pass_rate`, `failure_buckets`, `breakdown` (per
category/variant/verdict), `scoring` (method + notes), plus
`not_scored`/`unsupported`/`missing`/`skipped` where non-zero, and a bounded
`known_failures.sample`. XMLTS and HTML5 suites additionally expose a
`categories` hash whose entries include `total`, `scored`, `passed`, `failed`,
`skipped`, `pass_rate`, and `exclusions` (reason-bucket counts) so the
report distinguishes tree-construction from tokenizer/other categories and
records why cases were excluded (missing file, DTD validity not evaluated,
unsupported scripting/fragment context, etc.).

## Report history

Every full harness run (all wired suites) appends a snapshot to
`reports/history.json`:

```json
{
  "schema": 1,
  "snapshots": [
    {
      "generated_at": "2026-12-30T01:23:20Z",
      "commit": "fba5451",
      "environment": { "ruby": "4.1.0", "platform": "darwin23" },
      "implementations": {
        "moxml-ruby": {
          "version": "0.6.95",
          "pin": "0.6.95",
          "engines": { "leptris": "1.10.31.0", "...": "..." },
          "suites": {
            "xmlts": { "total": 2585, "scored": 2336, "passed": 1074, "failed": 1262, "pass_rate": 0.45976 }
          }
        }
      }
    }
  ]
}
```

A re-run that records the same commit, versions and measurements is not
appended twice; the history keeps the most recent 200 snapshots. Partial
runs (`--suites LIST`) never record a snapshot. The committed
`reports/history.json` is refreshed by running the harness on a release /
baseline refresh and committing the file; CI uploads its run's file as an
artifact.

`reports/export_site.rb` embeds the history (`history.snapshots`) and the
thresholds in the generated website data file so the reports page can render
per-runtime/suite pass-rate trends (sparkline + table) next to the failure
buckets.

## Regression gate

```bash
ruby reports/regression_gate.rb reports/latest.json reports/baseline.json \
  --thresholds reports/thresholds.json
```

The gate compares the fresh report and full failing-case set (written by the
harness to `reports/.cache/run/latest-full.json`, uploaded as a CI artifact)
against `reports/baseline.json` and `reports/thresholds.json`. It fails
when:

- a suite or implementation in the baseline is missing from the fresh report;
- a suite was skipped (its archive or runner was unavailable) or a suite
  with a threshold gate is missing from the fresh report;
- the baseline's scored/total case count shrinks;
- the pass count drops, or a failing case is not in the baseline allowlist
  (a previously passing case regressed — the no-andon rule);
- a suite's pass rate is below its floor in `thresholds.json`, drops further
  than the allowed `max_pass_rate_drop` against the baseline, or the fresh
  report has a suite without a floor defined;
- the fresh report has a suite not covered by the baseline.

`thresholds.json` supports a scalar floor (every implementation) or a
per-implementation map (`{"moxml-ruby": 0.92, "moxml-rs": 0.90}`); `target`
is the programme goal shown in the report and not enforced as a floor while
a suite is converging; `defaults.max_pass_rate_drop` bounds a pass-rate drop
against the baseline (default 0.0).

`--update-baseline` rewrites the baseline explicitly. If an update would
lower a pass count, shrink the scored set, add new failing cases, or put a
suite below its floor, it refuses unless `--allow-regression --reason "…"`
is passed; the justification is recorded in the baseline entry.

### Updating the baseline

```bash
ruby reports/harness.rb \
  --out reports/latest.json --summary reports/README.md \
  --history reports/history.json --thresholds reports/thresholds.json
ruby reports/regression_gate.rb reports/latest.json reports/baseline.json \
  --update-baseline
ruby reports/regression_gate.rb reports/latest.json reports/baseline.json
```

When a suite improves, lower its floor accordingly (raising a floor toward
its target is the reverse operation) and commit `thresholds.json`,
`baseline.json`, `latest.json`, `history.json` and `README.md` together.
When a new suite is wired, add its floor to `thresholds.json` before
updating the baseline.

## Cross-runtime benchmarks

`benchmarks/` is the companion measurement platform for issue #20. It
generates deterministic XML workloads (small = 250 records, large = 12,000
records; recorded byte lengths and SHA-256), runs each available engine
(`moxml-ruby`, `moxml-rs`, Nokogiri, lxml, quick-xml) on parse / serialize /
XPath / walk, verifies element and XPath-match checks against the workload,
and writes `benchmarks/latest.json` (schema `moxml-bench/1`) plus
`benchmarks/RESULTS.md`. Process CPU time is used where available; peak RSS
comes from a separate memory-mode invocation. A load gate marks results
`publishable=false` when the 1-minute load average exceeds half the CPU count
(override with `--force` for smoke runs). See [`benchmarks/README.md`](../benchmarks/README.md)
for methodology, prerequisites, and limitations. Python `moxml-py` and
TypeScript `@moxml/moxml` rows are not yet wired and are reported via
`not_measured` when absent.

## Optional suites

These suites are wired and selectable via `--suites` but are not part of the
default report while `reports/suites.json` pins the released runtimes that do
not yet expose the required faces (native Schematron and `schema_version:
"1.1"` land in the next moxml-ruby release; XSD 1.1 Rust runner follows
moxml-rs 0.1.24). They therefore have no committed `baseline.json` or
`thresholds.json` entry yet; measured baselines on current reference main are
recorded below and should be re-measured and wired into the default report
when the pins advance.

```bash
MOXML_PATH=/path/to/moxml-ruby ruby reports/harness.rb \
  --suites schematron,xpath-qt3,xslt,xsd-1.1,html5lib-encoding,html5lib-serializer,html5lib-tokenizer \
  --cache /path/to/cache --out /tmp/optional-latest.json \
  --summary /tmp/optional-README.md --full-out /tmp/optional-full.json --no-history
```

Measured reference baseline (moxml-ruby main source 0.6.96, leptris
1.10.31.0 pinned): Schematron 20/20 (100%); XPath QT3 subset 275/280
(98.21%); XSLT 3.0 subset 50/64 (78.12%); XSD 1.1 1714/2319 (73.91%,
schema 789/1028, instances 925/1291); html5lib encoding sniff 75/82
(91.46%) — the 7 failures are legacy fixtures placing a meta charset after
the 1024-byte prescan limit (WHATWG and html5lib 1.1 return the default);
html5lib serializer 230/230 (100%, secondary xhtml expected variants not
scored). Rust parity measured on moxml-rs source 0.1.26: html5lib encoding
75/82 (same 7 legacy prescan-limit failures) and html5lib serializer
230/230 (100%; secondary xhtml variants not scored). The XSD 1.1 runner now
runs with GC enabled after the
leptris/leptris#2630 fix (leptris PR #2640); the baseline above predates
that engine fix and the XSD 1.1 facade acceptances. The same snapshot
is stored machine-readably in `reports/optional-baseline.json` (with
suggested floors and failing-id allowlists) so it can be merged into
`baseline.json`/`thresholds.json` once the pinned release exposes the
faces and the suites move into `WIRED_SUITES`.

## Not yet wired

These suites are deliberately listed in `latest.json` and the summary with
`status: not_yet_wired` and a reason; no results are fabricated for them:

- Full W3C XSD 1.1 suite in the default report / Rust XSD 1.1 lane — wired
  as optional pending a pinned release containing the leptris#2640 GC fix
  and the Rust `compile_file_with_version` face;
- Full ISO Schematron conformance (`Schematron/schematron` conformance log) —
  a pinned representative XSpec subset is wired as optional;
- Full W3C XPath 3.1 QT3 suite — a pinned self-contained function-library
  subset is wired as optional; environments, schema/variable dependencies
  and error-code assertions remain outside the subset;
- Full W3C XSLT 3.0 test suite — a pinned `choose`/`element` assert-xml
  subset is wired as optional;
- OASIS XML Catalogs 1.1 and W3C XInclude 1.0 test suites — not implemented
  in the pinned runtimes;
- W3C XML Signature interoperability vectors;
- Encoding sniffing, token-stream serializer, and tokenizer event vectors
  (`html5lib-tests` `encoding/*.dat`, `serializer/*.test`,
  `tokenizer/*.test`) are wired as optional suites above; standalone
  tokenizer event APIs remain Ruby-only (the fused leptris engine tokenizer
  is still not exposed through the Rust/binding faces).

## Reproduce

```bash
ruby reports/harness.rb --out reports/latest.json --summary reports/README.md
ruby reports/regression_gate.rb reports/latest.json reports/baseline.json
```

Prerequisites: Ruby (the reference lane requires the pinned gems from
`reports/suites.json`: `moxml 0.6.95`, `leptris 1.10.31.0`,
`yeptris 0.6.124.0`, `teptris 0.3.42.0`, `canon 0.3.146`; or `MOXML_PATH`
pointing at a moxml-ruby checkout), Rust/Cargo (the harness builds the
runner workspace with `cargo build --release`), `curl`/`tar` for the pinned
suite archives, and `git` for the sparse-clone JSONTestSuite corpus.

To run a subset of suites (no history snapshot is recorded):

```bash
ruby reports/harness.rb --suites toml,yaml,json,json-jcs,c14n,relaxng \
  --out /tmp/latest.json --summary /tmp/README.md --full-out /tmp/full.json
```

To run the primary WPT HTML tree-construction suite before it has a committed
baseline (it is wired but optional until the first measured CI run):

```bash
ruby reports/harness.rb --suites wpt-html-parsing \
  --out /tmp/wpt-latest.json --summary /tmp/wpt-README.md \
  --full-out /tmp/wpt-full.json
```

The first run shallow-fetches the pinned WPT revision's
`html/syntax/parsing/resources` subtree into `reports/.cache/wpt-html-parsing/`
and verifies its `content_sha256`; subsequent runs reuse the cache. The
legacy `html5lib-tree-construction` suite remains the labelled trend line.

A suite whose archive cannot be downloaded or verified, or whose runner
reports a missing optional engine gem, is recorded with
`status: "skipped"` and a `reason` instead of aborting the run; no results
are reported for it and the regression gate fails while a baseline suite is
skipped.

Current measured numbers are in [`reports/README.md`](../reports/README.md).
