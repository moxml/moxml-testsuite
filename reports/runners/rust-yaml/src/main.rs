//! Runs the yaml-test-suite (data variant) against moxml-rs's YAML lane.
//!
//! Usage: rust-yaml <manifest.json> <out.json>
//!
//! The runner parses each document with the yeptris engine (re-exported
//! by moxml) under the YAML 1.2 core schema. A valid document must
//! parse and, where the data variant carries `in.json`, its data model
//! must equal the expected JSON documents; an invalid document must be
//! rejected.

use std::fs;

use moxml::yaml::{Mapping, Number, Value};
use serde::{Deserialize, Serialize};
use serde_json::Value as Json;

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
    expected_documents: Option<Vec<String>>,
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

fn to_json(value: &Value) -> Result<Json, String> {
    match value {
        Value::Null => Ok(Json::Null),
        Value::Bool(flag) => Ok(Json::Bool(*flag)),
        Value::Number(Number::I64(number)) => Ok(Json::from(*number)),
        Value::Number(Number::U64(number)) => Ok(Json::from(*number)),
        Value::Number(Number::F64(number)) => serde_json::Number::from_f64(*number)
            .map(Json::Number)
            .ok_or_else(|| "non-finite YAML float is not JSON-representable".to_string()),
        Value::String(text) => Ok(Json::String(text.clone())),
        Value::Sequence(items) => {
            let mut out = Vec::with_capacity(items.len());
            for item in items {
                out.push(to_json(item)?);
            }
            Ok(Json::Array(out))
        }
        Value::Mapping(mapping) => mapping_to_json(mapping),
        Value::Tagged(tagged) => to_json(&tagged.value),
    }
}

fn mapping_to_json(mapping: &Mapping) -> Result<Json, String> {
    let mut object = serde_json::Map::new();
    for (key, value) in &mapping.0 {
        let name = key_string(key)
            .ok_or_else(|| "non-string mapping key is not JSON-representable".to_string())?;
        object.insert(name, to_json(value)?);
    }
    Ok(Json::Object(object))
}

fn key_string(key: &Value) -> Option<String> {
    match key {
        Value::String(name) => Some(name.clone()),
        Value::Tagged(tagged) => key_string(&tagged.value),
        _ => None,
    }
}

fn number_equal(left: &serde_json::Number, right: &serde_json::Number) -> bool {
    if let (Some(a), Some(b)) = (left.as_i64(), right.as_i64()) {
        return a == b;
    }
    if let (Some(a), Some(b)) = (left.as_u64(), right.as_u64()) {
        return a == b;
    }
    match (left.as_f64(), right.as_f64()) {
        (Some(a), Some(b)) => (a.is_nan() && b.is_nan()) || a == b,
        _ => false,
    }
}

fn json_equal(left: &Json, right: &Json) -> bool {
    match (left, right) {
        (Json::Null, Json::Null) => true,
        (Json::Bool(a), Json::Bool(b)) => a == b,
        (Json::Number(a), Json::Number(b)) => number_equal(a, b),
        (Json::String(a), Json::String(b)) => a == b,
        (Json::Array(a), Json::Array(b)) => {
            a.len() == b.len() && a.iter().zip(b.iter()).all(|(x, y)| json_equal(x, y))
        }
        (Json::Object(a), Json::Object(b)) => {
            a.len() == b.len()
                && a.iter()
                    .all(|(key, value)| b.get(key).is_some_and(|other| json_equal(value, other)))
        }
        _ => false,
    }
}

fn parse_documents(bytes: &[u8]) -> Result<Vec<Value>, String> {
    moxml::yeptris::parse_stream(bytes).map_err(|err| format!("{err}"))
}

fn run_valid(test: &ManifestTest, roots: &[Value]) -> ResultRow {
    let Some(expected_documents) = &test.expected_documents else {
        return row(&test.id, "pass", None, None);
    };
    let mut actual = Vec::with_capacity(roots.len());
    for root in roots {
        match to_json(root) {
            Ok(value) => actual.push(value),
            Err(reason) => {
                return row(&test.id, "fail", Some("unrepresentable value"), Some(reason));
            }
        }
    }
    if actual.len() != expected_documents.len() {
        return row(
            &test.id,
            "fail",
            Some("tree mismatch"),
            Some(format!(
                "expected {} document(s), got {}",
                expected_documents.len(),
                actual.len()
            )),
        );
    }
    for (index, expected_text) in expected_documents.iter().enumerate() {
        let expected: Json = match serde_json::from_str(expected_text) {
            Ok(expected) => expected,
            Err(err) => {
                return row(
                    &test.id,
                    "fail",
                    Some("tree mismatch"),
                    Some(format!("expected document {} did not parse: {err}", index + 1)),
                );
            }
        };
        if !json_equal(&actual[index], &expected) {
            return row(
                &test.id,
                "fail",
                Some("tree mismatch"),
                Some(format!("document {} differs from in.json", index + 1)),
            );
        }
    }
    row(&test.id, "pass", None, None)
}

fn run_test(test: &ManifestTest) -> ResultRow {
    let path = test.path.as_deref().unwrap_or_default();
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) => return row(&test.id, "missing", None, Some(err.to_string())),
    };
    let parsed = parse_documents(&bytes);
    match (test.kind.as_str(), parsed) {
        ("valid", Ok(roots)) => run_valid(test, &roots),
        ("valid", Err(err)) => row(&test.id, "fail", Some("valid rejected"), Some(err)),
        ("invalid", Err(_)) => row(&test.id, "pass", None, None),
        ("invalid", Ok(_)) => row(
            &test.id,
            "fail",
            Some("invalid accepted"),
            Some("accepted invalid YAML".into()),
        ),
        _ => row(&test.id, "missing", None, Some("unknown test kind".into())),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-yaml <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let mut results = Vec::with_capacity(manifest.tests.len());
    for test in &manifest.tests {
        if test.path.as_deref().is_none_or(|path| !std::path::Path::new(path).is_file()) {
            results.push(row(&test.id, "missing", None, Some("file not found".into())));
            continue;
        }
        results.push(run_test(test));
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
