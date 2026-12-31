# frozen_string_literal: true

require "rexml/document"

module Reports
  # Resolves the W3C XML Schema Test Suite catalogs (suite.xml ->
  # .testSet -> testGroup -> schemaTest/instanceTest) for the configured
  # contributor directories, filtered to the requested XSD version
  # (1.0 or 1.1) using the catalog's group/expected version metadata.
  module Xsd
    SUPPORTED_VERSIONS = %w[1.0 1.1].freeze

    module_function

    def manifest(suite_dir, test_set_dirs, version: "1.0")
      version = version.to_s
      unless SUPPORTED_VERSIONS.include?(version)
        raise ArgumentError, "unsupported XSD version #{version.inspect}"
      end
      refs = test_set_refs(suite_dir, test_set_dirs)
      groups = []
      ids = []
      skipped_groups = []

      refs.each do |ref|
        test_set_path = File.expand_path(ref, suite_dir)
        unless File.file?(test_set_path)
          raise "xsd testSet missing: #{ref}"
        end

        doc = REXML::Document.new(File.read(test_set_path))
        base_dir = File.dirname(test_set_path)
        doc.root.elements.each do |group|
          next unless group.name == "testGroup"

          group_name = group.attributes["name"]
          group_version = group.attributes["version"]
          if group_skipped_for_xsd?(group, version)
            skipped_groups << "#{ref}:#{group_name}"
            next
          end

          schema_tests = children(group, "schemaTest")
          schema_test = build_schema_test(
            ref, group_name, schema_tests.first, base_dir,
            version: version, group_version: group_version
          )
          ids << schema_test["id"] if schema_test

          instances = children(group, "instanceTest").each_with_index.map do |inst, index|
            name = inst.attributes["name"] || "instance-#{index + 1}"
            href = first_href(inst, "instanceDocument")
            path = href ? File.expand_path(href, base_dir) : nil
            {
              "id" => "#{ref}:#{group_name}:#{name}",
              "path" => path,
              "exists" => !path.nil? && File.file?(path),
              "expected" => expected_validity(
                inst, version: version, group_version: group_version
              )
            }
          end
          ids.concat(instances.map { |i| i["id"] })

          groups << {
            "id" => "#{ref}:#{group_name}",
            "schema_test" => schema_test,
            "instances" => instances
          }
        end
      end

      duplicates = ids.tally.select { |_, count| count > 1 }
      unless duplicates.empty?
        raise "xsd duplicate test ids: #{duplicates.keys.first(5).join(", ")}"
      end

      {
        "schema_version" => version,
        "test_sets" => refs,
        "skipped_groups" => skipped_groups,
        "groups" => groups
      }
    end

    def test_set_refs(suite_dir, allowed_dirs)
      suite_path = File.join(suite_dir, "suite.xml")
      doc = REXML::Document.new(File.read(suite_path))
      refs = doc.root.elements
        .select { |el| el.name == "testSetRef" }
        .map { |el| attribute(el, "xlink", "href") }
        .compact
      refs.select { |ref| allowed_dirs.include?(ref.split("/").first) }
    end

    # A testGroup's @version lists the schema versions it targets
    # (e.g. "1.0", "1.1", "1.0 1.1"). Saxon's CTA groups use the
    # profile tokens full-xpath-in-CTA / restricted-xpath-in-CTA; those
    # are XSD 1.1 groups using the full XPath subset profile.
    def group_skipped_for_xsd?(group, version)
      group_version = group.attributes["version"]
      return false if group_version.nil? || group_version.empty?

      tokens = group_version.split
      if version == "1.1"
        !(tokens.include?("1.1") || tokens.include?("full-xpath-in-CTA"))
      else
        !tokens.include?("1.0")
      end
    end

    def build_schema_test(ref, group_name, schema_test, base_dir,
                          version: "1.0", group_version: nil)
      return nil if schema_test.nil?

      name = schema_test.attributes["name"] || "schema"
      paths = children(schema_test, "schemaDocument").map do |schema_doc|
        href = attribute(schema_doc, "xlink", "href")
        href ? File.expand_path(href, base_dir) : nil
      end
      {
        "id" => "#{ref}:#{group_name}:#{name}",
        "paths" => paths,
        "exists" => paths.all? { |path| path && File.file?(path) },
        "expected" => expected_validity(
          schema_test, version: version, group_version: group_version
        )
      }
    end

    def first_href(element, child_name)
      child = children(element, child_name).first
      child ? attribute(child, "xlink", "href") : nil
    end

    def children(element, name)
      element.elements.select { |child| child.name == name }
    end

    # The suite can carry version-specific expectations: valid under
    # XSD 1.1 and invalid under 1.0. Pick the entry that applies to the
    # requested version (an entry with no version applies to all).
    # CTA groups carry profile-specific expectations keyed by the group
    # profile token (full-xpath-in-CTA / restricted-xpath-in-CTA).
    def expected_validity(element, version: "1.0", group_version: nil)
      profile = group_version.to_s.split.find do |token|
        token == "full-xpath-in-CTA" || token == "restricted-xpath-in-CTA"
      end
      expectations = children(element, "expected")
      chosen = expectations.find do |expected|
        expected_version = expected.attributes["version"]
        next true if expected_version.nil? || expected_version.empty?

        tokens = expected_version.split
        if version == "1.1" && profile
          tokens.include?(profile)
        else
          tokens.include?(version)
        end
      end
      return nil if chosen.nil?

      validity = chosen.attributes["validity"]
      %w[valid invalid].include?(validity) ? validity : nil
    end

    def attribute(element, prefix, name)
      element.attributes.each_attribute do |attr|
        return attr.value if attr.prefix == prefix && attr.name == name
      end
      element.attributes["#{prefix}:#{name}"]
    end
  end
end
