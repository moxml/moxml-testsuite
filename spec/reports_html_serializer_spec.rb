# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require_relative "../reports/lib/html_serializer"
require_relative "../reports/lib/scoring"

RSpec.describe Reports::HtmlSerializer do
  let(:entry) do
    { "title" => "Serializer", "version" => "html5lib-tests@deadbeef",
      "url" => "https://example.test/suite.tar.gz", "sha256" => "0" * 64 }
  end

  it "parses serializer JSON vectors into a manifest with expected alternatives" do
    Dir.mktmpdir do |dir|
      fixture = {
        "tests" => [
          { "description" => "basic", "input" => [["StartTag", "ns", "p", {}], ["Characters", "x"]],
            "expected" => ["<p>x"] },
          { "description" => "alternative", "options" => { "strip_whitespace" => true },
            "input" => [["Characters", " a  b "]], "expected" => ["<p>a b</p>", "<p>a  b</p>"] }
        ]
      }
      File.write(File.join(dir, "core.test"), JSON.generate(fixture))
      manifest = described_class.manifest(dir)
      expect(manifest.map { |t| t["id"] }).to eq(["core.test#0001", "core.test#0002"])
      expect(manifest.first["category"]).to eq("core")
      expect(manifest.last["expected"]).to eq(["<p>a b</p>", "<p>a  b</p>"])
      expect(manifest.last["options"]).to eq({ "strip_whitespace" => true })
      expect(described_class.info(entry, manifest)["categories"]).to eq({ "core" => 2 })
    end
  end

  it "scores serializer pass/fail rows per category" do
    manifest = [
      { "id" => "core.test#0001", "category" => "core" },
      { "id" => "options.test#0001", "category" => "options" }
    ]
    results = [
      { "id" => "core.test#0001", "status" => "pass" },
      { "id" => "options.test#0001", "status" => "fail", "reason" => "mismatch" }
    ]
    scored = Reports::Scoring.html_serializer(manifest, results)
    expect(scored["metrics"]).to include(
      "total" => 2, "scored" => 2, "passed" => 1, "failed" => 1, "pass_rate" => 0.5,
      "failure_buckets" => { "options mismatch" => 1 }
    )
    expect(scored["metrics"]["breakdown"]["core"]).to include("passed" => 1, "pass_rate" => 1.0)
    expect(scored["metrics"]["breakdown"]["options"]).to include("failed" => 1, "pass_rate" => 0.0)
    expect(scored["failing_ids"]).to eq(["options.test#0001"])
  end
end
