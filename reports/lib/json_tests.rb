# frozen_string_literal: true

module Reports
  # Resolves JSONTestSuite's test_parsing corpus into a manifest:
  # y_* documents must be accepted, n_* documents must be rejected,
  # i_* documents are implementation-defined and reported as not
  # scored.
  #
  # The module is JsonTests (not Json) so it never shadows Ruby's
  # top-level ::JSON inside the Reports namespace.
  module JsonTests
    module_function

    def manifest(suite_dir)
      tests = Dir.glob(File.join(suite_dir, "*.json")).map do |path|
        name = File.basename(path)
        {
          "id" => name,
          "kind" => kind(name),
          "path" => path,
          "exists" => File.file?(path)
        }
      end
      raise "json test corpus is empty: #{suite_dir}" if tests.empty?

      tests
    end

    def kind(name)
      case name
      when /\Ay_/ then "accept"
      when /\An_/ then "reject"
      when /\Ai_/ then "undefined"
      else
        raise "JSONTestSuite file has unknown kind prefix: #{name}"
      end
    end

    def info(entry, tests)
      counts = Hash.new(0)
      tests.each { |test| counts[test["kind"]] += 1 }
      info = {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"] || entry["content_sha256"],
        "status" => "wired",
        "total" => tests.length,
        "categories" => {
          "accept" => counts["accept"],
          "reject" => counts["reject"],
          "undefined" => counts["undefined"]
        },
        "missing" => tests.count { |test| !test["exists"] }
      }
      info["commit"] = entry["commit"] if entry["commit"]
      info
    end
  end

  # Resolves the RFC 8785 (JCS) test vectors from
  # cyberphone/json-canonicalization (`testdata/input` -> expected
  # `testdata/output`) into a manifest.
  module JsonJcs
    module_function

    def manifest(suite_dir)
      input_dir = File.join(suite_dir, "testdata", "input")
      output_dir = File.join(suite_dir, "testdata", "output")
      raise "JCS testdata missing: #{input_dir}" unless File.directory?(input_dir)

      tests = Dir.glob(File.join(input_dir, "*.json")).map do |path|
        name = File.basename(path)
        expected_path = File.join(output_dir, name)
        {
          "id" => name.sub(/\.json\z/, ""),
          "path" => path,
          "expected" => File.file?(expected_path) ? File.read(expected_path) : nil,
          "exists" => File.file?(path) && File.file?(expected_path)
        }
      end
      raise "JCS test vector corpus is empty: #{input_dir}" if tests.empty?

      tests
    end

    def info(entry, tests)
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => tests.length,
        "vectors" => tests.map { |test| test["id"] },
        "missing" => tests.count { |test| !test["exists"] }
      }
    end
  end
end
