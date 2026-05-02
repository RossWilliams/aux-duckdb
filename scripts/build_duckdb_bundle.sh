#!/bin/sh

set -eu

: "${DUCKDB_VERSION:?DUCKDB_VERSION must be set}"
: "${ANALYTICS_STORAGE_ENGINE:=ducklake}"
: "${ANALYTICS_DUCKLAKE_CATALOG:=postgres}"
: "${ANALYTICS_DATA_BACKEND:=s3}"
: "${DUCKDB_X86_64_CPU_BASELINE:=x86-64-v3}"
: "${DUCKDB_X86_64_CPU_TUNE:=haswell}"
: "${DUCKDB_INCLUDE_STATIC:=0}"
: "${DUCKDB_STRIP_BINARY:=1}"

duckdb_output_dir="${DUCKDB_OUTPUT_DIR:-/opt/duckdb}"
temp_root="${DUCKDB_BUILD_TEMP_DIR:-}"
if [ -z "$temp_root" ]; then
    temp_root="$(mktemp -d "${TMPDIR:-/tmp}/aux-duckdb.XXXXXX")"
    remove_temp_root=1
else
    mkdir -p "$temp_root"
    remove_temp_root=0
fi
duckdb_source_dir="${DUCKDB_SOURCE_DIR:-$temp_root/duckdb-src}"
duckdb_build_jobs="${DUCKDB_BUILD_JOBS:-}"
duckdb_archive_path="${DUCKDB_ARCHIVE_PATH:-$temp_root/duckdb-src.tar.gz}"
duckdb_build_generator="${DUCKDB_BUILD_GENERATOR:-}"
ducklake_source_dir=""
extension_config_path=""
extensions=""
cmake_vars="${CMAKE_VARS:-}"
duckdb_cflags="${CFLAGS:-}"
duckdb_cxxflags="${CXXFLAGS:-}"

cleanup_temp_files() {
    if [ "$remove_temp_root" = "1" ]; then
        rm -rf "$temp_root"
    else
        rm -rf "$duckdb_source_dir"
        rm -f "$duckdb_archive_path"
        if [ -n "$extension_config_path" ]; then
            rm -f "$extension_config_path"
        fi
        if [ -n "$ducklake_source_dir" ]; then
            rm -rf "$ducklake_source_dir"
        fi
    fi
}

require_command() {
    command_name="$1"
    install_hint="$2"
    if command -v "$command_name" >/dev/null 2>&1; then
        return
    fi

    echo "missing required command: $command_name" >&2
    echo "$install_hint" >&2
    exit 127
}

trap cleanup_temp_files EXIT

append_cpu_cmake_vars() {
    machine_arch="$(uname -m)"
    case "$machine_arch" in
        x86_64 | amd64)
            cpu_flags="-march=${DUCKDB_X86_64_CPU_BASELINE} -mtune=${DUCKDB_X86_64_CPU_TUNE}"
            duckdb_cflags="${duckdb_cflags:+$duckdb_cflags }${cpu_flags}"
            duckdb_cxxflags="${duckdb_cxxflags:+$duckdb_cxxflags }${cpu_flags}"
            ;;
    esac
}

download_with_retries() {
    url="$1"
    output_path="$2"
    temp_output_path="${output_path}.part"
    rm -f "$temp_output_path"
    curl \
        --fail \
        --location \
        --retry 8 \
        --retry-all-errors \
        --retry-delay 2 \
        --retry-max-time 240 \
        --connect-timeout 20 \
        --output "$temp_output_path" \
        "$url"
    mv "$temp_output_path" "$output_path"
}

append_openssl_cmake_vars() {
    if ! command -v pkg-config >/dev/null 2>&1; then
        return
    fi
    openssl_prefix="$(pkg-config --variable=prefix openssl 2>/dev/null || true)"
    openssl_include_dir="$(pkg-config --variable=includedir openssl 2>/dev/null || true)"
    openssl_lib_dir="$(pkg-config --variable=libdir openssl 2>/dev/null || true)"
    if [ -n "$openssl_prefix" ]; then
        cmake_vars="${cmake_vars} -DOPENSSL_ROOT_DIR=${openssl_prefix}"
    fi
    if [ -n "$openssl_include_dir" ]; then
        cmake_vars="${cmake_vars} -DOPENSSL_INCLUDE_DIR=${openssl_include_dir}"
    fi
    if [ -n "$openssl_lib_dir" ]; then
        if [ -f "${openssl_lib_dir}/libssl.so" ]; then
            cmake_vars="${cmake_vars} -DOPENSSL_SSL_LIBRARY=${openssl_lib_dir}/libssl.so"
        elif [ -f "${openssl_lib_dir}/libssl.dylib" ]; then
            cmake_vars="${cmake_vars} -DOPENSSL_SSL_LIBRARY=${openssl_lib_dir}/libssl.dylib"
        fi
        if [ -f "${openssl_lib_dir}/libcrypto.so" ]; then
            cmake_vars="${cmake_vars} -DOPENSSL_CRYPTO_LIBRARY=${openssl_lib_dir}/libcrypto.so"
        elif [ -f "${openssl_lib_dir}/libcrypto.dylib" ]; then
            cmake_vars="${cmake_vars} -DOPENSSL_CRYPTO_LIBRARY=${openssl_lib_dir}/libcrypto.dylib"
        fi
    fi
}

append_curl_cmake_vars() {
    if ! command -v pkg-config >/dev/null 2>&1; then
        return
    fi
    curl_include_dir="$(pkg-config --variable=includedir libcurl 2>/dev/null || true)"
    curl_lib_dir="$(pkg-config --variable=libdir libcurl 2>/dev/null || true)"
    if [ -n "$curl_include_dir" ]; then
        cmake_vars="${cmake_vars} -DCURL_INCLUDE_DIR=${curl_include_dir}"
    fi
    if [ -n "$curl_lib_dir" ]; then
        if [ -f "${curl_lib_dir}/libcurl.so" ]; then
            cmake_vars="${cmake_vars} -DCURL_LIBRARY=${curl_lib_dir}/libcurl.so"
        elif [ -f "${curl_lib_dir}/libcurl.dylib" ]; then
            cmake_vars="${cmake_vars} -DCURL_LIBRARY=${curl_lib_dir}/libcurl.dylib"
        fi
    fi
    curl_header="${curl_include_dir}/curl/curl.h"
    if [ -n "$curl_include_dir" ] && [ -f "$curl_header" ] \
        && ! grep -q "CURLSSLOPT_AUTO_CLIENT_CERT" "$curl_header"; then
        curl_compat_flag="-DCURLSSLOPT_AUTO_CLIENT_CERT=0"
        duckdb_cflags="${duckdb_cflags:+$duckdb_cflags }${curl_compat_flag}"
        duckdb_cxxflags="${duckdb_cxxflags:+$duckdb_cxxflags }${curl_compat_flag}"
    fi
}

if [ -z "$duckdb_build_jobs" ]; then
    duckdb_build_jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)"
fi

require_command cmake "Install build dependencies with: just setup"
require_command curl "Install build dependencies with: just setup"
require_command git "Install build dependencies with: just setup"
require_command make "Install Xcode Command Line Tools with: xcode-select --install"

if [ -z "$duckdb_build_generator" ] && command -v ninja >/dev/null 2>&1; then
    duckdb_build_generator="ninja"
fi

append_openssl_cmake_vars
append_curl_cmake_vars
append_cpu_cmake_vars
cmake_vars="${cmake_vars} -DCMAKE_C_COMPILER_LAUNCHER="
cmake_vars="${cmake_vars} -DCMAKE_CXX_COMPILER_LAUNCHER="

case "$ANALYTICS_STORAGE_ENGINE" in
    duckdb)
        ;;
    ducklake)
        extension_config_path="$temp_root/duckdb-extension-config.cmake"
        ducklake_source_dir="$temp_root/ducklake-src"
        rm -rf "$ducklake_source_dir"
        git clone https://github.com/duckdb/ducklake "$ducklake_source_dir"
        git -C "$ducklake_source_dir" checkout 7ea15644fd5f5ff42b86b8a703c14172acc7b8bd
        perl -0pi -e 's/return projection;/return std::move(projection);/' \
            "$ducklake_source_dir/src/functions/ducklake_flush_inlined_data.cpp"
        cat > "$extension_config_path" <<EOF
duckdb_extension_load(ducklake
    SOURCE_DIR $ducklake_source_dir
    INCLUDE_DIR $ducklake_source_dir/src/include
)
EOF
        case "$ANALYTICS_DUCKLAKE_CATALOG" in
            sqlite)
                cat >> "$extension_config_path" <<EOF
include("$duckdb_source_dir/.github/config/extensions/sqlite_scanner.cmake")
EOF
                ;;
            postgres)
                cat >> "$extension_config_path" <<EOF
include("$duckdb_source_dir/.github/config/extensions/postgres_scanner.cmake")
EOF
                ;;
            *)
                echo "unsupported ANALYTICS_DUCKLAKE_CATALOG: $ANALYTICS_DUCKLAKE_CATALOG" >&2
                exit 1
                ;;
        esac
        if [ "$ANALYTICS_DATA_BACKEND" = "s3" ]; then
            cat >> "$extension_config_path" <<EOF
include("$duckdb_source_dir/.github/config/extensions/httpfs.cmake")
EOF
        fi
        ;;
    *)
        echo "unsupported ANALYTICS_STORAGE_ENGINE: $ANALYTICS_STORAGE_ENGINE" >&2
        exit 1
        ;;
esac

rm -rf "$duckdb_source_dir"
mkdir -p "$duckdb_source_dir"
rm -f "$duckdb_archive_path"
download_with_retries \
    "https://codeload.github.com/duckdb/duckdb/tar.gz/refs/tags/v${DUCKDB_VERSION}" \
    "$duckdb_archive_path"
tar -xzf "$duckdb_archive_path" --strip-components=1 -C "$duckdb_source_dir"
cd "$duckdb_source_dir"

DISABLE_CPP_UNITTESTS=1 \
BUILD_JSON=1 \
DUCKDB_EXPLICIT_VERSION="v${DUCKDB_VERSION}" \
EXTENSION_CONFIGS="$extension_config_path" \
CORE_EXTENSIONS="$extensions" \
BUILD_EXTENSIONS="$extensions" \
CMAKE_VARS="$cmake_vars" \
CFLAGS="$duckdb_cflags" \
CXXFLAGS="$duckdb_cxxflags" \
GEN="$duckdb_build_generator" \
make -j "$duckdb_build_jobs" release

mkdir -p "$duckdb_output_dir"
if [ "$DUCKDB_INCLUDE_STATIC" = "1" ]; then
    cp build/release/src/libduckdb_static.a "$duckdb_output_dir/libduckdb_static.a"
fi
if ls build/release/src/libduckdb.so* >/dev/null 2>&1; then
    cp -a build/release/src/libduckdb.so* "$duckdb_output_dir"/
fi
if ls build/release/src/libduckdb*.dylib >/dev/null 2>&1; then
    cp -a build/release/src/libduckdb*.dylib "$duckdb_output_dir"/
fi
if [ "$DUCKDB_STRIP_BINARY" = "1" ] && command -v strip >/dev/null 2>&1; then
    find "$duckdb_output_dir" -maxdepth 1 -type f \( -name 'libduckdb.so*' -o -name 'libduckdb*.dylib' \) \
        -exec strip --strip-unneeded {} \; 2>/dev/null \
        || find "$duckdb_output_dir" -maxdepth 1 -type f \( -name 'libduckdb.so*' -o -name 'libduckdb*.dylib' \) \
            -exec strip -x {} \;
fi
cp src/include/duckdb.h "$duckdb_output_dir/duckdb.h"
