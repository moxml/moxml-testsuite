#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs html5lib serializer token-stream vectors against moxml-ruby's
# Moxml::HtmlSerializer.
#
# Usage: ruby reports/runners/ruby_html_serializer.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

manifest_path, out_path = ARGV
manifest = JSON.parse(File.read(manifest_path))

results = manifest.fetch("tests").map do |test|
  options = (test.fetch("options") || {}).transform_keys(&:to_sym)
  got = Moxml::HtmlSerializer.serialize(test.fetch("input"), **options)
  expected = Array(test.fetch("expected"))
  if expected.include?(got)
    { "id" => test.fetch("id"), "status" => "pass" }
  else
    {
      "id" => test.fetch("id"),
      "status" => "fail",
      "expected" => expected.first,
      "got" => got,
      "reason" => "expected #{expected.first.inspect}, got #{got.inspect}"
    }
  end
rescue StandardError => e
  {
    "id" => test["id"],
    "status" => "fail",
    "reason" => "#{e.class}: #{e.message}"
  }
end

payload = {
  "implementation" => {
    "name" => "moxml-ruby",
    "version" => Moxml::VERSION,
    "runtime" => {
      "ruby" => RUBY_VERSION,
      "adapter" => Moxml::Config.default.adapter_name.to_s
    }
  },
  "results" => results
}

File.write(out_path, "#{JSON.pretty_generate(payload)}\n")
