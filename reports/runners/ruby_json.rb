#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs JSONTestSuite's parsing corpus against the Ruby JSON lane.
#
# Usage: ruby reports/runners/ruby_json.rb <manifest.json> <out.json>
#
# The Ruby lane drives the yeptris-ruby JSON surface (the engine
# behind moxml's JSON model) with its default RFC 8259 strictness.
# y_* documents must be accepted, n_* documents must be rejected; i_*
# documents are implementation-defined and not scored.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

begin
  require "yeptris"
rescue LoadError => e
  warn "unavailable: yeptris gem is not installed (#{e.message})"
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

def parse_document(path)
  input = File.binread(path).force_encoding(Encoding::UTF_8)
  raise ArgumentError, "input is not valid UTF-8" unless input.valid_encoding?

  Yeptris::JSON.load(input)
end

def run_test(test)
  begin
    parse_document(test["path"])
    accepted = true
    reason = nil
  rescue StandardError => e
    accepted = false
    reason = "#{e.class}: #{e.message}"
  end

  if test["kind"] == "accept"
    if accepted
      { "id" => test["id"], "status" => "pass" }
    else
      {
        "id" => test["id"],
        "status" => "fail",
        "bucket" => "valid rejected",
        "reason" => truncate(reason)
      }
    end
  elsif accepted
    {
      "id" => test["id"],
      "status" => "fail",
      "bucket" => "invalid accepted",
      "reason" => "accepted invalid JSON"
    }
  else
    { "id" => test["id"], "status" => "pass" }
  end
end

manifest_path, out_path = ARGV
abort "usage: ruby_json.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
results = manifest.fetch("tests").map do |test|
  path = test["path"]
  unless path && File.file?(path)
    next { "id" => test["id"], "status" => "missing", "reason" => "file not found" }
  end
  if test["kind"] == "undefined"
    next {
      "id" => test["id"],
      "status" => "not_scored",
      "reason" => "implementation-defined JSONTestSuite case (i_*)"
    }
  end

  run_test(test)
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
