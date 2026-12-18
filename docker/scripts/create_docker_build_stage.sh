#! /usr/bin/bash

# Note: changes to here must be manually kept in sync with the workflow file,
# github.com/fdio/vpp/.github/workflows/periodic-build-docker-executor-image.yml,
# which is used to create the same docker-build.stage directory use in CI builds
set -euxo pipefail

OS_ARCH="$(uname -m)"
COVERITY_TOKEN=""
SCRATCH_DOCKER_BUILD="/scratch/docker-build"
DOCKER_BUILD_STAGE="/scratch/docker-build.stage"
DOT_GITHUB_DIR="$DOCKER_BUILD_STAGE/.github"
COVERITY_TARBALL="/tmp/coverity_tarball.tgz"
BLACK_DUCK_DIR="black-duck"
GHA_RUNNER_DIR="gha-runner"

rm -rf "$DOCKER_BUILD_STAGE"
mkdir -p "$DOCKER_BUILD_STAGE"
chmod 777 "$DOCKER_BUILD_STAGE"
cd "$DOCKER_BUILD_STAGE"
git clone https://github.com/FDio/.github.git
cp /tmp/Dockerfile.gha-runner .github/docker/gha-runner/Dockerfile
git clone https://github.com/FDio/vpp.git
git clone https://github.com/FDio/csit.git
if [ "$OS_ARCH" = "x86_64" ] ; then
    if [ -n "$COVERITY_TOKEN"  ] ; then
        wget https://scan.coverity.com/download/linux64 --post-data token="$COVERITY_TOKEN" -O "$COVERITY_TARBALL"
    fi
    if [ -f "$COVERITY_TARBALL" ] ; then
        mkdir -p "$DOCKER_BUILD_STAGE/$BLACK_DUCK_DIR"
        pushd "$DOCKER_BUILD_STAGE/$BLACK_DUCK_DIR"
        tar xvf "$COVERITY_TARBALL"
        popd
    elif [ -d "$SCRATCH_DOCKER_BUILD/$BLACK_DUCK_DIR" ]; then
        coverity_dir="$(find "$SCRATCH_DOCKER_BUILD/$BLACK_DUCK_DIR" -mindepth 1 -maxdepth 1 \
        -type d -name 'cov-analysis-linux*' -print -quit)"
        if [ -z "$coverity_dir" ] || [ ! -d "$coverity_dir/bin" ]; then
            echo "ERROR: Invalid Coverity tools directory in $SCRATCH_DOCKER_BUILD/$BLACK_DUCK_DIR!" >&2
            exit 1
        fi
        cp -a "$SCRATCH_DOCKER_BUILD/$BLACK_DUCK_DIR" "$DOCKER_BUILD_STAGE/$BLACK_DUCK_DIR"
    else
        echo "ERROR: Missing $SCRATCH_DOCKER_BUILD/$BLACK_DUCK_DIR directory!" >&2
        exit 1
    fi
fi
