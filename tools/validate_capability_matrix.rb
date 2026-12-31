#!/usr/bin/env ruby
# frozen_string_literal: true

# Independent structural validation of the cross-runtime capability
# matrix (tests/capability-matrix.json). Gem-free: the moxml
# implementation is NOT loaded, so it cannot inherit a runtime's
# capability logic (plain `ruby`, no bundle).
#
#   1. Every object validates against schema/capability-matrix.schema.json
#      via the fail-closed subset engine.
#   2. The 24 model capability keys are exactly the closed model key
#      set, in model order, and each runtime reports each key once as
#      a boolean.
#   3. Every false cell has exactly one gap entry with a non-empty
#      rationale and an issue link; no gap entry exists for a served
#      (true) cell.
#   4. The features list covers every key once, and the evidence block
#      names each runtime's capability-report test.
#
# An empty or partial matrix fails - it can never look like a pass.
#
# Usage: ruby tools/validate_capability_matrix.rb [PATH]
# Exits nonzero on any violation.

require "json"
require_relative "json_schema_subset"

REPO = File.expand_path("..", __dir__)
DATA = File.join(REPO, "tests", "capability-matrix.json")
SCHEMA = File.join(REPO, "schema", "capability-matrix.schema.json")

RUNTIMES = %w[ruby rust python typescript].freeze
KEYS = %w[
  parse dom xpath xpath2 css xsd xsd_set relaxng schematron xslt
  c14n streaming digest html signature source_spans
  parse_error_positions recover_diagnostics untrusted_profile
  data_plane_rows unified yaml json toml
].freeze

def fail!(failures, message)
  puts "FAIL: #{message}"
  failures + 1
end

path = ARGV[0] || DATA
failures = 0

unless File.file?(path)
  puts "FATAL: capability matrix not found: #{path}"
  exit 1
end

begin
  matrix = JSON.parse(File.read(path))
rescue JSON::ParserError => e
  puts "FATAL: capability matrix is not valid JSON: #{e.message[0, 120]}"
  exit 1
end
schema = JSON.parse(File.read(SCHEMA))

unless matrix.is_a?(Hash)
  puts "FATAL: capability matrix must be a JSON object"
  exit 1
end

JsonSchemaSubset.validate(schema, matrix).each do |error|
  failures = fail!(failures, "schema: #{error}")
end

keys = matrix["keys"]
unless keys == KEYS
  failures = fail!(failures, "keys are not the closed 24-key model list in order")
end

features = matrix["features"]
if features.is_a?(Array)
  feature_keys = features.filter_map { |row| row["key"] if row.is_a?(Hash) }
  unless feature_keys == KEYS
    failures = fail!(failures, "features must cover every model key exactly once in order")
  end
  features.each do |row|
    next unless row.is_a?(Hash)

    desc = row["description"]
    unless desc.is_a?(String) && desc.strip.length >= 8
      failures = fail!(failures, "feature #{row['key'].inspect} needs a real description")
    end
  end
else
  failures = fail!(failures, "features missing")
end

runtimes = matrix["runtimes"]
unless runtimes.is_a?(Hash)
  puts "FATAL: runtimes missing"
  exit 1
end
unless runtimes.keys.sort == RUNTIMES.sort
  failures = fail!(failures, "runtime set mismatch: #{runtimes.keys.inspect}")
end

false_cells = []
RUNTIMES.each do |runtime|
  entry = runtimes[runtime]
  unless entry.is_a?(Hash)
    failures = fail!(failures, "runtime #{runtime} missing")
    next
  end
  caps = entry["capabilities"]
  unless caps.is_a?(Hash)
    failures = fail!(failures, "runtime #{runtime} capabilities missing")
    next
  end
  unless caps.keys == KEYS
    failures = fail!(failures, "runtime #{runtime} capability keys are not the closed model list in order")
  end
  caps.each do |key, value|
    if value == true
      next
    elsif value == false
      false_cells << "#{runtime}.#{key}"
    else
      failures = fail!(failures, "#{runtime}.#{key} is not boolean")
    end
  end
  version = entry["version"]
  unless version.is_a?(String) && !version.empty?
    failures = fail!(failures, "runtime #{runtime} version missing")
  end
end

gaps = matrix["gaps"]
if gaps.is_a?(Array)
  seen = {}
  gaps.each_with_index do |gap, index|
    unless gap.is_a?(Hash)
      failures = fail!(failures, "gap[#{index}] is not an object")
      next
    end
    cell = "#{gap['runtime']}.#{gap['capability']}"
    if seen.key?(cell)
      failures = fail!(failures, "duplicate gap entry for #{cell}")
    else
      seen[cell] = index
    end
    reason = gap["reason"]
    issue = gap["issue"]
    unless reason.is_a?(String) && !reason.strip.empty?
      failures = fail!(failures, "gap #{cell} needs a rationale")
    end
    unless issue.is_a?(String) && issue.start_with?("https://github.com/moxml/")
      failures = fail!(failures, "gap #{cell} needs a moxml GitHub issue link")
    end
  end

  false_cells.each do |cell|
    unless seen.key?(cell)
      failures = fail!(failures, "false capability #{cell} has no gap rationale/link")
    end
  end
  (seen.keys - false_cells).each do |cell|
    failures = fail!(failures, "gap entry #{cell} is for a served capability")
  end
else
  failures = fail!(failures, "gaps missing")
end

evidence = matrix["evidence"]
reports = evidence.is_a?(Hash) ? evidence["capability_reports"] : nil
unless reports.is_a?(Hash) && RUNTIMES.all? { |r| reports[r].is_a?(String) && !reports[r].empty? }
  failures = fail!(failures, "evidence.capability_reports must name all four runtimes")
end

if failures.zero?
  puts "CAPABILITY MATRIX PASS (#{RUNTIMES.length} runtimes, #{KEYS.length} keys, #{gaps.length} gaps)"
else
  puts "CAPABILITY MATRIX FAIL (#{failures} violations)"
  exit 1
end
