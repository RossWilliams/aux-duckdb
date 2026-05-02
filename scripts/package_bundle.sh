#!/bin/sh

set -eu

if [ "$#" -ne 5 ]; then
    echo "usage: $0 <duckdb-version> <storage-engine> <ducklake-catalog> <data-backend> <platform>" >&2
    exit 1
fi

duckdb_version="$1"
storage_engine="$2"
ducklake_catalog="$3"
data_backend="$4"
platform="$5"

bundle_root="build/$platform"
duckdb_dir="$bundle_root/opt/duckdb"
artifact_dir="artifacts"
artifact_name="aux-duckdb-${storage_engine}-${ducklake_catalog}-${data_backend}-v${duckdb_version}-${platform}.tar.gz"

if [ ! -f "$duckdb_dir/duckdb.h" ]; then
    echo "missing $duckdb_dir/duckdb.h; run the build for $platform first" >&2
    exit 1
fi

has_shared_library=0
for library_path in "$duckdb_dir"/libduckdb.so* "$duckdb_dir"/libduckdb*.dylib; do
    if [ -f "$library_path" ]; then
        has_shared_library=1
        break
    fi
done

if [ "$has_shared_library" = "0" ]; then
    echo "missing DuckDB shared library in $duckdb_dir" >&2
    exit 1
fi

mkdir -p "$artifact_dir"
tar -C "$bundle_root" -czf "$artifact_dir/$artifact_name" opt/duckdb
shasum -a 256 "$artifact_dir/$artifact_name" > "$artifact_dir/$artifact_name.sha256"
printf '%s\n' "$artifact_dir/$artifact_name"
