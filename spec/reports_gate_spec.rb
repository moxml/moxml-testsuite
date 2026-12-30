# frozen_string_literal: true

require "spec_helper"
require "open3"

RSpec.describe "the regression gate" do
  def report(rate:, passed: 10, scored: 10, skipped: nil)
    suite = { "status" => skipped ? "skipped" : "wired", "total" => 10 }
    suite["reason"] = skipped if skipped
    {
      "schema" => 1,
      "generated_at" => "2026-12-30T01:00:00Z",
      "commit" => "abc1234",
      "suites" => { "xmlts" => suite },
      "implementations" => {
        "moxml-ruby" => {
          "version" => "0.6.88",
          "pin" => "0.6.88",
          "runtime" => { "language" => "ruby" },
          "suites" => {
            "xmlts" => {
              "metrics" => {
                "total" => 10, "scored" => scored, "passed" => passed,
                "failed" => scored - passed, "pass_rate" => rate
              }
            }
          }
        }
      }
    }
  end

  def baseline(rate:, passed: 10, scored: 10, failing: [])
    {
      "schema" => 1,
      "implementations" => {
        "moxml-ruby" => {
          "version" => "0.6.88", "pin" => "0.6.88",
          "suites" => {
            "xmlts" => {
              "total" => 10, "scored" => scored, "passed" => passed,
              "failed" => scored - passed, "pass_rate" => rate,
              "allowed_failures" => failing
            }
          }
        }
      }
    }
  end

  def thresholds(floor: 0.9, suites: ["xmlts"], max_drop: 0.0)
    entries = suites.to_h { |suite| [suite, { "pass_rate_floor" => floor }] }
    { "schema" => 1, "defaults" => { "max_pass_rate_drop" => max_drop },
      "suites" => entries }
  end

  def run_gate(latest:, baseline:, full:, thresholds:, extra_args: [])
    Dir.mktmpdir do |dir|
      paths = {
        latest: File.join(dir, "latest.json"),
        baseline: File.join(dir, "baseline.json"),
        full: File.join(dir, "full.json"),
        thresholds: File.join(dir, "thresholds.json")
      }
      File.write(paths[:latest], JSON.generate(latest))
      File.write(paths[:baseline], JSON.generate(baseline))
      File.write(paths[:full], JSON.generate(full))
      File.write(paths[:thresholds], JSON.generate(thresholds))
      args = [paths[:latest], paths[:baseline], "--full", paths[:full],
              "--thresholds", paths[:thresholds], *extra_args]
      out, err, status = Open3.capture3("ruby", File.join(SpecSupport::REPO, "reports", "regression_gate.rb"), *args)
      [out, err, status, paths]
    end
  end

  def full_for(failing)
    { "implementations" => { "moxml-ruby" => { "suites" => {
      "xmlts" => { "failing_ids" => failing }
    } } } }
  end

  it "passes when the report matches the baseline and floors" do
    out, _err, status, = run_gate(
      latest: report(rate: 1.0), baseline: baseline(rate: 1.0),
      full: full_for([]), thresholds: thresholds
    )

    expect(status.exitstatus).to eq(0)
    expect(out).to include("REGRESSION GATE PASS")
  end

  it "fails when a previously passing case regresses" do
    _out, err, status, = run_gate(
      latest: report(rate: 0.9, passed: 9),
      baseline: baseline(rate: 1.0), full: full_for(["case-9"]),
      thresholds: thresholds
    )

    expect(status.exitstatus).to eq(1)
    expect(err).to include("pass count regressed")
    expect(err).to include("new failing case")
  end

  it "fails when a pass rate drops below its floor" do
    _out, err, status, = run_gate(
      latest: report(rate: 0.9, passed: 9),
      baseline: baseline(rate: 0.9, passed: 9, failing: ["case-9"]),
      full: full_for(["case-9"]), thresholds: thresholds(floor: 0.95)
    )

    expect(status.exitstatus).to eq(1)
    expect(err).to include("below floor")
  end

  it "fails when a pass rate drops beyond the allowed drop" do
    latest = report(rate: 0.85, passed: 17, scored: 20)
    base = baseline(rate: 0.9, passed: 9, scored: 10, failing: ["a"])
    base["implementations"]["moxml-ruby"]["suites"]["xmlts"].merge!(
      "total" => 20, "scored" => 10, "passed" => 9
    )
    full = full_for(["a", "b", "c"])
    _out, err, status, = run_gate(
      latest: latest, baseline: base, full: full,
      thresholds: thresholds(floor: 0.85)
    )

    expect(status.exitstatus).to eq(1)
    expect(err).to include("pass rate dropped")
  end

  it "fails when a suite is skipped" do
    latest = report(rate: 1.0, skipped: "failed to download archive")
    _out, err, status, = run_gate(
      latest: latest, baseline: baseline(rate: 1.0), full: full_for([]),
      thresholds: thresholds
    )

    expect(status.exitstatus).to eq(1)
    expect(err).to include("suite skipped: failed to download archive")
  end

  it "fails when a suite has no pass-rate floor defined" do
    _out, err, status, = run_gate(
      latest: report(rate: 1.0), baseline: baseline(rate: 1.0), full: full_for([]),
      thresholds: thresholds(suites: [])
    )

    expect(status.exitstatus).to eq(1)
    expect(err).to include("no pass-rate gate in thresholds.json")
  end

  it "updates the baseline and refuses an unjustified regression" do
    _out, err, status, = run_gate(
      latest: report(rate: 0.9, passed: 9, scored: 10),
      baseline: baseline(rate: 1.0, passed: 10, scored: 10),
      full: full_for(["case-9"]),
      thresholds: thresholds,
      extra_args: ["--update-baseline"]
    )

    expect(status.exitstatus).to eq(1)
    expect(err).to include("REFUSING to update baseline")
  end
end
