# frozen_string_literal: true

require "spec_helper"
require "open3"

RSpec.describe "the identity certification tool" do
  REPO_ROOT = File.expand_path("..", __dir__) unless defined?(REPO_ROOT)
  CERTIFY = File.join(REPO_ROOT, "tools", "certify.rb")
  CORPUS = File.join(REPO_ROOT, "tests", "identity-corpus.json")
  FULL_PASS = {
    "roundtrip" => "pass",
    "xpath" => "pass",
    "c14n" => "pass",
    "error_taxonomy" => "pass",
    "entity_namespace" => "pass",
  }.freeze

  def certify(results, extra_args: [])
    Dir.mktmpdir do |dir|
      paths = results.each_with_index.map do |payload, i|
        path = File.join(dir, "results-#{i}.json")
        File.write(path, payload.is_a?(String) ? payload : JSON.generate(payload))
        path
      end
      matrix_path = File.join(dir, "matrix.json")
      out, err, status = Open3.capture3(
        "ruby", CERTIFY, "--corpus", CORPUS, "--out", matrix_path,
        *extra_args, *paths
      )
      matrix = File.exist?(matrix_path) ? JSON.parse(File.read(matrix_path)) : nil
      [out, err, status, matrix]
    end
  end

  it "certifies a complete all-pass run and records capabilities" do
    results = [
      { "ruby" => FULL_PASS },
      { "rust" => FULL_PASS },
      { "typescript" => FULL_PASS },
      { "python" => FULL_PASS.merge("xpath" => "unsupported") },
    ]
    out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("CERTIFICATION PASS (4 runtimes, 5 families)")
    expect(matrix["verdict"]).to eq("PASS")
    expect(matrix["runtimes"]).to eq(%w[python ruby rust typescript])
    expect(matrix["matrix"]["python"]["xpath"]).to eq("unsupported")
    expect(matrix["capabilities"]["xpath"]["supported"])
      .to eq(%w[ruby rust typescript])
    expect(matrix["capabilities"]["xpath"]["unsupported"]).to eq(%w[python])
    expect(matrix["failures"]).to eq([])
  end

  it "fails when a runtime reports a failed family" do
    results = [{ "ruby" => FULL_PASS.merge("c14n" => "fail") }]
    out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(1)
    expect(out).to include("CERTIFICATION FAIL")
    expect(matrix["verdict"]).to eq("FAIL")
    expect(matrix["failures"].join("\n")).to include("family c14n FAILED")
  end

  it "fails when a runtime omits a family" do
    partial = FULL_PASS.reject { |k, _| k == "xpath" }
    results = [{ "ruby" => partial }]
    out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(1)
    expect(matrix["matrix"]["ruby"]["xpath"]).to eq("missing")
    expect(matrix["failures"].join("\n")).to include("missing status")
  end

  it "fails when no runtime supports a family" do
    all_unsupported = FULL_PASS.merge("xpath" => "unsupported")
    results = [{ "python" => all_unsupported }]
    _out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(1)
    expect(matrix["failures"].join("\n"))
      .to include("family xpath: no runtime supports it")
  end

  it "fails on an empty certification" do
    results = [{ "empty" => {} }]
    out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(1)
    expect(out).to include("CERTIFICATION FAIL")
    expect(matrix["failures"].join("\n")).to include("missing status")
  end

  it "fails on malformed results JSON" do
    results = ["{ not json"]
    _out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(1)
    expect(matrix["failures"].join("\n")).to include("not valid JSON")
  end

  it "fails on unknown families and invalid statuses" do
    results = [
      { "ruby" => FULL_PASS.merge("mystery" => "pass") },
      { "rust" => FULL_PASS.merge("c14n" => "maybe") },
    ]
    _out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(1)
    failures = matrix["failures"].join("\n")
    expect(failures).to include("unknown family \"mystery\"")
    expect(failures).to include("invalid status \"maybe\"")
  end

  it "fails on duplicate runtime reports" do
    results = [
      { "ruby" => FULL_PASS },
      { "ruby" => FULL_PASS },
    ]
    _out, _err, status, matrix = certify(results)
    expect(status.exitstatus).to eq(1)
    expect(matrix["failures"].join("\n"))
      .to include("duplicate runtime \"ruby\"")
  end

  it "fails without results files" do
    out, err, status = Open3.capture3("ruby", CERTIFY)
    expect(status.exitstatus).to eq(1)
    expect(out + err).to include("missing results JSON file arguments")
  end
end
