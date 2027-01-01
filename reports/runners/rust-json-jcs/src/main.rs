//! Runs the RFC 8785 (JCS) test vectors against canon-rs.
//!
//! Usage: rust-json-jcs <manifest.json> <out.json>
//!
//! The runner canonicalizes each vector input with canon-rs's RFC 8785
//! implementation (`canon_rs::jcs_canonicalize`) and compares the
//! canonical bytes with the published expected output.

use std::fs;

use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    path: Option<String>,
    expected: Option<String>,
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

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-json-jcs <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in &manifest.tests {
        let (Some(path), Some(expected)) = (test.path.as_deref(), test.expected.as_deref()) else {
            results.push(row(&test.id, "missing", None, Some("vector file not found".into())));
            continue;
        };
        if !std::path::Path::new(path).is_file() {
            results.push(row(&test.id, "missing", None, Some("vector file not found".into())));
            continue;
        }
        let input = match fs::read_to_string(path) {
            Ok(input) => input,
            Err(err) => {
                results.push(row(&test.id, "missing", None, Some(err.to_string())));
                continue;
            }
        };
        match canon_rs::jcs_canonicalize(&input) {
            Ok(actual) if actual.as_bytes() == expected.as_bytes() => {
                results.push(row(&test.id, "pass", None, None))
            }
            Ok(actual) => results.push(row(
                &test.id,
                "fail",
                Some("canonical form mismatch"),
                Some(format!(
                    "expected {:?}, got {:?}",
                    expected.chars().take(80).collect::<String>(),
                    actual.chars().take(80).collect::<String>()
                )),
            )),
            Err(err) => results.push(row(
                &test.id,
                "fail",
                Some("canonicalization error"),
                Some(format!("{err}")),
            )),
        }
    }

    let output = Output {
        implementation: Implementation {
            name: "moxml-rs",
            version: "0.1.27",
        },
        results,
    };
    let json = serde_json::to_string_pretty(&output).expect("serialize output");
    fs::write(&args[2], format!("{json}\n")).expect("write output");
}
