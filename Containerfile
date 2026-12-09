# syntax=docker/dockerfile:1
# Asterisk on redhat/ubi9-minimal — multi-stage, parameterized (Podman/Docker)
#
# Stage 1 (build): toolchain + -devel + build from source (libsrtp + Asterisk)
# Stage 2 (runtime): only runtime libraries + copied binaries/modules
#
# Parameterized by build-args (see docker-bake / Makefile):
#   AST_VERSION    Asterisk version (e.g. 22.12.0, 20.22.0)
#   SIP_DRIVER     pjsip  -> chan_pjsip stack (Asterisk 21+; default)
#                  chan_sip -> legacy chan_sip (Asterisk <=20 only)
#   CODEC_AST_TAG  asterisk.hosting.lv build tag for g729/g723 (ast220, ast200, ...)
#   CODEC_VARIANT  CPU variant of the codec binaries (x86_64-core2-sse4, x86_64-core2)
#
# Examples:
#   podman build --format docker -t asterisk:22.12.0 .
#   podman build --format docker \
#     --build-arg AST_VERSION=20.22.0 --build-arg SIP_DRIVER=chan_sip \
#     --build-arg CODEC_AST_TAG=ast200 -t asterisk:20.22.0 .
#
# All exposed ports are > 1024 -> non-root image, no CAP_NET_BIND_SERVICE.

ARG UBI_IMAGE=registry.access.redhat.com/ubi9/ubi-minimal:9.9
ARG AST_VERSION=22.12.0
ARG SIP_DRIVER=pjsip
ARG CODEC_AST_TAG=ast220
ARG CODEC_VARIANT=x86_64-core2-sse4
ARG LIBSRTP_VERSION=2.5.0
ARG TINI_VERSION=v0.19.0
ARG PSQLODBC_VERSION=REL-17_00_0010

############################################################
# STAGE 1: build
############################################################
FROM ${UBI_IMAGE} AS build

ARG AST_VERSION
ARG SIP_DRIVER
ARG CODEC_AST_TAG
ARG CODEC_VARIANT
ARG LIBSRTP_VERSION
ARG TINI_VERSION
ARG PSQLODBC_VERSION

# Toolchain + build dependencies.
# CRB (codeready-builder) enabled for libedit-devel/etc; no EPEL.
# jansson-devel NOT installed -> we use --with-jansson-bundled.
# unixODBC-devel + libpq-devel are what make ./configure detect ODBC and
# PostgreSQL; without them the ODBC/pgsql modules are never built.
RUN microdnf upgrade -y --nodocs --setopt=install_weak_deps=0 \
    && microdnf install -y --nodocs --setopt=install_weak_deps=0 \
        --enablerepo=ubi-9-codeready-builder-rpms \
        gcc gcc-c++ make cmake autoconf automake libtool \
        pkgconf pkgconf-pkg-config \
        patch tar gzip xz bzip2 findutils which sed gawk file wget \
        shadow-utils xmlstarlet \
        openssl-devel libedit-devel libuuid-devel libxml2-devel \
        sqlite-devel ncurses-devel zlib-devel libcurl-devel \
        unixODBC-devel libpq-devel \
    && microdnf clean all && rm -rf /var/cache/*

# Static tini as PID1 (avoids an EPEL dependency at runtime)
RUN curl -fsSL -o /tini \
        "https://github.com/krallin/tini/releases/download/${TINI_VERSION}/tini-static" \
    && chmod +x /tini

# libsrtp from source. libdir=/usr/lib64 to match Asterisk; --enable-openssl
# for SRTP/DTLS. IMPORTANT: 'make shared_library' -> builds the .so (plain
# 'make' only builds the static libsrtp2.a; since it depends on libcrypto,
# Asterisk's ./configure link test would fail with the static lib alone).
WORKDIR /usr/src
RUN curl -fsSL "https://github.com/cisco/libsrtp/archive/refs/tags/v${LIBSRTP_VERSION}.tar.gz" \
        | tar xz \
    && cd "libsrtp-${LIBSRTP_VERSION}" \
    && ./configure --prefix=/usr --libdir=/usr/lib64 --enable-openssl \
    && make -j"$(nproc)" \
    && make -j"$(nproc)" shared_library \
    && make install \
    && ldconfig

# psqlodbc (PostgreSQL ODBC driver) from source. The RPM lives in the full RHEL
# AppStream, which UBI does not carry, so building it keeps the image free of
# EPEL/entitlement requirements — same reasoning as libsrtp above. Only the
# driver .so is needed at runtime; unixODBC (driver manager) loads it.
WORKDIR /usr/src
RUN curl -fsSL "https://github.com/postgresql-interfaces/psqlodbc/archive/refs/tags/${PSQLODBC_VERSION}.tar.gz" \
        | tar xz \
    && cd "psqlodbc-${PSQLODBC_VERSION}" \
    && ./bootstrap \
    && ./configure --prefix=/usr --libdir=/usr/lib64 --with-unixodbc \
    && make -j"$(nproc)" \
    && make install \
    && ldconfig

# Asterisk source
WORKDIR /usr/src
RUN curl -fsSL "https://downloads.asterisk.org/pub/telephony/asterisk/releases/asterisk-${AST_VERSION}.tar.gz" \
        | tar xz \
    && ln -s "/usr/src/asterisk-${AST_VERSION}" /usr/src/asterisk

WORKDIR /usr/src/asterisk-${AST_VERSION}

# configure: PJSIP bundled (includes TLS), jansson bundled, SSL/SRTP/crypto
RUN ./configure \
        --libdir=/usr/lib64 \
        --with-ssl=ssl \
        --with-srtp \
        --with-crypto \
        --with-jansson-bundled \
        --with-pjproject-bundled \
        --with-odbc \
        --with-postgres

# menuselect: keep defaults, toggle selectively.
# Common enables (RTP engine, SRTP, opus transcoder) are strict.
# The SIP driver is chosen by $SIP_DRIVER:
#   pjsip    -> enable chan_pjsip + res_pjsip stack
#   chan_sip -> enable legacy chan_sip, disable the whole pjsip stack
# ODBC/PostgreSQL modules are enabled tolerantly: they only exist once
# ./configure found unixODBC/libpq, and the set varies across versions.
# Disables of modules that may not exist in a given version are tolerant
# (menuselect aborts on unknown names), so we ignore "not found" per-item.
RUN set -eux; \
    make menuselect.makeopts; \
    menuselect/menuselect \
        --disable-category MENUSELECT_CEL \
        --enable res_rtp_asterisk --enable res_srtp --enable codec_opus \
        --disable BUILD_NATIVE \
        menuselect.makeopts; \
    for m in \
        res_odbc res_odbc_transaction res_config_odbc func_odbc \
        cdr_odbc cdr_adaptive_odbc cdr_pgsql res_config_pgsql; do \
        menuselect/menuselect --enable "$m" menuselect.makeopts \
            || echo "  (module unavailable in this version, skipped: $m)"; \
    done; \
    if [ "$SIP_DRIVER" = "chan_sip" ]; then \
        menuselect/menuselect --enable chan_sip menuselect.makeopts; \
        for d in chan_pjsip res_pjsip; do \
            menuselect/menuselect --disable "$d" menuselect.makeopts \
                || echo "  (not found, skipped: $d)"; \
        done; \
        menuselect/menuselect --enable app_macro menuselect.makeopts \
            || echo "  (app_macro unavailable in this version)"; \
    else \
        menuselect/menuselect \
            --enable chan_pjsip --enable res_pjsip \
            --enable res_pjsip_session --enable res_pjsip_sdp_rtp \
            menuselect.makeopts; \
    fi; \
    for m in \
        app_festival app_meetme format_mp3 app_getcpeid app_adsiprog \
        app_ivrdemo app_jack app_saycounted app_skel \
        cdr_radius cdr_tds cdr_sqlite3_custom \
        chan_audiosocket chan_ooh323 chan_mobile \
        pbx_ael pbx_dundi pbx_lua \
        res_calendar_ews res_calendar_exchange \
        res_mwi_external res_mwi_external_ami \
        res_config_ldap res_phoneprov res_pjsip_phoneprov_provider; do \
        menuselect/menuselect --disable "$m" menuselect.makeopts \
            || echo "  (module unavailable in this version, skipped: $m)"; \
    done

# codec_opus downloads an external binary during 'make install' -> needs network
RUN make -j"$(nproc)" \
    && make install DESTDIR=/staging \
    && make samples DESTDIR=/staging \
    && make install-logrotate DESTDIR=/staging

# Proprietary g729/g723 codecs, matching the Asterisk major (CODEC_AST_TAG).
# External loose modules (not built via menuselect). ABI is version-checked by
# Asterisk, so the tag MUST match the major (ast220 -> 22, ast200 -> 20).
RUN set -eux; \
    MODDIR=/staging/usr/lib64/asterisk/modules; \
    mkdir -p "$MODDIR"; \
    for c in g729 g723; do \
        curl -fsSL -o "$MODDIR/codec_${c}.so" \
            "http://asterisk.hosting.lv/bin/codec_${c}-${CODEC_AST_TAG}-gcc4-glibc-${CODEC_VARIANT}.so"; \
        chmod 644 "$MODDIR/codec_${c}.so"; \
    done

############################################################
# STAGE 2: runtime
############################################################
FROM ${UBI_IMAGE} AS runtime

ARG AST_VERSION
ARG SIP_DRIVER

LABEL org.opencontainers.image.title="asterisk-ubi9" \
      org.opencontainers.image.description="Asterisk ${AST_VERSION} (${SIP_DRIVER}, TLS/SRTP) on UBI9-minimal" \
      org.opencontainers.image.version="${AST_VERSION}" \
      org.opencontainers.image.source="https://github.com/lucasvirgilioo/asterisk-ubi9" \
      org.opencontainers.image.licenses="MIT"

# Runtime libraries only (jansson and pjproject are bundled/static in the core)
# unixODBC: ODBC driver manager, plus isql to debug a DSN.
# libpq: linked by cdr_pgsql/res_config_pgsql and by the psqlodbc driver.
# 'microdnf upgrade' first: the ubi-minimal base often lags behind the errata,
# and packages it already ships (ca-certificates, krb5-libs, openssl-libs,
# curl, pcre2, util-linux libs, ...) are otherwise never refreshed, which is
# what image scanners report as CRITICAL/HIGH CVEs.
RUN microdnf upgrade -y --nodocs --setopt=install_weak_deps=0 \
    && microdnf install -y --nodocs --setopt=install_weak_deps=0 \
        openssl-libs libedit libuuid libxml2 sqlite-libs \
        ncurses-libs libcurl-minimal tzdata shadow-utils \
        unixODBC libpq \
    && microdnf clean all && rm -rf /var/cache/*

# Fixed user/group (UID/GID 1000) to line up with host volume permissions
RUN groupadd -r -g 1000 asterisk \
    && useradd -r -u 1000 -g asterisk -d /var/lib/asterisk -s /sbin/nologin asterisk

# tini (PID1)
COPY --from=build /tini /usr/bin/tini

# Binaries, modules, sample configs and Asterisk core libs
COPY --from=build /staging/ /
# libsrtp built in the build stage
COPY --from=build /usr/lib64/libsrtp2.so* /usr/lib64/
# PostgreSQL ODBC driver built in the build stage (path used by odbcinst.ini)
COPY --from=build /usr/lib64/psqlodbcw.so /usr/lib64/

RUN ldconfig \
    && mkdir -p /var/run/asterisk /etc/asterisk/keys \
    && chown -R asterisk:asterisk \
        /etc/asterisk /var/lib/asterisk /var/spool/asterisk \
        /var/log/asterisk /var/run/asterisk /usr/lib64/asterisk

# Default configs for the selected SIP driver (overridden by a volume at runtime).
COPY --chown=asterisk:asterisk config/${SIP_DRIVER}/ /etc/asterisk/
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENV LANG=C.UTF-8 \
    TZ=UTC

# Documentation (with host networking EXPOSE is informational).
EXPOSE 10022/tcp 5038/tcp 5060/udp 5060/tcp 5061/tcp 5061/udp 10000-20000/udp

# core waitfullybooted: blocks until every module is loaded.
# Generous start-period: Asterisk takes a while to become "fully booted".
HEALTHCHECK --interval=30s --timeout=10s --start-period=60s --retries=3 \
    CMD asterisk -rx "core waitfullybooted" || exit 1

USER asterisk
ENTRYPOINT ["/usr/bin/tini", "--", "/entrypoint.sh"]
CMD ["-vvv"]
