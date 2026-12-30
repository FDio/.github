#! /usr/bin/bash

# SPDX-FileCopyrightText: 2026 Rubicon Communications, LLC (Netgate).
# SPDX-License-Identifier: Apache-2.0
#
# Note: changes to here must be manually kept in sync with the workflow file,
# github.com/fdio/vpp/.github/workflows/periodic-build-docker-executor-image.yml,
# which is used to create the same docker-build.stage directory use in CI builds
set -euxo pipefail

OS_ARCH="$(uname -m)"
COVERITY_TOKEN=""
COVERITY_TARBALL="/tmp/coverity_tarball.tgz"
BLACK_DUCK_DIR="black-duck"
PROD_DOCKER_BUILD="/scratch/docker-build"
PROD_BLACK_DUCK_DIR="$PROD_DOCKER_BUILD/$BLACK_DUCK_DIR"
STAGE_DOCKER_BUILD="/scratch/docker-build.stage"
STAGE_BLACK_DUCK_DIR="$STAGE_DOCKER_BUILD/$BLACK_DUCK_DIR"

git_clone_with_retries() {
local attempt

for attempt in 1 2 3; do
  if git clone "$@"; then
    return 0
  fi
  if (( attempt < 3 )); then
    sleep $((attempt * 5))
  fi
done

echo "Clone failed after 3 attempts" >&2
exit 1
}

rm -rf "$STAGE_DOCKER_BUILD"
mkdir -p "$STAGE_DOCKER_BUILD"
chmod 777 "$STAGE_DOCKER_BUILD"
cd "$STAGE_DOCKER_BUILD"
git_clone_with_retries https://gerrit.fd.io/r/.github.git
git_clone_with_retries https://gerrit.fd.io/r/vpp.git
git_clone_with_retries https://gerrit.fd.io/r/csit.git

# TODO: Remove coverity tools installation once
# periodic-build-coverity-tools-image.yml is in prod
#
if [ "$OS_ARCH" = "x86_64" ] ; then
    if [ -n "$COVERITY_TOKEN"  ] ; then
        wget https://scan.coverity.com/download/linux64 --post-data token="$COVERITY_TOKEN" -O "$COVERITY_TARBALL"
    fi
    if [ -f "$COVERITY_TARBALL" ] ; then
        rm -rf "$STAGE_BLACK_DUCK_DIR"
        mkdir -p "$STAGE_BLACK_DUCK_DIR"
        pushd "$STAGE_BLACK_DUCK_DIR"
        tar xvf "$COVERITY_TARBALL"
        popd
    elif [ -d "$PROD_BLACK_DUCK_DIR" ]; then
        coverity_dir="$(find "$PROD_BLACK_DUCK_DIR" -mindepth 1 -maxdepth 1 \
        -type d -name 'cov-analysis-linux*' -print -quit)"
        if [ -z "$coverity_dir" ] || [ ! -d "$coverity_dir/bin" ]; then
            echo "ERROR: Invalid Coverity tools directory in $PROD_BLACK_DUCK_DIR!" >&2
            exit 1
        fi
        cp -a "$PROD_BLACK_DUCK_DIR" "$STAGE_BLACK_DUCK_DIR"
    else
        echo "ERROR: Missing $COVERITY_TARBALL and $PROD_BLACK_DUCK_DIR directory!" >&2
        exit 1
    fi
fi
