# frozen_string_literal: true

require "spec_helper"
require_relative "../reports/lib/html5lib"
require_relative "../reports/lib/wpt_html_parsing"
require_relative "../reports/lib/scoring"
require_relative "../reports/lib/summary"
require_relative "../reports/harness"

RSpec.describe "SOTA 2027 conformance categories and WPT scaffolding" do
  let(:fixtures) { File.join(SpecSupport::REPO, "spec", "fixtures", "wpt-html-parsing") }

  def row(id, status, **extra)
    { "id" => id, "status" => status }.merge(extra.transform_keys(&:to_s))
  end

  it "loads WPT tree-construction fixtures including description-first tests" do
    tests = Reports::WptHtmlParsing.manifest(fixtures)

    expect(tests.length).to eq(4)
    expect(tests.map { |test| test["id"] }).to eq(
      [
        "wpt/description.dat#0001",
        "wpt/description.dat#0002",
        "wpt/fragment-script.dat#0001",
        "wpt/fragment-script.dat#0002"
      ]
    )
    first = tests.first
    expect(first["category"]).to eq("tree-construction")
    expect(first["source"]).to eq("html/syntax/parsing/resources/description.dat")
    expect(first["description"]).to include("search start tag closes an open p element")
    expect(first["data"]).to eq("<!doctype html><p>foo<search>bar<p>baz")
    expect(first["expected"]).to include("<search>")
    expect(first["fragment"]).to be_nil
    expect(first["script_on"]).to be(false)
  end

  it "preserves fragment and script flags in WPT manifests and reports info" do
    tests = Reports::WptHtmlParsing.manifest(fixtures)
    fragment = tests[2]
    scripted = tests[3]

    expect(fragment["fragment"]).to eq("svg path")
    expect(scripted["script_on"]).to be(true)
    expect(scripted["data"]).to include("document.getElementById")
    entry = {
      "title" => "WPT", "version" => "wpt@rev", "url" => "https://example.test/wpt",
      "commit" => "abc", "content_sha256" => "f" * 64,
      "fetch" => { "paths" => ["html/syntax/parsing/resources"] },
      "role" => "primary", "note" => "primary suite"
    }
    info = Reports::WptHtmlParsing.info(entry, tests)

    expect(info["role"]).to eq("primary")
    expect(info["commit"]).to eq("abc")
    expect(info["path"]).to eq("html/syntax/parsing/resources")
    expect(info["total"]).to eq(4)
    expect(info["files"]).to eq(2)
    expect(info["categories"]).to eq({ "tree-construction" => 4 })
    expect(info["fragment"]).to eq(1)
    expect(info["script_on"]).to eq(1)
  end

  it "marks XMLTS categories with pass/fail/scored/skipped and exclusion reasons" do
    manifest = [
      { "id" => "v1", "type" => "valid" },
      { "id" => "v2", "type" => "valid" },
      { "id" => "n1", "type" => "not-wf" },
      { "id" => "n2", "type" => "not-wf" },
      { "id" => "e1", "type" => "error" },
      { "id" => "i1", "type" => "invalid" },
      { "id" => "i2", "type" => "invalid" }
    ]
    results = [
      { "id" => "v1", "outcome" => "accepted" },
      { "id" => "v2", "outcome" => "rejected", "reason" => "bad" },
      { "id" => "n1", "outcome" => "rejected" },
      { "id" => "n2", "outcome" => "accepted" },
      { "id" => "e1", "outcome" => "accepted" },
      { "id" => "i1", "outcome" => "accepted" },
      { "id" => "i2", "outcome" => "missing" }
    ]

    metrics = Reports::Scoring.xmlts(manifest, results)["metrics"]

    expect(metrics["scored"]).to eq(5)
    expect(metrics["passed"]).to eq(3)
    expect(metrics["failed"]).to eq(2)
    expect(metrics["not_scored"]).to eq(1)
    expect(metrics["missing"]).to eq(1)
    expect(metrics["skipped"]).to eq(2)
    expect(metrics["exclusions"]).to eq(
      "missing file" => 1, "DTD validity not evaluated" => 1
    )
    expect(metrics["categories"]["valid"]).to include(
      "total" => 2, "scored" => 2, "passed" => 1, "failed" => 1,
      "skipped" => 0, "pass_rate" => 0.5, "expectation" => "accepted"
    )
    expect(metrics["categories"]["not-wf"]).to include(
      "passed" => 1, "failed" => 1, "expectation" => "rejected"
    )
    expect(metrics["categories"]["invalid"]).to include(
      "scored" => 0, "passed" => 0, "failed" => 0, "not_scored" => 1,
      "missing" => 1, "skipped" => 2, "dtd_validity" => "not_evaluated",
      "exclusions" => {
        "DTD validity not evaluated" => 1, "missing file" => 1
      }
    )
  end


  it "excludes XMLTS tests outside the runtime's applicable edition, namespace and external-resource scope" do
    manifest = [
      { "id" => "legacy", "type" => "not-wf", "edition" => "1 2 3 4" },
      { "id" => "ed5", "type" => "not-wf", "edition" => "5" },
      { "id" => "nsno", "type" => "valid", "namespace" => "no" },
      { "id" => "ext-entity", "type" => "not-wf", "entities" => "general" },
      { "id" => "ext-subset", "type" => "not-wf", "entities" => "none",
        "external_subset" => true },
      { "id" => "ok", "type" => "valid" }
    ]
    results = [
      { "id" => "legacy", "outcome" => "accepted" },
      { "id" => "ed5", "outcome" => "rejected" },
      { "id" => "nsno", "outcome" => "rejected" },
      { "id" => "ext-entity", "outcome" => "accepted" },
      { "id" => "ext-subset", "outcome" => "accepted" },
      { "id" => "ok", "outcome" => "accepted" }
    ]

    metrics = Reports::Scoring.xmlts(manifest, results)["metrics"]

    expect(metrics["scored"]).to eq(2)
    expect(metrics["passed"]).to eq(2)
    expect(metrics["failed"]).to eq(0)
    expect(metrics["not_applicable"]).to eq(4)
    expect(metrics["pass_rate"]).to eq(1.0)
    expect(metrics["exclusions"]).to eq(
      "legacy XML 1.0 edition (1-4)" => 1,
      "NAMESPACE=no (namespace-unaware test)" => 1,
      "external-entity not-wf (non-validating parser)" => 1,
      "external-subset not-wf (non-validating parser)" => 1
    )
    expect(metrics["categories"]["not-wf"]).to include(
      "scored" => 1, "passed" => 1, "not_applicable" => 3, "pass_rate" => 1.0
    )
  end

  it "reports HTML5 category breakdowns with exclusions alongside old metrics" do
    manifest = [
      { "id" => "t1" },
      { "id" => "t2", "category" => "tree-construction" },
      { "id" => "tok1", "category" => "tokenizer" },
      { "id" => "tok2", "category" => "tokenizer" },
      { "id" => "tok3", "category" => "tokenizer" },
      { "id" => "ser1", "category" => "serializer" }
    ]
    results = [
      row("t1", "pass"),
      row("t2", "fail", first_diff: "line 1: expected <p>, got <div>"),
      row("tok1", "fail", reason: "parse error: boom"),
      row("tok2", "unsupported", reason: "script-on: no scripting flag"),
      row("tok3", "missing"),
      row("ser1", "pass")
    ]

    metrics = Reports::Scoring.html5lib(manifest, results)["metrics"]

    expect(metrics).to include(
      "total" => 6, "scored" => 4, "passed" => 2, "failed" => 2,
      "unsupported" => 1, "missing" => 1, "skipped" => 2
    )
    expect(metrics["by_kind"]["document"]).to include("scored" => 4)
    expect(metrics["categories"]["tree-construction"]).to include(
      "total" => 2, "scored" => 2, "passed" => 1, "failed" => 1,
      "skipped" => 0, "pass_rate" => 0.5
    )
    expect(metrics["categories"]["tokenizer"]).to include(
      "total" => 3, "scored" => 1, "passed" => 0, "failed" => 1,
      "unsupported" => 1, "missing" => 1, "skipped" => 2,
      "exclusions" => {
        "missing" => 1, "script-on (no scripting flag)" => 1
      }
    )
    expect(metrics["categories"]["serializer"]).to include(
      "total" => 1, "passed" => 1, "failed" => 0, "pass_rate" => 1.0
    )
    expect(metrics["failure_buckets"]["tree mismatch"]).to eq(1)
    expect(metrics["failure_buckets"]["parse error"]).to eq(1)
    expect(metrics["unsupported_buckets"]).to eq(
      "script-on (no scripting flag)" => 1
    )
  end

  it "renders category tables and labels the legacy html5lib suite as a trend line" do
    xmlts_manifest = [
      { "id" => "v1", "type" => "valid" },
      { "id" => "i1", "type" => "invalid" }
    ]
    xmlts_results = [
      { "id" => "v1", "outcome" => "accepted" },
      { "id" => "i1", "outcome" => "accepted" }
    ]
    html_manifest = [
      { "id" => "w1", "category" => "tree-construction" },
      { "id" => "w2", "category" => "tokenizer" }
    ]
    html_results = [
      row("w1", "pass"),
      row("w2", "unsupported", reason: "not exposed")
    ]
    latest = {
      "generated_at" => "2026-12-31T00:00:00Z", "commit" => "abc1234",
      "environment" => { "ruby" => "4.1.0", "platform" => "darwin23" },
      "suites" => {
        "xmlts" => {
          "title" => "XMLTS", "version" => "xmlts", "source_url" => "u",
          "sha256" => "a" * 64, "status" => "wired", "total" => 2,
          "missing" => 0, "categories" => { "valid" => 1, "invalid" => 1 }
        },
        "html5lib-tree-construction" => {
          "title" => "html5lib", "version" => "v", "source_url" => "u",
          "sha256" => "b" * 64, "status" => "wired", "total" => 2,
          "fragment" => 0, "script_on" => 0, "role" => "legacy_trend",
          "note" => "Kept as a trend line.", "categories" => { "tree-construction" => 2 }
        }
      },
      "implementations" => {
        "moxml-ruby" => {
          "version" => "0.6.95", "pin" => "0.6.95",
          "suites" => {
            "xmlts" => Reports::Scoring.xmlts(xmlts_manifest, xmlts_results),
            "html5lib-tree-construction" => Reports::Scoring.html5lib(html_manifest, html_results)
          }
        }
      },
      "thresholds" => {}, "not_wired" => []
    }

    rendered = Reports::Summary.render(latest)

    expect(rendered).to include("## html5lib tree-construction tests (legacy trend line)")
    expect(rendered).to include("Kept as a trend line.")
    expect(rendered).to include("| valid (must be accepted) | 1 | 1 | 0 | 1 | 1 | 0 | 0 | 100.00% | — |")
    expect(rendered).to include("DTD validity not evaluated: 1")
    expect(rendered).to include("| tree-construction | 1 | 1 | 1 | 0 | 0 | 0 | 0 | 100.00% | — |")
    expect(rendered).to include("| tokenizer | 1 | 0 | 0 | 0 | 1 | 1 | 0 | — | other: 1 |")
  end

  it "renders the WPT suite section with provenance and category rows" do
    tests = Reports::WptHtmlParsing.manifest(fixtures)
    results = tests.map { |test| row(test["id"], "pass") }
    entry = {
      "title" => "web-platform-tests HTML parsing tree-construction suite",
      "version" => "wpt@2d060912", "url" => "https://github.com/web-platform-tests/wpt",
      "commit" => "2d060912", "content_sha256" => "c" * 64,
      "fetch" => { "paths" => ["html/syntax/parsing/resources"] },
      "role" => "primary", "note" => "Upstream continuation."
    }
    latest = {
      "generated_at" => "2026-12-31T00:00:00Z", "commit" => "abc1234",
      "environment" => { "ruby" => "4.1.0", "platform" => "darwin23" },
      "suites" => { "wpt-html-parsing" => Reports::WptHtmlParsing.info(entry, tests) },
      "implementations" => {
        "moxml-rs" => {
          "version" => "0.1.23", "pin" => "0.1.23",
          "suites" => {
            "wpt-html-parsing" => Reports::Scoring.html5lib(tests, results)
          }
        }
      },
      "thresholds" => {}, "not_wired" => []
    }
    rendered = Reports::Summary.render(latest)

    expect(rendered).to include("## web-platform-tests HTML parsing tree-construction suite")
    expect(rendered).to include("commit `2d060912`")
    expect(rendered).to include("Upstream continuation.")
    expect(rendered).to include("| tree-construction | 4 | 4 | 4 | 0 | 0 | 0 | 0 | 100.00% | — |")
  end

  it "supports a shallow pinned git fetch for very large suite repositories" do
    commit = `git -C #{SpecSupport::REPO.shellescape} rev-parse HEAD`.strip
    Dir.mktmpdir do |dir|
      entry = {
        "url" => "file://#{SpecSupport::REPO}", "commit" => commit,
        "fetch" => { "type" => "git", "depth" => 1, "paths" => ["schema"] },
        "extract" => { "dir" => "schema" }
      }
      cache = Reports::Cache.new({ "suites" => { "s" => entry } }, File.join(dir, "cache"))
      root = cache.ensure("s")

      expect(File.file?(File.join(root, "test.schema.json"))).to be(true)
    end
  end

  it "pins the WPT suite separately from the frozen legacy html5lib snapshot" do
    config = JSON.parse(File.read(File.join(SpecSupport::REPO, "reports", "suites.json")))
    legacy = config["suites"]["html5lib-tree-construction"]
    wpt = config["suites"]["wpt-html-parsing"]

    expect(legacy["role"]).to eq("legacy_trend")
    expect(wpt["role"]).to eq("primary")
    expect(wpt["commit"]).to eq("2d0609126d9c957eb411405e1efe136d0d3fe338")
    expect(wpt["fetch"]).to eq(
      "type" => "git", "depth" => 1, "paths" => ["html/syntax/parsing/resources"]
    )
    expect(wpt["content_sha256"]).to match(/\A[0-9a-f]{64}\z/)
    expect(wpt.dig("extract", "dir")).to eq("html/syntax/parsing/resources")
    expect(Reports::WIRED_SUITES).to include(
      "wpt-html-parsing", "dtd-validation", "xsd-1.1", "schematron",
      "xpath-qt3", "xslt", "html5lib-encoding", "html5lib-serializer",
      "html5lib-tokenizer"
    )
    expect(Reports::OPTIONAL_SUITES).to be_empty
  end

  it "accepts wpt-html-parsing as a wired suite selection" do
    options = Reports.parse_options(["--suites", "wpt-html-parsing"])

    expect(options[:suites]).to eq(["wpt-html-parsing"])
    expect(options[:record_history]).to be(false)
    expect { Reports.parse_options(["--suites", "not-a-suite"]) }
      .to raise_error(RuntimeError, /unknown suite/)
  end
end
