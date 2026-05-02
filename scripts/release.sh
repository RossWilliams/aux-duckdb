#!/bin/sh

set -eu

if [ "$#" -ne 4 ]; then
    echo "usage: $0 <duckdb-version> <storage-engine> <ducklake-catalog> <data-backend>" >&2
    exit 1
fi

duckdb_version="$1"
storage_engine="$2"
ducklake_catalog="$3"
data_backend="$4"
tag="duckdb-v${duckdb_version}"

if ! command -v gh >/dev/null 2>&1; then
    echo "gh is required to create GitHub releases" >&2
    exit 1
fi

for platform in linux-amd64 linux-arm64 macos-arm64; do
    scripts/package_bundle.sh "$duckdb_version" "$storage_engine" "$ducklake_catalog" "$data_backend" "$platform" >/dev/null
done

if gh release view "$tag" >/dev/null 2>&1; then
    gh release upload "$tag" artifacts/* --clobber
else
    gh release create "$tag" artifacts/* \
        --title "DuckDB ${duckdb_version}" \
        --notes "Prebuilt DuckDB ${duckdb_version} bundles for AuxFn."
fi

