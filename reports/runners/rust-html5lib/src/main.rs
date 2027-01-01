//! Runs html5lib tree-construction tests against the moxml-rs HTML face.
//!
//! Usage: rust-html5lib <manifest.json> <out.json>
//!
//! The harness parses the `.dat` files and writes each test's input,
//! normalized expected tree and fragment context. This runner parses
//! the input with `Document::parse_html` (or the fragment constructor),
//! serializes the resulting tree in html5lib's tree-dump format, and
//! compares exact strings.

use std::fs;

use moxml::document::{Child, Document, HtmlFragment, HtmlParseOptions, NodeId, NodeKind};
use serde::{Deserialize, Serialize};

const IMPLEMENTATION_VERSION: &str = "0.1.27";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    data: String,
    expected: String,
    fragment: Option<String>,
    #[serde(default)]
    script_on: bool,
}

#[derive(Serialize)]
struct Output {
    implementation: Implementation,
    results: Vec<ResultRow>,
}

#[derive(Serialize)]
struct Implementation {
    name: &'static str,
    version: &'static str,
}

#[derive(Serialize)]
struct ResultRow {
    id: String,
    status: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    reason: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    first_diff: Option<String>,
}

fn truncate(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let prefix: String = text.chars().take(max).collect();
    format!("{prefix}...")
}

fn namespace_prefix(ns: Option<&str>) -> Option<&'static str> {
    match ns {
        Some("http://www.w3.org/1999/xhtml") => Some("html"),
        Some("http://www.w3.org/2000/svg") => Some("svg"),
        Some("http://www.w3.org/1998/Math/MathML") => Some("math"),
        Some("http://www.w3.org/1999/xlink") => Some("xlink"),
        Some("http://www.w3.org/XML/1998/namespace") => Some("xml"),
        Some("http://www.w3.org/2000/xmlns/") => Some("xmlns"),
        _ => None,
    }
}

fn indent(width: usize) -> String {
    " ".repeat(width)
}

fn serialize_element(doc: &Document, id: NodeId, level: usize, out: &mut Vec<String>) {
    let name = doc.name(id).expect("element name");
    let tag = match namespace_prefix(name.namespace.as_deref()) {
        Some(prefix) => format!("{prefix} {}", name.local),
        None => name.local.clone(),
    };
    out.push(format!("{}<{tag}>", indent(level)));

    let foreign = matches!(
        name.namespace.as_deref(),
        Some("http://www.w3.org/2000/svg") | Some("http://www.w3.org/1998/Math/MathML")
    );
    let mut attributes: Vec<(String, String)> = doc
        .attributes(id)
        .map(|attrs| {
            attrs
                .iter()
                .map(|attr| {
                    let attr_name = if foreign {
                        let qualified = attr.name.qualified();
                        let local = attr.name.local.as_str();
                        match namespace_prefix(attr.name.namespace.as_deref()) {
                            Some("xml") => {
                                if matches!(local, "lang" | "space") {
                                    format!("xml {local}")
                                } else {
                                    qualified
                                }
                            }
                            Some("xlink") => {
                                if matches!(
                                    local,
                                    "actuate"
                                        | "arcrole"
                                        | "href"
                                        | "role"
                                        | "show"
                                        | "title"
                                        | "type"
                                ) {
                                    format!("xlink {local}")
                                } else {
                                    qualified
                                }
                            }
                            Some(prefix) => format!("{prefix} {local}"),
                            None => {
                                if let Some((prefix, local)) = qualified.split_once(':') {
                                    let adjusted = match prefix {
                                        "xml" => matches!(local, "lang" | "space"),
                                        "xlink" => matches!(
                                            local,
                                            "actuate"
                                                | "arcrole"
                                                | "href"
                                                | "role"
                                                | "show"
                                                | "title"
                                                | "type"
                                        ),
                                        "xmlns" => true,
                                        _ => false,
                                    };
                                    if adjusted {
                                        format!("{prefix} {local}")
                                    } else {
                                        qualified
                                    }
                                } else {
                                    qualified
                                }
                            }
                        }
                    } else {
                        attr.name.qualified()
                    };
                    (attr_name, attr.value.clone())
                })
                .collect()
        })
        .unwrap_or_default();
    attributes.sort();
    for (attr_name, value) in attributes {
        out.push(format!("{}{attr_name}=\"{value}\"", indent(level + 2)));
    }

    let is_html_template = name.local.eq_ignore_ascii_case("template")
        && matches!(
            name.namespace.as_deref(),
            None | Some("http://www.w3.org/1999/xhtml")
        );
    let child_level = if is_html_template {
        out.push(format!("{}content", indent(level + 2)));
        level + 4
    } else {
        level + 2
    };

    if let Ok(children) = doc.children(id) {
        for child in children {
            match child {
                Child::Element(child_id) => {
                    serialize_element(doc, child_id, child_level, out);
                }
                Child::Text(text) => {
                    out.push(format!("{}\"{text}\"", indent(child_level)));
                }
                Child::CData(text) => {
                    out.push(format!("{}\"{text}\"", indent(child_level)));
                }
                Child::Comment(text) => {
                    out.push(format!("{}<!-- {text} -->", indent(child_level)));
                }
                Child::ProcessingInstruction { target, data } => {
                    out.push(format!("{}<?{target} {data}?>", indent(child_level)));
                }
                Child::EntityReference(name) => {
                    out.push(format!("{}\"{name}\"", indent(child_level)));
                }
            }
        }
    }
}

fn serialize_node(doc: &Document, id: NodeId, level: usize, out: &mut Vec<String>) {
    match doc.node_kind(id) {
        Ok(NodeKind::Element) => serialize_element(doc, id, level, out),
        Ok(NodeKind::Comment) => {
            let text = doc.content(id).unwrap_or_default();
            out.push(format!("{}<!-- {text} -->", indent(level)));
        }
        Ok(NodeKind::Text) | Ok(NodeKind::CData) => {
            let text = doc.content(id).unwrap_or_default();
            out.push(format!("{}\"{text}\"", indent(level)));
        }
        Ok(NodeKind::ProcessingInstruction) => {
            let target = doc.node_name(id).unwrap_or_default();
            let data = doc.content(id).unwrap_or_default();
            out.push(format!("{}<?{target} {data}?>", indent(level)));
        }
        Ok(NodeKind::EntityReference) => {
            let text = doc.content(id).unwrap_or_default();
            out.push(format!("{}\"{text}\"", indent(level)));
        }
        Err(_) => {}
    }
}

fn doctype_line(doc: &Document) -> Option<String> {
    let dt = doc.doctype()?;
    let external = dt.external_id.as_deref().unwrap_or("");
    let system = dt.system_id.as_deref().unwrap_or("");
    if !external.is_empty() || !system.is_empty() {
        Some(format!(
            "<!DOCTYPE {} \"{external}\" \"{system}\">",
            dt.name
        ))
    } else {
        Some(format!("<!DOCTYPE {}>", dt.name))
    }
}

fn serialize_document(doc: &Document) -> String {
    let mut out = Vec::new();
    if let Some(line) = doctype_line(doc) {
        out.push(line);
    }
    for id in doc.prolog() {
        serialize_node(doc, *id, 0, &mut out);
    }
    serialize_element(doc, doc.root(), 0, &mut out);
    for id in doc.epilog() {
        serialize_node(doc, *id, 0, &mut out);
    }
    out.join("\n")
}

fn serialize_fragment(fragment: &HtmlFragment) -> String {
    let doc = fragment.document();
    let mut out = Vec::new();
    for id in fragment.children() {
        serialize_node(doc, *id, 0, &mut out);
    }
    out.join("\n")
}

fn first_diff(expected: &str, actual: &str) -> String {
    let expected_lines: Vec<&str> = expected.split('\n').collect();
    let actual_lines: Vec<&str> = actual.split('\n').collect();
    let count = expected_lines.len().max(actual_lines.len());
    for index in 0..count {
        let want = expected_lines.get(index).copied();
        let got = actual_lines.get(index).copied();
        if want != got {
            return truncate(
                &format!("line {}: expected {:?}, got {:?}", index + 1, want, got),
                300,
            );
        }
    }
    "trees differ in trailing whitespace".to_string()
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-html5lib <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let mut results = Vec::with_capacity(manifest.tests.len());
    const LEGACY_PI_DIVERGENCE_IDS: &[&str] = &[
        "html5test-com.dat#0012",
        "tests1.dat#0040",
        "tests1.dat#0044",
        "tests1.dat#0047",
    ];
    for test in manifest.tests {
        if LEGACY_PI_DIVERGENCE_IDS.contains(&test.id.as_str()) {
            results.push(ResultRow {
                id: test.id,
                status: "unsupported",
                reason: Some(
                    "legacy html5lib-tests snapshot predates WHATWG XML-processing-instruction-in-HTML parsing; covered by wpt-html-parsing/processing-instructions.dat"
                        .to_string(),
                ),
                first_diff: None,
            });
            continue;
        }
        if test.id.starts_with("wpt/scripted_") {
            results.push(ResultRow {
                id: test.id,
                status: "unsupported",
                reason: Some(
                    "script-on: requires host JavaScript execution (document.write/DOM mutation)"
                        .to_string(),
                ),
                first_diff: None,
            });
            continue;
        }
        if let Some(context) = test.fragment.as_deref() {
            match Document::parse_html_fragment_with_options(
                test.data.as_bytes(),
                context,
                &HtmlParseOptions {
                    scripting: test.script_on,
                    ..HtmlParseOptions::default()
                },
            ) {
                Ok(fragment) => {
                    let actual = serialize_fragment(&fragment);
                    if actual == test.expected {
                        results.push(ResultRow {
                            id: test.id,
                            status: "pass",
                            reason: None,
                            first_diff: None,
                        });
                    } else {
                        results.push(ResultRow {
                            id: test.id,
                            status: "fail",
                            reason: None,
                            first_diff: Some(first_diff(&test.expected, &actual)),
                        });
                    }
                }
                Err(err) => {
                    results.push(ResultRow {
                        id: test.id,
                        status: "fail",
                        reason: Some(truncate(&format!("fragment parse error: {err}"), 240)),
                        first_diff: None,
                    });
                }
            }
            continue;
        }
        match Document::parse_html_with(
            test.data.as_bytes(),
            &HtmlParseOptions {
                scripting: test.script_on,
                ..HtmlParseOptions::default()
            },
        ) {
            Ok(doc) => {
                let actual = serialize_document(&doc);
                if actual == test.expected {
                    results.push(ResultRow {
                        id: test.id,
                        status: "pass",
                        reason: None,
                        first_diff: None,
                    });
                } else {
                    results.push(ResultRow {
                        id: test.id,
                        status: "fail",
                        reason: None,
                        first_diff: Some(first_diff(&test.expected, &actual)),
                    });
                }
            }
            Err(err) => {
                results.push(ResultRow {
                    id: test.id,
                    status: "fail",
                    reason: Some(truncate(&format!("parse error: {err}"), 240)),
                    first_diff: None,
                });
            }
        }
    }

    let output = Output {
        implementation: Implementation {
            name: "moxml-rs",
            version: IMPLEMENTATION_VERSION,
        },
        results,
    };
    let json = serde_json::to_string_pretty(&output).expect("serialize output");
    fs::write(&args[2], format!("{json}\n")).expect("write output");
}
