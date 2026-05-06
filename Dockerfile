# syntax=docker/dockerfile:1.6

# ------------------------------------------------------------
# Stage 1: build LSB from source
# ------------------------------------------------------------
# The build context is the LSB clone itself (this directory).
# To update LSB, run `git pull` on the host and rebuild.
FROM ubuntu:24.04 AS builder

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        cmake \
        git \
        ca-certificates \
        pkg-config \
        libluajit-5.1-dev \
        libzmq3-dev \
        libssl-dev \
        libcurl4-openssl-dev \
        libmariadb-dev \
        python3 \
        zlib1g-dev \
        binutils-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src/lsb
COPY . /src/lsb/

WORKDIR /src/lsb/build
RUN cmake -DCMAKE_BUILD_TYPE=Release .. \
    && make -j"$(nproc)"

# ------------------------------------------------------------
# Stage 2: slim runtime image
# ------------------------------------------------------------
FROM ubuntu:24.04 AS runtime

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        libluajit-5.1-2 \
        libzmq5 \
        libssl3 \
        libcurl4 \
        libmariadb3 \
        libmariadb-dev \
        python3 \
        python3-dev \
        python3-pip \
        gcc \
        git \
        mariadb-client \
        netcat-openbsd \
        ca-certificates \
        tini \
    && rm -rf /var/lib/apt/lists/*

# Override at build time via PUID/PGID build args or .env to match the host
# user that should own files written into ./data, ./logs, and ./settings.
ARG PUID=1000
ARG PGID=1000
RUN (getent group "${PGID}" >/dev/null || groupadd -g "${PGID}" lsb) && \
    useradd -m -u "${PUID}" -g "${PGID}" -s /bin/bash lsb

WORKDIR /srv/lsb

COPY --from=builder --chown=lsb:lsb /src/lsb/xi_connect    /srv/lsb/
COPY --from=builder --chown=lsb:lsb /src/lsb/xi_world      /srv/lsb/
COPY --from=builder --chown=lsb:lsb /src/lsb/xi_search     /srv/lsb/
COPY --from=builder --chown=lsb:lsb /src/lsb/xi_map        /srv/lsb/
COPY --from=builder --chown=lsb:lsb /src/lsb/scripts       /srv/lsb/scripts
COPY --from=builder --chown=lsb:lsb /src/lsb/sql           /srv/lsb/sql
COPY --from=builder --chown=lsb:lsb /src/lsb/tools         /srv/lsb/tools
COPY --from=builder --chown=lsb:lsb /src/lsb/modules       /srv/lsb/modules
COPY --from=builder --chown=lsb:lsb /src/lsb/res           /srv/lsb/res
COPY --from=builder --chown=lsb:lsb /src/lsb/navmeshes     /srv/lsb/navmeshes
COPY --from=builder --chown=lsb:lsb /src/lsb/settings      /srv/lsb/settings
# dbtool.py reads git history to determine which schema migrations have been applied
COPY --from=builder --chown=lsb:lsb /src/lsb/.git          /srv/lsb/.git

# Python deps for dbtool
RUN pip3 install --no-cache-dir --break-system-packages \
        -r /srv/lsb/tools/requirements.txt

COPY --chown=lsb:lsb start-lsb.sh /usr/local/bin/start-lsb.sh
RUN chmod +x /usr/local/bin/start-lsb.sh

RUN mkdir -p /srv/lsb/log /srv/lsb/state \
    && chown -R lsb: /srv/lsb/log /srv/lsb/state \
    && chown lsb: /srv/lsb

# Mark the repo as safe for the lsb user (preempts git's "dubious ownership" check)
RUN git config --system --add safe.directory /srv/lsb

USER lsb

ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["/usr/local/bin/start-lsb.sh"]
