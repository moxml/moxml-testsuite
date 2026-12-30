# frozen_string_literal: true

require "spec_helper"
require_relative "../reports/lib/scoring"

RSpec.describe "the external suite scoring" do
  def row(id, status, bucket: nil, reason: nil)
    { "id" => id, "status" => status, "bucket" => bucket,
      "reason" => reason || bucket }.compact
  end

  it "scores TOML validity and value comparison with failure buckets" do
    manifest = [
      { "id" => "valid/a", "kind" => "valid" },
      { "id" => "valid/b", "kind" => "valid" },
      { "id" => "invalid/c", "kind" => "invalid" },
      { "id" => "invalid/d", "kind" => "invalid" }
    ]
    results = [
      row("valid/a", "pass"),
      row("valid/b", "fail", bucket: "value mismatch", reason: "at $.x"),
      row("invalid/c", "pass"),
      row("invalid/d", "fail", bucket: "invalid accepted")
    ]

    scored = Reports::Scoring.toml(manifest, results)

    metrics = scored["metrics"]
    expect(metrics["scored"]).to eq(4)
    expect(metrics["passed"]).to eq(2)
    expect(metrics["pass_rate"]).to eq(0.5)
    expect(metrics["failure_buckets"]).to eq({ "invalid accepted" => 1,
                                               "value mismatch" => 1 })
    expect(scored["failing_ids"]).to eq(["invalid/d", "valid/b"])
    expect(metrics["breakdown"]["valid"]["failed"]).to eq(1)
  end

  it "rejects runner output whose ids do not match the manifest" do
    manifest = [{ "id" => "valid/a", "kind" => "valid" }]
    results = [row("valid/other", "pass")]

    expect { Reports::Scoring.toml(manifest, results) }
      .to raise_error(RuntimeError, /runner result ids do not match manifest/)
  end

  it "scores YAML parse validity and the in.json tree subset" do
    manifest = [
      { "id" => "ok-tree", "kind" => "valid", "expected_documents" => ["{}"] },
      { "id" => "ok-plain", "kind" => "valid" },
      { "id" => "bad-yaml", "kind" => "invalid" }
    ]
    results = [
      row("ok-tree", "fail", bucket: "tree mismatch", reason: "document 1 differs"),
      row("ok-plain", "pass"),
      row("bad-yaml", "pass")
    ]

    metrics = Reports::Scoring.yaml(manifest, results)["metrics"]

    expect(metrics["passed"]).to eq(2)
    expect(metrics["breakdown"]["tree"]).to include("scored" => 1, "failed" => 1)
    expect(metrics["breakdown"]["invalid"]["passed"]).to eq(1)
  end

  it "counts JSONTestSuite implementation-defined cases as not scored" do
    manifest = [
      { "id" => "y_ok.json", "kind" => "accept" },
      { "id" => "n_bad.json", "kind" => "reject" },
      { "id" => "i_open.json", "kind" => "undefined" }
    ]
    results = [
      row("y_ok.json", "pass"),
      row("n_bad.json", "pass"),
      row("i_open.json", "not_scored", reason: "implementation-defined")
    ]

    metrics = Reports::Scoring.json(manifest, results)["metrics"]

    expect(metrics["scored"]).to eq(2)
    expect(metrics["not_scored"]).to eq(1)
    expect(metrics["pass_rate"]).to eq(1.0)
    expect(metrics["breakdown"]["undefined"]["total"]).to eq(1)
  end

  it "breaks C14N down by variant and full/subset kind" do
    manifest = [
      { "id" => "without-comments/a", "variant" => "without-comments" },
      { "id" => "exc-without-comments/b", "variant" => "exc-without-comments",
        "xpath" => "(//.)" }
    ]
    results = [
      row("without-comments/a", "pass"),
      row("exc-without-comments/b", "fail", bucket: "canonical form mismatch")
    ]

    metrics = Reports::Scoring.c14n(manifest, results)["metrics"]

    expect(metrics["breakdown"].keys)
      .to contain_exactly("without-comments", "exc-without-comments", "subset", "full")
    expect(metrics["breakdown"]["subset"]).to include("failed" => 1)
    expect(metrics["failure_buckets"]).to eq({ "canonical form mismatch" => 1 })
  end

  it "flattens RELAX NG group instances into verdict breakdowns" do
    groups = [
      { "id" => "s", "instances" => [
        { "id" => "s/s_0", "expected" => "valid" },
        { "id" => "s/s_1", "expected" => "invalid" },
        { "id" => "s/s_2", "expected" => "schema_error" }
      ] }
    ]
    results = [
      row("s/s_0", "pass"),
      row("s/s_1", "fail", bucket: "expected invalid, accepted"),
      row("s/s_2", "pass")
    ]

    metrics = Reports::Scoring.relaxng(groups, results)["metrics"]

    expect(metrics["total"]).to eq(3)
    expect(metrics["breakdown"]["schema_error"]["passed"]).to eq(1)
    expect(metrics["failure_buckets"]).to eq({ "expected invalid, accepted" => 1 })
    expect(metrics.keys).to include("total", "scored", "passed", "failed",
                                    "pass_rate", "failure_buckets", "breakdown",
                                    "scoring")
  end

  it "scores JCS vectors and samples failure buckets in a bounded list" do
    manifest = [{ "id" => "v", "expected" => "{}" }]
    results = [row("v", "fail", bucket: "canonical form mismatch",
                   reason: "expected {}, got []")]
    scored = Reports::Scoring.json_jcs(manifest, results)

    expect(scored["known_failures"]["count"]).to eq(1)
    expect(scored["known_failures"]["sample"].first["bucket"])
      .to eq("canonical form mismatch")
  end
end
