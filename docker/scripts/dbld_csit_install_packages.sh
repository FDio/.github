#! /bin/bash

# SPDX-FileCopyrightText: 2026 Rubicon Communications, LLC (Netgate).
# SPDX-FileCopyrightText: 2024 Cisco and/or its affiliates.
# SPDX-License-Identifier: Apache-2.0

set -euxo pipefail

export DOT_GITHUB_DOCKER_SCRIPTS=${DOT_GITHUB_DOCKER_SCRIPTS:-"$(dirname $BASH_SOURCE)"}
source "$DOT_GITHUB_DOCKER_SCRIPTS/lib_csit.sh"

must_be_run_in_docker_build

echo_log

if ! csit_supported_os "$OS_NAME" ; then
    echo_log "CSIT is not supported on OS '$OS_NAME'. Skipping $(basename $0)..."
    exit 0
else
    echo_log "Starting  $(basename $0)"
fi

python3 -m venv "$PROD_VENV_DIR"
source "$PROD_VENV_DIR"/bin/activate

do_git_config csit
for vpp_branch in ${CSIT_VPP_BRANCHES[$OS_NAME]} ; do
    # Returns checked out branch in csit_branch
    csit_checkout_branch_for_vpp "$vpp_branch"

    # Install csit OS packages
    csit_install_packages "$csit_branch"

    # Install/cache python packages
    csit_install_hugo "$csit_branch"

    deactivate
    # Install/cache python packages
    csit_pip_cache "$csit_branch"
    source "$PROD_VENV_DIR"/bin/activate
done

# Install csit OS packages
csit_install_packages "master"

# Install/cache python packages
csit_install_hugo "master"

# Install/cache python packages
csit_pip_cache "master"

deactivate
echo_log -e "Completed $(basename $0)!\n\n=========="
