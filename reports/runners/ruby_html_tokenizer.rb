#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs html5lib tokenizer vectors against moxml-ruby's Moxml::HtmlTokenizer.
#
# Usage: ruby reports/runners/ruby_html_tokenizer.rb <manifest.json> <out.json>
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

# doubleEscaped vectors carry one extra layer of \uHHHH escapes.
def unescape_double(value)
  return value unless value.is_a?(String)

  value.gsub(/\\u([0-9a-fA-F]{4})/) do
    [Regexp.last_match(1).to_i(16)].pack("U")
  end
end

def unescape_token(tokens)
  tokens.map do |token|
    token.map do |part|
      part.is_a?(String) ? unescape_double(part) : part
    end
  end
end

results = manifest.fetch("tests").map do |test|
  input = test.fetch("input")
  expected = test.fetch("expected")
  if test["double_escaped"]
    input = unescape_double(input)
    expected = unescape_token(expected)
  end
  got = Moxml::HtmlTokenizer.tokenize(
    input,
    state: test.fetch("state"),
    last_start_tag: test["last_start_tag"],
    xml_coercion: test["xml_coercion"] == true,
  )
  if got == expected
    { "id" => test.fetch("id"), "status" => "pass" }
  else
    reason = "expected #{expected.inspect}, got #{got.inspect}"
    {
      "id" => test.fetch("id"),
      "status" => "fail",
      "reason" => reason.encode("UTF-8", invalid: :replace, undef: :replace)
    }
  end
rescue StandardError => e
  {
    "id" => test["id"],
    "status" => "fail",
    "reason" => "#{e.class}: #{e.message}".encode("UTF-8", invalid: :replace, undef: :replace)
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
