# frozen_string_literal: true

require "spec_helper"
require "open3"

RSpec.describe "the identity corpus validator" do
  REPO_ROOT = File.expand_path("..", __dir__) unless defined?(REPO_ROOT)

  def run_identity_validator(mutation)
    Dir.mktmpdir do |dir|
      FileUtils.cp_r(File.join(REPO_ROOT, "tests"), dir)
      FileUtils.cp_r(File.join(REPO_ROOT, "schema"), dir)
      FileUtils.cp_r(File.join(REPO_ROOT, "tools"), dir)
      mutation&.call(File.join(dir, "tests", "identity-corpus.json"))
      out, err, status = Open3.capture3(
        "ruby", File.join(dir, "tools", "validate_identity.rb"),
        chdir: dir
      )
      [out, err, status]
    end
  end

  def mutate_json(path)
    dataset = JSON.parse(File.read(path))
    yield dataset
    File.write(path, JSON.generate(dataset))
  end

  it "accepts the committed identity corpus untouched" do
    out, _err, status = run_identity_validator(nil)
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("IDENTITY SCHEMA PASS (215 rows, 13 families)")
  end

  it "rejects a corpus that is not valid JSON" do
    out, _err, status = run_identity_validator(
      ->(path) { File.write(path, "{ not json") }
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("not valid JSON")
  end

  it "rejects an empty family" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) { |d| d["cases"]["xpath"] = [] }
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("family xpath missing or empty")
  end

  it "rejects a row that breaks the committed shape" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["c14n"][0]["with_comments"] = "no"
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("c14n[0]")
  end

  it "rejects a c14n digest that is not the SHA-256 of the canonical form" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["c14n"][0]["digest"] = "0" * 64
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("is not SHA-256 of its canonical form")
  end

  it "rejects undeclared families" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) { |d| d["cases"]["secret_family"] = [] }
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("undeclared families present")
  end

  it "rejects duplicate ids across the corpus" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["roundtrip"][1]["id"] =
            d["cases"]["roundtrip"][0]["id"]
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("duplicate id")
  end

  it "rejects implementation identifiers in the data" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["roundtrip"][0]["output"] = "Moxml::Serializer made this"
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("implementation identifiers")
  end

  it "rejects an empty dataset outright" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"] = d["cases"].to_h { |k, _| [k, []] }
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("an empty dataset can never look like a pass")
  end

  it "rejects a new-family row that breaks the committed shape" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["xsd"][0].delete("valid")
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("xsd[0]")
    expect(out).to include("matches 0 oneOf branches")
  end

  it "rejects a streaming_c14n digest that is not the SHA-256 of its canonical form" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["streaming_c14n"][0]["digest"] = "0" * 64
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("is not SHA-256 of its canonical form")
  end

  it "rejects a relaxng verdict that is not boolean" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["relaxng"][0]["valid"] = "yes"
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("relaxng[0]")
  end

  it "rejects a toml row whose value is not a root table" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["toml"][0]["value"] = []
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("toml-scalars-types")
    expect(out).to include("value is not an object")
  end

  it "rejects a yaml documents row whose documents is not an array" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          row = d["cases"]["yaml"].find { |r| r.key?("documents") }
          row["documents"] = "oops"
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("yaml[4]")
    expect(out).to include("matches 0 oneOf branches")
  end

  it "rejects a reject row whose reject flag is not true" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          row = d["cases"]["json"].find { |r| r["reject"] }
          row["reject"] = "yes"
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("json[7]")
    expect(out).to include("matches 0 oneOf branches")
  end

  it "rejects a format parse row missing its value" do
    out, _err, status = run_identity_validator(
      ->(path) do
        mutate_json(path) do |d|
          d["cases"]["toml"][0].delete("value")
        end
      end
    )
    expect(status.exitstatus).to eq(1)
    expect(out).to include("toml[0]")
    expect(out).to include("matches 0 oneOf branches")
  end
end
