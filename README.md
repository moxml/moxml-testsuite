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
  (schema 1, 142 rows across five families): parse/serialize
  round-trips, XPath evaluation results, canonical C14N forms and
  SHA-256 digests, error taxonomy codes, and entity/namespace
  observations. One shared corpus asserted by Ruby, Rust, Python and
  TypeScript.
- `tests/data-plane-rows.json` - the element-rows contract dataset
  (processing-model § The data plane): canonical XML documents and the
  exact row tuples. Its reference implementation is moxml-rs
  (`cargo run --bin export_rows`), distinct from the model answers'
  exporter - the two datasets version separately.
- `schema/test.schema.json`, `schema/data-plane-rows.schema.json`,
  `schema/identity-corpus.schema.json` - JSON Schema (2020-12) for
  every row. All three are closed schemas (`additionalProperties:
  false`).
- `tools/` - gem-free validators, the corpus bridge, and the identity
  certifier.

## Contract rules

1. Language independence: no implementation class names or engine
   identifiers anywhere in the data. Each implementation maps its native
   errors onto its own surface - the dataset only commits ANSWERS.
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
    rake all                 # all three

`tools/validate_identity.rb` validates every identity row against
`schema/identity-corpus.schema.json` through the fail-closed subset
engine, checks the closed family set and non-empty families, unique ids
across the corpus, the C14N digest invariant (each `digest` is the
lowercase SHA-256 hex of its `canonical` bytes), and language
independence. An empty dataset can never look like a pass.

CI (`.github/workflows/validate.yml`) runs the structure gates on every
push/PR with plain ruby, and the identity gate against moxml/moxml-ruby@main.

Status: SCHEMA VALIDATION PASS (177 rows, 7 families); IDENTITY PASS
(177 cases match the moxml reference export); IDENTITY SCHEMA PASS
(142 rows, 5 families).

## The cross-runtime identity corpus

The identity corpus is the single shared model corpus asserted by all
four runtimes (Ruby, Rust, Python, TypeScript) in CI. Schema version 1,
142 rows:

[cols="1,1,3"]
|===
|Family |Rows |What each row commits

|`roundtrip` |30 |`id`, `input`, `output`: the long-form element serialization (`<r/>` -> `<r></r>`) for namespaces, mixed content, CDATA, comments, PIs, attributes, empty elements, character references, entity expansion and EOL normalization.
|`xpath` |56 |`id`, `xml`, `expression`, `result`: one of `nodeset` (ordered `{path, kind, value}` rows), `boolean`, `number`, or `string`. Results cover elements, text/CDATA, comments and processing instructions; attribute nodes are asserted through scalar expressions (`string(...)`, `count(...)`, `sum(...)`, `name(...)`).
|`c14n` |26 |`id`, `input`, `with_comments`, `canonical`, `digest`: Inclusive C14N 1.0 bytes with and without comments, plus the lowercase SHA-256 hex digest of the canonical form.
|`error_taxonomy` |12 |`id`, `input`, `code`: the stable model error code for a malformed input. Codes in the closed schema: `malformed`, `empty_document`, `mismatched_tag`, `unbound_prefix`, `duplicate_attribute`, `undefined_entity`, `doctype_forbidden`, `invalid_name`, `invalid_encoding`, `depth_limit`, `entity_limit`, `external_entity`. The committed rows use the structural codes (`malformed`, `mismatched_tag`, `empty_document`); runtime runners map each native error to a code.
|`entity_namespace` |18 |`id`, `xml`, `elements` (`{path, name, namespace, text}`), `attributes` (`{owner, name, namespace, value}`): namespace resolution (default, prefixed, redeclaration, undeclaration, `xml:` prefix), attribute namespace rules (unprefixed attributes are in no namespace), and entity expansion in text and attribute values.
|===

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
- Python (moxml-py): `pytest tests/test_identity.py` (the xpath family
  is recorded as `unsupported`: the Python tier has no XPath face yet)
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
  PIs, text and CDATA node-sets are asserted on all XPath-capable
  runtimes.
- **Python XPath:** moxml-py exposes no XPath API; the `xpath` family is
  reported `unsupported` and recorded in the capability matrix (the
  certifier still requires at least one runtime to support every
  family).
- **Ruby attribute qualified names:** `Attribute#qualified_name`
  returns `prefix:local` on the leptris adapter but the bare local name
  on nokogiri/rexml/libxml. The corpus pins the bare local attribute
  name plus the resolved namespace URI, which all adapters and runtimes
  agree on.
- **Ruby node paths:** `Node#path` does not support attribute nodes;
  the identity runners use the corpus's canonical path convention
  instead of a runtime path API.

Ruby reference answers in the corpus were verified identical across the
nokogiri (spec baseline) and leptris adapters; rexml and libxml carry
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
