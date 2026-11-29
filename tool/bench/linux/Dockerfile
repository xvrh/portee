# Where the Linux arm64 AOT binary and Verovio's wheel are measured.
FROM ubuntu:24.04
RUN apt-get update -qq \
 && apt-get install -qq -y --no-install-recommends python3 python3-venv ca-certificates >/dev/null \
 && python3 -m venv /venv \
 && /venv/bin/pip install -q verovio==6.4.1
