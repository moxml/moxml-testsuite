# moxml-testsuite

Reference tests for the moxml processing model: the language-neutral,
engine-neutral conformance datasets every moxml implementation (the Ruby
reference, moxml-rs, moxml-py, moxml-ts, ...) must pass.

## Layout

- `tests/moxml-conformance.json` - the conformance dataset: committed
  model answers as data, schema-versioned (`schema` records the
  row-shape revision, `generator` the exporting moxml release). Seven
  families: builtin lexical spaces, XSD pattern translation, namespace
  wildcards, the entity registry, serialization shapes, C14N vectors,
  and XSD structural validation.
- `tests/identity-corpus.json` - the cross-runtime identity corpus
  (schema 1, 215 rows across thirteen families): parse/serialize
  round-trips, XPath evaluation results, canonical C14N forms and
  SHA-256 digests, error taxonomy codes, entity/namespace observations,
  HTML5 parse/serialization, XSD and RELAX NG verdicts, XSLT outputs,
  streaming C14N/digest bytes, and YAML/JSON/TOML data values. One
  shared corpus asserted by Ruby, Rust, Python and TypeScript.
- `tests/data-plane-rows.json` - the element-rows contract dataset
  (processing-model § The data plane): canonical XML documents and the
  exact row tuples. Its reference implementation is moxml-rs
  (`cargo run --bin export_rows`), distinct from the model answers'
  exporter - the two datasets version separately.
- `tests/capability-matrix.json` - the generated cross-runtime
  capability matrix (schema 1, 24 model capability names, four runtimes):
  each cell is a boolean produced by that runtime's own capability API.
  False cells carry a rationale and GitHub issue link; the generator
  fails closed on unexplained false cells or stale notes.
- `schema/test.schema.json`, `schema/data-plane-rows.schema.json`,
  `schema/identity-corpus.schema.json`,
  `schema/capability-matrix.schema.json` - JSON Schema (2020-12) for
  the datasets. All are closed schemas (`additionalProperties: false`).
- `tools/` - gem-free validators, the capability-matrix generator, the
  corpus bridge, and the identity certifier.

## Contract rules

1. Language independence: no implementation class names or engine
   identifiers anywhere in the data. Each implementation maps its native
   errors onto its own surface - the dataset only commits ANSWERS. (The
   capability matrix is the deliberate exception: its purpose is to name
   each runtime and record what that runtime's own capability report
   answers.)
2. Rows pin SHAPES, not only answers: the row tuples the cross-language
   runners compare (columns, order, encoding) are part of the contract.
3. MECE: each committed answer appears exactly once; id-carrying
   families have unique ids; the family set is closed
   (undeclared families fail validation).
4. Completeness: nothing invented, nothing dropped - the dataset is
   regenerated from the reference implementation's case tables, and the
   identity gate proves the copy here matches that export on every run.

## Tooling

Generation lives in the reference implementation (moxml/moxml-ruby):
`rake conformance:export` distills the case tables into the conformance
dataset, and `rake identity:export` builds the identity corpus from its
case tables (`lib/moxml/identity_cases.rb`) through the Ruby reference
implementation. Data changes land here via PR, regenerated from the
reference - never hand-edited without regeneration parity:

    rake corpus:regen          # regenerate tests/moxml-conformance.json (MOXML_PATH)
    rake corpus:regen_identity # regenerate tests/identity-corpus.json (MOXML_PATH)
    rake corpus:check          # fail if the conformance dataset drifts from the reference

## Validation

The corpus validates itself without the moxml gem:

    rake validate            # identity: the cases match the moxml export (tools/validate.rb)
    rake schema              # every row against schema/test.schema.json (tools/validate_schema.rb)
    rake identity            # identity corpus structure + invariants (tools/validate_identity.rb)
    rake capabilities        # capability matrix structure, gaps and evidence links
    rake all                 # all four

`tools/validate_identity.rb` validates every identity row against
`schema/identity-corpus.schema.json` through the fail-closed subset
engine, checks the closed family set and non-empty families, unique ids
across the corpus, the C14N digest invariant (each `digest` is the
lowercase SHA-256 hex of its `canonical` bytes), and language
independence. An empty dataset can never look like a pass.

CI (`.github/workflows/validate.yml`) runs the structure gates on every
push/PR with plain ruby, and the identity gate against moxml/moxml-ruby@main.

### Cross-runtime capability matrix

`tools/capability_matrix.rb` queries the four runtimes' own capability
reports and generates `tests/capability-matrix.json`; it never types a
cell by hand. The committed snapshot is checked in CI by
`tools/validate_capability_matrix.rb` (schema + gap coverage). To
regenerate when a runtime's capabilities change:

    MOXML_RUBY_PATH=../moxml-ruby \
    MOXML_RS_PATH=../moxml-rs \
    MOXML_PYTHON=/path/to/venv-with-moxml/bin/python \
    MOXML_TS_PATH=../moxml-ts \
    ruby tools/capability_matrix.rb --out tests/capability-matrix.json

Ruby is probed with `ruby -Ilib` using `Moxml.capabilities`, Rust with
`cargo run --example capabilities`, Python with `moxml.capabilities()`,
and TypeScript with `capabilities()` from its built `dist/`. A false
cell must carry a rationale and issue link in the generator's
`GAP_NOTES`; adding a runtime gap without one fails generation.

Status: SCHEMA VALIDATION PASS (177 rows, 7 families); IDENTITY PASS
(177 cases match the moxml reference export); IDENTITY SCHEMA PASS
(215 rows, 13 families).

## The cross-runtime identity corpus

The identity corpus is the single shared model corpus asserted by all
four runtimes (Ruby, Rust, Python, TypeScript) in CI. Schema version 1,
215 rows:

[cols="1,1,3"]
|===
|Family |Rows |What each row commits

|`roundtrip` |30 |`id`, `input`, `output`: the long-form element serialization (`<r/>` -> `<r></r>`) for namespaces, mixed content, CDATA, comments, PIs, attributes, empty elements, character references, entity expansion and EOL normalization.
|`xpath` |56 |`id`, `xml`, `expression`, `result`: one of `nodeset` (ordered `{path, kind, value}` rows), `boolean`, `number`, or `string`. Results cover elements, text/CDATA, comments and processing instructions; attribute nodes are asserted through scalar expressions (`string(...)`, `count(...)`, `sum(...)`, `name(...)`).
|`c14n` |26 |`id`, `input`, `with_comments`, `canonical`, `digest`: Inclusive C14N 1.0 bytes with and without comments, plus the lowercase SHA-256 hex digest of the canonical form.
|`error_taxonomy` |12 |`id`, `input`, `code`: the stable model error code for a malformed input. Codes in the closed schema: `malformed`, `empty_document`, `mismatched_tag`, `unbound_prefix`, `duplicate_attribute`, `undefined_entity`, `doctype_forbidden`, `invalid_name`, `invalid_encoding`, `depth_limit`, `entity_limit`, `external_entity`. The committed rows use the structural codes (`malformed`, `mismatched_tag`, `empty_document`); runtime runners map each native error to a code.
|`entity_namespace` |18 |`id`, `xml`, `elements` (`{path, name, namespace, text}`), `attributes` (`{owner, name, namespace, value}`): namespace resolution (default, prefixed, redeclaration, undeclaration, `xml:` prefix), attribute namespace rules (unprefixed attributes are in no namespace), and entity expansion in text and attribute values.
|`html5` |5 |`id`, `input`, `output`: the WHATWG HTML parse (`Context#parse_html` / `Document::parse_html` / `parse_html` / `parseHtml`) serialized with the HTML method (implied `head`/`body`, void elements, optional end tags, raw `script` text).
|`xsd` |6 |`id`, `schema`, `xml`, `valid`: XSD schema compile + instance validity verdicts (builtin lexical spaces, strict wildcard admission, substitution groups, lax wildcards).
|`relaxng` |3 |`id`, `schema`, `xml`, `valid`: RELAX NG schema compile + instance validity verdicts.
|`xslt` |3 |`id`, `stylesheet`, `xml`, `output`: the engine-serialized transformation output (XPath `count`, `sum`, string value, position predicates).
|`streaming_c14n` |25 |`id`, `input`, `with_comments`, `canonical`, `digest`: the `c14n` vectors through the bounded-memory streaming C14N/digest lane (the same committed bytes as the DOM path).
|`yaml` |10 |`id`, `input`, `value` (single-document parse in the YAML 1.2 core schema), `id`, `input`, `documents` (the ordered multi-document stream; `null` for an empty document, `[]` for an empty stream), or `id`, `input`, `reject` (invalid input). Covers scalar tags (`null`, booleans, decimal/hex/octal integers, floats, `yes` as a string, timestamps as strings), sequences and nesting, quoted escapes, block scalars, comments and document markers.
|`json` |11 |`id`, `input`, `value` (strict RFC 8259 parse) or `id`, `input`, `reject`: scalar types, nesting, string and Unicode escapes (including surrogate pairs), exponent numbers, top-level scalar and null roots, and rejected inputs.
|`toml` |10 |`id`, `input`, `value` (the parsed root table) or `id`, `input`, `reject`: scalar types and radix integers, basic/literal/multiline string forms, nested tables, dotted keys and inline tables, arrays of tables, floats, the empty document and rejected inputs.
|===

The `yaml`, `json` and `toml` rows carry JSON-representable values
only. A row with `value` also asserts the semantic round-trip: parsing
the serialized value answers the committed value again; serialization
bytes are not pinned (the external yaml-test-suite, JSONTestSuite and
toml-test suites pin conformance, and the identity rows mirror the same
engine calls those runners drive). TOML datetime rows are omitted
because the runtimes materialize the four datetime shapes as different
host types.

Node paths are canonical corpus paths, independent of each runtime's
own path API: root element `/qname`, descendant elements
`/parent/qname[n]` (1-based among same-qname element siblings), text and
CDATA `text()[n]`, comments `comment()[n]`, processing instructions
`processing-instruction()[n]`. Attribute rows carry the bare local
attribute name plus the resolved namespace URI.

### Runtime runners

Each runtime vendors `tests/identity-corpus.json` (or
`conformance/identity-corpus.json` in moxml-ruby) and exposes a runner
that accepts `IDENTITY_CORPUS` (path override) and `IDENTITY_RESULTS`
(per-family verdict JSON output):

- Ruby (moxml-ruby): `bundle exec rspec spec/consistency/identity_corpus_spec.rb`
- Rust (moxml-rs): `cargo test --test identity`
- Python (moxml-py): `pytest tests/test_identity.py`
- TypeScript (moxml-ts): `npx vitest run test/identity.test.ts`

### Certification and the reusable workflow

`tools/certify.rb` consumes the runtime results JSON files (each maps
runtime -> family -> `pass` | `fail` | `unsupported`), emits a
PASS/FAIL verdict and the capability matrix, and optionally writes the
matrix JSON:

    ruby tools/certify.rb --out matrix.json \
      ruby.json rust.json python.json typescript.json

It fails closed: an empty certification, a missing family for a
runtime, a `fail`, an invalid status, an unknown family, a duplicate
runtime, or a family no runtime supports all produce FAIL (exit 1).
`unsupported` is recorded as a capability gap, not a failure.

`.github/workflows/identity.yml` is the reusable workflow
(`on: workflow_call`, with `testsuite_ref` and per-runtime
`moxml_*_ref` inputs defaulting to `main`). It checks out all four
runtime repositories, points every runner at the canonical testsuite
corpus, and certifies the merged results. Each runtime's CI calls it:

    identity:
      uses: moxml/moxml-testsuite/.github/workflows/identity.yml@main
      with:
        moxml_ruby_ref: ${{ github.sha }}

## Capability matrix

Each runtime answers its installed faces through a capability report
(`Moxml::Adapter::Leptris.capabilities`, `moxml::capabilities()`,
`moxml.capabilities()`, `capabilities()`); the identity gate's
certification matrix is the per-family CI verdict for the same surface.
The cross-runtime matrix (moxml/moxml-ruby#922):

| Face | moxml-rs | moxml-py | moxml-ruby | moxml-ts |
|---|---|---|---|---|
| XPath 1.0 evaluation | `Document::xpath` / `XPathEvaluator` | `Document.xpath` / `xpath()` | `Document#xpath` | `Document.xpath` / `xpathTyped` |
| XPath 2.0 / 3.1 lane | gap | gap | `Moxml::XPath2` (#897) | gap |
| CSS selectors | `at_css` / `css` | `Document.css` / `css_to_xpath` | `Moxml::Css` / `#at_css` | `cssToXPath` / `querySelector` |
| XSD validation | `xsd::Schema` | `XsdSchema` / `xsd_validate` | `Context#xsd` / `Moxml::XSD` | `compileXsd` / `Schema` |
| XSD schema sets | `Schema::compile_set` | `XsdSchema.from_set` / `from_file` | `Context#xsd_set` / `xsd_file` | `compileXsdSet` |
| RELAX NG | `relaxng::Schema` | `RelaxNgSchema` / `relaxng_validate` / `from_file` | `Context#relaxng` | gap (wasm export) |
| ISO Schematron | `schematron::SchematronSchema` | `SchematronSchema` / `schematron_validate` | gap | gap |
| Streaming C14N + digest | `pipeline::Pipeline` | `Streaming.canonicalize` / `Streaming.digest` | `Moxml::Streaming` (#894) | gap |
| HTML5 parse | `Document::parse_html` | `parse_html` | `Context#parse_html` | `parseHtml` (engine tier) |
| Source spans | `Document::node_span` etc. | `Document.node_span` etc. | gap (`source_spans: false`) | gap |
| Parse error positions | `Error::line_column` | `MoxmlError.line` / `.column` / `.offset` | `ParseError#line` etc. | `ParseError.line` / `.column` / `.offset` |
| Recover diagnostics | `ParseDiagnostic` | gap | `parse_diagnostics` | gap |
| Untrusted-document profile | `ParserPolicy` | `parse(..., allow_doctype, max_entity_expansion, max_depth)` | `ParsePolicy` (#896) | `parse(xml, options)` (#64/#68) |
| XML Signature | `signature::*` (#72) | `sign_xml` / `verify_signature` / `Key` | `Moxml::Signature` | gap |
| XSLT | `xslt::Stylesheet` | `Stylesheet` / `xslt_transform` | `Context#xslt` | gap |
| Runtime capability report | `moxml::capabilities()` | `moxml.capabilities()` | `Adapter.capabilities` (#493) | `capabilities()` |
| Data plane rows | `Document::element_rows` | `Document.element_rows()` | row contract / `lazy_bulk_rows` | `Document.elementRows()` |
| YAML 1.2 | `yaml::parse` / `parse_stream` / `serialize` | `parse_yaml` / `parse_yaml_all` / `serialize_yaml` | `Moxml::YAML` / `Moxml.parse_yaml` / `parse_yaml_all` / `serialize_yaml` | `parseYaml` / `parseYamlAll` / `serializeYaml` |
| JSON | `json::parse` / `serialize` / `serialize_with` | `parse_json` / `serialize_json` | `Moxml::JSON` / `Moxml.parse_json` / `serialize_json` | `parseJson` / `serializeJson` |
| TOML 1.1 | `toml::parse` / `serialize` / `serialize_json` / `document` | `parse_toml` / `serialize_toml` | `Moxml::TOML` / `Moxml.parse_toml` / `serialize_toml` | `parseToml` / `serializeToml` |

The identity corpus covers every face the runtimes agree on:

| Family | rs | py | ruby | ts |
|---|---|---|---|---|
| `roundtrip`, `xpath`, `c14n`, `error_taxonomy`, `entity_namespace` | pass | pass | pass | pass |
| `html5` | pass | pass | pass | pass |
| `xsd` | pass | pass | pass | pass |
| `relaxng` | pass | pass | pass | unsupported |
| `xslt` | pass | pass | pass | unsupported |
| `streaming_c14n` | pass | pass | pass | unsupported |
| `yaml` | pass | pass | pass | pass |
| `json` | pass | pass | pass | pass |
| `toml` | pass | pass | pass | pass |

## Identity divergences

The identity corpus commits only answers all four runtimes actually
agree on. These runtime divergences were found while building the gate
and are recorded here rather than silently weakened:

- **Parse strictness (Ruby and TypeScript lenient):** the default
  Ruby adapter (`leptris`) and the TypeScript engine (`leptris-ts`)
  accept unbound prefixes, duplicate attributes, undefined entity
  references, DOCTYPE declarations, bare `&` and invalid character
  references, recovering or preserving them. Rust and Python
  (moxml-rs's reference parser) reject them with typed model codes
  (`unbound_prefix`, `duplicate_attribute`, `undefined_entity`,
  `doctype_forbidden`, `malformed`). Those rows are omitted from
  `error_taxonomy`; the committed rows are structural malformed inputs
  all four runtimes reject.
- **PI separator whitespace:** `<?pi   data?>` round-trips byte-for-byte
  on Ruby and TypeScript, while Rust normalizes the separator to a
  single space (`<?pi data?>`), matching the processing model's rule
  that separator whitespace is not PI content. The `pi-multi-space`
  round-trip row is omitted.
- **TypeScript XPath attribute nodes:** `xpathTyped("//a/@id").nodes()`
  yields engine-kind `Other` nodes with empty names and values (and
  probing their prefix/namespace traps the wasm heap), so attribute
  node-set rows cannot be asserted in TypeScript. The corpus asserts
  attribute behaviour through scalar XPath results instead. Comments,
  PIs, text and CDATA node-sets are asserted on all four runtimes
  (moxml-py's XPath face arrived in moxml-py#9 and its runner computes
  the canonical node paths from node handles, parents and children).
- **Ruby attribute qualified names:** `Attribute#qualified_name`
  returns `prefix:local` on the leptris adapter but the bare local name
  on nokogiri/rexml/libxml. The corpus pins the bare local attribute
  name plus the resolved namespace URI, which all adapters and runtimes
  agree on.
- **Ruby node paths:** `Node#path` does not support attribute nodes;
  the identity runners use the corpus's canonical path convention
  instead of a runtime path API.
- **Streaming C14N CRLF text (Ruby):** the Ruby streaming writer
  preserves the CR in `<r>a\r\nb</r>` (`<r>a&#xD;\nb</r>`) where the DOM
  path normalizes CRLF to LF; `crlf-text` is omitted from
  `streaming_c14n` and recorded here.
- **ISO Schematron (Ruby and TypeScript):** the Ruby reference does not
  serve ISO Schematron yet and the TypeScript wasm bundles do not export
  it, so Schematron is exercised by the Rust and Python bindings' own
  suites (`tests/schematron.rs` in moxml-rs; `tests/test_moxml.py` in
  moxml-py) and reported as a capability gap in the feature matrix
  rather than carried in the Ruby-checked identity corpus.
- **TypeScript capability gaps:** the pinned leptris-ts and moxml-ts
  wasm bundles do not export RELAX NG, XSLT or streaming C14N; the
  TypeScript runner reports those families as `unsupported` (a recorded
  capability gap, not a failure).
- **YAML aliases (TypeScript):** the `yeptris-ts` loader
  (`load` / `loadAll`, which `parseYaml` / `parseYamlAll` delegate to)
  materializes anchors/aliases as `null` instead of resolving them to
  the anchored value. Ruby, Rust and Python resolve aliases (and keep
  the YAML 1.2 core-schema rule that `<<` is a literal key). Alias and
  merge-key rows are omitted from the `yaml` family.
- **JSON strictness (TypeScript):** `parseJson` in moxml-ts rides the
  YAML loader (`yeptris-ts` `load`), which accepts YAML flow syntax
  beyond strict RFC 8259 (trailing commas, implicit null values,
  single-quoted strings, leading zeros); Ruby, Rust and Python reject
  them. The `json` reject rows use inputs invalid in both strict JSON
  and YAML flow syntax (missing colon, trailing garbage, unterminated
  string, unclosed array), which all four runtimes reject.
- **TOML datetimes:** the four TOML datetime shapes materialize as
  different host types per runtime (Time/Date in Ruby, Python datetime
  objects, teptris datetimes in Rust, and the TypeScript binding's
  values); datetime-bearing rows are omitted from the `toml` family,
  which commits JSON-representable values only.

Ruby reference answers in the corpus were verified identical across the
nokogiri (spec baseline) and leptris adapters for the original five
families; the html5, xsd, relaxng, xslt and streaming_c14n families are
generated against the leptris adapter, which serves every engine-backed
face. The yaml, json and toml families are generated through the
adapter-independent format faces (`Moxml::YAML`, `Moxml::JSON`,
`Moxml::TOML`), whose engine calls mirror the external yaml-test-suite,
JSONTestSuite and toml-test conformance runners. rexml and libxml carry
pre-existing registered adapter divergences (for example D-09
element-level indentation) outside this gate.

## Consumers

Every moxml implementation consumes this corpus as its conformance suite
through the vendored-pin chain: a dataset revision ships as a moxml
release, the Rust crate re-vendors it at its next release
(`tests/data/`), and the TS package pins both wasm bundles and the
dataset. The reference implementation exercises the corpus through its
own conformance specs, regenerated by `rake conformance:export`. The
identity corpus follows the same chain: moxml-ruby exports
`conformance/identity-corpus.json`, and the runtimes vendor it under
`tests/data/identity-corpus.json` (`test/data/identity-corpus.json` in
moxml-ts).

Point the tooling at a non-sibling checkout with `MOXML_PATH`.

## External conformance reports

`reports/` measures the runtimes against pinned external suites (W3C XMLTS,
XSD, RELAX NG, C14N, TOML, YAML, JSON, JCS, and HTML5 tree construction).
HTML5 conformance is split into the primary `wpt-html-parsing` suite
(web-platform-tests `html/syntax/parsing/resources` `.dat` tree-construction
resources, pinned by commit and content SHA-256) and the frozen
`html5lib-tree-construction` legacy snapshot, which is kept only as a labelled
trend line. XMLTS results apply the suite's `EDITION`, `NAMESPACE` and
external-resource metadata (legacy XML 1.0 editions 1–4, namespace-unaware
tests and non-validating external-resource not-wf tests are reported as
exclusions, not failures). XMLTS and HTML5 results expose per-category
`total`/`scored`/`passed`/`failed`/`skipped` counts and exclusion reasons.
Both HTML5 suites are wired into the default report run; `#script-on` tests
that require host JavaScript execution are reported as unsupported in the
WPT suite rather than scored as parser failures. See
[`docs/reports.md`](docs/reports.md) for provenance, scoring rules, and how to
run the WPT suite (`--suites wpt-html-parsing`).

DTD validation uses the XMLTS valid/invalid corpus with the Ruby native DTD validator (`dtd-validation`).

Cross-runtime latency and memory measurements live in [`benchmarks/`](benchmarks/):
deterministic XML workloads, verified checks, `benchmarks/latest.json`
(schema `moxml-bench/1`), and generated `benchmarks/RESULTS.md`. Run
`ruby benchmarks/run.rb` (see [`benchmarks/README.md`](benchmarks/README.md)).
The cross-runtime budget corpus (`benchmarks/cross_runtime_budgets.rb` +
`benchmarks/cross_runtime_budgets.json`, schema
`moxml-cross-runtime-budgets/1`) checks parse/serialize/XPath latency,
startup, allocation and WASM-size ceilings across Ruby, Rust, Python and
TypeScript; `.github/workflows/benchmarks.yml` runs it plus the comparison
harness on the scheduled quiet runner and publishes the JSON artifacts.
