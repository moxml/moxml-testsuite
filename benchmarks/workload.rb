# frozen_string_literal: true

require "digest"
require "fileutils"

module Benchmarks
  # Deterministic XML workload generator for the cross-runtime benchmark
  # platform. Every engine benchmark reads the generated files, so all
  # engines measure byte-identical inputs.
  module Workload
    module_function

    SPECS = {
      "small" => { records: 250 },
      "large" => { records: 12_000 }
    }.freeze

    def xml(records:, fields: 4)
      out = +"<catalog version=\"1\">\n"
      records.times do |i|
        out << "  <record id=\"r#{i}\" kind=\"k#{i % 3}\">\n"
        fields.times do |j|
          out << "    <field name=\"f#{j}\" unit=\"u#{j}\">value #{i}.#{j}</field>\n"
        end
        out << "  </record>\n"
      end
      out << "</catalog>\n"
      out
    end

    def ensure(dir)
      FileUtils.mkdir_p(dir)
      result = {}
      SPECS.each do |name, spec|
        path = File.join(dir, "#{name}.xml")
        content = xml(records: spec[:records])
        File.write(path, content) unless File.file?(path) && File.read(path) == content
        result[name] = {
          "path" => path,
          "records" => spec[:records],
          "fields_per_record" => 4,
          "bytes" => content.bytesize,
          "sha256" => Digest::SHA256.hexdigest(content),
          "expected_elements" => 1 + spec[:records] * 5,
          "expected_fields" => spec[:records] * 4,
          "expected_xpath_matches" => spec[:records]
        }
      end
      result
    end
  end
end
