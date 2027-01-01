#! /bin/bash

# SPDX-FileCopyrightText: 2026 Rubicon Communications, LLC (Netgate).
# SPDX-FileCopyrightText: 2024 Cisco and/or its affiliates.
# SPDX-License-Identifier: Apache-2.0

set -euxo pipefail

# Log all output to stdout & stderr to a log file
export DOCKER_DATE=${DOCKER_DATE:-"$(date -u +%Y_%m_%d_%H%M%S_UTC)"}
logname="/tmp/$(basename $0).${DOCKER_DATE}.log"
echo -e "\n*** Logging output to $logname ***\n\n"
exec > >(tee -a $logname) 2>&1

export DOT_GITHUB_DOCKER_SCRIPTS=${DOT_GITHUB_DOCKER_SCRIPTS:-"$(dirname $BASH_SOURCE)"}
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_vpp.sh"
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_csit.sh"
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_apt.sh"

BUILD_LOG_DIR="${LOG_DIR:-/tmp}"
mkdir -p "$BUILD_LOG_DIR"

all_os_names=""
ci_tag=""
gha_ci_image=""
os_names=""
push_to_docker_hub=""
dump_dockerfile=""
executor_docker_image=""
gha_docker_image=""
ghcr_docker_image=""
ghcr_ci_image=""
docker_hub_image=""
docker_hub_ci_image=""

usage() {
    set +x
    echo
    echo "Usage: $0 [-p] [-r <role>] -a | <os name> [... <os name>]"
    echo "  -a                Run all OS's supported on arch $OS_ARCH"
    echo "  -d                Generate Dockerfile, dump it to stdout, and exit"
    echo "  -p                Push docker images to Docker Hub"
    echo "  -r <role>         Add a role based tag (e.g. sandbox-x86_64):"
    executor_list_roles
    executor_list_os_names
    exit 1
}

must_be_run_as_root_or_docker_group
while getopts ":ac:dhpr:" opt; do
    case "$opt" in
        a) all_os_names="1" ;;
        d) dump_dockerfile="1"; set +x ;;
        h) usage ;;
        p) push_to_docker_hub="1" ;;
        r) if executor_verify_role "$OPTARG" ; then
               ci_tag="${OPTARG}-$OS_ARCH"
           else
               echo "ERROR: Invalid executor role: '$OPTARG'!"
               usage
           fi ;;
        \?)
            echo "ERROR: Invalid option: -$OPTARG" >&2
            usage ;;
        :)
            echo "ERROR: Option -$OPTARG requires an argument." >&2
            usage ;;
    esac
done
shift $(( $OPTIND-1 ))

if [ -n "$all_os_names" ] ; then
    os_names="${EXECUTOR_ARCH_OS_NAMES[$OS_ARCH]}"
else
    os_names="$@"
fi

# Validate arguments
if [ -z "$os_names" ] ; then
    echo "ERROR: Missing executor OS name(s)!"
    usage
fi
for executor_os_name in $os_names ; do
    if ! executor_verify_os_name "$executor_os_name" ; then
        set_opts="$-"
        set +x # disable trace output
        echo "ERROR: Invalid executor OS name: $executor_os_name!"
        executor_list_os_names
        echo
        exit 1
    fi
done

docker_build_setup_gha() {
    rm -rf "$STAGE_GHA_RUNNER_DIR"
    mkdir -p "$STAGE_GHA_RUNNER_DIR"
    cp "$STAGE_DOT_GITHUB_GHA_RUNNER_DIR"/* "$STAGE_GHA_RUNNER_DIR"
    pushd "$STAGE_GHA_RUNNER_DIR"
    local gha_runner_tarball="actions-runner-linux-${GHA_ARCH}-${DOCKER_GHA_RUNNER_VERSION}.tar.gz"
    wget -q https://github.com/actions/runner/releases/download/v${DOCKER_GHA_RUNNER_VERSION}/"$gha_runner_tarball"
    tar xzf ./"$gha_runner_tarball"
    rm -f "$gha_runner_tarball"
    popd
}

bake_hst_images() {
    local executor_image="$1"
    local executor_os_name="$2"
    if [[ "$executor_os_name" != ubuntu-* ]]; then
        return 0
    fi

    local bundle_dir
    bundle_dir=$(mktemp -d /tmp/hst-bundle.XXXXXX)
    local bake_container="hst-bake-${executor_os_name//./-}-${DOCKER_DATE}-$$"
    if ! docker run --name "$bake_container" \
        --privileged \
        --env HTTP_PROXY --env HTTPS_PROXY --env NO_PROXY \
        --env http_proxy --env https_proxy --env no_proxy \
        --env "HST_BAKE_BRANCHES=${HST_BAKE_BRANCHES:-}" \
        "$executor_image" \
        /bin/bash \
        "$PROD_DOT_GITHUB_DIR/docker/scripts/bake_hst_images.sh"; then
        docker rm -fv "$bake_container" || true
        rm -rf "$bundle_dir"
        return 1
    fi
    if ! docker cp "$bake_container:/tmp/hst-bundle/." "$bundle_dir/"; then
        docker rm -fv "$bake_container" || true
        rm -rf "$bundle_dir"
        return 1
    fi
    mkdir -p "$bundle_dir/docker_cache"
    if ! docker cp "$bake_container:$PROD_DOCKER_BUILD/docker_cache/." "$bundle_dir/docker_cache/"; then
        docker rm -fv "$bake_container" || true
        rm -rf "$bundle_dir"
        return 1
    fi
    docker rm -v "$bake_container"

    cat > "$bundle_dir/Dockerfile" <<EOF
FROM $executor_image
COPY *.images /opt/hst-images/
COPY *.tar.gz /opt/hst-images/
COPY cache-mounts/ /opt/hst-cache-mounts/
COPY docker_cache/ $PROD_DOCKER_BUILD/docker_cache/
EOF
    if ! docker build --tag "$executor_image" "$bundle_dir"; then
        rm -rf "$bundle_dir"
        return 1
    fi
    rm -rf "$bundle_dir"
}

# Build the specified docker images
docker_build_setup_vpp
docker_build_setup_csit
docker_build_setup_gha
for executor_os_name in $os_names ; do
    docker_from_image="${executor_os_name/-/:}"
    # Remove '-' and '.' from executor_os_name in Docker Hub repo name
    os_name="${executor_os_name//-}"
    os_name="${os_name//.}"
    repository="fdiotools/builder-$os_name"
    executor_docker_image="$repository:$DOCKER_TAG"
    if ! grep -q "$os_name" <<< "$executor_docker_image" ; then
        set_opts="$-"
        set +x # disable trace output
        echo "ERROR: OS name '$os_name' missing from executor image specified in '-b $executor_docker_image'!"
        echo
        exit 1
    fi

    case "$executor_os_name" in
        ubuntu*)
            generate_apt_dockerfile "$executor_os_name" "$docker_from_image" "$executor_docker_image" ;;
        debian*)
            generate_apt_dockerfile "$executor_os_name" "$docker_from_image" "$executor_docker_image" ;;
        *)
            echo "ERROR: Don't know how to generate dockerfile for OS $executor_os_name!"
            usage ;;
    esac

    if [ -n "$dump_dockerfile" ] ; then
        line="==========================================================================="
        echo -e "\nDockerfile executor docker image on OS '$executor_os_name':\n$line"
        cat "$DOCKERFILE"
        echo -e "$line\n"
    else
        do_docker_login
        docker build -t "$executor_docker_image" -f "$DOCKERFILE" "$STAGE_DOCKER_BUILD"
        bake_hst_images "$executor_docker_image" "$executor_os_name"
        gha_docker_image="${executor_docker_image/builder/gha}"
        pushd "$STAGE_GHA_RUNNER_DIR"
        docker build \
            --load \
            --no-cache \
            --platform linux/"$DEB_ARCH" \
            --tag "$gha_docker_image" \
            --build-arg BASE_IMAGE="$executor_docker_image" \
            -f "${STAGE_GHA_RUNNER_DIR}/Dockerfile" \
            "${STAGE_GHA_RUNNER_DIR}"
         popd
        docker rmi -f "$executor_docker_image"
        if [ -n "$ci_tag" ] ; then
            gha_ci_image="${repository/builder/gha}:$ci_tag"
            echo -e "\nAdding docker tag $gha_ci_image to $gha_docker_image"
            docker tag "$gha_docker_image" "$gha_ci_image"
        fi
        if [ -n "$push_to_docker_hub" ] ; then
            if [ -n "$gha_docker_image" ] ; then
                docker_hub_image="docker.io/$gha_docker_image"
                echo "Adding Docker Hub tag $docker_hub_image to $gha_docker_image"
                docker tag "$gha_docker_image" "$docker_hub_image"
                echo "Pushing Docker Hub image '$docker_hub_image'"
                docker push "$docker_hub_image"
                if [ -n "${GHCR_REGISTRY:-}" ] ; then
                    ghcr_docker_image="${GHCR_REGISTRY%/}/fdio/${gha_docker_image#fdiotools/}"
                    echo "Adding GHCR tag $ghcr_docker_image to $gha_docker_image"
                    # TODO: once push to docker.io is removed, also remove the ''|| true' below
                    docker tag "$gha_docker_image" "$ghcr_docker_image" || true
                    echo "Pushing GHCR image '$ghcr_docker_image'"
                    # TODO: once push to docker.io is removed, also remove the ''|| true' below
                    docker push "$ghcr_docker_image" || true
                fi
            fi
            if [ -n "$gha_ci_image" ] ; then
                docker_hub_ci_image="docker.io/$gha_ci_image"
                echo "Adding Docker Hub tag $docker_hub_ci_image to $gha_ci_image"
                docker tag "$gha_ci_image" "$docker_hub_ci_image"
                echo "Pushing Docker Hub image '$docker_hub_ci_image'"
                docker push "$docker_hub_ci_image"
                if [ -n "${GHCR_REGISTRY:-}" ] ; then
                    ghcr_ci_image="${GHCR_REGISTRY%/}/fdio/${gha_ci_image#fdiotools/}"
                    echo "Adding GHCR tag $ghcr_ci_image to $gha_ci_image"
                    # TODO: once push to docker.io is removed, also remove the ''|| true' below
                    docker tag "$gha_ci_image" "$ghcr_ci_image" || true
                    echo "Pushing GHCR image '$ghcr_ci_image'"
                    # TODO: once push to docker.io is removed, also remove the ''|| true' below
                    docker push "$ghcr_ci_image" || true
                fi
            fi
        fi
    fi
done

echo -e "\n$(basename $BASH_SOURCE) COMPLETE\nHave a great day! :D"
