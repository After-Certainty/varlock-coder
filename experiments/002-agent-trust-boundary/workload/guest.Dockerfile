# Guest image for Varlock --sandbox=docker. Contains only the probe toolchain.
FROM debian:bookworm-slim
RUN apt-get update \
  && apt-get install -y --no-install-recommends bash ca-certificates curl python3 \
  && rm -rf /var/lib/apt/lists/*
