# frozen_string_literal: true

require "rexml/document"

module Reports
  # Resolves the W3C C14N / Exclusive C14N / C14N 1.1 known-answer
  # vectors as carried by libxml2's test corpus (`test/c14n` inputs,
  # `result/c14n` expected canonical forms). The variant directory
  # names select the algorithm and comment handling, exactly as
  # libxml2's runtest does; `.xpath` files carry the subset expression
  # with its namespace context, `.ns` files the Exclusive C14N
  # InclusiveNamespaces prefix list.
  module C14n
    VARIANTS = {
      "without-comments" => { "algorithm" => "inclusive10", "with_comments" => false },
      "with-comments" => { "algorithm" => "inclusive10", "with_comments" => true },
      "exc-without-comments" => { "algorithm" => "exclusive10", "with_comments" => false },
      "1-1-without-comments" => { "algorithm" => "inclusive11", "with_comments" => false }
    }.freeze

    module_function

    def manifest(suite_dir)
      tests = VARIANTS.flat_map do |variant, options|
        variant_tests(suite_dir, variant, options)
      end
      duplicates = tests.map { |t| t["id"] }.tally.select { |_, count| count > 1 }
      raise "c14n duplicate test ids: #{duplicates.keys.first(5).join(", ")}" unless duplicates.empty?

      tests.sort_by { |test| test["id"] }
    end

    def variant_tests(suite_dir, variant, options)
      input_dir = File.join(suite_dir, "test", "c14n", variant)
      result_dir = File.join(suite_dir, "result", "c14n", variant)
      return [] unless File.directory?(input_dir)

      Dir.glob(File.join(input_dir, "*.xml")).map do |path|
        name = File.basename(path, ".xml")
        build_test(variant, options, input_dir, result_dir, name, path)
      end
    end

    def build_test(variant, options, input_dir, result_dir, name, path)
      xpath_path = File.join(input_dir, "#{name}.xpath")
      ns_path = File.join(input_dir, "#{name}.ns")
      expected_path = File.join(result_dir, name)
      test = {
        "id" => "#{variant}/#{name}",
        "variant" => variant,
        "algorithm" => options["algorithm"],
        "with_comments" => options["with_comments"],
        "path" => path,
        "exists" => File.file?(path),
        # libxml2 treats a missing expected file as the empty output
        # (the node-set selects no nodes).
        "expected" => File.file?(expected_path) ? File.read(expected_path, encoding: "UTF-8") : ""
      }
      if File.file?(xpath_path)
        xpath = parse_xpath(xpath_path)
        test["xpath"] = xpath["expression"]
        test["namespaces"] = xpath["namespaces"]
      end
      test["inclusive_namespaces"] = parse_prefix_list(File.read(ns_path)) if File.file?(ns_path)
      test
    end

    # The `.xpath` file is an XML `<XPath xmlns:p="...">expression</XPath>`
    # document: the element's text (comments excluded) is the
    # expression, its xmlns:* declarations the XPath namespace context.
    def parse_xpath(path)
      doc = REXML::Document.new(File.read(path))
      root = doc.root
      raise "c14n xpath file has no root element: #{path}" if root.nil?

      namespaces = {}
      root.attributes.each_attribute do |attr|
        namespaces[attr.name] = attr.value if attr.prefix == "xmlns"
      end
      {
        "expression" => root.texts.map(&:value).join.strip,
        "namespaces" => namespaces
      }
    end

    def parse_prefix_list(text)
      text.to_s.strip.split(/[\s,]+/).reject(&:empty?)
    end

    def info(entry, tests)
      variants = Hash.new(0)
      tests.each { |test| variants[test["variant"]] += 1 }
      {
        "title" => entry["title"],
        "version" => entry["version"],
        "source_url" => entry["url"],
        "sha256" => entry["sha256"],
        "status" => "wired",
        "total" => tests.length,
        "variants" => VARIANTS.keys.each_with_object({}) do |variant, hash|
          hash[variant] = variants[variant]
        end,
        "subset" => tests.count { |test| test["xpath"] },
        "inclusive_namespace" => tests.count { |test| test["inclusive_namespaces"] },
        "missing" => tests.count { |test| !test["exists"] }
      }
    end
  end
end
