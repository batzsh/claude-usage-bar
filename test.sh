#!/bin/sh
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -o "$out/tests" $(ls Sources/*.swift | grep -v main.swift) Tests/main.swift
"$out/tests"
./Tests/install.sh
