//! Runs the toml-test TOML 1.0 corpus against moxml-rs's TOML lane.
//!
//! Usage: rust-toml <manifest.json> <out.json>
//!
//! The runner drives the teptris engine (re-exported by moxml) in its
//! strict TOML 1.0 grammar mode. Valid documents are parsed and
//! compared semantically against the toml-test typed-JSON wire value
//! via the engine's own wire-shape emitter; invalid documents must be
//! rejected.

use std::fs;

use moxml::teptris::{Document, LoadOptions};
use serde::{Deserialize, Serialize};
use serde_json::Value;

const IMPLEMENTATION_VERSION: &str = "0.1.27";

#[derive(Deserialize)]
struct Manifest {
    tests: Vec<ManifestTest>,
}

#[derive(Deserialize)]
struct ManifestTest {
    id: String,
    kind: String,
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
    runtime: Runtime,
}

#[derive(Serialize)]
struct Runtime {
    engines: Engines,
}

#[derive(Serialize)]
struct Engines {
    yeptris: &'static str,
    teptris: &'static str,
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

fn is_typed_scalar(value: &Value) -> bool {
    let Some(obj) = value.as_object() else {
        return false;
    };
    obj.len() == 2
        && obj.get("type").and_then(Value::as_str).is_some()
        && obj.get("value").and_then(Value::as_str).is_some()
}

fn parse_float(text: &str) -> Option<f64> {
    match text {
        "nan" | "+nan" | "-nan" => Some(f64::NAN),
        "inf" | "+inf" => Some(f64::INFINITY),
        "-inf" => Some(f64::NEG_INFINITY),
        other => other.parse::<f64>().ok(),
    }
}

fn float_equal(left: f64, right: f64) -> bool {
    if left.is_nan() || right.is_nan() {
        return left.is_nan() && right.is_nan();
    }
    if left == 0.0 && right == 0.0 {
        return left.is_sign_negative() == right.is_sign_negative();
    }
    left == right
}

fn scalar_equal(actual: &Value, expected: &Value) -> bool {
    let (Some(actual_type), Some(expected_type)) = (
        actual.get("type").and_then(Value::as_str),
        expected.get("type").and_then(Value::as_str),
    ) else {
        return false;
    };
    if actual_type != expected_type {
        return false;
    }
    let (Some(left), Some(right)) = (
        actual.get("value").and_then(Value::as_str),
        expected.get("value").and_then(Value::as_str),
    ) else {
        return false;
    };
    match actual_type {
        "integer" => left.parse::<i64>().ok() == right.parse::<i64>().ok(),
        "float" => match (parse_float(left), parse_float(right)) {
            (Some(a), Some(b)) => float_equal(a, b),
            _ => false,
        },
        "datetime" | "datetime-local" => match (parse_datetime(left), parse_datetime(right)) {
            (Some(a), Some(b)) => a == b,
            _ => false,
        },
        "date-local" => match (parse_date(left), parse_date(right)) {
            (Some(a), Some(b)) => a == b,
            _ => false,
        },
        "time-local" => match (parse_time(left), parse_time(right)) {
            (Some(a), Some(b)) => a == b,
            _ => false,
        },
        _ => left == right,
    }
}

fn days_from_civil(year: i64, month: u32, day: u32) -> i64 {
    let year = if month <= 2 { year - 1 } else { year };
    let era = if year >= 0 { year } else { year - 399 } / 400;
    let yoe = year - era * 400;
    let month_index = if month > 2 { month - 3 } else { month + 9 } as i64;
    let doy = (153 * month_index + 2) / 5 + i64::from(day) - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

fn fraction_key(digits: Option<&str>) -> String {
    digits.unwrap_or("").trim_end_matches('0').to_string()
}

fn digits_at(text: &str, start: usize, len: usize) -> Option<u32> {
    text.get(start..start + len)?.parse().ok()
}

/// Parses `YYYY-MM-DDTHH:MM:SS[.frac][Z|±HH:MM]` (any offset normalised
/// away) into (seconds, fraction-without-trailing-zeros). toml-test
/// compares datetimes as instants, so ".6" and ".600" are equal.
fn parse_datetime(text: &str) -> Option<(i64, String)> {
    let text = text.trim();
    if text.len() < 19 || text.as_bytes().get(10) != Some(&b'T') {
        return None;
    }
    let year = text.get(0..4)?.parse::<i64>().ok()?;
    let month = digits_at(text, 5, 2)?;
    let day = digits_at(text, 8, 2)?;
    let hour = i64::from(digits_at(text, 11, 2)?);
    let minute = i64::from(digits_at(text, 14, 2)?);
    let second = i64::from(digits_at(text, 17, 2)?);
    let mut rest = text.get(19..)?;
    let fraction = if let Some(stripped) = rest.strip_prefix('.') {
        let count = stripped.bytes().take_while(u8::is_ascii_digit).count();
        rest = &stripped[count..];
        fraction_key(stripped.get(..count))
    } else {
        String::new()
    };
    let offset = if rest.is_empty() || rest == "Z" {
        0
    } else {
        if rest.len() != 6 || (rest.as_bytes()[0] != b'+' && rest.as_bytes()[0] != b'-') {
            return None;
        }
        let sign = if rest.starts_with('-') { -1 } else { 1 };
        let hours = i64::from(digits_at(rest, 1, 2)?);
        let minutes = i64::from(digits_at(rest, 4, 2)?);
        sign * (hours * 3600 + minutes * 60)
    };
    let seconds = days_from_civil(year, month, day) * 86_400 + hour * 3600 + minute * 60 + second
        - offset;
    Some((seconds, fraction))
}

fn parse_date(text: &str) -> Option<i64> {
    let text = text.trim();
    if text.len() != 10 {
        return None;
    }
    let year = text.get(0..4)?.parse::<i64>().ok()?;
    let month = digits_at(text, 5, 2)?;
    let day = digits_at(text, 8, 2)?;
    Some(days_from_civil(year, month, day))
}

fn parse_time(text: &str) -> Option<(i64, String)> {
    let text = text.trim();
    if text.len() < 8 {
        return None;
    }
    let hour = i64::from(digits_at(text, 0, 2)?);
    let minute = i64::from(digits_at(text, 3, 2)?);
    let second = i64::from(digits_at(text, 6, 2)?);
    let mut rest = text.get(8..)?;
    let fraction = if let Some(stripped) = rest.strip_prefix('.') {
        let count = stripped.bytes().take_while(u8::is_ascii_digit).count();
        rest = &stripped[count..];
        fraction_key(stripped.get(..count))
    } else {
        String::new()
    };
    if !rest.is_empty() {
        return None;
    }
    Some((hour * 3600 + minute * 60 + second, fraction))
}

/// Returns the first mismatch between the actual and expected wire
/// values as a short description, or None when equal.
fn mismatch(actual: &Value, expected: &Value, path: &str) -> Option<String> {
    if is_typed_scalar(expected) {
        if is_typed_scalar(actual) && scalar_equal(actual, expected) {
            return None;
        }
        let want = format!(
            "{} {:?}",
            expected.get("type").and_then(Value::as_str).unwrap_or("?"),
            expected.get("value").and_then(Value::as_str).unwrap_or("?")
        );
        let got = if is_typed_scalar(actual) {
            format!(
                "{} {:?}",
                actual.get("type").and_then(Value::as_str).unwrap_or("?"),
                actual.get("value").and_then(Value::as_str).unwrap_or("?")
            )
        } else {
            format!("{}", actual)
        };
        return Some(format!("{path}: expected {want}, got {got}"));
    }
    if let Some(expected_obj) = expected.as_object() {
        let Some(actual_obj) = actual.as_object() else {
            return Some(format!("{path}: expected a table"));
        };
        if is_typed_scalar(actual) {
            return Some(format!("{path}: expected a scalar, got a table"));
        }
        let mut keys: Vec<&String> = expected_obj.keys().chain(actual_obj.keys()).collect();
        keys.sort();
        keys.dedup();
        for key in keys {
            let child = format!("{path}.{key}");
            match (actual_obj.get(key), expected_obj.get(key)) {
                (None, Some(_)) => return Some(format!("{child}: missing")),
                (Some(_), None) => return Some(format!("{child}: unexpected")),
                (Some(a), Some(e)) => {
                    if let Some(found) = mismatch(a, e, &child) {
                        return Some(found);
                    }
                }
                (None, None) => {}
            }
        }
        return None;
    }
    if let Some(expected_arr) = expected.as_array() {
        let Some(actual_arr) = actual.as_array() else {
            return Some(format!("{path}: expected an array"));
        };
        if actual_arr.len() != expected_arr.len() {
            return Some(format!(
                "{path}: expected {} item(s), got {}",
                expected_arr.len(),
                actual_arr.len()
            ));
        }
        for (index, (a, e)) in actual_arr.iter().zip(expected_arr.iter()).enumerate() {
            if let Some(found) = mismatch(a, e, &format!("{path}[{index}]")) {
                return Some(found);
            }
        }
        return None;
    }
    Some(format!("{path}: unexpected expected value"))
}

fn run_valid(test: &ManifestTest, expected: &Value) -> ResultRow {
    let path = test.path.as_deref().unwrap_or_default();
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) => return row(&test.id, "missing", None, Some(err.to_string())),
    };
    let options = LoadOptions::strict_toml_1_0(true);
    let document = match Document::parse_with(&bytes, &options) {
        Ok(document) => document,
        Err(err) => {
            return row(&test.id, "fail", Some("parse error"), Some(format!("{err}")));
        }
    };
    let wire = match document.to_json_string() {
        Ok(wire) => wire,
        Err(err) => {
            return row(
                &test.id,
                "fail",
                Some("value conversion error"),
                Some(format!("{err}")),
            );
        }
    };
    let actual: Value = match serde_json::from_str(&wire) {
        Ok(actual) => actual,
        Err(err) => {
            return row(
                &test.id,
                "fail",
                Some("value conversion error"),
                Some(format!("emitted wire JSON did not parse: {err}")),
            );
        }
    };
    match mismatch(&actual, expected, "$") {
        None => row(&test.id, "pass", None, None),
        Some(reason) => row(&test.id, "fail", Some("value mismatch"), Some(reason)),
    }
}

fn run_invalid(test: &ManifestTest) -> ResultRow {
    let path = test.path.as_deref().unwrap_or_default();
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) => return row(&test.id, "missing", None, Some(err.to_string())),
    };
    let options = LoadOptions::strict_toml_1_0(true);
    match Document::parse_with(&bytes, &options) {
        Ok(_) => row(
            &test.id,
            "fail",
            Some("invalid accepted"),
            Some("accepted invalid TOML".into()),
        ),
        Err(_) => row(&test.id, "pass", None, None),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: rust-toml <manifest.json> <out.json>");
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
        if test.kind == "valid" {
            let expected_text = test.expected.as_deref().unwrap_or("null");
            let expected: Value = serde_json::from_str(expected_text).expect("parse expected JSON");
            results.push(run_valid(test, &expected));
        } else {
            results.push(run_invalid(test));
        }
    }

    let output = Output {
        implementation: Implementation {
            name: "moxml-rs",
            version: IMPLEMENTATION_VERSION,
            runtime: Runtime {
                engines: Engines {
                    yeptris: moxml::yeptris::version(),
                    teptris: moxml::teptris::engine_version(),
                },
            },
        },
        results,
    };
    let json = serde_json::to_string_pretty(&output).expect("serialize output");
    fs::write(&args[2], format!("{json}\n")).expect("write output");
}
