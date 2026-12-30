# frozen_string_literal: true

require "spec_helper"
require "digest"
require "shellwords"
require_relative "../reports/lib/toml"
require_relative "../reports/lib/yaml"
require_relative "../reports/lib/json_tests"
require_relative "../reports/lib/c14n"
require_relative "../reports/lib/relaxng"
require_relative "../reports/lib/cache"
require_relative "../reports/harness"

RSpec.describe "the external suite manifests" do
  let(:entry) do
    { "title" => "T", "version" => "V", "url" => "https://example.test/s.tar.gz",
      "sha256" => "0" * 64 }
  end

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  it "pairs toml-test valid documents with expected JSON and skips list .json entries" do
    Dir.mktmpdir do |dir|
      tests = File.join(dir, "tests")
      write(File.join(tests, "valid", "array", "empty.toml"), "a = 1\n")
      write(File.join(tests, "valid", "array", "empty.json"),
            '{"a":{"type":"integer","value":"1"}}')
      write(File.join(tests, "invalid", "array", "double.toml"), "a = 1,, 2\n")
      write(File.join(tests, "files-toml-1.0.0"),
            "invalid/array/double.toml\nvalid/array/empty.json\nvalid/array/empty.toml\n")

      manifest = Reports::Toml.manifest(dir, { "file_list" => "tests/files-toml-1.0.0" })

      expect(manifest.map { |t| [t["id"], t["kind"]] })
        .to eq([["invalid/array/double", "invalid"], ["valid/array/empty", "valid"]])
      expect(manifest.last["expected"]).to include('"integer"')
      expect(manifest.first["exists"]).to be(true)
      info = Reports::Toml.info(entry, manifest)
      expect(info["categories"]).to eq({ "valid" => 1, "invalid" => 1 })
    end
  end

  it "splits yaml in.json streams and flags invalid and nested tests" do
    Dir.mktmpdir do |dir|
      write(File.join(dir, "S1", "in.yaml"), "a: 1\n")
      write(File.join(dir, "S1", "in.json"), "{\"a\": 1}\n{\"b\": 2}\n")
      write(File.join(dir, "S2", "in.yaml"), "# comment\n")
      write(File.join(dir, "S2", "in.json"), "")
      write(File.join(dir, "S3", "in.yaml"), "a: [\n")
      write(File.join(dir, "S3", "error"), "")
      write(File.join(dir, "grp", "00", "in.yaml"), "x\n")
      write(File.join(dir, "name", "alias", "in.yaml"), "ignored\n")

      manifest = Reports::Yaml.manifest(dir)

      expect(manifest.map { |t| t["id"] }).to eq(["S1", "S2", "S3", "grp/00"])
      expect(manifest.first["expected_documents"].length).to eq(2)
      expect(manifest[1]["expected_documents"]).to eq([])
      expect(manifest[2]["kind"]).to eq("invalid")
      expect(manifest.last["expected_documents"]).to be_nil
    end
  end

  it "classifies JSONTestSuite y_/n_/i_ files" do
    Dir.mktmpdir do |dir|
      write(File.join(dir, "y_ok.json"), "{}")
      write(File.join(dir, "n_bad.json"), "{")
      write(File.join(dir, "i_open.json"), "1e999")

      manifest = Reports::JsonTests.manifest(dir)

      expect(manifest.map { |t| [t["id"], t["kind"]] })
        .to eq([["i_open.json", "undefined"], ["n_bad.json", "reject"],
                ["y_ok.json", "accept"]])
    end
  end

  it "pairs JCS vector inputs with expected outputs" do
    Dir.mktmpdir do |dir|
      write(File.join(dir, "testdata", "input", "x.json"), "{ \"b\": 1 }")
      write(File.join(dir, "testdata", "output", "x.json"), "{\"b\":1}")

      manifest = Reports::JsonJcs.manifest(dir)

      expect(manifest.length).to eq(1)
      expect(manifest.first["expected"]).to eq("{\"b\":1}")
      expect(manifest.first["exists"]).to be(true)
    end
  end

  it "reads c14n xpath contexts, prefix lists and missing expected outputs" do
    Dir.mktmpdir do |dir|
      variant = File.join(dir, "test", "c14n", "exc-without-comments")
      write(File.join(variant, "a.xml"), "<a/>")
      write(File.join(variant, "a.xpath"),
            "<XPath xmlns:p=\"http://p\">(//. | //@*)\n<!-- note -->\n[ancestor-or-self::p:a]</XPath>")
      write(File.join(variant, "a.ns"), "#default")
      write(File.join(dir, "result", "c14n", "exc-without-comments", "a"), "<a></a>")
      write(File.join(variant, "b.xml"), "<b/>")

      manifest = Reports::C14n.manifest(dir)
      a = manifest.find { |t| t["id"] == "exc-without-comments/a" }
      b = manifest.find { |t| t["id"] == "exc-without-comments/b" }

      expect(a["algorithm"]).to eq("exclusive10")
      expect(a["with_comments"]).to be(false)
      expect(a["namespaces"]).to eq({ "p" => "http://p" })
      expect(a["xpath"]).to include("ancestor-or-self::p:a")
      expect(a["xpath"]).not_to include("note")
      expect(a["inclusive_namespaces"]).to eq(["#default"])
      expect(b["expected"]).to eq("")
    end
  end

  it "derives RELAX NG verdicts from the corpus .err lines" do
    Dir.mktmpdir do |dir|
      rng = File.join(dir, "test", "relaxng")
      write(File.join(rng, "s.rng"), "<element name=\"a\"/>")
      write(File.join(rng, "s_0.xml"), "<a/>")
      write(File.join(rng, "s_1.xml"), "<b/>")
      write(File.join(rng, "s_2.xml"), "<a/>")
      write(File.join(dir, "result", "relaxng", "s_0.err"), "./x validates\n")
      write(File.join(dir, "result", "relaxng", "s_1.err"),
            "element b: Relax-NG validity error\n./x fails to validate\n")
      write(File.join(dir, "result", "relaxng", "s_2.err"), "parser error : bad schema\n")

      groups = Reports::Relaxng.manifest(dir)
      verdicts = groups.first["instances"].map { |i| [i["id"], i["expected"]] }

      expect(verdicts).to eq([["s/s_0", "valid"], ["s/s_1", "invalid"],
                              ["s/s_2", "schema_error"]])
      expect(Reports::Relaxng.info(entry, groups)["categories"])
        .to eq({ "valid" => 1, "invalid" => 1, "schema_error" => 1 })
    end
  end
end

RSpec.describe "the suite cache" do
  def config_for(suite_id, entry)
    { "suites" => { suite_id => entry } }
  end

  it "extracts a pinned tarball and rejects a wrong digest" do
    Dir.mktmpdir do |dir|
      source = File.join(dir, "src", "root-1")
      FileUtils.mkdir_p(source)
      File.write(File.join(source, "a.txt"), "hello\n")
      archive = File.join(dir, "suite.tar.gz")
      tar = ["tar", "-czf", archive, "-C", File.join(dir, "src"), "root-1"]
      expect(system(*tar)).to be(true)
      digest = Digest::SHA256.file(archive).hexdigest
      entry = { "url" => "file://#{archive}", "sha256" => digest,
                "extract" => { "strip_components" => 1, "dir" => "." } }
      cache = Reports::Cache.new(config_for("s", entry), File.join(dir, "cache"))

      root = cache.ensure("s")

      expect(File.read(File.join(root, "a.txt"))).to eq("hello\n")
      bad = Reports::Cache.new(
        config_for("s", entry.merge("sha256" => "f" * 64)), File.join(dir, "cache2")
      )
      expect { bad.ensure("s") }
        .to raise_error(Reports::Cache::UnavailableError, /sha256 mismatch/)
    end
  end

  it "checks out a pinned git subtree and verifies its content digest" do
    Dir.mktmpdir do |dir|
      commit = `git -C #{SpecSupport::REPO.shellescape} rev-parse HEAD`.strip
      schema = File.join(SpecSupport::REPO, "schema")
      entries = Dir.glob(File.join(schema, "*")).select { |p| File.file?(p) }.map do |path|
        [File.basename(path), Digest::SHA256.file(path).hexdigest]
      end
      digest = Digest::SHA256.new
      entries.sort.each { |name, sha| digest.update("#{name}\0#{sha}\n") }
      entry = { "url" => SpecSupport::REPO, "commit" => commit,
                "content_sha256" => digest.hexdigest,
                "fetch" => { "type" => "git", "paths" => ["schema"] },
                "extract" => { "dir" => "schema" } }
      cache = Reports::Cache.new(config_for("s", entry), File.join(dir, "cache"))

      root = cache.ensure("s")

      expect(File.file?(File.join(root, "test.schema.json"))).to be(true)
      bad = Reports::Cache.new(
        config_for("s", entry.merge("content_sha256" => "0" * 64)),
        File.join(dir, "cache2")
      )
      expect { bad.ensure("s") }
        .to raise_error(Reports::Cache::UnavailableError, /content sha256 mismatch/)
    end
  end
end

RSpec.describe "harness unavailable-suite degradation" do
  it "records a suite whose archive cannot be fetched as skipped with a reason" do
    Dir.mktmpdir do |dir|
      entry = { "title" => "Unavailable suite", "version" => "v1",
                "url" => "file:///nonexistent/suite.tar.gz", "sha256" => "0" * 64,
                "extract" => { "dir" => "." } }
      config = { "suites" => { "toml" => entry } }
      cache = Reports::Cache.new(config, File.join(dir, "cache"))

      data = Reports.build_suite("toml", config, cache, dir)

      expect(data[:skipped]).to be(true)
      expect(data[:info]["status"]).to eq("skipped")
      expect(data[:reason]).to include("failed to download")
    end
  end
end
