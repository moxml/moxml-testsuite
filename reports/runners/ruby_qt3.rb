#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs the pinned QT3 XPath 3.1 function-library subset against the
# moxml-ruby XPath 2.0/3.1 reference lane.
#
# Usage: ruby ruby_qt3.rb <manifest.json> <out.json>
#
# Set MOXML_PATH to a moxml-ruby checkout to load it instead of the
# installed gem.

require "json"

moxml_path = ENV["MOXML_PATH"]
if moxml_path && Dir.exist?(File.join(moxml_path, "lib"))
  $LOAD_PATH.unshift(File.join(moxml_path, "lib"))
end
require "moxml"

unless defined?(Moxml::XPath2)
  warn "unavailable: moxml-ruby #{Moxml::VERSION} has no XPath 2.0/3.1 lane"
  exit 3
end

def truncate(text, max = 240)
  text = text.to_s
  text.length > max ? "#{text[0, max]}..." : text
end

def row(id, status, reason = nil, bucket = nil)
  entry = { "id" => id, "status" => status }
  entry["reason"] = truncate(reason) if reason
  entry["bucket"] = bucket if bucket
  entry
end

def scalar_string(value)
  case value
  when nil then ""
  when true then "true"
  when false then "false"
  when Rational
    value.denominator == 1 ? value.numerator.to_s : value.to_f.to_s
  when Float
    value.nan? ? "NaN" : (value.infinite? ? (value.positive? ? "INF" : "-INF") : value.to_s)
  else value.to_s
  end
end

def result_string(value)
  if value.is_a?(Array)
    value.map { |item| scalar_string(item) }.join(" ")
  else
    scalar_string(value)
  end
end

def numeric_string?(text)
  text.match?(/\A-?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?\z/) ||
    %w[INF -INF NaN].include?(text)
end

def numeric_equal?(actual, expected)
  (actual.to_f - expected.to_f).abs <= 1e-12 * [expected.to_f.abs, 1.0].max
end

def values_equal?(actual, expected)
  if actual.is_a?(Numeric) && expected.is_a?(Numeric)
    numeric_equal?(actual, expected)
  elsif actual.is_a?(Array) && expected.is_a?(Array)
    actual.length == expected.length &&
      actual.zip(expected).all? { |a, e| values_equal?(a, e) }
  else
    actual == expected ||
      result_string(actual) == result_string(expected)
  end
end

def equal_value?(actual, expected_value, expectation)
  case expectation
  when "assert-true"
    actual == true
  when "assert-false"
    actual == false
  when "assert-string-value"
    result_string(actual) == expected_value.to_s
  when "assert-eq"
    values_equal?(actual, expected_value)
  else
    false
  end
end

manifest_path, out_path = ARGV
abort "usage: ruby_qt3.rb <manifest.json> <out.json>" unless manifest_path && out_path

manifest = JSON.parse(File.read(manifest_path))
context = Moxml.new
document = context.parse("<qt3-context/>")
results = manifest.fetch("tests").map do |test|
  begin
    actual = Moxml::XPath2.evaluate(document, test.fetch("expression"))
    expected_value =
      if test["expectation"] == "assert-eq"
        Moxml::XPath2.evaluate(document, test["expected"].to_s)
      else
        test["expected"]
      end
    if equal_value?(actual, expected_value, test["expectation"])
      row(test["id"], "pass")
    else
      row(test["id"], "fail",
          "expected #{test['expectation']} #{test['expected'].inspect}; " \
          "got #{result_string(actual).inspect} (#{actual.class})",
          "#{test['expectation']} mismatch")
    end
  rescue StandardError => e
    row(test["id"], "fail", "#{e.class}: #{e.message}",
        "evaluation/compile error")
  end
end

payload = {
  "implementation" => {
    "name" => "moxml-ruby",
    "version" => Moxml::VERSION,
    "runtime" => {
      "ruby" => RUBY_VERSION,
      "adapter" => Moxml::Config.default.adapter_name.to_s,
      "engines" => Gem.loaded_specs
        .slice("leptris", "yeptris", "teptris", "canon")
        .transform_values { |spec| spec.version.to_s }
    }
  },
  "results" => results
}

File.write(out_path, "#{JSON.pretty_generate(payload)}\n")
