#!/usr/bin/env ruby
# frozen_string_literal: true

# Benchmark baseline: Nokogiri (XML parse/serialize/xpath/walk).

require "json"
require "optparse"

require "nokogiri"

options = { mode: "bench", ops: %w[parse serialize xpath walk], reps: 7, warmup: 2 }
OptionParser.new do |o|
  o.on("--workload PATH") { |v| options[:workload] = v }
  o.on("--mode MODE") { |v| options[:mode] = v }
  o.on("--ops LIST") { |v| options[:ops] = v.split(",") }
  o.on("--reps N", Integer) { |v| options[:reps] = v }
  o.on("--warmup N", Integer) { |v| options[:warmup] = v }
end.parse!

xml = File.read(options[:workload])
clock = Process::CLOCK_PROCESS_CPUTIME_ID

def rss_bytes
  kb = `ps -o rss= -p #{Process.pid}`.to_i
  kb * 1024
end

def walk(doc)
  elements = 0
  chars = 0
  stack = [doc.root]
  until stack.empty?
    node = stack.pop
    next unless node

    elements += 1
    node.children.each do |child|
      if child.element?
        stack << child
      elsif child.text? || child.cdata?
        chars += child.text.length
      end
    end
  end
  [elements, chars]
end

if options[:mode] == "memory"
  doc = Nokogiri::XML(xml) { |c| c.strict.nonet }
  hits = doc.xpath("//field[@unit=\"u2\"]").length
  elements, chars = walk(doc)
  puts JSON.generate(
    schema: "moxml-bench-engine/1",
    engine: "nokogiri",
    mode: "memory",
    memory: { "peak_rss_bytes" => rss_bytes, "rss_after_parse_bytes" => rss_bytes },
    checks: { "elements" => elements, "text_chars" => chars, "xpath_matches" => hits }
  )
  exit 0
end

doc = Nokogiri::XML(xml) { |c| c.strict.nonet }
checks = { "elements" => walk(doc)[0] }
samples = {}
options[:ops].each do |op|
  samples[op] = []
  (options[:warmup] + options[:reps]).times do |i|
    GC.start
    t0 = Process.clock_gettime(clock)
    value = case op
            when "parse"
              d = Nokogiri::XML(xml) { |c| c.strict.nonet }
              raise "parse check failed" unless d.root && d.root.name == "catalog"

              d
            when "serialize"
              doc.to_xml
            when "xpath"
              doc.xpath("//field[@unit=\"u2\"]").length
            when "walk"
              walk(doc)[0]
            else
              next
            end
    t1 = Process.clock_gettime(clock)
    samples[op] << ((t1 - t0) * 1_000_000) if i >= options[:warmup]
    checks["xpath_matches"] = value if op == "xpath"
    checks["walk_elements"] = value if op == "walk"
    checks["serialized_bytes"] = value.bytesize if op == "serialize" && value.is_a?(String)
  end
  samples.delete(op) if samples[op].empty?
end

puts JSON.generate(
  schema: "moxml-bench-engine/1",
  engine: "nokogiri",
  mode: "bench",
  language: "ruby",
  runtime: { "ruby" => RUBY_VERSION },
  library: { "name" => "nokogiri", "version" => Nokogiri::VERSION },
  samples: samples,
  checks: checks
)
