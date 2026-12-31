# frozen_string_literal: true

require "spec_helper"
require_relative "../reports/lib/xsd"
require_relative "../reports/lib/schematron"
require_relative "../reports/lib/qt3"
require_relative "../reports/lib/xslt"
require_relative "../reports/lib/scoring"

RSpec.describe "XML conformance suite manifests (XSD 1.1, Schematron, QT3, XSLT)" do
  it "selects XSD test groups and expectations by schema version and profile" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "meta"))
      FileUtils.mkdir_p(File.join(dir, "data"))
      %w[s10 s11 sboth sprofile].each do |name|
        File.write(File.join(dir, "data", "#{name}.xsd"), "<schema/>")
      end
      %w[i10 i11 iboth iprofile].each do |name|
        File.write(File.join(dir, "data", "#{name}.xml"), "<r/>")
      end
      File.write(File.join(dir, "suite.xml"), <<~XML)
        <testSuite xmlns:xlink="http://www.w3.org/1999/xlink" name="t">
          <testSetRef xlink:href="meta/a.testSet"/>
        </testSuite>
      XML
      File.write(File.join(dir, "meta", "a.testSet"), <<~XML)
        <testSet xmlns="http://www.w3.org/XML/2004/xml-schema-test-suite/"
                 xmlns:xlink="http://www.w3.org/1999/xlink"
                 name="A" contributor="T" version="1.0 1.1">
          <testGroup name="g10" version="1.0">
            <schemaTest name="s10"><schemaDocument xlink:href="../data/s10.xsd"/><expected validity="valid"/></schemaTest>
            <instanceTest name="i10"><instanceDocument xlink:href="../data/i10.xml"/><expected validity="valid"/></instanceTest>
          </testGroup>
          <testGroup name="g11" version="1.1">
            <schemaTest name="s11"><schemaDocument xlink:href="../data/s11.xsd"/><expected validity="invalid" version="1.0"/><expected validity="valid" version="1.1"/></schemaTest>
            <instanceTest name="i11"><instanceDocument xlink:href="../data/i11.xml"/><expected validity="valid"/></instanceTest>
          </testGroup>
          <testGroup name="gboth" version="1.0 1.1">
            <schemaTest name="sboth"><schemaDocument xlink:href="../data/sboth.xsd"/><expected validity="valid" version="1.0"/><expected validity="invalid" version="1.1"/></schemaTest>
            <instanceTest name="iboth"><instanceDocument xlink:href="../data/iboth.xml"/><expected validity="invalid" version="1.0"/><expected validity="valid" version="1.1"/></instanceTest>
          </testGroup>
          <testGroup name="gprofile" version="full-xpath-in-CTA">
            <schemaTest name="sprofile"><schemaDocument xlink:href="../data/sprofile.xsd"/><expected validity="invalid" version="restricted-xpath-in-CTA"/><expected validity="valid" version="full-xpath-in-CTA"/></schemaTest>
            <instanceTest name="iprofile"><instanceDocument xlink:href="../data/iprofile.xml"/><expected validity="valid" version="full-xpath-in-CTA"/><expected validity="invalid" version="restricted-xpath-in-CTA"/></instanceTest>
          </testGroup>
        </testSet>
      XML

      xsd10 = Reports::Xsd.manifest(dir, ["meta"], version: "1.0")
      expect(xsd10["schema_version"]).to eq("1.0")
      expect(xsd10["groups"].map { |g| g["id"] }).to eq(
        [
          "meta/a.testSet:g10",
          "meta/a.testSet:gboth"
        ],
      )
      expect(xsd10["groups"].map { |g| g["schema_test"]["expected"] }).to eq(%w[valid valid])

      xsd11 = Reports::Xsd.manifest(dir, ["meta"], version: "1.1")
      expect(xsd11["schema_version"]).to eq("1.1")
      expect(xsd11["groups"].map { |g| g["id"] }).to eq(
        [
          "meta/a.testSet:g11",
          "meta/a.testSet:gboth",
          "meta/a.testSet:gprofile"
        ],
      )
      by_id = xsd11["groups"].to_h { |g| [g["id"], g] }
      expect(by_id["meta/a.testSet:g11"]["schema_test"]["expected"]).to eq("valid")
      expect(by_id["meta/a.testSet:gboth"]["schema_test"]["expected"]).to eq("invalid")
      expect(by_id["meta/a.testSet:gboth"]["instances"].first["expected"]).to eq("valid")
      expect(by_id["meta/a.testSet:gprofile"]["schema_test"]["expected"]).to eq("valid")
      expect(by_id["meta/a.testSet:gprofile"]["instances"].first["expected"]).to eq("valid")
    end
  end

  it "derives Schematron cases from XSpec expectation elements" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "schema.sch"), "<schema/>")
      File.write(File.join(dir, "doc.xml"), "<doc/>")
      File.write(File.join(dir, "suite.xspec"), <<~XML)
        <x:description xmlns:x="http://www.jenitennison.com/xslt/xspec" schematron="schema.sch">
          <x:scenario label="s">
            <x:context href="doc.xml"/>
            <x:expect-not-assert id="U1"/>
            <x:expect-assert id="U2"/>
            <x:expect-report id="U3"/>
            <x:expect-not-report id="U4"/>
          </x:scenario>
        </x:description>
      XML

      tests = Reports::Schematron.manifest(dir)
      expect(tests.map { |t| [t["id"], t["expectation"], t["finding_id"]] }).to eq(
        [
          ["suite:U1", "not-assert", "U1"],
          ["suite:U2", "assert", "U2"],
          ["suite:U3", "report", "U3"],
          ["suite:U4", "not-report", "U4"]
        ],
      )
      expect(tests).to all(include("exists" => true))
    end
  end

  it "selects self-contained direct-assertion QT3 cases only" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "fn"))
      File.write(File.join(dir, "fn", "boolean.xml"), <<~XML)
        <test-set xmlns="http://www.w3.org/2010/09/qt-fots-catalog" name="fn-boolean">
          <test-case name="ok-true"><test>fn:true()</test><result><assert-true/></result></test-case>
          <test-case name="ok-eq"><test>1 + 1</test><result><assert-eq>2</assert-eq></result></test-case>
          <test-case name="has-env"><environment ref="empty"/><test>fn:true()</test><result><assert-true/></result></test-case>
          <test-case name="has-dep"><dependency type="spec" value="XP31+"/><test>fn:true()</test><result><assert-true/></result></test-case>
          <test-case name="complex-result"><test>fn:true()</test><result><all-of><assert-true/></all-of></result></test-case>
        </test-set>
      XML

      tests = Reports::Qt3.manifest(dir)
      expect(tests.map { |t| t["id"] }).to eq(["boolean.xml:ok-eq", "boolean.xml:ok-true"])
      by_id = tests.to_h { |t| [t["id"], t] }
      expect(by_id["boolean.xml:ok-eq"]).to include(
        "category" => "boolean", "expectation" => "assert-eq", "expected" => "2"
      )
      expect(by_id["boolean.xml:ok-true"]).to include(
        "expression" => "fn:true()", "expectation" => "assert-true", "expected" => nil
      )
    end
  end

  it "builds XSLT cases with inline and file assert-xml expectations" do
    Dir.mktmpdir do |dir|
      set_dir = File.join(dir, "tests", "insn", "choose")
      FileUtils.mkdir_p(set_dir)
      File.write(File.join(set_dir, "source.xml"), "<doc/>")
      File.write(File.join(set_dir, "a.xsl"), "<xsl:stylesheet/>")
      File.write(File.join(set_dir, "b.xsl"), "<xsl:stylesheet/>")
      File.write(File.join(set_dir, "expected.out"), "<out>file</out>")
      File.write(File.join(set_dir, "_choose-test-set.xml"), <<~XML)
        <test-set xmlns="http://www.w3.org/2012/10/xslt-test-catalog" name="choose">
          <environment name="source"><source role="." file="source.xml"/></environment>
          <environment name="inline"><source role="."><content><![CDATA[<inline/>]]></content></source></environment>
          <test-case name="inline-case">
            <environment ref="inline"/>
            <test><stylesheet file="a.xsl"/></test>
            <result><assert-xml><![CDATA[<out>inline</out>]]></assert-xml></result>
          </test-case>
          <test-case name="file-case">
            <environment ref="source"/>
            <test><stylesheet file="b.xsl"/></test>
            <result><assert-xml file="expected.out"/></result>
          </test-case>
          <test-case name="error-case">
            <environment ref="source"/>
            <test><stylesheet file="b.xsl"/></test>
            <result><error code="XTTE0505"/></result>
          </test-case>
        </test-set>
      XML

      tests = Reports::Xslt.manifest(dir)
      expect(tests.map { |t| t["id"] }).to eq(["choose:file-case", "choose:inline-case"])
      by_id = tests.to_h { |t| [t["id"], t] }
      expect(by_id["choose:inline-case"]).to include(
        "source_xml" => "<inline/>", "expectation" => "assert-xml",
        "expected" => "<out>inline</out>", "exists" => true
      )
      expect(by_id["choose:file-case"]).to include(
        "source_path" => File.join(set_dir, "source.xml"),
        "expected" => "<out>file</out>", "exists" => true
      )
    end
  end

  it "scores Schematron/QT3/XSLT results through the shared status-suite metrics" do
    manifest = [
      { "id" => "a", "category" => "choose", "expectation" => "assert-xml" }
    ]
    scored = Reports::Scoring.xslt(
      manifest,
      [{ "id" => "a", "status" => "pass" }],
    )
    expect(scored["metrics"]).to include("total" => 1, "passed" => 1, "failed" => 0)
  end
end
