//! Runs JSONTestSuite's parsing corpus against moxml-rs's JSON lane.
//!
//! Usage: rust-json <manifest.json> <out.json>
//!
//! The runner parses each document with the yeptris JSON engine
//! (re-exported by moxml). y_* documents must be accepted, n_*
//! documents must be rejected; i_* documents are implementation-defined
//! and not scored. Input that is not valid UTF-8 is rejected (RFC 8259
//! JSON text is UTF-8).

use std::fs;

use serde::{Deserialize, Serialize};

const IMPLEMENTATION_VERSION: &str = "0.1.26";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    kind: String,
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
    runtime: Runtime,
}

#[derive(Serialize)]
struct Runtime {
    engines: Engines,
}

#[derive(Serialize)]
struct Engines {
    yeptris: &'static str,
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

fn parse_document(bytes: &[u8]) -> Result<(), String> {
    let text = std::str::from_utf8(bytes).map_err(|_| "input is not valid UTF-8".to_string())?;
    moxml::json::parse(text).map(|_| ()).map_err(|err| format!("{err}"))
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-json <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in &manifest.tests {
        let Some(path) = test.path.as_deref().filter(|path| std::path::Path::new(path).is_file()) else {
            results.push(row(&test.id, "missing", None, Some("file not found".into())));
            continue;
        };
        if test.kind == "undefined" {
            results.push(row(
                &test.id,
                "not_scored",
                None,
                Some("implementation-defined JSONTestSuite case (i_*)".into()),
            ));
            continue;
        }
        let bytes = match fs::read(path) {
            Ok(bytes) => bytes,
            Err(err) => {
                results.push(row(&test.id, "missing", None, Some(err.to_string())));
                continue;
            }
        };
        match parse_document(&bytes) {
            Ok(()) if test.kind == "accept" => results.push(row(&test.id, "pass", None, None)),
            Ok(()) => results.push(row(
                &test.id,
                "fail",
                Some("invalid accepted"),
                Some("accepted invalid JSON".into()),
            )),
            Err(err) if test.kind == "accept" => {
                results.push(row(&test.id, "fail", Some("valid rejected"), Some(err)))
            }
            Err(_) => results.push(row(&test.id, "pass", None, None)),
        }
    }

    let output = Output {
        implementation: Implementation {
            name: "moxml-rs",
            version: IMPLEMENTATION_VERSION,
            runtime: Runtime {
                engines: Engines {
                    yeptris: moxml::yeptris::version(),
                },
            },
        },
        results,
    };
    let json = serde_json::to_string_pretty(&output).expect("serialize output");
    fs::write(&args[2], format!("{json}\n")).expect("write output");
}
