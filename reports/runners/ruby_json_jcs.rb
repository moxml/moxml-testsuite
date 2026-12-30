#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the RFC 8785 (JCS) test vectors against the Ruby canonicalizer.
#
# Usage: ruby reports/runners/ruby_json_jcs.rb <manifest.json> <out.json>
#
# The Ruby lane canonicalizes with `Canon::Json::JCS` (the canon gem's
# RFC 8785 implementation) and compares the canonical bytes with the
# published expected output.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

begin
  require "canon"
rescue LoadError => e
  warn "unavailable: canon gem is not installed (#{e.message})"
  exit 3
end

def truncate(text, max = 240)
  text = text.to_s
  text.length > max ? "#{text[0, max]}..." : text
end

def engines_runtime
  Gem.loaded_specs
    .slice("leptris", "yeptris", "teptris", "canon")
    .transform_values { |spec| spec.version.to_s }
end

manifest_path, out_path = ARGV
abort "usage: ruby_json_jcs.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
results = manifest.fetch("tests").map do |test|
  path = test["path"]
  expected = test["expected"]
  if path.nil? || expected.nil? || !File.file?(path)
    next { "id" => test["id"], "status" => "missing", "reason" => "vector file not found" }
  end

  begin
    actual = Canon::Json::JCS.canonicalize(File.read(path, encoding: "UTF-8"))
  rescue StandardError => e
    next {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "canonicalization error",
      "reason" => truncate("#{e.class}: #{e.message}")
    }
  end

  if actual.b == expected.b
    { "id" => test["id"], "status" => "pass" }
  else
    {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "canonical form mismatch",
      "reason" => truncate("expected #{expected[0, 80].inspect}, got #{actual[0, 80].inspect}")
    }
  end
end

payload = {
  "implementation" => {
    "name" => "moxml-ruby",
    "version" => Moxml::VERSION,
    "runtime" => {
      "ruby" => RUBY_VERSION,
      "adapter" => Moxml::Config.default.adapter_name.to_s,
      "engines" => engines_runtime
    }
  },
  "results" => results
}

File.write(out_path, "#{JSON.pretty_generate(payload)}\n")
