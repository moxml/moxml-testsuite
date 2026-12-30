# frozen_string_literal: true

module Reports
  # Resolves the RELAX NG validation suite as carried by libxml2's
  # test corpus (`test/relaxng/<name>.rng` + `<name>_<n>.xml`
  # instances; `result/relaxng/<name>_<n>.err` holds the expected
  # verdict: the trailing "validates" / "fails to validate" line, or a
  # schema parser error for a schema that must not compile).
  module Relaxng
    module_function

    def manifest(suite_dir)
      input_dir = File.join(suite_dir, "test", "relaxng")
      result_dir = File.join(suite_dir, "result", "relaxng")
      raise "relaxng test dir missing: #{input_dir}" unless File.directory?(input_dir)

      groups = Dir.glob(File.join(input_dir, "*.rng")).filter_map do |schema_path|
        build_group(input_dir, result_dir, schema_path)
      end
      raise "relaxng corpus has no schemas with instances: #{input_dir}" if groups.empty?

      groups
    end

    def build_group(input_dir, result_dir, schema_path)
      prefix = File.basename(schema_path, ".rng")
      instances = Dir.glob(File.join(input_dir, "#{prefix}_?.xml")).map do |path|
        build_instance(result_dir, prefix, path)
      end
      return nil if instances.empty?

      {
        "id" => prefix,
        "schema_path" => schema_path,
        "schema_exists" => File.file?(schema_path),
        "instances" => instances
      }
    end

    def build_instance(result_dir, prefix, path)
      name = File.basename(path, ".xml")
      suffix = name[-1]
      err_path = File.join(result_dir, "#{prefix}_#{suffix}.err")
      expected = File.file?(err_path) ? expected_verdict(File.read(err_path, encoding: "UTF-8", invalid: :replace)) : nil
      {
        "id" => "#{prefix}/#{name}",
        "path" => path,
        "exists" => File.file?(path),
        "expected" => expected
      }
    end

    def expected_verdict(text)
      return "invalid" if text.include?("fails to validate")
      return "valid" if text.strip.end_with?("validates")

      "schema_error"
    end

    def info(entry, groups)
      instances = groups.flat_map { |group| group["instances"] }
      counts = Hash.new(0)
      instances.each { |instance| counts[instance["expected"]] += 1 }
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => instances.length,
        "schemas" => groups.length,
        "categories" => {
          "valid" => counts["valid"],
          "invalid" => counts["invalid"],
          "schema_error" => counts["schema_error"]
        },
        "missing" => groups.count { |group| !group["schema_exists"] } +
          instances.count { |instance| !instance["exists"] }
      }
    end
  end
end
