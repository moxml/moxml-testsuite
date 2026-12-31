# frozen_string_literal: true

require "spec_helper"
require "json"
require "tmpdir"
require_relative "../benchmarks/workload"
require_relative "../benchmarks/run"

RSpec.describe "the cross-runtime benchmark platform" do
  it "generates byte-identical named workloads with pinned expectations" do
    Dir.mktmpdir do |dir|
      first = Benchmarks::Workload.ensure(dir)
      second = Benchmarks::Workload.ensure(dir)

      expect(first["small"]["sha256"]).to eq(second["small"]["sha256"])
      expect(first["small"]["records"]).to eq(250)
      expect(first["large"]["records"]).to eq(12_000)
      expect(first["small"]["expected_elements"]).to eq(1 + 250 * 5)
      expect(first["small"]["expected_xpath_matches"]).to eq(250)
      expect(first["small"]["bytes"]).to be_positive
      expect(first["small"]["sha256"]).to match(/\A[0-9a-f]{64}\z/)
      expect(File.read(first["small"]["path"])).to include('<catalog version="1">')
    end
  end

  it "summarizes samples with nearest-rank p99 and median p50" do
    stats = Benchmarks::Runner.summarize_samples([5.0, 1.0, 3.0, 2.0, 4.0])

    expect(stats["n"]).to eq(5)
    expect(stats["p50_us"]).to eq(3.0)
    expect(stats["p99_us"]).to eq(5.0)
    expect(stats["samples_us"]).to eq([1.0, 2.0, 3.0, 4.0, 5.0])
  end

  it "ships a JSON schema for the benchmark report" do
    schema = JSON.parse(File.read(File.join(SpecSupport::REPO, "benchmarks", "schema",
                                            "benchmarks.schema.json")))

    expect(schema["$schema"]).to include("2020-12")
    expect(schema.dig("properties", "schema", "const")).to eq("moxml-bench/1")
    expect(schema["required"]).to include("engines", "workloads", "publishable")
  end
end
