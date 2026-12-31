//! Runs the RELAX NG test corpus against moxml-rs's RELAX NG face.
//!
//! Usage: rust-relaxng <manifest.json> <out.json>
//!
//! Each manifest group is one RELAX NG schema with its instance
//! documents; the instance's expected verdict is valid, invalid, or
//! schema_error (the schema itself must be rejected at compile time).

use std::fs;

use moxml::document::{Document, ParserPolicy};
use moxml::relaxng::Schema;
use serde::{Deserialize, Serialize};

const IMPLEMENTATION_VERSION: &str = "0.1.27";

#[derive(Deserialize)]
struct Manifest {
    groups: Vec<Group>,
}

#[derive(Deserialize)]
struct Group {
    #[allow(dead_code)]
    id: String,
    schema_path: Option<String>,
    schema_exists: bool,
    instances: Vec<Instance>,
}

#[derive(Deserialize)]
struct Instance {
    id: String,
    path: Option<String>,
    exists: bool,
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

fn compile_schema(group: &Group) -> Result<Schema, String> {
    if !group.schema_exists {
        return Err("schema file not found".into());
    }
    let Some(path) = group.schema_path.as_deref() else {
        return Err("schema path missing".into());
    };
    Schema::compile_file(path).map_err(|err| format!("{err}"))
}

fn validate_instance(
    schema: &Schema,
    policy: &ParserPolicy,
    instance: &Instance,
) -> ResultRow {
    let Some(path) = instance.path.as_deref() else {
        return row(&instance.id, "missing", None, Some("no path in manifest".into()));
    };
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) => return row(&instance.id, "missing", None, Some(err.to_string())),
    };
    let parsed = match Document::parse_with(&bytes, policy) {
        Ok(parsed) => parsed,
        Err(err) => {
            return row(
                &instance.id,
                "fail",
                Some("instance parse error"),
                Some(format!("{err}")),
            );
        }
    };
    let errors = match schema.validate_errors(&parsed) {
        Ok(errors) => errors,
        Err(err) => {
            return row(
                &instance.id,
                "fail",
                Some("validation error"),
                Some(format!("{err}")),
            );
        }
    };
    let actual_valid = errors.is_empty();
    let expected_valid = instance.expected.as_deref() == Some("valid");
    if actual_valid == expected_valid {
        row(&instance.id, "pass", None, None)
    } else if expected_valid {
        row(
            &instance.id,
            "fail",
            Some("expected valid, rejected"),
            errors.first().map(|error| error.formatted()),
        )
    } else {
        row(
            &instance.id,
            "fail",
            Some("expected invalid, accepted"),
            Some("accepted invalid instance".into()),
        )
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-relaxng <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");

    let policy = ParserPolicy {
        allow_doctype: true,
        ..ParserPolicy::default()
    };

    let mut results = Vec::new();
    for group in &manifest.groups {
        let compiled = compile_schema(group);
        let compile_error = compiled.as_ref().err().cloned();
        for instance in &group.instances {
            let Some(path) = instance.path.as_deref() else {
                results.push(row(&instance.id, "missing", None, Some("no path in manifest".into())));
                continue;
            };
            if !instance.exists || !std::path::Path::new(path).is_file() {
                results.push(row(
                    &instance.id,
                    "missing",
                    None,
                    Some("instance file not found".into()),
                ));
                continue;
            }
            match instance.expected.as_deref() {
                None => results.push(row(
                    &instance.id,
                    "not_scored",
                    None,
                    Some("no expected verdict in corpus".into()),
                )),
                Some("schema_error") => match &compile_error {
                    Some(_) => results.push(row(&instance.id, "pass", None, None)),
                    None => results.push(row(
                        &instance.id,
                        "fail",
                        Some("schema unexpectedly compiled"),
                        Some("schema compiled although the corpus expects rejection".into()),
                    )),
                },
                Some(_) => match (&compiled, &compile_error) {
                    (Ok(schema), None) => {
                        results.push(validate_instance(schema, &policy, instance))
                    }
                    (Err(_), Some(reason)) => results.push(row(
                        &instance.id,
                        "fail",
                        Some("schema compile failed"),
                        Some(reason.clone()),
                    )),
                    _ => {}
                },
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
