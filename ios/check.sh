#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
flags=(-swift-version 5 -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/build/modules" -parse-as-library)
swiftc "${flags[@]}" -typecheck Fluxline/Core/*.swift Fluxline/Views/*.swift Fluxline/*.swift
swiftc "${flags[@]}" Fluxline/Core/*.swift Fluxline/Session.swift Tests/Authentication.swift -o build/Authentication
build/Authentication
swiftc "${flags[@]}" Fluxline/Core/*.swift Tests/Integration.swift -o build/Integration
cargo build --locked --release --manifest-path ../Cargo.toml
build/Integration "$@"
