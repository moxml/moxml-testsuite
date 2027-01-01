//! Runs html5lib encoding-sniffing vectors against moxml-rs's
//! byte-oriented `moxml::html_encoding::sniff`.
//!
//! Usage: rust-html-encoding <manifest.json> <out.json>

use std::fs;

use serde::{Deserialize, Serialize};

const IMPLEMENTATION_VERSION: &str = "0.1.27";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    data_hex: String,
    expected: String,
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
    got: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    expected: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    reason: Option<String>,
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn decode_hex(text: &str) -> Option<Vec<u8>> {
    let bytes = text.as_bytes();
    if bytes.len() % 2 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity(bytes.len() / 2);
    for pair in bytes.chunks(2) {
        let hi = hex_val(pair[0])?;
        let lo = hex_val(pair[1])?;
        out.push((hi << 4) | lo);
    }
    Some(out)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-html-encoding <manifest.json> <out.json>");
        std::process::exit(2);
    }
    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in manifest.tests {
        let Some(bytes) = decode_hex(&test.data_hex) else {
            results.push(ResultRow {
                id: test.id,
                status: "fail",
                got: None,
                expected: Some(test.expected),
                reason: Some("invalid data_hex".into()),
            });
            continue;
        };
        let got = moxml::html_encoding::sniff(&bytes, None);
        if got == test.expected {
            results.push(ResultRow {
                id: test.id,
                status: "pass",
                got: Some(got.to_string()),
                expected: None,
                reason: None,
            });
        } else {
            results.push(ResultRow {
                id: test.id,
                status: "fail",
                got: Some(got.to_string()),
                expected: Some(test.expected.clone()),
                reason: Some(format!("expected {}, got {got}", test.expected)),
            });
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
