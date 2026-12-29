#!/usr/bin/env ruby
# frozen_string_literal: true

# Certification tool for the cross-runtime identity gate
# (moxml/moxml-ruby#878): consumes per-family results JSON
# (runtime -> family -> "pass" | "fail" | "unsupported"), emits a
# PASS/FAIL verdict with the capability matrix, and optionally writes
# the matrix JSON for downstream reporting.
#
# Fail-closed rules:
#   - an empty certification can never look like a pass;
#   - every runtime must answer every family in the corpus
#     ("missing" is a failure);
#   - "fail" and invalid statuses are failures;
#   - "unsupported" is a recorded capability gap, not a failure, but a
#     family no runtime supports fails (nothing certifies that family);
#   - unknown families, duplicate runtimes and unreadable JSON fail.
#
# Usage:
#   ruby tools/certify.rb [--out MATRIX.json] [--corpus PATH] \
#     RESULTS.json [RESULTS.json ...]
#
# Exits 0 on PASS, 1 on FAIL.

require "json"

REPO = File.expand_path("..", __dir__)
DEFAULT_CORPUS = File.join(REPO, "tests", "identity-corpus.json")
STATUSES = %w[pass fail unsupported].freeze

args = ARGV.dup
out_path = nil
corpus_path = DEFAULT_CORPUS
until args.empty?
  case args.first
  when "--out"
    args.shift
    out_path = args.shift
  when "--corpus"
    args.shift
    corpus_path = args.shift
  else
    break
  end
end

def fail_early(message)
  warn "FATAL: #{message}"
  exit 1
end

fail_early("missing results JSON file arguments") if args.empty?

corpus = begin
  JSON.parse(File.read(corpus_path))
rescue Errno::ENOENT, JSON::ParserError => e
  fail_early("cannot read corpus #{corpus_path}: #{e.message}")
end
families = corpus.is_a?(Hash) && corpus["cases"].is_a?(Hash) ?
  corpus["cases"].keys : nil
fail_early("the corpus declares no families") if !families || families.empty?

failures = []
run_results = {}
statuses_by_runtime = {}

args.each do |path|
  raw = begin
    File.read(path)
  rescue Errno::ENOENT => e
    failures << "#{path}: unreadable results JSON (#{e.message})"
    next
  end
  parsed = begin
    JSON.parse(raw)
  rescue JSON::ParserError => e
    failures << "#{path}: not valid JSON (#{e.message[0, 80]})"
    next
  end
  unless parsed.is_a?(Hash)
    failures << "#{path}: results JSON must map runtime -> family -> status"
    next
  end
  parsed.each do |runtime, statuses|
    unless runtime.is_a?(String) && !runtime.empty? && statuses.is_a?(Hash)
      failures << "#{path}: each runtime must map to a family status object"
      next
    end
    if run_results.key?(runtime)
      failures << "duplicate runtime #{runtime.inspect} in #{path}"
      next
    end
    run_results[runtime] = path
    statuses_by_runtime[runtime] = statuses
  end
end

failures << "an empty certification can never look like a pass" if
  statuses_by_runtime.empty?

runtimes = statuses_by_runtime.keys.sort
matrix = {}
runtimes.each do |runtime|
  matrix[runtime] = {}
  reported = statuses_by_runtime[runtime]
  reported.each_key do |family|
    unless families.include?(family)
      failures << "#{runtime}: unknown family #{family.inspect}"
    end
  end
  families.each do |family|
    status = reported.key?(family) ? reported[family] : "missing"
    if status == "missing"
      failures << "#{runtime}: missing status for family #{family}"
    elsif !STATUSES.include?(status)
      failures << "#{runtime}: invalid status #{status.inspect} for #{family}"
      status = "invalid"
    elsif status == "fail"
      failures << "#{runtime}: family #{family} FAILED"
    end
    matrix[runtime][family] = status
  end
end

capabilities = {}
families.each do |family|
  supported = runtimes.select do |runtime|
    %w[pass fail].include?(matrix[runtime][family])
  end
  unsupported = runtimes.select do |runtime|
    matrix[runtime][family] == "unsupported"
  end
  capabilities[family] = {
    "supported" => supported,
    "unsupported" => unsupported,
  }
  next unless supported.empty?

  failures << "family #{family}: no runtime supports it " \
              "(unsupported by every runtime)"
end

verdict = failures.empty? ? "PASS" : "FAIL"
report = {
  "verdict" => verdict,
  "runtimes" => runtimes,
  "families" => families,
  "matrix" => matrix,
  "capabilities" => capabilities,
  "failures" => failures,
}

if out_path
  File.write(out_path, "#{JSON.pretty_generate(report)}\n")
end

puts "CERTIFICATION #{verdict} " \
     "(#{runtimes.length} runtimes, #{families.length} families)"
runtimes.each do |runtime|
  cells = families.map { |f| "#{f}=#{matrix[runtime][f]}" }
  puts "  #{runtime}: #{cells.join(' ')}"
end
failures.each { |f| puts "  FAILURE: #{f}" }
exit(verdict == "PASS" ? 0 : 1)
