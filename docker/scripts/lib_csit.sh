# lib_csit.sh - Docker build script CSIT library.
#               For import only.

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
if [ -n "$(alias lib_csit_imported 2> /dev/null)" ] ; then
    return 0
fi
alias lib_csit_imported=true

export DOT_GITHUB_DOCKER_SCRIPTS="${DOT_GITHUB_DOCKER_SCRIPTS:-$(dirname ${BASH_SOURCE[0]})}"
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_common.sh"
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_apt.sh"

# Branches must be listed in chronological order -- oldest stable branch
# first and master last.
#
declare -A CSIT_VPP_BRANCHES
CSIT_VPP_BRANCHES["ubuntu-24.04"]="stable/2606 stable/2610 master"
CSIT_VPP_BRANCHES["ubuntu-26.04"]="master"
export CSIT_VPP_BRANCHES

# TODO: Remove 24.04 once the CSIT perf testbed upgrade is complete
csit_supported_os() {
    case "$1" in
        ubuntu-24.04|ubuntu-26.04) return 0 ;;
                   *) ;;
    esac
    return 1
}

csit_checkout_branch_for_vpp() {
    local vpp_branch="$1"
    local csit_dir="$PROD_CSIT_DIR"
    local csit_bash_function_dir="$csit_dir/resources/libraries/bash/function"

    # import checkout_csit_for_vpp() if not defined
    set +e && [ -z "$(declare -f checkout_csit_for_vpp)" ] \
        && source "$csit_bash_function_dir/branch.sh"
    CSIT_DIR="$csit_dir" checkout_csit_for_vpp "$vpp_branch"

    # shellcheck disable=SC2034,SC2063
    csit_branch="$(git branch | grep -e '^*' | mawk '{print $2}')"
}

csit_install_packages() {
    local branch="$1"
    local branchname
    branchname="$(echo $branch | sed -e 's,/,_,')"
    local csit_dir="$PROD_CSIT_DIR"
    local csit_ansible_dir="$csit_dir/fdio.infra.ansible"
    if [ ! -d "$csit_ansible_dir" ] ; then
        csit_ansible_dir="$csit_dir/resources/tools/testbed-setup/ansible"
    fi
    local bld_log="$PROD_LOG_DIR/$FDIOTOOLS_IMAGENAME"
    bld_log="${bld_log}-$branchname-csit_install_packages-bld.log"

    git clean -qfdx
    pip install pyyaml

    local exclude_roles="-e calibration -e kernel -e mellanox -e nomad -e consul -e aws -e vpp"
    [ "$OS_ARCH" = "aarch64" ] && exclude_roles="$exclude_roles -e iperf"

    # Not in double quotes to let bash remove newline characters
    local yaml_files
    yaml_files="$(grep -r packages_by $csit_ansible_dir | cut -d: -f1 | sort -u | grep -v $exclude_roles)"
    packages="$(dbld_csit_find_ansible_packages.py --$OS_ID --$OS_ARCH $yaml_files)"
    packages="${packages/jammy /}"
    packages="${packages/noble /}"
    packages="${packages/resolute /}"
    packages="${packages/libmbedcrypto1/libmbedcrypto3}"
    packages="${packages/libmbedtls10/libmbedtls12}"
    packages="$(echo ${packages//python\-/python3\-} | tr ' ' '\n' | sort -u | xargs)"

    if [ -n "$packages" ] ; then
        case "$OS_NAME" in
            ubuntu*)
                apt_install_packages "$packages" 2>&1 | tee -a "$bld_log"
                ;;
            debian*)
                apt_install_packages "$packages" 2>&1 | tee -a "$bld_log"
                ;;
            *)
                echo "Unsupported OS ($OS_ID): CSIT packages NOT INSTALLED!"
                ;;
        esac
    fi
}

csit_install_hugo() {
    local branch="$1"
    CSIT_DIR="$PROD_CSIT_DIR"

    if [ -f "$CSIT_DIR/VPP_REPO_URL" ] \
           && [ -f "$CSIT_DIR/requirements.txt" ]; then

        local branchname
        # use bash variable substitution to replace '/' with '_' to convert from
        # vpp to csit branch name nomenclature
        branchname="${branch////_}"
        local csit_bash_function_dir="$CSIT_DIR/resources/libraries/bash/function"
        local bld_log="$PROD_LOG_DIR"
        bld_log="${bld_log}/$FDIOTOOLS_IMAGENAME-$branchname-csit_install_hugo-bld.log"

        description="Install CSIT hugo packages from $branch branch"
        echo_log "    Starting  $description..."
        git clean -qfdx

        source "$csit_bash_function_dir"/hugo.sh
        hugo_install 2>&1 | tee -a "$bld_log"

    else
        echo_log "ERROR: Missing or invalid CSIT_DIR: '$CSIT_DIR'!"
        return 1
    fi
}

csit_pip_cache() {
    local branch="$1"
    if [ "${OS_ARCH:-}" = "aarch64" ]; then
        echo_log "Skipping CSIT Python package caching on aarch64."
        return 0
    fi

    # ensure PS1 is defined (used by virtualenv activate script)
    PS1=${PS1:-"#"}
    CSIT_DIR="$PROD_CSIT_DIR"

    if [ -f "$CSIT_DIR/VPP_REPO_URL" ] \
           && [ -f "$CSIT_DIR/requirements.txt" ]; then

        local branchname
        # use bash variable substitution to replace '/' with '_' to convert from
        # vpp to csit branch name nomenclature
        branchname="${branch////_}"
        local csit_bash_function_dir="$CSIT_DIR/resources/libraries/bash/function"
        local bld_log="$PROD_LOG_DIR"
        bld_log="${bld_log}/$FDIOTOOLS_IMAGENAME-$branchname-csit_pip_cache-bld.log"
        export PYTHONPATH=$CSIT_DIR

        description="Install CSIT python packages from $branch branch"
        echo_log "    Starting  $description..." 2>&1 | tee -a "$bld_log"
        git clean -qfdx 2>&1 | tee -a "$bld_log"
        rm -rf "$PYTHONPATH/env"

        # Activate / install CSIT python virtualenv ($CSIT_DIR/requirements.txt)
        source "$csit_bash_function_dir"/common.sh
        local scipy_requirement
        scipy_requirement="$(
            sed -nE 's/^[[:space:]]*(scipy==[^[:space:]#]+).*/\1/ip' \
                "$CSIT_DIR/requirements.txt"
        )"
        # Build SciPy serially, then expose its wheel to the CSIT requirements install.
        if [ -n "$scipy_requirement" ]; then
            local scipy_build_dir
            local scipy_build_status
            scipy_build_dir="$(mktemp -d /tmp/csit-scipy-build.XXXXXX)"
            if PIP_CONFIG_SETTINGS="compile-args=-j1" \
                python3 -m pip build --no-deps --build-dir "$scipy_build_dir" \
                "$scipy_requirement" 2>&1 | tee -a "$bld_log"; then
                if PIP_FIND_LINKS="$scipy_build_dir" PIP_ONLY_BINARY=scipy \
                    activate_virtualenv "${CSIT_DIR}" "${CSIT_DIR}"/requirements.txt 2>&1 | tee -a "$bld_log"; then
                    rm -rf -- "$scipy_build_dir"
                else
                    scipy_build_status=$?
                    rm -rf -- "$scipy_build_dir"
                    return "$scipy_build_status"
                fi
            else
                scipy_build_status=$?
                rm -rf -- "$scipy_build_dir"
                return "$scipy_build_status"
            fi
        else
            activate_virtualenv "${CSIT_DIR}" "${CSIT_DIR}"/requirements.txt 2>&1 | tee -a "$bld_log"
        fi

        # Install tox python requirements
        activate_virtualenv "${CSIT_DIR}" "${CSIT_DIR}"/tox-requirements.txt 2>&1 | tee -a "$bld_log"

        # Clean up virtualenv directories
        git restore .
        git clean -qfdx
        echo_log "    Completed $description!" 2>&1 | tee -a "$bld_log"
    else
        echo_log "ERROR: Missing or invalid CSIT_DIR: '$CSIT_DIR'!"
        return 1
    fi
}

docker_build_setup_csit() {
    if [ -d "$STAGE_CSIT_DIR" ] ; then
        clean_git_repo "$STAGE_CSIT_DIR"
    else
        echo "ERROR: Missing csit repository workspace: $STAGE_CSIT_DIR!"
        exit 1
    fi
}
