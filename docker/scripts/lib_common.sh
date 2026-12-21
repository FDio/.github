# lib_common.sh - Docker build script common library.
#                 For import only.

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
if [ -n "$(alias lib_common_imported 2> /dev/null)" ] ; then
    return 0
fi
alias lib_common_imported="true"

export DOT_GITHUB_DOCKER_SCRIPTS=${DOT_GITHUB_DOCKER_SCRIPTS:-"$(dirname $BASH_SOURCE)"}
export DOT_GITHUB_DIR=${DOT_GITHUB_DIR:-"$(dirname $(dirname $DOT_GITHUB_DOCKER_SCRIPTS))"}

must_be_run_as_root_or_docker_group() {
    set_opts="$-"
    set +e # disable exit on errors

    # test if the user is root or id is in the 'docker' group
    if [ "${EUID:-$(id -u)}" -eq "0" ] || grep -q "docker" <<< "$(id)" ; then
        grep -q e <<< "$set_opts" && set -e # re-enable exit on errors
    else
        set +x
        echo -e "\nERROR: Must be run as root or '$USER' must be in the group 'docker'!"
        if [ -n "$(declare -f usage)" ] ; then
            usage
        fi
        grep -q e <<< "$set_opts" && set -e # re-enable exit on errors
        exit 1
    fi
}

must_be_run_in_docker_build() {
    if [ -z "$(alias running_in_docker_build 2> /dev/null)" ] ; then
        set +x
        echo -e "\nERROR: $(basename $0) must be run in 'docker build'\n"
        exit 1
    fi
}

echo_log() {
    if [ "$#" -eq "0" ] ; then
        if [ -z "$(alias running_in_docker_build 2> /dev/null)" ] ; then
            echo
        else
            echo | tee -a "$FDIOTOOLS_IMAGE_BUILD_LOG" 1>&2
        fi
        return 0
    fi

    local echo_opts=""
    case "$1" in
        -[en])
            echo_opts="$1 "
            shift
            ;;
    esac
    if [ -z "$(alias running_in_docker_build 2> /dev/null)" ] ; then
        echo ${echo_opts}"####> $@"
    else
        echo ${echo_opts}"####> $(date -u): $@" | tee -a $FDIOTOOLS_IMAGE_BUILD_LOG 1>&2
    fi
}

dump_echo_log() {
    [ -z "$(alias running_in_docker_build 2> /dev/null)" ] && return 0
    echo -e "\n\n####> $(date -u) Build log ($FDIOTOOLS_IMAGE_BUILD_LOG):"
    cat "$FDIOTOOLS_IMAGE_BUILD_LOG" || true
}

do_git_config() {
    if [ "$#" -ne "1" ] ; then
        echo_log "ERROR: do_git_config(): Invalid number of arguments ($#)!"
        return 1
    fi
    cd "$PROD_DOCKER_BUILD/$1"

    # Add user to git config so git commands don't fail
    local git_config_list="$(git config -l)"
    if [ -z "$(grep 'user\.email' <<<$git_config_list)" ] ; then
        git config user.email "ci-management-dev@lists.fd.io"
    fi
    if [ -z "$(grep 'user\.name' <<<$git_config_list)" ] ; then
        git config user.name  "ci-management"
    fi
}

do_git_branch() {
    local branch="$1"

    echo_log "  Checking out '$branch' in $(pwd)"
    if [ -n "$(git branch | grep $branch)" ] ; then
        git checkout "$branch"
    else
        git checkout -b "$branch" --track "origin/$branch"
    fi
    git pull -q
    echo_log -e "  'git log --oneline | head':\n----- %< -----\n$(git log --oneline | head)\n----- %< -----"
}

do_docker_login() {
    local docker_login_script="/scratch/nomad/.docker-ro/dlogin.sh"
    if [ -x "$docker_login_script" ] ; then
        $docker_login_script
    fi
}

clean_git_repo() {
    pushd "$1" >& /dev/null
    git clean -qfdx
    git checkout -q master
    git pull -q
    popd >& /dev/null
}

remove_pyc_files_and_pycache_dirs() {
    find . -type f -name '*.pyc' -exec rm -f {} \; 2>/dev/null || true
    find . -type d -name __pycache__ -exec echo -n "Removing " \; \
         -print -exec rm -rf {} \; 2>/dev/null || true
}

# OS type variables
export OS_ID="$(grep '^ID=' /etc/os-release | cut -d= -f2 | sed -e 's/\"//g')"
export OS_VERSION_ID="$(grep '^VERSION_ID=' /etc/os-release | cut -d= -f2 | sed -e 's/\"//g')"
export OS_CODENAME="$(grep 'VERSION_CODENAME=' /etc/os-release | cut -d= -f2)"
export OS_NAME="${OS_ID}-${OS_VERSION_ID}"
export OS_ARCH="$(uname -m)"

# UV Container digests retrieved from https://github.com/astral-sh/uv/pkgs/container/uv
export UV_VERSION_X68_64="uv:0.14@sha256:5e83ebcb04b0fe28e3107164df56ad3aac19530f4bc9cb95a60ab5ccf82a929e"
export UV_VERSION_AARCH64="uv:0.14@sha256:87b9e2ccf4ce89f36c3f9496cfb3e35aebc42d7900b720a87b577fd5449ca048"

case "$OS_ARCH" in
    x86_64)
        export DEB_ARCH="amd64"
        export GHA_ARCH="x64"
        export UV_VERSION_DIGEST="$UV_VERSION_X68_64"
        ;;
    aarch64)
        export DEB_ARCH="arm64"
        export GHA_ARCH="arm64"
        export UV_VERSION_DIGEST="$UV_VERSION_AARCH64"
        ;;
    *)
        echo "ERROR: Unsupported OS architecture '$OS_ARCH'!"
        return 1
        ;;
esac

# Executor attribute variables
# Note: the role 'prod' is only applied and uploaded using the script
#       update_dockerhub_prod_tags.sh to avoid accidentally pushing
#       an untested docker image into production.
export EXECUTOR_ROLES="sandbox test"
export EXECUTOR_DEFAULT_CLASS="builder"
export EXECUTOR_CLASS=${EXECUTOR_CLASS:-"$EXECUTOR_DEFAULT_CLASS"}
export EXECUTOR_CLASS_ARCH="$EXECUTOR_DEFAULT_CLASS-$OS_ARCH"
export EXECUTOR_ARCHS="aarch64 x86_64"
declare -A EXECUTOR_CLASS_ARCH_OS_NAMES
EXECUTOR_CLASS_ARCH_OS_NAMES["builder-aarch64"]="ubuntu-22.04 ubuntu-24.04 ubuntu-26.04"
EXECUTOR_CLASS_ARCH_OS_NAMES["builder-x86_64"]="debian-12 ubuntu-22.04 ubuntu-24.04 ubuntu-26.04"
export EXECUTOR_CLASS_ARCH_OS_NAMES

executor_verify_image() {
    local docker_image="$1"
    if [ -n "$docker_image" ] ; then
        local lcl_images="$(docker image ls --format '{{.Repository}}:{{.Tag}}')"
        if grep -q "$docker_image" <<< "$lcl_images" || docker pull "$docker_image" ; then
            return 0
        fi
    fi
    return 1
}

executor_list_roles() {
    local set_opts="$-"
    set +u # disable undefined variable check
    local indent=${1:-"     "}
    grep -q u <<< "$set_opts" && set -u # re-enable undefined variable check

    for role in $EXECUTOR_ROLES ; do
        echo -e "${indent}$role"
    done
}

executor_verify_role() {
    for role in $EXECUTOR_ROLES ; do
        if [ "$role" = "$1" ] ; then
            return 0
        fi
    done
    return 1
}

executor_list_classes() {
    local set_opts="$-"
    set +u # disable undefined variable check
    local indent=${1:-"     "}
    grep -q u <<< "$set_opts" && set -u # re-enable undefined variable check

    for class in $EXECUTOR_CLASSES ; do
        echo -e "${indent}$class"
    done
}

executor_verify_class() {
    for class in $EXECUTOR_CLASSES ; do
        if [ "$class" = "$1" ] ; then
            return 0
        fi
    done
    return 1
}

executor_list_os_names() {
    local set_opts="$-"
    set +u # disable undefined variable check
    local indent=${1:-"     "}
    grep -q u <<< "$set_opts" && set -u # re-enable undefined variable check

    echo
    echo "Valid executor OS names for class '$EXECUTOR_CLASS':"
    for os in ${EXECUTOR_CLASS_ARCH_OS_NAMES[$EXECUTOR_CLASS_ARCH]} ; do
        echo "${indent}$os"
    done | sort
}

executor_verify_os_name() {
    for os in ${EXECUTOR_CLASS_ARCH_OS_NAMES[$EXECUTOR_CLASS_ARCH]} ; do
        if [ "$os" = "$1" ] ; then
            return 0
        fi
    done
    return 1
}

# Docker variables
export DOCKER_DATE=${DOCKER_DATE:-"$(date -u +%Y_%m_%d_%H%M%S_UTC)"}
export PROD_DOCKER_BUILD="/scratch/docker-build"
export PROD_GHA_RUNNER_DIR="$PROD_DOCKER_BUILD"/gha-runner
export PROD_VPP_DIR="$PROD_DOCKER_BUILD"/vpp
export PROD_VPP_DL_CACHE_DIR="$PROD_DOCKER_BUILD"/vpp_ext_deps_downloads
export PROD_CSIT_DIR="$PROD_DOCKER_BUILD"/csit
export PROD_BLACK_DUCK_DIR="$PROD_DOCKER_BUILD/black-duck"
export PROD_DOT_GITHUB_DIR="$PROD_DOCKER_BUILD/.github"
export PROD_DOT_GITHUB_GHA_RUNNER_DIR="$PROD_DOT_GITHUB_DIR"/docker/gha-runner
export PROD_VENV_DIR="$PROD_DOCKER_BUILD"/venv
export PROD_ROOT_DOWNLOADS_DIR="/root/Downloads"
export STAGE_DOCKER_BUILD="/scratch/docker-build.stage"
export STAGE_VPP_DIR="$STAGE_DOCKER_BUILD"/vpp
export STAGE_VPP_DL_CACHE_DIR="$STAGE_DOCKER_BUILD"/vpp_ext_deps_downloads
export STAGE_CSIT_DIR="$STAGE_DOCKER_BUILD"/csit
export STAGE_DOT_GITHUB_DIR="$STAGE_DOCKER_BUILD"/.github
export STAGE_DOT_GITHUB_GHA_RUNNER_DIR="$STAGE_DOT_GITHUB_DIR"/docker/gha-runner
export STAGE_GHA_RUNNER_DIR="$STAGE_DOCKER_BUILD"/gha-runner
export DOCKERFILE="$STAGE_DOCKER_BUILD"/Dockerfile
export DOCKERIGNOREFILE="$STAGE_DOCKER_BUILD"/.dockerignore
export DOCKERFILE_FROM=${DOCKERFILE_FROM:="${OS_ID}:${OS_VERSION_ID}"}
export DOCKER_TAG="$DOCKER_DATE-$OS_ARCH"
export DOCKER_GOLANG_VERSION="1.27.5"
export DOCKER_GHA_RUNNER_VERSION="2.339.0"

# Coverity OS variables
export COVERITY_OS_CODENAME="resolute"
export COVERITY_OS_ARCH="x86_64"

# Variables used in docker build environment
set_opts="$-"
set +u # disable undefined variable check
if [ -n "$FDIOTOOLS_IMAGE" ] ; then
    alias running_in_docker_build=true
    export PROD_LOG_DIR="$PROD_DOCKER_BUILD/logs"
    export FDIOTOOLS_IMAGENAME="$(echo $FDIOTOOLS_IMAGE | sed -e 's/:/-/' -e 's,/,_,g')"
    export FDIOTOOLS_IMAGE_BUILD_LOG="$PROD_LOG_DIR/$FDIOTOOLS_IMAGENAME.log"
    mkdir -p $PROD_LOG_DIR
fi
grep -q u <<< "$set_opts" && set -u # re-enable undefined variable check
