# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require_relative "../reports/lib/html_tokenizer"
require_relative "../reports/lib/scoring"

RSpec.describe Reports::HtmlTokenizer do
  let(:entry) do
    { "title" => "Tokenizer", "version" => "html5lib-tests@deadbeef",
      "url" => "https://example.test/suite.tar.gz", "sha256" => "0" * 64 }
  end

  it "flattens tests across initial states and keeps doubleEscaped/xmlViolation flags" do
    Dir.mktmpdir do |dir|
      fixture = {
        "tests" => [
          { "description" => "basic", "input" => "x", "output" => [["Character", "x"]],
            "initialStates" => ["data", "RCDATA state"] },
          { "description" => "escaped", "doubleEscaped" => true,
            "input" => "\\u0000", "output" => [["Character", "\\uFFFD"]] }
        ]
      }
      File.write(File.join(dir, "test1.test"), JSON.generate(fixture))
      File.write(File.join(dir, "xmlViolation.test"),
                 JSON.generate("xmlViolationTests" => [
                   { "description" => "non-xml", "input" => "a\uFFFFb",
                     "output" => [["Character", "a\uFFFDb"]] }
                 ]))
      manifest = described_class.manifest(dir)
      expect(manifest.map { |t| t["id"] }).to eq([
        "test1.test#0001:data",
        "test1.test#0001:rcdata-state",
        "test1.test#0002:data",
        "xmlViolation.test#0001:data",
      ])
      expect(manifest[0]["state"]).to eq("data")
      expect(manifest[1]["state"]).to eq("RCDATA state")
      expect(manifest[2]["double_escaped"]).to be(true)
      expect(manifest[3]["xml_coercion"]).to be(true)
      expect(described_class.info(entry, manifest)["categories"])
        .to eq("test1" => 3, "xmlViolation" => 1)
    end
  end

  it "scores tokenizer pass/fail rows per source file" do
    manifest = [
      { "id" => "test1.test#0001:data", "category" => "test1" },
      { "id" => "entities.test#0001:data", "category" => "entities" },
    ]
    results = [
      { "id" => "test1.test#0001:data", "status" => "pass" },
      { "id" => "entities.test#0001:data", "status" => "fail", "reason" => "mismatch" },
    ]
    scored = Reports::Scoring.html_tokenizer(manifest, results)
    expect(scored["metrics"]).to include(
      "total" => 2, "scored" => 2, "passed" => 1, "failed" => 1, "pass_rate" => 0.5,
      "failure_buckets" => { "entities mismatch" => 1 }
    )
    expect(scored["metrics"]["breakdown"]["test1"]).to include("passed" => 1, "pass_rate" => 1.0)
    expect(scored["metrics"]["breakdown"]["entities"]).to include("failed" => 1, "pass_rate" => 0.0)
    expect(scored["failing_ids"]).to eq(["entities.test#0001:data"])
  end
end
