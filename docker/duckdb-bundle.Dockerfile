# syntax=docker/dockerfile:1.7

FROM registry.access.redhat.com/ubi9/ubi:latest AS builder

ARG DUCKDB_VERSION=1.5.2
ARG DUCKDB_BUILD_JOBS
ARG ANALYTICS_STORAGE_ENGINE=ducklake
ARG ANALYTICS_DUCKLAKE_CATALOG=postgres
ARG ANALYTICS_DATA_BACKEND=s3
ARG DUCKDB_X86_64_CPU_BASELINE=x86-64-v3
ARG DUCKDB_X86_64_CPU_TUNE=haswell
ARG DUCKDB_INCLUDE_STATIC=0
ARG DUCKDB_STRIP_BINARY=1

RUN dnf install -y --allowerasing \
        cmake \
        curl \
        libcurl-devel \
        diffutils \
        findutils \
        gcc \
        gcc-c++ \
        git \
        gzip \
        make \
        ninja-build \
        openssl-devel \
        patch \
        perl \
        pkgconf-pkg-config \
        tar \
        unzip \
        which \
    && dnf clean all \
    && rm -rf /var/cache/dnf

WORKDIR /workspace

COPY --chmod=755 scripts/build_duckdb_bundle.sh /usr/local/bin/build_duckdb_bundle.sh

ENV DUCKDB_OUTPUT_DIR=/out/opt/duckdb
ENV DUCKDB_X86_64_CPU_BASELINE=${DUCKDB_X86_64_CPU_BASELINE}
ENV DUCKDB_X86_64_CPU_TUNE=${DUCKDB_X86_64_CPU_TUNE}
ENV DUCKDB_INCLUDE_STATIC=${DUCKDB_INCLUDE_STATIC}
ENV DUCKDB_STRIP_BINARY=${DUCKDB_STRIP_BINARY}

RUN build_duckdb_bundle.sh

FROM scratch AS export
COPY --from=builder /out/ /
