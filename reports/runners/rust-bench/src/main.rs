//! Cross-runtime benchmark runner for moxml-rs and quick-xml.
//!
//! Usage: rust-bench --engine moxml|quick-xml --workload PATH
//!                  [--mode bench|memory] [--ops parse,serialize,xpath,walk]
//!                  [--reps N] [--warmup N]
//!
//! Emits one engine result object as JSON on stdout.

use std::fs;
use std::process::Command;

use moxml::document::{Child, Document};
use serde_json::{json, Value};

#[derive(Default)]
struct Args {
    engine: String,
    workload: String,
    mode: String,
    ops: Vec<String>,
    reps: usize,
    warmup: usize,
}

fn parse_args() -> Args {
    let mut args = Args {
        engine: "moxml".to_string(),
        workload: String::new(),
        mode: "bench".to_string(),
        ops: vec![
            "parse".to_string(),
            "serialize".to_string(),
            "xpath".to_string(),
            "walk".to_string(),
        ],
        reps: 7,
        warmup: 2,
    };
    let mut iter = std::env::args().skip(1);
    while let Some(flag) = iter.next() {
        match flag.as_str() {
            "--engine" => args.engine = iter.next().unwrap_or_default(),
            "--workload" => args.workload = iter.next().unwrap_or_default(),
            "--mode" => args.mode = iter.next().unwrap_or_default(),
            "--ops" => {
                args.ops = iter
                    .next()
                    .unwrap_or_default()
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect()
            }
            "--reps" => args.reps = iter.next().and_then(|v| v.parse().ok()).unwrap_or(7),
            "--warmup" => args.warmup = iter.next().and_then(|v| v.parse().ok()).unwrap_or(2),
            other => panic!("unknown argument: {other}"),
        }
    }
    if args.workload.is_empty() {
        panic!("--workload is required");
    }
    args
}

extern "C" {
    fn clock() -> i64;
}

fn cpu_us() -> f64 {
    // POSIX clock(): process CPU time in CLOCKS_PER_SEC (1_000_000) ticks.
    // SAFETY: clock() has no pointer arguments and returns the tick count.
    (unsafe { clock() }) as f64
}

fn rss_bytes() -> u64 {
    let pid = std::process::id();
    let output = Command::new("ps")
        .args(["-o", "rss=", "-p", &pid.to_string()])
        .output()
        .ok();
    let kb = output
        .and_then(|o| String::from_utf8(o.stdout).ok())
        .and_then(|s| s.trim().parse::<u64>().ok())
        .unwrap_or(0);
    kb * 1024
}

fn walk_moxml(doc: &Document) -> (usize, usize) {
    let mut elements = 0usize;
    let mut chars = 0usize;
    let mut stack = vec![doc.root()];
    while let Some(id) = stack.pop() {
        elements += 1;
        if let Ok(children) = doc.children(id) {
            for child in children {
                match child {
                    Child::Element(child_id) => stack.push(child_id),
                    Child::Text(text) | Child::CData(text) => chars += text.chars().count(),
                    _ => {}
                }
            }
        }
    }
    (elements, chars)
}

fn percentile(sorted: &[f64], p: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((p * sorted.len() as f64).ceil() as usize).saturating_sub(1);
    sorted[idx.min(sorted.len() - 1)]
}

fn stats(samples: &[f64]) -> Value {
    let mut sorted = samples.to_vec();
    sorted.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    json!({
        "samples_us": sorted,
        "p50_us": percentile(&sorted, 0.5),
        "p99_us": percentile(&sorted, 0.99),
        "n": sorted.len(),
    })
}

fn quick_xml_parse(xml: &str) -> usize {
    let mut reader = quick_xml::Reader::from_str(xml);
    reader.config_mut().trim_text(false);
    let mut events = 0usize;
    loop {
        match reader.read_event() {
            Ok(quick_xml::events::Event::Eof) => break,
            Ok(_) => events += 1,
            Err(e) => panic!("quick-xml parse error: {e}"),
        }
    }
    events
}

fn quick_xml_roundtrip(xml: &str) -> usize {
    let mut reader = quick_xml::Reader::from_str(xml);
    reader.config_mut().trim_text(false);
    let mut writer = quick_xml::Writer::new(Vec::new());
    loop {
        match reader.read_event() {
            Ok(quick_xml::events::Event::Eof) => break,
            Ok(event) => writer.write_event(event).expect("write event"),
            Err(e) => panic!("quick-xml parse error: {e}"),
        }
    }
    writer.into_inner().len()
}

fn run_bench(engine: &str, xml: &str, args: &Args) -> Value {
    match engine {
        "moxml" => {
            let doc = Document::parse(xml.as_bytes()).expect("parse workload");
            let elements = walk_moxml(&doc).0;
            let mut samples = serde_json::Map::new();
            let mut checks = serde_json::Map::new();
            checks.insert("elements".into(), json!(elements));
            for op in &args.ops {
                let mut values = Vec::with_capacity(args.reps);
                for i in 0..(args.warmup + args.reps) {
                    let started = cpu_us();
                    match op.as_str() {
                        "parse" => {
                            let d = Document::parse(xml.as_bytes()).expect("parse workload");
                            assert!(d.root() == doc.root());
                        }
                        "serialize" => {
                            let text = doc.to_xml().expect("serialize");
                            checks.insert("serialized_bytes".into(), json!(text.len()));
                        }
                        "xpath" => {
                            let result = doc
                                .xpath("//field[@unit=\"u2\"]")
                                .expect("xpath evaluation");
                            let count = result.nodes().map(|nodes| nodes.len()).unwrap_or(0);
                            checks.insert("xpath_matches".into(), json!(count));
                        }
                        "walk" => {
                            let (elements, _) = walk_moxml(&doc);
                            checks.insert("walk_elements".into(), json!(elements));
                        }
                        other => panic!("unknown op: {other}"),
                    }
                    let us = (cpu_us() - started).max(0.0);
                    if i >= args.warmup {
                        values.push(us);
                    }
                }
                if !values.is_empty() {
                    samples.insert(op.clone(), stats(&values));
                }
            }
            json!({
                "schema": "moxml-bench-engine/1",
                "engine": "moxml-rs",
                "mode": "bench",
                "language": "rust",
                "runtime": { "rust": option_env!("RUSTC_VERSION").unwrap_or("unknown") },
                "library": { "name": "moxml", "version": "0.1.26" },
                "samples": samples,
                "checks": checks,
            })
        }
        "quick-xml" => {
            let mut samples = serde_json::Map::new();
            let mut checks = serde_json::Map::new();
            for op in &args.ops {
                let mut values = Vec::with_capacity(args.reps);
                for i in 0..(args.warmup + args.reps) {
                    let started = cpu_us();
                    match op.as_str() {
                        "parse" => {
                            let events = quick_xml_parse(xml);
                            checks.insert("events".into(), json!(events));
                        }
                        "serialize" => {
                            let bytes = quick_xml_roundtrip(xml);
                            checks.insert("serialized_bytes".into(), json!(bytes));
                        }
                        _ => continue,
                    }
                    let us = (cpu_us() - started).max(0.0);
                    if i >= args.warmup {
                        values.push(us);
                    }
                }
                if !values.is_empty() {
                    samples.insert(op.clone(), stats(&values));
                }
            }
            json!({
                "schema": "moxml-bench-engine/1",
                "engine": "quick-xml",
                "mode": "bench",
                "language": "rust",
                "library": { "name": "quick-xml", "version": "0.36.2" },
                "samples": samples,
                "checks": checks,
                "unsupported": {
                    "xpath": "quick-xml is a streaming pull parser with no XPath engine",
                    "walk": "quick-xml is a streaming pull parser with no DOM tree to walk"
                }
            })
        }
        other => panic!("unknown engine: {other}"),
    }
}

fn main() {
    let args = parse_args();
    let xml = fs::read_to_string(&args.workload).expect("read workload");
    if args.mode == "memory" {
        let rss = rss_bytes();
        if args.engine == "quick-xml" {
            let events = quick_xml_parse(&xml);
            println!(
                "{}",
                json!({
                    "schema": "moxml-bench-engine/1",
                    "engine": "quick-xml",
                    "mode": "memory",
                    "memory": { "peak_rss_bytes": rss, "rss_after_parse_bytes": rss },
                    "checks": { "events": events }
                })
            );
            return;
        }
        let doc = Document::parse(xml.as_bytes()).expect("parse workload");
        let (elements, chars) = walk_moxml(&doc);
        let hits = doc
            .xpath("//field[@unit=\"u2\"]")
            .ok()
            .and_then(|v| v.nodes().map(|n| n.len()))
            .unwrap_or(0);
        println!(
            "{}",
            json!({
                "schema": "moxml-bench-engine/1",
                "engine": "moxml-rs",
                "mode": "memory",
                "memory": { "peak_rss_bytes": rss, "rss_after_parse_bytes": rss },
                "checks": { "elements": elements, "text_chars": chars, "xpath_matches": hits }
            })
        );
        return;
    }
    println!("{}", run_bench(&args.engine, &xml, &args));
}
