# frozen_string_literal: true

require "spec_helper"
require_relative "../reports/lib/history"

RSpec.describe "the report history" do
  def latest(commit:, at:, passed:, rate:, engines: { "leptris" => "1.10.22.0" })
    {
      "generated_at" => at,
      "commit" => commit,
      "environment" => { "ruby" => "4.1.0", "platform" => "darwin23" },
      "implementations" => {
        "moxml-ruby" => {
          "version" => "0.6.88",
          "pin" => "0.6.88",
          "runtime" => { "engines" => engines },
          "suites" => {
            "toml" => {
              "metrics" => {
                "total" => 10, "scored" => 10, "passed" => passed,
                "failed" => 10 - passed, "pass_rate" => rate
              }
            }
          }
        }
      }
    }
  end

  it "appends a snapshot and skips an identical re-run" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "history.json")
      first, appended = Reports::History.record(
        path, latest(commit: "abc1234", at: "2026-12-30T01:00:00Z", passed: 10, rate: 1.0)
      )
      File.write(path, JSON.generate(first))
      second, appended_again = Reports::History.record(
        path, latest(commit: "abc1234", at: "2026-12-30T02:00:00Z", passed: 10, rate: 1.0)
      )

      expect(appended).to be(true)
      expect(appended_again).to be(false)
      expect(second["snapshots"].length).to eq(1)
    end
  end

  it "appends when the measurements change and returns a trend series" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "history.json")
      first, = Reports::History.record(
        path, latest(commit: "abc1234", at: "2026-12-30T01:00:00Z", passed: 9, rate: 0.9)
      )
      File.write(path, JSON.generate(first))
      second, = Reports::History.record(
        path, latest(commit: "def5678", at: "2026-12-31T01:00:00Z", passed: 10, rate: 1.0)
      )

      expect(second["snapshots"].length).to eq(2)
      expect(Reports::History.series(second, "moxml-ruby", "toml"))
        .to eq([["2026-12-30T01:00:00Z", 0.9], ["2026-12-31T01:00:00Z", 1.0]])
    end
  end

  it "rejects a history file with an unknown schema" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "history.json")
      File.write(path, JSON.generate({ "schema" => 99, "snapshots" => [] }))

      expect { Reports::History.load(path) }
        .to raise_error(RuntimeError, /unsupported history schema/)
    end
  end
end
