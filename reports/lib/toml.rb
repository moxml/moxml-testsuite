# frozen_string_literal: true

module Reports
  # Resolves the official toml-test corpus for one TOML grammar
  # version (the `files-toml-1.0.0` / `files-toml-1.1.0` file lists)
  # into a flat manifest of valid documents (with their expected
  # toml-test typed-JSON wire value) and invalid documents (which must
  # be rejected).
  module Toml
    module_function

    def manifest(suite_dir, entry)
      list_name = entry.fetch("file_list", "tests/files-toml-1.0.0")
      list_path = File.join(suite_dir, list_name)
      raise "toml-test file list missing: #{list_name}" unless File.file?(list_path)

      tests_dir = File.dirname(list_path)
      # The file list enumerates both the .toml inputs and (for valid
      # tests) their .json expected-value files; only the .toml
      # entries are test cases.
      lines = File.readlines(list_path, chomp: true).map(&:strip)
        .select { |line| line.end_with?(".toml") }
      tests = lines.map { |line| build_test(tests_dir, line) }
      duplicate_ids!(tests)
      tests.sort_by { |test| test["id"] }
    end

    def build_test(tests_dir, line)
      kind = if line.start_with?("valid/")
               "valid"
             elsif line.start_with?("invalid/")
               "invalid"
             else
               raise "toml-test file list entry has unknown kind: #{line}"
             end
      path = File.join(tests_dir, line)
      id = line.sub(/\.toml\z/, "")
      test = {
        "id" => id,
        "kind" => kind,
        "path" => path,
        "exists" => File.file?(path)
      }
      if kind == "valid"
        expected_path = path.sub(/\.toml\z/, ".json")
        test["expected"] = File.file?(expected_path) ? File.read(expected_path) : nil
        test["exists"] &&= !test["expected"].nil?
      end
      test
    end

    def duplicate_ids!(tests)
      duplicates = tests.map { |t| t["id"] }.tally.select { |_, count| count > 1 }
      return if duplicates.empty?

      raise "toml duplicate test ids: #{duplicates.keys.first(5).join(", ")}"
    end

    def info(entry, tests)
      counts = Hash.new(0)
      tests.each { |test| counts[test["kind"]] += 1 }
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => tests.length,
        "categories" => {
          "valid" => counts["valid"],
          "invalid" => counts["invalid"]
        },
        "missing" => tests.count { |test| !test["exists"] }
      }
    end
  end
end
