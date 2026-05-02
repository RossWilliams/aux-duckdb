set shell := ["bash", "-lc"]

duckdb_version := env_var_or_default("DUCKDB_VERSION", "1.5.2")
storage_engine := env_var_or_default("ANALYTICS_STORAGE_ENGINE", "ducklake")
ducklake_catalog := env_var_or_default("ANALYTICS_DUCKLAKE_CATALOG", "postgres")
data_backend := env_var_or_default("ANALYTICS_DATA_BACKEND", "s3")
x86_64_cpu_baseline := env_var_or_default("DUCKDB_X86_64_CPU_BASELINE", "x86-64-v3")
x86_64_cpu_tune := env_var_or_default("DUCKDB_X86_64_CPU_TUNE", "haswell")
include_static := env_var_or_default("DUCKDB_INCLUDE_STATIC", "0")

default:
    @just --list

setup:
    brew install cmake ninja pkg-config openssl curl git gh docker just

build-linux-amd64 version=duckdb_version:
    docker buildx build \
        --platform linux/amd64 \
        --build-arg DUCKDB_VERSION={{version}} \
        --build-arg ANALYTICS_STORAGE_ENGINE={{storage_engine}} \
        --build-arg ANALYTICS_DUCKLAKE_CATALOG={{ducklake_catalog}} \
        --build-arg ANALYTICS_DATA_BACKEND={{data_backend}} \
        --build-arg DUCKDB_X86_64_CPU_BASELINE={{x86_64_cpu_baseline}} \
        --build-arg DUCKDB_X86_64_CPU_TUNE={{x86_64_cpu_tune}} \
        --build-arg DUCKDB_INCLUDE_STATIC={{include_static}} \
        --output type=local,dest=build/linux-amd64 \
        -f docker/duckdb-bundle.Dockerfile .

build-linux-arm64 version=duckdb_version:
    docker buildx build \
        --platform linux/arm64 \
        --build-arg DUCKDB_VERSION={{version}} \
        --build-arg ANALYTICS_STORAGE_ENGINE={{storage_engine}} \
        --build-arg ANALYTICS_DUCKLAKE_CATALOG={{ducklake_catalog}} \
        --build-arg ANALYTICS_DATA_BACKEND={{data_backend}} \
        --build-arg DUCKDB_INCLUDE_STATIC={{include_static}} \
        --output type=local,dest=build/linux-arm64 \
        -f docker/duckdb-bundle.Dockerfile .

build-macos-arm64 version=duckdb_version:
    DUCKDB_VERSION={{version}} \
    ANALYTICS_STORAGE_ENGINE={{storage_engine}} \
    ANALYTICS_DUCKLAKE_CATALOG={{ducklake_catalog}} \
    ANALYTICS_DATA_BACKEND={{data_backend}} \
    DUCKDB_X86_64_CPU_BASELINE={{x86_64_cpu_baseline}} \
    DUCKDB_X86_64_CPU_TUNE={{x86_64_cpu_tune}} \
    DUCKDB_INCLUDE_STATIC={{include_static}} \
    DUCKDB_OUTPUT_DIR="$PWD/build/macos-arm64/opt/duckdb" \
    scripts/build_duckdb_bundle.sh

build-all version=duckdb_version:
    just build-linux-amd64 {{version}}
    just build-linux-arm64 {{version}}
    just build-macos-arm64 {{version}}

package platform version=duckdb_version:
    scripts/package_bundle.sh {{version}} {{storage_engine}} {{ducklake_catalog}} {{data_backend}} {{platform}}

package-all version=duckdb_version:
    just package linux-amd64 {{version}}
    just package linux-arm64 {{version}}
    just package macos-arm64 {{version}}

release version=duckdb_version:
    scripts/release.sh {{version}} {{storage_engine}} {{ducklake_catalog}} {{data_backend}}

clean:
    rm -rf build artifacts
