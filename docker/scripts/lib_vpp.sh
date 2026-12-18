# lib_vpp.sh - Docker build script VPP library.
#              For import only.

# Copyright (c) 2024 Cisco and/or its affiliates.
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at:
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Don't import more than once.
if [ -n "$(alias lib_vpp_imported 2> /dev/null)" ] ; then
    return 0
fi
alias lib_vpp_imported=true

export DOT_GITHUB_DOCKER_SCRIPTS=${DOT_GITHUB_DOCKER_SCRIPTS:-"$(dirname "${BASH_SOURCE[0]}")"}
. "$DOT_GITHUB_DOCKER_SCRIPTS"/lib_common.sh


VPP_SUPPORTED_EXECUTOR_CLASSES="builder"
vpp_supported_executor_class() {
    if ! grep -q "${1:-}" <<< "$VPP_SUPPORTED_EXECUTOR_CLASSES"; then
        return 1
    fi
    return 0
}

make_vpp_hst() {
    local target=$1
    local branch=${2:-"master"}
    local branchname=${branch/\//_}
    local bld_log="$PROD_LOG_DIR"
    bld_log="${bld_log}/$FDIOTOOLS_IMAGENAME-$branchname"
    bld_log="${bld_log}-make_vpp_hst_${target}-bld.log"

    makefile_target="^${target}:"
    if ! grep "$makefile_target" test/hs-test/Makefile ; then
        echo "Make target '$target' does not exist for hs-test in VPP branch '$branch'!"
        return
    fi
    description="'make -C test/hs-test $target' in $(pwd) ($branch)"
    echo_log "    Starting  $description..."
    make -C test/hs-test "$target" 2>&1 | tee -a "$bld_log"
    git restore .
    echo_log "    Completed $description!"
}

make_vpp() {
    local target=$1
    local branch=${2:-"master"}
    local clean=${3:-"true"}
    local branchname=${branch/\//_}
    local bld_log="$PROD_LOG_DIR"
    if [ "$target" = "install-ext-deps" ] ; then
        if [ -d "$PROD_VPP_DL_CACHE_DIR" ] ; then
            mkdir -p "$PROD_ROOT_DOWNLOADS_DIR"
            cp -a "$PROD_VPP_DL_CACHE_DIR"/* "$PROD_ROOT_DOWNLOADS_DIR" || true
        fi
    fi
    bld_log="${bld_log}/$FDIOTOOLS_IMAGENAME-$branchname"
    bld_log="${bld_log}-make_vpp_${target}-bld.log"

    makefile_target="^${target}:"
    if ! grep "$makefile_target" Makefile ; then
        echo "Make target '$target' does not exist in VPP branch '$branch'!"
        return
    fi
    if [ "$clean" = "true" ] ; then
        git clean -qfdx
    fi
    description="'make UNATTENDED=yes $target' in $(pwd) ($branch)"
    echo_log -e "    Starting  $description..."
    make UNATTENDED=yes "$target" 2>&1 | tee -a "$bld_log"
    git restore .
    echo_log "    Completed $description!"
}

make_vpp_test() {
    local target=$1
    local branch=${2:-"master"}
    local branchname=${branch/\//_}
    local bld_log="$PROD_LOG_DIR"
    bld_log="${bld_log}/$FDIOTOOLS_IMAGENAME-$branchname"
    bld_log="${bld_log}-make_vpp_test_${target}-bld.log"

    makefile_target="^${target}:"
    if ! grep -e "$makefile_target" test/Makefile ; then
        echo "Make test target '$target' does not exist in VPP branch '$branch'!"
        return
    fi
    git clean -qfdx
    description="'make -C test $target' in $(pwd) ($branch)"
    echo_log "    Starting  $description..."
    make WS_ROOT="$PROD_VPP_DIR" BR="$PROD_VPP_DIR/build-root" \
         TEST_DIR="$PROD_VPP_DIR"/test -C test "$target" 2>&1 | tee -a "$bld_log"
    remove_pyc_files_and_pycache_dirs
    git restore .
    echo_log "    Completed $description!"
}

docker_build_setup_vpp() {
    if vpp_supported_executor_class "$EXECUTOR_CLASS" ; then
        rm -rf "$STAGE_VPP_DL_CACHE_DIR"
        mkdir -p "$STAGE_VPP_DL_CACHE_DIR"
        if [ "$OS_CODENAME" = "$COVERITY_OS_CODENAME" ] && [ "$OS_ARCH" = "$COVERITY_OS_ARCH" ] ; then
            local coverity_dir
            coverity_dir="$(find "$STAGE_BLACK_DUCK_DIR" -mindepth 1 -maxdepth 1 \
                -type d -name 'cov-analysis-linux*' -print -quit)"
            if [ -z "$coverity_dir" ] || [ ! -d "$coverity_dir/bin" ] ; then
                echo "ERROR: Invalid Coverity tools directory in $STAGE_BLACK_DUCK_DIR!" >&2
                exit 1
            fi
            export PROD_BLACK_DUCK_BIN="$PROD_BLACK_DUCK_DIR/$(basename "$coverity_dir")/bin"
        fi
        clean_git_repo "$STAGE_VPP_DIR"
    fi
}

# Branches must be listed in chronological order -- oldest stable branch
# first and master last.
declare -A VPP_BRANCHES
VPP_BRANCHES["debian-12"]="stable/2606 stable/2610 master"
VPP_BRANCHES["ubuntu-22.04"]="stable/2606 stable/2610 master"
VPP_BRANCHES["ubuntu-24.04"]="stable/2606 stable/2610 master"
VPP_BRANCHES["ubuntu-26.04"]="master"
export VPP_BRANCHES
