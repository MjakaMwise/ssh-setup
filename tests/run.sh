#!/usr/bin/env bash
# Runs all tests in a throw-away Docker container that has its own SSH server
# and no network, so nothing on this computer or on any server is touched.
#
#   tests/run.sh                                    on Debian 12
#   tests/run.sh --build-arg BASE=alpine:3.20       on another system
#
# Everything after run.sh is handed to "docker build".

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

docker build --quiet --tag ssh-setup-test --file tests/Dockerfile "$@" . >/dev/null
exec docker run --rm --network none ssh-setup-test /opt/ssh-setup/tests/suite.sh
