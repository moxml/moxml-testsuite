# frozen_string_literal: true

require "spec_helper"
require "open3"
require_relative "../reports/lib/summary"

RSpec.describe "the report summary and site export" do
  def latest_report(skipped: false)
    suite_status = skipped ? "skipped" : "wired"
    suite_info = {
      "title" => "TOML 1.0 conformance test suite (toml-test)",
      "version" => "toml-test@v2.2.0",
      "source_url" => "https://example.test/toml-test.tar.gz",
      "sha256" => "a" * 64,
      "status" => suite_status,
      "total" => 1,
      "categories" => { "valid" => 1, "invalid" => 0 }
    }
    suite_info["reason"] = "failed to download archive" if skipped
    {
      "schema" => 1,
      "generated_at" => "2026-12-30T01:00:00Z",
      "commit" => "abc1234",
      "environment" => { "ruby" => "4.1.0", "platform" => "darwin23" },
      "suites" => {
        "toml" => suite_info,
        "json" => {
          "title" => "JSONTestSuite parsing tests (RFC 8259)",
          "version" => "JSONTestSuite@1ef36fa",
          "source_url" => "https://github.com/nst/JSONTestSuite",
          "sha256" => "b" * 64,
          "commit" => "1ef36fa01286573e846ac449e8683f8833c5b26a",
          "status" => "wired",
          "total" => 1,
          "categories" => { "accept" => 1, "reject" => 0, "undefined" => 0 }
        }
      },
      "implementations" => {
        "moxml-ruby" => {
          "version" => "0.6.88",
          "pin" => "0.6.88",
          "pin_match" => true,
          "language" => "ruby",
          "runtime" => { "ruby" => "4.1.0", "adapter" => "leptris",
                         "engines" => { "leptris" => "1.10.22.0" } },
          "engine_pins" => { "leptris" => "1.10.22.0" },
          "engine_pin_match" => { "leptris" => true },
          "suites" => skipped ? {} : {
            "toml" => {
              "metrics" => {
                "total" => 1, "scored" => 1, "passed" => 1, "failed" => 0,
                "pass_rate" => 1.0, "failure_buckets" => {},
                "breakdown" => {
                  "valid" => { "total" => 1, "scored" => 1, "passed" => 1,
                               "failed" => 0, "pass_rate" => 1.0 },
                  "invalid" => { "total" => 0, "scored" => 0, "passed" => 0,
                                 "failed" => 0, "pass_rate" => 0.0 }
                },
                "scoring" => { "method" => "parsed value equality + validity",
                               "notes" => "n" }
              },
              "known_failures" => { "count" => 0, "sample" => [] }
            }
          }
        }
      },
      "thresholds" => { "toml" => { "pass_rate_floor" => 1.0, "target" => 0.95 } },
      "not_wired" => [
        { "id" => "xslt", "title" => "W3C XSLT test suite",
          "status" => "not_yet_wired", "reason" => "no pinned runner" }
      ]
    }
  end

  it "renders gates, per-suite sections and skipped suites in the summary" do
    rendered = Reports::Summary.render(latest_report(skipped: true))

    expect(rendered).to include("## Regression gates")
    expect(rendered).to include("| toml | 100.00% | 95.00% |")
    expect(rendered).to include("## TOML 1.0 conformance test suite")
    expect(rendered).to include("## Skipped suites")
    expect(rendered).to include("failed to download archive")
    expect(rendered).to include("## Not yet wired")
  end

  it "renders status-suite breakdowns with a dash for zero-scored kinds" do
    rendered = Reports::Summary.render(latest_report)

    expect(rendered).to include("### moxml-ruby 0.6.88 — 1 scored, 1 passed (100.00%)")
    expect(rendered).to include("| invalid (must be rejected) | 0 | 0 | 0 | 0 | — |")
  end

  it "exports suite metadata, thresholds, runtime pins and history for the site" do
    Dir.mktmpdir do |dir|
      latest_path = File.join(dir, "latest.json")
      history_path = File.join(dir, "history.json")
      out_path = File.join(dir, "reports.ts")
      File.write(latest_path, JSON.generate(latest_report))
      File.write(history_path, JSON.generate(
        { "schema" => 1,
          "snapshots" => [{ "generated_at" => "2026-12-30T01:00:00Z",
                            "commit" => "abc1234",
                            "implementations" => {} }] }
      ))

      _out, err, status = Open3.capture3(
        "ruby", File.join(SpecSupport::REPO, "reports", "export_site.rb"),
        latest_path, out_path, "--history", history_path
      )

      expect(status.exitstatus).to eq(0), err
      source = File.read(out_path)
      payload = JSON.parse(source[/export const REPORTS = (.*) as const;/m, 1])
      expect(payload["suites"]["json"]["sha256"]).to eq("b" * 64)
      expect(payload["thresholds"]["toml"]["target"]).to eq(0.95)
      expect(payload["history"]["snapshots"].length).to eq(1)
      expect(payload["implementations"]["moxml-ruby"]["runtime"]["engines"])
        .to eq({ "leptris" => "1.10.22.0" })
      expect(payload["implementations"]["moxml-ruby"]["engine_pin_match"])
        .to eq({ "leptris" => true })
    end
  end
end
