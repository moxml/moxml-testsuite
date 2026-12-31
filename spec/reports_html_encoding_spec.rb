# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require_relative "../reports/lib/html_encoding"
require_relative "../reports/lib/scoring"

RSpec.describe Reports::HtmlEncoding do
  let(:entry) do
    { "title" => "Encoding", "version" => "html5lib-tests@deadbeef",
      "url" => "https://example.test/suite.tar.gz", "sha256" => "0" * 64 }
  end

  it "parses binary-safe #data/#encoding blocks into a manifest" do
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "tests.dat"),
                    "#data\n<meta charset=\"iso8859-2\">\n#encoding\nISO-8859-2\n\n" \
                    "#data\n<meta charset=\"\xFE\">\n#encoding\nWindows-1252\n")
      manifest = described_class.manifest(dir)
      expect(manifest.map { |t| t["id"] }).to eq(["tests.dat#0001", "tests.dat#0002"])
      expect(manifest.first["data_hex"]).to eq('<meta charset="iso8859-2">'.unpack1("H*"))
      expect(manifest.first["expected"]).to eq("iso-8859-2")
      expect(manifest.last["expected"]).to eq("windows-1252")
      expect(described_class.info(entry, manifest)["categories"])
        .to eq({ "encoding-sniff" => 2 })
      expect(described_class.info(entry, manifest)["files"]).to eq(1)
    end
  end

  it "scores encoding pass/fail rows with failure buckets and known-failure samples" do
    manifest = [
      { "id" => "a.dat#0001", "category" => "encoding-sniff" },
      { "id" => "a.dat#0002", "category" => "encoding-sniff" }
    ]
    results = [
      { "id" => "a.dat#0001", "status" => "pass" },
      { "id" => "a.dat#0002", "status" => "fail", "expected" => "iso-8859-2",
        "got" => "windows-1252", "reason" => "expected iso-8859-2, got windows-1252" }
    ]
    scored = Reports::Scoring.html_encoding(manifest, results)
    expect(scored["metrics"]).to include(
      "total" => 2, "scored" => 2, "passed" => 1, "failed" => 1, "pass_rate" => 0.5,
      "failure_buckets" => { "iso-8859-2 mismatch" => 1 }
    )
    expect(scored["failing_ids"]).to eq(["a.dat#0002"])
    expect(scored["known_failures"]["sample"].first["id"]).to eq("a.dat#0002")
  end
end
