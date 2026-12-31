//! Runs html5lib serializer token-stream vectors against moxml-rs's
//! `moxml::html_serializer` implementation.
//!
//! Usage: rust-html-serializer <manifest.json> <out.json>

use std::fs;

use serde::{Deserialize, Serialize};
use serde_json::Value;

const IMPLEMENTATION_VERSION: &str = "0.1.26";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    #[serde(default)]
    options: Value,
    input: Value,
    expected: Vec<String>,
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
    expected: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    got: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    reason: Option<String>,
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-html-serializer <manifest.json> <out.json>");
        std::process::exit(2);
    }
    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in manifest.tests {
        let tokens = test.input.as_array().cloned().unwrap_or_default();
        match moxml::html_serializer::serialize_with_json_options(&tokens, &test.options) {
            Ok(got) => {
                if test.expected.iter().any(|expected| expected == &got) {
                    results.push(ResultRow {
                        id: test.id,
                        status: "pass",
                        expected: None,
                        got: None,
                        reason: None,
                    });
                } else {
                    results.push(ResultRow {
                        id: test.id,
                        status: "fail",
                        expected: test.expected.first().cloned(),
                        got: Some(got.clone()),
                        reason: Some(format!(
                            "expected {:?}, got {:?}",
                            test.expected.first(),
                            got
                        )),
                    });
                }
            }
            Err(err) => {
                results.push(ResultRow {
                    id: test.id,
                    status: "fail",
                    expected: test.expected.first().cloned(),
                    got: None,
                    reason: Some(err.to_string()),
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
