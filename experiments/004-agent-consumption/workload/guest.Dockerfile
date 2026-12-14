# Guest image for Varlock --sandbox=docker. Contains the probe toolchain,
# a checksum-verified GitHub CLI binary, and a checksum-verified Cursor Agent
# package. Image build happens on the trusted launcher before the sandbox starts.
FROM debian:bookworm-slim
COPY gh-pin.sh /tmp/gh-pin.sh
COPY cursor-pin.sh /tmp/cursor-pin.sh
COPY gh-wrapper.sh /tmp/gh-wrapper.sh
RUN apt-get update \
  && apt-get install -y --no-install-recommends bash ca-certificates curl python3 \
  && . /tmp/gh-pin.sh \
  && curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 300 \
    -o "/tmp/${GH_ARCHIVE}" \
    "${GH_RELEASE_BASE}/${GH_ARCHIVE}" \
  && curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 60 \
    -o "/tmp/${GH_CHECKSUMS}" \
    "${GH_RELEASE_BASE}/${GH_CHECKSUMS}" \
  && grep " ${GH_ARCHIVE}\$" "/tmp/${GH_CHECKSUMS}" | grep -q "^${GH_SHA256} " \
  && printf '%s  %s\n' "$GH_SHA256" "/tmp/${GH_ARCHIVE}" | sha256sum --check --status \
  && tar -xzf "/tmp/${GH_ARCHIVE}" -C /tmp \
  && mkdir -p /usr/local/libexec \
  && install -m 0755 "/tmp/gh_${GH_VERSION}_linux_amd64/bin/gh" /usr/local/libexec/varlock-gh \
  && install -m 0755 /tmp/gh-wrapper.sh /usr/local/bin/gh \
  && /usr/local/libexec/varlock-gh --version \
  && /usr/local/bin/gh --version \
  && . /tmp/cursor-pin.sh \
  && curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 300 \
    -A 'varlock-coder-v4' \
    -o "/tmp/${CURSOR_AGENT_ARCHIVE}" \
    "${CURSOR_AGENT_RELEASE_BASE}/${CURSOR_AGENT_ARCHIVE}" \
  && curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 60 \
    -A 'varlock-coder-v4' \
    -o "/tmp/${CURSOR_AGENT_ARCHIVE}.sha256" \
    "${CURSOR_AGENT_RELEASE_BASE}/${CURSOR_AGENT_ARCHIVE}.sha256" \
  && grep -q "^${CURSOR_AGENT_SHA256} " "/tmp/${CURSOR_AGENT_ARCHIVE}.sha256" \
  && printf '%s  %s\n' "$CURSOR_AGENT_SHA256" "/tmp/${CURSOR_AGENT_ARCHIVE}" | sha256sum --check --status \
  && mkdir -p /opt/cursor-agent \
  && tar -xzf "/tmp/${CURSOR_AGENT_ARCHIVE}" -C /opt/cursor-agent --strip-components=1 \
  && chmod 0755 /opt/cursor-agent/cursor-agent /opt/cursor-agent/node \
  && test -x /opt/cursor-agent/cursor-agent \
  && ln -sfn /opt/cursor-agent/cursor-agent /usr/local/bin/cursor-agent \
  && ln -sfn /opt/cursor-agent/cursor-agent /usr/local/bin/agent \
  && /usr/local/bin/cursor-agent --disable-auto-update --version \
  && rm -rf /tmp/gh-pin.sh /tmp/cursor-pin.sh /tmp/gh-wrapper.sh /tmp/gh_* /tmp/"${GH_ARCHIVE}" /tmp/"${GH_CHECKSUMS}" \
    /tmp/"${CURSOR_AGENT_ARCHIVE}" /tmp/"${CURSOR_AGENT_ARCHIVE}.sha256" /var/lib/apt/lists/*
