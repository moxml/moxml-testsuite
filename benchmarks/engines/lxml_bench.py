#!/usr/bin/env python3
"""Benchmark baseline: lxml (XML parse/serialize/xpath/walk)."""

import argparse
import json
import os
import platform
import resource
import time

from lxml import etree


def rss_bytes():
    usage = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    # macOS reports bytes; Linux reports KiB.
    return usage if platform.system() == "Darwin" else usage * 1024


def walk(root):
    elements = 0
    chars = 0
    stack = [root]
    while stack:
        node = stack.pop()
        if node is None:
            continue
        elements += 1
        chars += len(node.text or "")
        for child in node:
            stack.append(child)
            chars += len(child.tail or "") if child.tail else 0
    return elements, chars


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--workload", required=True)
    parser.add_argument("--mode", default="bench", choices=["bench", "memory"])
    parser.add_argument("--ops", default="parse,serialize,xpath,walk")
    parser.add_argument("--reps", type=int, default=7)
    parser.add_argument("--warmup", type=int, default=2)
    args = parser.parse_args()

    with open(args.workload, "rb") as handle:
        xml = handle.read()
    parser_ = etree.XMLParser(no_network=True, resolve_entities=False)

    def parse(data=xml):
        root = etree.fromstring(data, parser_)
        return root.getroottree()

    if args.mode == "memory":
        tree = parse()
        hits = len(tree.xpath('//field[@unit="u2"]'))
        elements, chars = walk(tree.getroot())
        print(json.dumps({
            "schema": "moxml-bench-engine/1",
            "engine": "lxml",
            "mode": "memory",
            "memory": {"peak_rss_bytes": rss_bytes(), "rss_after_parse_bytes": rss_bytes()},
            "checks": {"elements": elements, "text_chars": chars, "xpath_matches": hits},
        }))
        return

    tree = parse()
    checks = {"elements": walk(tree.getroot())[0]}
    samples = {}
    for op in [o for o in args.ops.split(",") if o]:
        values = []
        for i in range(args.warmup + args.reps):
            t0 = time.process_time()
            if op == "parse":
                value = parse()
                assert value.getroot().tag == "catalog"
            elif op == "serialize":
                value = etree.tostring(tree, xml_declaration=False, encoding="unicode")
            elif op == "xpath":
                value = len(tree.xpath('//field[@unit="u2"]'))
            elif op == "walk":
                value = walk(tree.getroot())[0]
            else:
                continue
            t1 = time.process_time()
            if i >= args.warmup:
                values.append((t1 - t0) * 1_000_000)
            if op == "xpath":
                checks["xpath_matches"] = value
            elif op == "walk":
                checks["walk_elements"] = value
            elif op == "serialize":
                checks["serialized_bytes"] = len(value.encode("utf-8"))
        if values:
            samples[op] = values
    print(json.dumps({
        "schema": "moxml-bench-engine/1",
        "engine": "lxml",
        "mode": "bench",
        "language": "python",
        "runtime": {"python": platform.python_version()},
        "library": {"name": "lxml", "version": etree.__version__},
        "samples": samples,
        "checks": checks,
    }))


if __name__ == "__main__":
    main()
