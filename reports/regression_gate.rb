#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression gate for the external conformance reports.
#
# Compares a fresh report (reports/latest.json + the full failing-case
# set written by reports/harness.rb) against the committed baseline
# (reports/baseline.json: pass counts + failing-case allowlist).
#
# Fails when:
#   - a suite/implementation is missing from the fresh report;
#   - the baseline's scored case set or total shrinks;
#   - a previously passing case is now failing (failure not in the
#     baseline allowlist, or pass count drops);
#   - the fresh report has a suite not covered by the baseline.
#
# Usage:
#   ruby reports/regression_gate.rb [latest.json] [baseline.json] [options]
#     --full PATH         full failing-case set (default:
#                         <latest dir>/.cache/run/latest-full.json)
#     --update-baseline   rewrite baseline.json from the fresh report
#     --allow-regression  permit pass/scored/total decreases when updating
#     --reason TEXT       justification recorded with an allowed regression
#     --help

require "json"
require "optparse"
require "time"

REPORTS_DIR = File.expand_path(__dir__)

module Reports
  module Gate
    module_function

    def main(argv)
      options = parse_options(argv)
      latest = load_json(options[:latest])
      full = load_full(options[:latest], options[:full])
      if options[:update_baseline]
        update_baseline(latest, full, options)
      else
        baseline = load_json(options[:baseline])
        failures = compare(latest, baseline, full)
        report(failures, latest, baseline)
        exit(failures.empty? ? 0 : 1)
      end
    end

    def parse_options(argv)
      options = {
        latest: File.join(REPORTS_DIR, "latest.json"),
        baseline: File.join(REPORTS_DIR, "baseline.json"),
        full: nil,
        update_baseline: false,
        allow_regression: false,
        reason: nil
      }
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: ruby reports/regression_gate.rb [latest.json] [baseline.json] [options]"
        opts.on("--full PATH", "full failing-case set") { |v| options[:full] = v }
        opts.on("--update-baseline", "rewrite baseline.json from latest") do
          options[:update_baseline] = true
        end
        opts.on("--allow-regression", "allow a justified regression on update") do
          options[:allow_regression] = true
        end
        opts.on("--reason TEXT", "justification for an allowed regression") do |v|
          options[:reason] = v
        end
        opts.on("-h", "--help", "show this help") do
          puts opts
          exit 0
        end
      end
      positional = parser.parse(argv)
      options[:latest] = File.expand_path(positional[0]) if positional[0]
      options[:baseline] = File.expand_path(positional[1]) if positional[1]
      raise "unexpected arguments: #{positional[2..].join(" ")}" if positional.length > 2

      options[:full] ||= File.join(File.dirname(options[:latest]), ".cache", "run", "latest-full.json")
      options[:full] = File.expand_path(options[:full])
      options
    end

    def load_json(path)
      unless File.file?(path)
        raise "missing file: #{path}"
      end

      JSON.parse(File.read(path))
    end

    def load_full(latest_path, full_path)
      full_path ||= File.join(File.dirname(latest_path), ".cache", "run", "latest-full.json")
      unless File.file?(full_path)
        raise "missing full failing-case set: #{full_path} " \
              "(run reports/harness.rb first, or pass --full PATH)"
      end

      JSON.parse(File.read(full_path))
    end

    def failing_ids(full, impl_id, suite_id)
      full.dig("implementations", impl_id, "suites", suite_id, "failing_ids") || []
    end

    def baseline_entry(latest, full, impl_id, suite_id)
      impl = latest.fetch("implementations").fetch(impl_id)
      result = impl.fetch("suites").fetch(suite_id)
      metrics = result.fetch("metrics")
      {
        "total" => metrics["total"].to_i,
        "scored" => metrics["scored"].to_i,
        "passed" => metrics["passed"].to_i,
        "failed" => metrics["failed"].to_i,
        "pass_rate" => metrics["pass_rate"].to_f,
        "allowed_failures" => failing_ids(full, impl_id, suite_id).sort
      }
    end

    def compare(latest, baseline, full)
      failures = []
      latest_impls = latest.fetch("implementations")
      base_impls = baseline.fetch("implementations")

      base_impls.each do |impl_id, base_impl|
        latest_impl = latest_impls[impl_id]
        unless latest_impl
          failures << "#{impl_id}: implementation missing from fresh report"
          next
        end

        base_impl.fetch("suites").each do |suite_id, base_suite|
          result = latest_impl.fetch("suites")[suite_id]
          unless result
            failures << "#{impl_id}/#{suite_id}: suite missing from fresh report"
            next
          end

          metrics = result.fetch("metrics")
          total = metrics["total"].to_i
          scored = metrics["scored"].to_i
          passed = metrics["passed"].to_i

          if total < base_suite["total"].to_i
            failures << "#{impl_id}/#{suite_id}: total cases shrank " \
                        "from #{base_suite["total"]} to #{total}"
          end
          if scored < base_suite["scored"].to_i
            failures << "#{impl_id}/#{suite_id}: scored cases shrank " \
                        "from #{base_suite["scored"]} to #{scored}"
          end
          if passed < base_suite["passed"].to_i
            failures << "#{impl_id}/#{suite_id}: pass count regressed " \
                        "from #{base_suite["passed"]} to #{passed}"
          end

          allowed = Array(base_suite["allowed_failures"])
          fresh_failing = failing_ids(full, impl_id, suite_id)
          regressions = fresh_failing - allowed
          unless regressions.empty?
            shown = regressions.sort.first(10).join(", ")
            more = regressions.length > 10 ? " (+#{regressions.length - 10} more)" : ""
            failures << "#{impl_id}/#{suite_id}: #{regressions.length} new failing case(s): " \
                        "#{shown}#{more}"
          end
        end

        extra_suites = latest_impl.fetch("suites").keys - base_impl.fetch("suites").keys
        extra_suites.each do |suite_id|
          failures << "#{impl_id}/#{suite_id}: suite not covered by baseline " \
                      "(run --update-baseline)"
        end
      end

      (latest_impls.keys - base_impls.keys).each do |impl_id|
        failures << "#{impl_id}: implementation not covered by baseline " \
                    "(run --update-baseline)"
      end

      failures
    end

    def report(failures, latest, baseline)
      if failures.empty?
        puts "REGRESSION GATE PASS: no new failures, no pass-count regression"
        compare_counts(latest, baseline).each { |line| puts "  #{line}" }
        fixed = fixed_cases(latest, baseline)
        unless fixed.empty?
          puts "  improved since baseline: #{fixed.join(", ")} " \
               "(run the gate with --update-baseline to record them)"
        end
      else
        warn "REGRESSION GATE FAIL:"
        failures.each { |failure| warn "  - #{failure}" }
        puts "FAIL"
      end
    end

    def compare_counts(latest, baseline)
      lines = []
      baseline.fetch("implementations").each do |impl_id, base_impl|
        base_impl.fetch("suites").each do |suite_id, base_suite|
          impl = latest["implementations"][impl_id]
          result = impl && impl["suites"][suite_id]
          next unless result

          metrics = result["metrics"]
          lines << format(
            "%s/%s (%s): %d/%d passed (%.2f%%)",
            impl_id, suite_id, impl["version"],
            metrics["passed"], metrics["scored"], metrics["pass_rate"].to_f * 100
          )
        end
      end
      lines
    end

    def update_baseline(latest, full, options)
      baseline_path = options[:baseline]
      old = File.file?(baseline_path) ? JSON.parse(File.read(baseline_path)) : nil
      regressions = update_regressions(latest, full, old)
      if !regressions.empty? && (!options[:allow_regression] || options[:reason].to_s.empty?)
        warn "REFUSING to update baseline:"
        regressions.each { |line| warn "  - #{line}" }
        warn "Re-run with --allow-regression --reason \"why\" to record a justified change."
        exit 1
      end

      implementations = {}
      latest.fetch("implementations").each do |impl_id, impl|
        suites = {}
        impl.fetch("suites").each_key do |suite_id|
          entry = baseline_entry(latest, full, impl_id, suite_id)
          if !regressions.empty? && options[:reason]
            entry["justification"] = options[:reason]
          end
          suites[suite_id] = entry
        end
        implementations[impl_id] = {
          "version" => impl["version"],
          "pin" => impl["pin"],
          "suites" => suites
        }
      end

      baseline = {
        "schema" => 1,
        "updated_at" => Time.now.utc.iso8601,
        "source_commit" => latest["commit"],
        "source_generated_at" => latest["generated_at"],
        "implementations" => implementations
      }
      File.write(baseline_path, "#{JSON.pretty_generate(baseline)}\n")
      puts "baseline updated: #{baseline_path}"
      regressions.each { |line| puts "  allowed regression: #{line}" }
    end

    # What would be a regression if the baseline moved to the fresh
    # report? Used to require an explicit --allow-regression --reason.
    def update_regressions(latest, full, old)
      return [] if old.nil?

      lines = []
      old.fetch("implementations", {}).each do |impl_id, old_impl|
        latest_impl = latest.fetch("implementations")[impl_id]
        unless latest_impl
          lines << "#{impl_id}: implementation disappeared"
          next
        end
        old_impl.fetch("suites", {}).each do |suite_id, old_suite|
          result = latest_impl.fetch("suites")[suite_id]
          unless result
            lines << "#{impl_id}/#{suite_id}: suite disappeared"
            next
          end
          metrics = result.fetch("metrics")
          if metrics["total"].to_i < old_suite["total"].to_i
            lines << "#{impl_id}/#{suite_id}: total shrank #{old_suite["total"]} -> #{metrics["total"]}"
          end
          if metrics["scored"].to_i < old_suite["scored"].to_i
            lines << "#{impl_id}/#{suite_id}: scored shrank #{old_suite["scored"]} -> #{metrics["scored"]}"
          end
          if metrics["passed"].to_i < old_suite["passed"].to_i
            lines << "#{impl_id}/#{suite_id}: passed shrank #{old_suite["passed"]} -> #{metrics["passed"]}"
          end
          fresh_failing = failing_ids(full, impl_id, suite_id)
          new_failures = fresh_failing - Array(old_suite["allowed_failures"])
          unless new_failures.empty?
            lines << "#{impl_id}/#{suite_id}: #{new_failures.length} new failing case(s)"
          end
        end
      end
      lines
    end

    def fixed_cases(latest, baseline)
      fixed = []
      baseline.fetch("implementations").each do |impl_id, base_impl|
        base_impl.fetch("suites").each do |suite_id, base_suite|
          impl = latest["implementations"][impl_id]
          result = impl && impl["suites"][suite_id]
          next unless result

          metrics = result["metrics"]
          # Count difference is the bounded signal available in latest.json;
          # a full fixed-case list needs the full results file.
          delta = metrics["passed"].to_i - base_suite["passed"].to_i
          fixed << "#{impl_id}/#{suite_id}: +#{delta}" if delta.positive?
        end
      end
      fixed
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    Reports::Gate.main(ARGV)
  rescue StandardError => e
    warn "regression_gate: #{e.message}"
    warn e.backtrace.first(8).join("\n") if ENV["GATE_DEBUG"]
    exit 1
  end
end
