# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"
require "spec_helper"
require File.expand_path("../tools/capability_matrix", __dir__)

RSpec.describe "cross-runtime capability matrix" do
  let(:repo) { File.expand_path("..", __dir__) }
  let(:data_path) { File.join(repo, "tests", "capability-matrix.json") }
  let(:validator) { File.join(repo, "tools", "validate_capability_matrix.rb") }
  let(:matrix) { JSON.parse(File.read(data_path)) }

  def validate_data(json)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "capability-matrix.json")
      File.write(path, json)
      Open3.capture3("ruby", validator, path)
    end
  end

  it "passes structural, schema and gap validation" do
    out, err, status = Open3.capture3("ruby", validator)
    expect(status).to be_success, "validator failed: #{err}\n#{out}"
    expect(out).to include("CAPABILITY MATRIX PASS (4 runtimes, 24 keys")
  end

  it "is byte-reproducible from the runtime probes it records" do
    runtimes = matrix["runtimes"]
    rebuilt = CapabilityMatrix.build(runtimes)
    expect(JSON.parse(CapabilityMatrix.render_json(rebuilt))).to eq(matrix)
  end

  it "rejects a false cell with no rationale/link" do
    mutated = JSON.parse(JSON.generate(matrix))
    mutated["runtimes"]["ruby"]["capabilities"]["xslt"] = false
    _out, _err, status = validate_data(JSON.generate(mutated))
    expect(status).not_to be_success
  end

  it "rejects a gap entry for a served capability" do
    mutated = JSON.parse(JSON.generate(matrix))
    mutated["gaps"] << {
      "runtime" => "ruby",
      "capability" => "parse",
      "reason" => "spurious",
      "issue" => "https://github.com/moxml/moxml-ruby/issues/965",
    }
    _out, _err, status = validate_data(JSON.generate(mutated))
    expect(status).not_to be_success
  end

  it "rejects a non-boolean capability value" do
    mutated = JSON.parse(JSON.generate(matrix))
    mutated["runtimes"]["python"]["capabilities"]["parse"] = "yes"
    _out, _err, status = validate_data(JSON.generate(mutated))
    expect(status).not_to be_success
  end

  it "rejects an incomplete feature list and closes the schema" do
    mutated = JSON.parse(JSON.generate(matrix))
    mutated["features"].pop
    _out, _err, status = validate_data(JSON.generate(mutated))
    expect(status).not_to be_success
  end

  it "normalizes probe JSON in model capability order" do
    rust = matrix["runtimes"]["rust"]
    shuffled = rust["capabilities"].to_a.reverse.to_h
    probe = CapabilityMatrix.normalize_probe(
      "rust",
      JSON.generate({ "version" => rust["version"], "capabilities" => shuffled }),
    )
    expect(probe["capabilities"].keys).to eq(CapabilityMatrix::KEYS)
    expect(probe["capabilities"]).to eq(rust["capabilities"])
  end

  it "fails closed on an unexplained false capability" do
    runtimes = JSON.parse(JSON.generate(matrix["runtimes"]))
    runtimes["rust"]["capabilities"]["schematron"] = false
    expect { CapabilityMatrix.build(runtimes) }
      .to raise_error(CapabilityMatrix::Error, /unexplained false capability rust\.schematron/)
  end

  it "fails closed on a wrong capability key set" do
    rust = matrix["runtimes"]["rust"]
    caps = rust["capabilities"].reject { |key, _| key == "toml" }
    expect do
      CapabilityMatrix.normalize_probe(
        "rust",
        JSON.generate({ "version" => rust["version"], "capabilities" => caps }),
      )
    end.to raise_error(CapabilityMatrix::Error, /key set mismatch/)
  end

  it "renders markdown with every capability and gap" do
    markdown = CapabilityMatrix.render_markdown(matrix)
    CapabilityMatrix::KEYS.each do |key|
      expect(markdown).to include("`#{key}`")
    end
    matrix["gaps"].each do |gap|
      expect(markdown).to include("`#{gap['capability']}`")
      expect(markdown).to include(gap["issue"])
    end
  end
end
