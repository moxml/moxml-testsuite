//! Runs html5lib tokenizer vectors against moxml-rs's standalone
//! `moxml::html_tokenizer` event API.
//!
//! Usage: rust-tokenizer <manifest.json> <out.json>

use std::fs;

use moxml::html_tokenizer::{tokenize, HtmlToken};
use serde::{Deserialize, Serialize};
use serde_json::Value;

const IMPLEMENTATION_VERSION: &str = "0.1.25";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    state: String,
    input: String,
    expected: Vec<Value>,
    #[serde(default)]
    last_start_tag: Option<String>,
    #[serde(default)]
    double_escaped: bool,
    #[serde(default)]
    xml_coercion: bool,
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
}

/// Maps a UTF-16 surrogate code unit D800..DFFF to a private-use scalar
/// so doubleEscaped html5lib vectors can round-trip through Rust `char`
/// (which cannot hold lone surrogates). The mapping is a bijection and
/// only applied to test inputs/expectations by this runner.
const SURROGATE_BASE: u32 = 0xF0000;

fn surrogate_scalar(unit: u32) -> char {
    char::from_u32(SURROGATE_BASE + (unit - 0xD800)).expect("surrogate sentinel is a scalar")
}

fn scalar_to_surrogate(c: char) -> Option<u32> {
    let cp = c as u32;
    if (SURROGATE_BASE..SURROGATE_BASE + 0x800).contains(&cp) {
        Some(0xD800 + (cp - SURROGATE_BASE))
    } else {
        None
    }
}

/// Same unescaping as the Ruby runner: replaces literal `\uHHHH`
/// sequences with the corresponding character. Surrogates map to the
/// private sentinel so they remain representable in Rust strings.
fn unescape_double(value: &str) -> String {
    let chars: Vec<char> = value.chars().collect();
    let mut out = String::new();
    let mut i = 0usize;
    while i < chars.len() {
        if chars[i] == '\\'
            && i + 5 < chars.len()
            && chars[i + 1] == 'u'
            && chars[i + 2..i + 6].iter().all(|c| c.is_ascii_hexdigit())
        {
            let hex: String = chars[i + 2..i + 6].iter().collect();
            let cp = u32::from_str_radix(&hex, 16).unwrap_or(0xFFFD);
            let mapped = if (0xD800..=0xDFFF).contains(&cp) {
                surrogate_scalar(cp)
            } else {
                char::from_u32(cp).unwrap_or('\u{FFFD}')
            };
            out.push(mapped);
            i += 6;
        } else {
            out.push(chars[i]);
            i += 1;
        }
    }
    out
}

fn unescape_token(tokens: &[Value]) -> Vec<Value> {
    tokens
        .iter()
        .map(|token| {
            let Some(parts) = token.as_array() else {
                return token.clone();
            };
            Value::Array(
                parts
                    .iter()
                    .map(|part| match part {
                        Value::String(s) => Value::String(unescape_double(s)),
                        other => other.clone(),
                    })
                    .collect(),
            )
        })
        .collect()
}

fn token_to_value(token: &HtmlToken) -> Value {
    token.to_json()
}

fn printable(text: &str) -> String {
    let mut out = String::new();
    for c in text.chars() {
        if let Some(unit) = scalar_to_surrogate(c) {
            out.push_str(&format!("\\u{unit:04X}"));
        } else {
            out.push(c);
        }
    }
    out
}

fn printable_json(value: &Value) -> String {
    match value {
        Value::String(s) => format!("{:?}", printable(s)),
        Value::Array(items) => format!(
            "[{}]",
            items
                .iter()
                .map(printable_json)
                .collect::<Vec<_>>()
                .join(", ")
        ),
        Value::Object(map) => format!(
            "{{{}}}",
            map.iter()
                .map(|(k, v)| format!("{:?}: {}", printable(k), printable_json(v)))
                .collect::<Vec<_>>()
                .join(", ")
        ),
        other => other.to_string(),
    }
}

fn tokens_for_test(test: &ManifestTest) -> Result<Vec<Value>, String> {
    let input = if test.double_escaped {
        unescape_double(&test.input)
    } else {
        test.input.clone()
    };
    let tokens = tokenize(
        &input,
        &test.state,
        test.last_start_tag.as_deref(),
        test.xml_coercion,
    )
    .map_err(|err| err.to_string())?;
    Ok(tokens.iter().map(token_to_value).collect())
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
        eprintln!("usage: rust-tokenizer <manifest.json> <out.json>");
        std::process::exit(2);
    }
    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in &manifest.tests {
        let expected = if test.double_escaped {
            unescape_token(&test.expected)
        } else {
            test.expected.clone()
        };
        match tokens_for_test(test) {
            Ok(got) => {
                if got == expected {
                    results.push(ResultRow {
                        id: test.id.clone(),
                        status: "pass",
                        reason: None,
                    });
                } else {
                    let expected_text: Vec<Value> = expected.clone();
                    let reason = format!(
                        "expected {}, got {}",
                        printable_json(&Value::Array(expected_text)),
                        printable_json(&Value::Array(got))
                    );
                    results.push(ResultRow {
                        id: test.id.clone(),
                        status: "fail",
                        reason: Some(truncate(&reason, 4000)),
                    });
                }
            }
            Err(err) => results.push(ResultRow {
                id: test.id.clone(),
                status: "fail",
                reason: Some(truncate(&err, 4000)),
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
