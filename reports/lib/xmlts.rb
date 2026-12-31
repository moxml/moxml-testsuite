# frozen_string_literal: true

require "rexml/document"

module Reports
  # Resolves the W3C XML Conformance Test Suite catalog (xmlconf.xml)
  # into a flat list of tests. The catalog is a DTD-based document whose
  # test collections are external entities; the resolver expands those
  # entities and tracks xml:base inheritance, exactly the two pieces of
  # catalog machinery the suite needs.
  module Xmlts
    module_function

    def manifest(suite_dir)
      catalog = File.join(suite_dir, "xmlconf.xml")
      source = File.read(catalog)
      entities = entity_map(source)
      body = source.sub(/<!DOCTYPE[\s\S]*?\]\s*>/, "")
      expanded = expand(body, suite_dir, entities, 0)
      doc = REXML::Document.new(expanded)

      tests = []
      walk(doc.root, File.expand_path(suite_dir), tests)
      ids = tests.map { |t| t["id"] }
      duplicates = ids.tally.select { |_, count| count > 1 }
      raise "xmlts duplicate test ids: #{duplicates.keys.first(5).join(", ")}" unless duplicates.empty?

      tests.sort_by { |t| t["id"] }
    end

    def entity_map(source)
      entities = {}
      source.scan(/<!ENTITY\s+(\S+)\s+SYSTEM\s+"([^"]+)"/) do |name, path|
        entities[name] = path
      end
      entities
    end

    def expand(text, base_dir, entities, depth)
      raise "xmlts entity expansion too deep" if depth > 16

      text.gsub(/&([A-Za-z0-9_.-]+);/) do |match|
        name = Regexp.last_match(1)
        next match unless entities.key?(name)

        path = File.join(base_dir, entities[name])
        content = File.read(path)
        content = content.sub(/\A\xEF\xBB\xBF/, "")
        content = content.sub(/\A<\?xml[^>]*\?>\s*/, "")
        expand(content, base_dir, entities, depth + 1)
      end
    end

    # True when the document's DOCTYPE names an external subset
    # (SYSTEM/PUBLIC). A non-validating parser that does not read the
    # external subset cannot see well-formedness errors defined only
    # there; the XMLTS catalog's ENTITIES attribute does not always
    # mark these (e.g. IBM P77 n13-n15), so detect them from the source.
    def external_subset?(path)
      return false unless path && File.file?(path)

      head = File.binread(path, 8192)
      head.match?(/<!DOCTYPE\s+[^\s>\[]+[^>\[]*(?:SYSTEM|PUBLIC)/m)
    rescue StandardError
      false
    end

    def walk(element, base_dir, tests)
      base = base_dir
      element.attributes.each_attribute do |attr|
        base = File.expand_path(attr.value, base_dir) if attr.prefix == "xml" && attr.name == "base"
      end

      if element.name == "TEST"
        uri = element.attributes["URI"]
        path = uri ? File.expand_path(uri, base) : nil
        tests << {
          "id" => element.attributes["ID"],
          "type" => element.attributes["TYPE"],
          "uri" => uri,
          "entities" => element.attributes["ENTITIES"],
          "xml_version" => element.attributes["VERSION"],
          "edition" => element.attributes["EDITION"],
          "recommendation" => element.attributes["RECOMMENDATION"],
          "namespace" => element.attributes["NAMESPACE"],
          "sections" => element.attributes["SECTIONS"],
          "path" => path,
          "exists" => !path.nil? && File.file?(path),
          "external_subset" => external_subset?(path)
        }
      end

      element.elements.each { |child| walk(child, base, tests) }
    end
  end
end
