//! Runs the W3C C14N / Exclusive C14N / C14N 1.1 known-answer vectors
//! against moxml-rs's C14N face.
//!
//! Usage: rust-c14n <manifest.json> <out.json>
//!
//! Each manifest test names its algorithm, comment handling, and (for
//! subset vectors) the XPath expression with its namespace context and
//! InclusiveNamespaces prefix list. The expression is evaluated with the
//! XPath namespace context and the selected node-set is canonicalized;
//! the result is compared byte-for-byte with the expected output.

use std::collections::HashMap;
use std::fs;

use moxml::c14n_extra::{
    canonicalize_subset_nodes, canonicalize_with_algorithm, C14nAlgorithm, C14nOptions,
    SubsetItem, SubsetOptions,
};
use moxml::document::{Document, ParserPolicy};
use moxml::xpath::{evaluate, XPathNode, XPathNodeKind};
use serde::{Deserialize, Serialize};

const IMPLEMENTATION_VERSION: &str = "0.1.23";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    algorithm: String,
    with_comments: bool,
    path: Option<String>,
    expected: String,
    xpath: Option<String>,
    #[serde(default)]
    namespaces: HashMap<String, String>,
    #[serde(default)]
    inclusive_namespaces: Vec<String>,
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
    bucket: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    reason: Option<String>,
}

fn truncate(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let prefix: String = text.chars().take(max).collect();
    format!("{prefix}...")
}

fn row(id: &str, status: &'static str, bucket: Option<&'static str>, reason: Option<String>) -> ResultRow {
    ResultRow {
        id: id.to_string(),
        status,
        bucket,
        reason: reason.map(|r| truncate(&r, 240)),
    }
}

fn snippet(bytes: &[u8], start: usize) -> String {
    let end = (start + 40).min(bytes.len());
    String::from_utf8_lossy(&bytes[start..end]).into_owned()
}

fn first_diff(expected: &str, actual: &str) -> String {
    let want = expected.as_bytes();
    let got = actual.as_bytes();
    let limit = want.len().min(got.len());
    if let Some(index) = (0..limit).find(|&i| want[i] != got[i]) {
        return format!(
            "byte {index}: expected {:?}, got {:?}",
            snippet(want, index),
            snippet(got, index)
        );
    }
    format!(
        "length differs: expected {} byte(s), got {} byte(s); expected {:?}, got {:?}",
        want.len(),
        got.len(),
        snippet(want, limit),
        snippet(got, limit)
    )
}

fn algorithm(name: &str) -> Result<C14nAlgorithm, String> {
    match name {
        "inclusive10" => Ok(C14nAlgorithm::Inclusive10),
        "inclusive11" => Ok(C14nAlgorithm::Inclusive11),
        "exclusive10" => Ok(C14nAlgorithm::Exclusive10),
        other => Err(format!("unknown C14N algorithm {other:?}")),
    }
}

fn item_from_xpath(document: &Document, node: &XPathNode) -> SubsetItem {
    match node.kind {
        XPathNodeKind::Attribute => SubsetItem::Attribute {
            owner: node.owner.unwrap_or_else(|| document.root()),
            name: node.name.clone().unwrap_or_default(),
        },
        XPathNodeKind::Namespace => SubsetItem::Namespace {
            owner: node.owner.unwrap_or_else(|| document.root()),
            prefix: node.name.clone().filter(|name| !name.is_empty()),
        },
        XPathNodeKind::Element | XPathNodeKind::Text => {
            SubsetItem::Node(node.node.unwrap_or_else(|| document.root()))
        }
        XPathNodeKind::Other => {
            if let Some(id) = node.node {
                SubsetItem::Node(id)
            } else if let (Some(owner), Some(name)) = (node.owner, node.name.clone()) {
                SubsetItem::Namespace {
                    owner,
                    prefix: if name.is_empty() { None } else { Some(name) },
                }
            } else {
                SubsetItem::Node(node.node.unwrap_or_else(|| document.root()))
            }
        }
    }
}

fn canonicalize(document: &Document, test: &ManifestTest) -> Result<String, String> {
    let algorithm = algorithm(&test.algorithm)?;
    if let Some(expression) = test.xpath.as_deref() {
        let value = evaluate(document, expression, &test.namespaces).map_err(|err| format!("{err}"))?;
        let Some(nodes) = value.nodes() else {
            return Err("XPath expression did not select a node-set".into());
        };
        let items: Vec<SubsetItem> = nodes
            .iter()
            .map(|node| item_from_xpath(document, node))
            .collect();
        let options = SubsetOptions {
            with_comments: test.with_comments,
            algorithm,
            inclusive_namespaces: test.inclusive_namespaces.clone(),
        };
        canonicalize_subset_nodes(document, &items, &options).map_err(|err| format!("{err}"))
    } else {
        let options = C14nOptions {
            with_comments: test.with_comments,
            algorithm,
            inclusive_namespaces: test.inclusive_namespaces.clone(),
        };
        canonicalize_with_algorithm(document, &options).map_err(|err| format!("{err}"))
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-c14n <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let policy = ParserPolicy {
        allow_doctype: true,
        ..ParserPolicy::default()
    };

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in &manifest.tests {
        let Some(path) = test.path.as_deref().filter(|path| std::path::Path::new(path).is_file()) else {
            results.push(row(&test.id, "missing", None, Some("file not found".into())));
            continue;
        };
        let bytes = match fs::read(path) {
            Ok(bytes) => bytes,
            Err(err) => {
                results.push(row(&test.id, "missing", None, Some(err.to_string())));
                continue;
            }
        };
        let document = match Document::parse_with(&bytes, &policy) {
            Ok(document) => document,
            Err(err) => {
                results.push(row(&test.id, "fail", Some("parse error"), Some(format!("{err}"))));
                continue;
            }
        };
        match canonicalize(&document, test) {
            Ok(actual) if actual.as_bytes() == test.expected.as_bytes() => {
                results.push(row(&test.id, "pass", None, None))
            }
            Ok(actual) => results.push(row(
                &test.id,
                "fail",
                Some("canonical form mismatch"),
                Some(first_diff(&test.expected, &actual)),
            )),
            Err(reason) => {
                let bucket = if test.xpath.is_some() {
                    "subset evaluation error"
                } else {
                    "canonicalization error"
                };
                results.push(row(&test.id, "fail", Some(bucket), Some(reason)));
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
