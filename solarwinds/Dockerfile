# syntax=docker/dockerfile:1.7
# Babelfish for PostgreSQL (our forks) for the SolarWinds Orion evaluation.
# Build with solarwinds/build.sh (it wires the engine repo in as the named
# context "engine"). Release-style: no --enable-cassert.

ARG UBUNTU=ubuntu:24.04

# ---- layer 1: toolchain and libraries (changes rarely) ----------------------
FROM ${UBUNTU} AS base
ENV DEBIAN_FRONTEND=noninteractive
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean && apt-get update && \
    apt-get install -y --no-install-recommends \
      build-essential g++ bison flex pkg-config ccache cmake make perl \
      openjdk-21-jre-headless ca-certificates wget unzip \
      uuid-dev libossp-uuid-dev libicu-dev libxml2-dev libssl-dev \
      python3-dev libpq-dev zlib1g-dev

# ---- layer 2: ANTLR 4.13.2 C++ runtime (cached independently) ---------------
FROM base AS antlr
RUN mkdir -p /opt/antlr-src && cd /opt/antlr-src && \
    (wget -q https://www.antlr.org/download/antlr4-cpp-runtime-4.13.2-source.zip -O rt.zip || \
     wget -q https://github.com/antlr/website-antlr4/raw/gh-pages/download/antlr4-cpp-runtime-4.13.2-source.zip -O rt.zip) && \
    unzip -q -d antlr4 rt.zip && cd antlr4 && mkdir build && cd build && \
    cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr/local \
      -DANTLR_BUILD_CPP_TESTS=OFF -DWITH_DEMO=False -DCMAKE_CXX_FLAGS="-w" && \
    make -j4 && make install && ldconfig

# ---- layer 3: the PostgreSQL engine fork + contrib --------------------------
FROM antlr AS engine-build
ENV CCACHE_DIR=/ccache CCACHE_MAXSIZE=5G PATH=/usr/lib/ccache:$PATH
COPY --from=engine . /src/postgres
WORKDIR /src/postgres
RUN --mount=type=cache,target=/ccache \
    ./configure --prefix=/opt/babelfish --without-readline --without-zlib \
      --with-libxml --with-uuid=ossp --with-icu --with-openssl \
      CFLAGS="-O2 -g" && \
    make -j4 && make install && \
    make -C contrib -j4 && make -C contrib install && \
    ccache -s | head -5

# ---- layer 4: the four babelfishpg_* extensions -----------------------------
FROM engine-build AS ext-build
ENV PG_CONFIG=/opt/babelfish/bin/pg_config PG_SRC=/src/postgres cmake=/usr/bin/cmake \
    PATH=/opt/babelfish/bin:/usr/lib/ccache:$PATH
COPY contrib /src/ext/contrib
WORKDIR /src/ext/contrib
# Each extension is its own layer and every step must fail the build: a plain
# "for ...; do make && make install; done" under set -e swallows failures.
RUN --mount=type=cache,target=/ccache \
    make -C babelfishpg_money -j4 && make -C babelfishpg_money install && \
    make -C babelfishpg_common -j4 && make -C babelfishpg_common install
# PG 18 removed HAVE_BIO_METH_NEW and HAVE_OPENSSL_INIT_SSL from pg_config.h
# (OpenSSL < 1.1 support is gone) but babelfishpg_tds still #ifdefs on them, so
# with --with-openssl it falls into the OpenSSL 1.0 branch and does not compile.
# Defining them here is a build workaround; see GAPS.md (tds.tls_build).
RUN --mount=type=cache,target=/ccache \
    make -C babelfishpg_tds -j4 COPT="-DHAVE_BIO_METH_NEW -DHAVE_OPENSSL_INIT_SSL" && \
    make -C babelfishpg_tds install
# ANTLR parser generation and compile first and alone: it is the memory hog, and
# the tsql objects do not declare a dependency on the generated headers.
RUN --mount=type=cache,target=/ccache \
    make -C babelfishpg_tsql antlr/libantlr_tsql.a
# g++ 13 (Ubuntu 24.04) flags ANTLR 4.13.2's own ParseTree.h with
# -Woverloaded-virtual under the tsql Makefile's -Werror; demote just that one.
RUN --mount=type=cache,target=/ccache \
    make -C babelfishpg_tsql -j2 CXX="g++ -Wno-error=overloaded-virtual" && \
    make -C babelfishpg_tsql install && \
    cp /usr/local/lib/libantlr4-runtime.so* /opt/babelfish/lib/ && \
    ls /opt/babelfish/lib/postgresql/ | grep -c babelfishpg_ && ccache -s | head -5

# ---- runtime ----------------------------------------------------------------
FROM ${UBUNTU} AS runtime
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      libicu74 libxml2 libssl3 libossp-uuid16 libstdc++6 ca-certificates \
      locales tzdata gosu openssl && \
    locale-gen en_US.UTF-8 && rm -rf /var/lib/apt/lists/* && \
    useradd -m -u 999 -s /bin/bash postgres && \
    mkdir -p /var/lib/babelfish && chown postgres /var/lib/babelfish
COPY --from=ext-build /opt/babelfish /opt/babelfish
ENV PATH=/opt/babelfish/bin:$PATH LD_LIBRARY_PATH=/opt/babelfish/lib PGDATA=/var/lib/babelfish/data
COPY solarwinds/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh
EXPOSE 1433 5432
VOLUME /var/lib/babelfish
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["postgres"]
