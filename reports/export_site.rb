#!/usr/bin/env ruby
# frozen_string_literal: true

# Exports a compact subset of reports/latest.json (plus the committed
# history) as the committed TypeScript data file for the website's
# implementation-reports page.
#
# Usage: ruby reports/export_site.rb [latest.json] <out.ts> [--history PATH]
#
# The history defaults to history.json next to latest.json. The website
# commits the generated file so its build does not fetch from another
# repository; re-run this script after regenerating reports/latest.json
# and commit both.

require "json"

REPORTS_DIR = File.expand_path(__dir__)

args = ARGV.dup
history_arg = nil
if (index = args.index("--history"))
  args.delete_at(index)
  history_arg = args.delete_at(index)
end
latest_path = args[0] || File.join(REPORTS_DIR, "latest.json")
out_path = args[1]
unless out_path
  abort "usage: ruby reports/export_site.rb [latest.json] <out.ts> [--history PATH]"
end

history_path = history_arg || File.join(File.dirname(latest_path), "history.json")

latest = JSON.parse(File.read(latest_path))
history = if File.file?(history_path)
            JSON.parse(File.read(history_path))
          else
            { "schema" => 1, "snapshots" => [] }
          end

suites = latest.fetch("suites").transform_values do |suite|
  {
    "title" => suite["title"],
    "version" => suite["version"],
    "source_url" => suite["source_url"],
    "sha256" => suite["sha256"],
    "commit" => suite["commit"],
    "status" => suite["status"],
    "reason" => suite["reason"],
    "role" => suite["role"],
    "note" => suite["note"],
    "path" => suite["path"],
    "total" => suite["total"] || (suite["schema_tests"].to_i + suite["instance_tests"].to_i),
    "categories" => suite["categories"],
    "missing" => suite["missing"],
    "files" => suite["files"],
    "fragment" => suite["fragment"],
    "script_on" => suite["script_on"],
    "script_off" => suite["script_off"],
    "groups" => suite["groups"],
    "schema_tests" => suite["schema_tests"],
    "instance_tests" => suite["instance_tests"],
    "skipped_groups" => suite["skipped_groups"],
    "variants" => suite["variants"],
    "subset" => suite["subset"],
    "inclusive_namespace" => suite["inclusive_namespace"],
    "schemas" => suite["schemas"],
    "with_expected" => suite["with_expected"],
    "vectors" => suite["vectors"]
  }.compact
end

implementations = latest.fetch("implementations").transform_values do |impl|
  suites_data = impl.fetch("suites").transform_values do |result|
    metrics = result.fetch("metrics")
    {
      "metrics" => metrics,
      "known_failure_count" => result.dig("known_failures", "count") || 0
    }
  end
  {
    "version" => impl["version"],
    "pin" => impl["pin"],
    "pin_match" => impl["pin_match"],
    "language" => impl.dig("runtime", "language"),
    "runtime" => {
      "ruby" => impl.dig("runtime", "ruby"),
      "adapter" => impl.dig("runtime", "adapter"),
      "engines" => impl.dig("runtime", "engines")
    }.compact,
    "engine_pins" => impl["engine_pins"],
    "engine_pin_match" => impl["engine_pin_match"],
    "crate_pins" => impl["crate_pins"],
    "suites" => suites_data
  }.compact
end

payload = {
  "generated_at" => latest["generated_at"],
  "commit" => latest["commit"],
  "environment" => latest["environment"],
  "suites" => suites,
  "implementations" => implementations,
  "thresholds" => latest.fetch("thresholds", {}),
  "history" => history,
  "not_wired" => latest.fetch("not_wired", [])
}

header = <<~TS
  // Generated from moxml-testsuite reports/latest.json by
  // reports/export_site.rb. Do not edit by hand: regenerate from the
  // testsuite report after the conformance run updates.
  //
  // Source: https://github.com/moxml/moxml-testsuite/tree/main/reports

TS

File.write(out_path, "#{header}export const REPORTS = #{JSON.pretty_generate(payload)} as const;\n")
puts "wrote #{out_path} from #{latest_path} (history: #{history_path})"
