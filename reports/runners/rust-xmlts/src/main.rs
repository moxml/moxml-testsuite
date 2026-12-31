//! Runs the W3C XML Conformance Test Suite against moxml-rs.
//!
//! Usage: rust-xmlts <manifest.json> <out.json>
//!
//! The harness resolves the suite catalog and writes a manifest of
//! test id + file path. This runner parses every file and records
//! whether the parser accepted or rejected it. Classification against
//! the catalog's valid / invalid / not-wf / error labels happens in the
//! harness, so the runner contains no suite policy.

use std::fs;
use std::path::Path;

use moxml::document::{Document, ParseConfig};
use serde::{Deserialize, Serialize};

const IMPLEMENTATION_VERSION: &str = "0.1.27";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    path: Option<String>,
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
    outcome: &'static str,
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

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-xmlts <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    // The suite is a well-formedness conformance suite: accept DOCTYPEs
    // and external references as opaque (non-validating parser mode, no
    // file/network access). Everything else uses safe defaults.
    let config = ParseConfig {
        allow_doctype: true,
        allow_external_references: true,
        ..ParseConfig::default()
    };

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in manifest.tests {
        let Some(path) = test.path else {
            results.push(ResultRow {
                id: test.id,
                outcome: "missing",
                reason: Some("no path in catalog".into()),
            });
            continue;
        };
        let path_obj = Path::new(&path);
        if !path_obj.is_file() {
            results.push(ResultRow {
                id: test.id,
                outcome: "missing",
                reason: Some("file not found".into()),
            });
            continue;
        }
        let bytes = match fs::read(path_obj) {
            Ok(bytes) => bytes,
            Err(err) => {
                results.push(ResultRow {
                    id: test.id,
                    outcome: "missing",
                    reason: Some(truncate(&err.to_string(), 200)),
                });
                continue;
            }
        };
        match Document::parse_with_config(&bytes, &config) {
            Ok(_) => results.push(ResultRow {
                id: test.id,
                outcome: "accepted",
                reason: None,
            }),
            Err(err) => results.push(ResultRow {
                id: test.id,
                outcome: "rejected",
                reason: Some(truncate(&err.to_string(), 240)),
            }),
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
