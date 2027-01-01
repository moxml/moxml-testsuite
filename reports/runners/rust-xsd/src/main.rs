//! Runs the W3C XML Schema Test Suite (XSD 1.0 test sets) against the
//! moxml-rs XSD face.
//!
//! Usage: rust-xsd <manifest.json> <out.json>
//!
//! The harness resolves the catalogs and writes test groups: each group
//! has a schema test (one or more schema documents) and zero or more
//! instance tests. This runner compiles the schema set once per group,
//! validates every instance against it, and records pass/fail per
//! schemaTest and instanceTest against the catalog's expected validity.

use std::fs;
use std::path::{Path, PathBuf};

use moxml::document::{Document, ParserPolicy};
use moxml::xsd::Schema;
use serde::{Deserialize, Serialize};

const IMPLEMENTATION_VERSION: &str = "0.1.27";

#[derive(Deserialize)]
struct Manifest {
    #[serde(default)]
    schema_version: Option<String>,
    groups: Vec<Group>,
}

#[derive(Deserialize)]
struct Group {
    #[allow(dead_code)]
    id: String,
    schema_test: Option<SchemaTest>,
    instances: Vec<Instance>,
}

#[derive(Deserialize)]
struct SchemaTest {
    id: String,
    paths: Vec<Option<String>>,
    exists: bool,
    expected: Option<String>,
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
    kind: &'static str,
    status: &'static str,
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

fn row(id: &str, kind: &'static str, status: &'static str, reason: Option<String>) -> ResultRow {
    ResultRow {
        id: id.to_string(),
        kind,
        status,
        reason: reason.map(|r| truncate(&r, 240)),
    }
}

fn compile_schema(paths: &[PathBuf]) -> Result<Schema, moxml::document::Error> {
    if paths.len() == 1 {
        Schema::compile_file(&paths[0])
    } else {
        Schema::compile_set(paths)
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-xsd <manifest.json> <out.json>");
        std::process::exit(2);
    }

    let manifest_text = fs::read_to_string(&args[1]).expect("read manifest");
    let manifest: Manifest = serde_json::from_str(&manifest_text).expect("parse manifest");
    let version_label = manifest.schema_version.as_deref().unwrap_or("1.0");

    let policy = ParserPolicy {
        allow_doctype: true,
        ..ParserPolicy::default()
    };

    let mut results = Vec::new();

    for group in manifest.groups {
        let Some(schema_test) = group.schema_test.as_ref() else {
            for instance in &group.instances {
                results.push(row(
                    &instance.id,
                    "instance",
                    "not_scored",
                    Some("no schemaTest in group".into()),
                ));
            }
            continue;
        };

        let schema_expected = schema_test.expected.as_deref();
        let schema_paths: Vec<PathBuf> = schema_test
            .paths
            .iter()
            .map(|p| p.as_ref().map(PathBuf::from))
            .collect::<Option<Vec<PathBuf>>>()
            .unwrap_or_default();

        if !schema_test.exists
            || schema_paths.is_empty()
            || schema_test.paths.len() != schema_paths.len()
            || !schema_paths.iter().all(|p| p.is_file())
        {
            results.push(row(
                &schema_test.id,
                "schema",
                "missing",
                Some("schema document not found".into()),
            ));
            for instance in &group.instances {
                results.push(row(
                    &instance.id,
                    "instance",
                    "missing",
                    Some("schema document not found".into()),
                ));
            }
            continue;
        }

        if schema_expected.is_none() {
            results.push(row(
                &schema_test.id,
                "schema",
                "not_scored",
                Some(format!("no XSD {version_label} expectation in catalog").into()),
            ));
            for instance in &group.instances {
                results.push(row(
                    &instance.id,
                    "instance",
                    "not_scored",
                    Some("schema expectation not applicable".into()),
                ));
            }
            continue;
        }

        if schema_expected == Some("invalid") {
            match compile_schema(&schema_paths) {
                Err(_) => results.push(row(&schema_test.id, "schema", "pass", None)),
                Ok(_) => results.push(row(
                    &schema_test.id,
                    "schema",
                    "fail",
                    Some("schema unexpectedly accepted".into()),
                )),
            }
            for instance in &group.instances {
                results.push(row(
                    &instance.id,
                    "instance",
                    "not_applicable",
                    Some(format!("schema expected invalid under XSD {version_label}").into()),
                ));
            }
            continue;
        }

        // schema_expected == Some("valid")
        match compile_schema(&schema_paths) {
            Err(err) => {
                let reason = format!("schema compile failed: {err}");
                results.push(row(
                    &schema_test.id,
                    "schema",
                    "fail",
                    Some(reason.clone()),
                ));
                for instance in &group.instances {
                    if !instance.exists
                        || instance.path.as_deref().map_or(true, |p| !Path::new(p).is_file())
                    {
                        results.push(row(
                            &instance.id,
                            "instance",
                            "missing",
                            Some("instance document not found".into()),
                        ));
                    } else {
                        results.push(row(
                            &instance.id,
                            "instance",
                            "fail",
                            Some(reason.clone()),
                        ));
                    }
                }
            }
            Ok(schema) => {
                results.push(row(&schema_test.id, "schema", "pass", None));
                for instance in &group.instances {
                    let Some(path) = instance.path.as_deref() else {
                        results.push(row(
                            &instance.id,
                            "instance",
                            "missing",
                            Some("no path in catalog".into()),
                        ));
                        continue;
                    };
                    if !instance.exists || !Path::new(path).is_file() {
                        results.push(row(
                            &instance.id,
                            "instance",
                            "missing",
                            Some("instance document not found".into()),
                        ));
                        continue;
                    }
                    let Some(expected) = instance.expected.as_deref() else {
                        results.push(row(
                            &instance.id,
                            "instance",
                            "not_scored",
                            Some(format!("no XSD {version_label} expectation in catalog").into()),
                        ));
                        continue;
                    };

                    let bytes = match fs::read(path) {
                        Ok(bytes) => bytes,
                        Err(err) => {
                            results.push(row(
                                &instance.id,
                                "instance",
                                "fail",
                                Some(format!("instance read failed: {err}")),
                            ));
                            continue;
                        }
                    };
                    let doc = match Document::parse_with(&bytes, &policy) {
                        Ok(doc) => doc,
                        Err(err) => {
                            results.push(row(
                                &instance.id,
                                "instance",
                                "fail",
                                Some(format!("instance parse failed: {err}")),
                            ));
                            continue;
                        }
                    };
                    let errors = schema.validate(&doc);
                    let actual_valid = errors.is_empty();
                    let expected_valid = expected == "valid";
                    if actual_valid == expected_valid {
                        results.push(row(&instance.id, "instance", "pass", None));
                    } else if expected_valid {
                        let first = errors
                            .first()
                            .map(|e| e.message.clone())
                            .unwrap_or_else(|| "validation error".into());
                        results.push(row(
                            &instance.id,
                            "instance",
                            "fail",
                            Some(format!("expected valid, got invalid: {first}")),
                        ));
                    } else {
                        results.push(row(
                            &instance.id,
                            "instance",
                            "fail",
                            Some("expected invalid, got valid".into()),
                        ));
                    }
                }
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
