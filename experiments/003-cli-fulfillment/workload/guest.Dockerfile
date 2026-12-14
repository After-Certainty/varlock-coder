# Guest image for Varlock --sandbox=docker. Contains the probe toolchain and a
# checksum-verified GitHub CLI binary. Image build happens on the trusted
# launcher before the sandbox starts.
FROM debian:bookworm-slim
COPY gh-pin.sh /tmp/gh-pin.sh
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
  && install -m 0755 "/tmp/gh_${GH_VERSION}_linux_amd64/bin/gh" /usr/local/bin/gh \
  && /usr/local/bin/gh --version \
  && rm -rf /tmp/gh-pin.sh /tmp/gh_* /tmp/"${GH_ARCHIVE}" /tmp/"${GH_CHECKSUMS}" /var/lib/apt/lists/*
