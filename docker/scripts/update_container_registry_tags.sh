#! /bin/bash

# Copyright (c) 2022 Cisco and/or its affiliates.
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

set -euo pipefail

logname="/tmp/$(basename "$0").$(date -u +%Y_%m_%d_%H%M%S).log"
echo -e "\n*** Logging output to $logname ***\n"
exec > >(tee -a "$logname") 2>&1

export DOT_GITHUB_DOCKER_SCRIPTS=${DOT_GITHUB_DOCKER_SCRIPTS:-"$(dirname "$BASH_SOURCE")"}
. "$DOT_GITHUB_DOCKER_SCRIPTS/lib_common.sh"

long_bar="################################################################"
short_bar="-----"
image_user=""
image_repo=""
image_version=""
image_arch=""
image_name_prod=""
image_name_prev=""
image_name_new=""
image_tags=""
digest_prod=""
digest_prev=""
digest_new=""

usage() {
    local script
    script="$(basename "$0")"
    echo
    echo "Usage: $script i[nspect] <repo>"
    echo "       $script m[ove] <repo> <prod tag> <date tag>"
    echo "       $script p[romote] <repo> <date tag>"
    echo
    echo "  inspect: lists all matching registry tags and their digests"
    echo "     move: updates one production tag (either 'prod-<arch>' or"
    echo "           'prod-prev-<arch>') to a '<date tag>-<arch>'"
    echo "  promote: moves the repository 'prod-<arch>' tag to 'prod-prev-<arch>'"
    echo "           and moves the 'prod-<arch>' tag to '<date tag>-<arch>'"
    echo
    exit 1
}

parse_image_name() {
    local image="$1"
    local tag

    image_user="${image%%/*}"
    image_repo="${image#*/}"
    if [[ "$image_repo" != *:* || "$image_user" == "$image_repo" ]]; then
        echo "ERROR: Invalid image name '$image'"
        usage
    fi
    tag="${image_repo##*:}"
    image_repo="${image_repo%%:*}"
    image_version="${tag%%-*}"
    image_arch="${tag#*-}"
    if [[ -z "$image_repo" || -z "$image_version" || "$image_arch" == "$tag" ]]; then
        echo "ERROR: Invalid image name '$image'"
        usage
    fi

    image_name_new="${image_user}/${image_repo}:${tag}"
    image_name_prod="${image_user}/${image_repo}:prod-${image_arch}"
    image_name_prev="${image_user}/${image_repo}:prod-prev-${image_arch}"
}

parse_production_image_name() {
    local image="$1"
    local tag

    image_user="${image%%/*}"
    image_repo="${image#*/}"
    if [ "$image_user" = "$image_repo" ] ||
       [[ "$image_repo" != *:* ]]; then
        echo "ERROR: Invalid production image name '$image'!"
        usage
    fi
    tag="${image_repo##*:}"
    image_repo="${image_repo%%:*}"
    case "$tag" in
        prod-prev-*)
            image_arch="${tag#prod-prev-}"
            ;;
        prod-*)
            image_arch="${tag#prod-}"
            ;;
        *)
            echo "ERROR: Move source must use a 'prod' or 'prod-prev' tag!"
            usage
            ;;
    esac
    image_version="prod"
    image_name_new="${image_user}/${image_repo}:${tag}"
    image_name_prod="${image_user}/${image_repo}:prod-${image_arch}"
    image_name_prev="${image_user}/${image_repo}:prod-prev-${image_arch}"
}

parse_repository_name() {
    local repository="$1"

    image_user="${repository%%/*}"
    image_repo="${repository#*/}"
    if [ "$image_user" = "$image_repo" ] ||
       [ -z "$image_repo" ] ||
       [[ "$image_repo" == *:* ]]; then
        echo "ERROR: Invalid repository name '$repository'!"
        usage
    fi
    if [ "$image_user" != "fdiotools" ]; then
        echo "ERROR: Invalid user '$image_user'!"
        usage
    fi
}

verify_image_name() {
    if [ "$image_user" != "fdiotools" ]; then
        echo "ERROR: Invalid user '$image_user'!"
        usage
    fi
    if ! [[ "$EXECUTOR_ARCHS" =~ (^|[[:space:]])"$image_arch"([[:space:]]|$) ]]; then
        echo "ERROR: Invalid architecture '$image_arch'!"
        usage
    fi
    if [ "$image_version" != "prod" ] &&
       ! [[ "$image_version" =~ ^[0-9]{4}_[0-9]{2}_[0-9]{2}_[0-9]{6}(_UTC)?$ ]]; then
        echo "ERROR: Invalid date/time image tag '$image_version'!"
        usage
    fi
}

skopeo_image() {
    echo "docker://docker.io/$1"
}

docker_image() {
    echo "docker.io/$1"
}

get_digest() {
    local image="$1"
    local digest
    local image_arch_name="${image##*-}"
    local override_arch

    case "$image_arch_name" in
        x86_64)
            override_arch="amd64"
            ;;
        aarch64)
            override_arch="arm64"
            ;;
        *)
            echo "ERROR: Unable to determine architecture for image '$image'!" >&2
            return 1
            ;;
    esac
    if ! digest="$(skopeo inspect --format '{{.Digest}}' \
        --override-os linux --override-arch "$override_arch" \
        "$(skopeo_image "$image")")"; then
        echo "ERROR: Unable to inspect image '$image'!" >&2
        return 1
    fi
    printf '%s' "$digest"
}

get_registry_tags() {
    local repository
    local tags_json
    local tags

    repository="$(skopeo_image "$image_user/$image_repo")"
    if ! tags_json="$(skopeo list-tags "$repository")"; then
        echo "ERROR: Unable to list tags for '$image_user/$image_repo'!" >&2
        return 1
    fi
    if ! tags="$(printf '%s' "$tags_json" | jq -r '.Tags[]')"; then
        echo "ERROR: Unable to parse tags for '$image_user/$image_repo'!" >&2
        return 1
    fi
    if [ -n "$image_arch" ]; then
        printf '%s\n' "$tags" |
            grep -E "(^|-)$image_arch$" |
            grep -v '^prod-curr-' |
            sort -r || true
    else
        printf '%s\n' "$tags" |
            grep -v '^prod-curr-' |
            sort -r || true
    fi
}

print_image_tags() {
    local requested_tag="$1"
    local tags
    local tag
    local digest
    local short_digest
    local id
    local primary_tag
    local primary_id
    local related_tag
    local -a all_tags=()
    local -a related_tags=()
    local -a unassociated_tags=()
    local -A tag_ids=()
    local -A primary_ids=()
    local -A emitted_tags=()
    local -a primary_tags=()
    local primary_role
    local arch

    if [ -n "$requested_tag" ]; then
        echo -e "\n${requested_tag} $image_user/$image_repo tags:"
    else
        echo -e "\n$image_user/$image_repo tags:"
    fi
    echo "$short_bar"
    tags="$(get_registry_tags)"
    if [ -z "$tags" ]; then
        echo "No matching tags found"
        echo -e "$short_bar\n"
        return
    fi

    while IFS= read -r tag; do
        [ -z "$tag" ] && continue
        digest="$(get_digest "$image_user/$image_repo:$tag")" || exit 1
        short_digest="${digest#sha256:}"
        id="${short_digest:0:12}"
        tag_ids["$tag"]="$id"
        all_tags+=("$tag")
    done <<< "$tags"

    for primary_role in sandbox prod prod-prev; do
        for arch in $EXECUTOR_ARCHS; do
            primary_tag="$primary_role-$arch"
            if [ -n "${tag_ids[$primary_tag]+x}" ]; then
                primary_tags+=("$primary_tag")
            fi
        done
    done

    for primary_tag in "${primary_tags[@]}"; do
        if [ -n "${tag_ids[$primary_tag]+x}" ]; then
            primary_ids["$primary_tag"]="${tag_ids[$primary_tag]}"
        fi
    done

    for primary_tag in "${primary_tags[@]}"; do
        if [ -z "${primary_ids[$primary_tag]+x}" ]; then
            continue
        fi
        primary_id="${primary_ids[$primary_tag]}"
        printf '%-12s %s\n' "$primary_id" "$primary_tag"
        emitted_tags["$primary_tag"]=1
        related_tags=()
        for related_tag in "${all_tags[@]}"; do
            if [ "${tag_ids[$related_tag]}" = "$primary_id" ] &&
               [ -z "${primary_ids[$related_tag]+x}" ] &&
               [ -z "${emitted_tags[$related_tag]+x}" ]; then
                related_tags+=("$related_tag")
            fi
        done
        if [ "${#related_tags[@]}" -gt 0 ]; then
            while IFS= read -r related_tag; do
                [ -z "$related_tag" ] && continue
                printf '%-12s %s\n' "$primary_id" "$related_tag"
                emitted_tags["$related_tag"]=1
            done < <(printf '%s\n' "${related_tags[@]}" | sort -r)
        fi
    done

    unassociated_tags=()
    for tag in "${all_tags[@]}"; do
        if [ -z "${emitted_tags[$tag]+x}" ]; then
            unassociated_tags+=("$tag")
        fi
    done
    if [ "${#unassociated_tags[@]}" -gt 0 ]; then
        while IFS= read -r tag; do
            [ -z "$tag" ] && continue
            printf '%-12s %s\n' "${tag_ids[$tag]}" "$tag"
        done < <(printf '%s\n' "${unassociated_tags[@]}" | sort -r)
    fi
    echo -e "$short_bar\n"
}

require_image() {
    if ! get_digest "$1" >/dev/null; then
        echo "ERROR: Image '$1' not found in Docker Hub!"
        usage
    fi
}

run_imagetools_create() {
    local destination="$1"
    local source="$2"

    echo ">>> docker buildx imagetools create --prefer-index=false --tag $destination $source"
    if ! docker buildx imagetools create --prefer-index=false \
        --tag "$destination" "$source"; then
        echo "ERROR: Unable to update registry tag '$destination'!"
        exit 1
    fi
}

echo_restore_cmd() {
    echo -e "\n$long_bar\n"
    echo "To restore tags to their original state, issue the following command:"
    echo
    echo "sudo $0 promote $image_name_prev $image_name_prod"
    echo -e "\n$long_bar\n"
}

confirm() {
    local prompt="$1"
    local yn

    while true; do
        read -r -p "$prompt (yes/no)? " yn
        case "${yn:0:1}" in
            y|Y) return 0 ;;
            n|N) echo "Aborting..."; exit 1 ;;
            *) echo "Please answer yes or no." ;;
        esac
    done
}

promote_new_image() {
    require_image "$image_name_new"
    require_image "$image_name_prod"
    require_image "$image_name_prev"
    print_image_tags "Current"
    confirm "Promote '$image_name_new' in '$image_user/$image_repo'"

    run_imagetools_create "$(docker_image "$image_name_prev")" \
                          "$(docker_image "$image_name_prod")"
    run_imagetools_create "$(docker_image "$image_name_prod")" \
                          "$(docker_image "$image_name_new")"
    print_image_tags "Updated"
    echo_restore_cmd
}

move_image_tag() {
    local production_tag
    local production_digest
    local date_tag
    local date_repo
    local date_name
    local date_arch
    local date_digest

    date_tag="$move_date_tag"
    date_repo="${date_tag#*/}"
    if [ "$date_repo" = "$date_tag" ] ||
       [[ "$date_repo" != *:* ]]; then
        echo "ERROR: Invalid move date tag '$date_tag'!"
        usage
    fi
    date_name="${date_repo##*:}"
    date_repo="${date_repo%%:*}"
    date_arch="${date_name##*-}"
    if [ "${date_tag%%/*}" != "$image_user" ] ||
       [ "$date_repo" != "$image_repo" ] ||
       ! [[ "$date_name" =~ ^[0-9]{4}_[0-9]{2}_[0-9]{2}_[0-9]{6}(_UTC)?- ]] ||
       [ "$date_arch" != "$image_arch" ]; then
        echo "ERROR: Date-tagged image '$date_tag' does not match production tag '$move_production_tag'!"
        usage
    fi
    production_tag="$move_production_tag"
    require_image "$production_tag"
    require_image "$date_tag"
    print_image_tags "Current"
    production_digest="$(get_digest "$production_tag")"
    date_digest="$(get_digest "$date_tag")"
    if [ "$production_digest" = "$date_digest" ]; then
        echo "Production tag '$production_tag' and "
        echo "date tag '$date_tag' already have the same ID"
        return 0
    fi

    confirm "Move '$production_tag' to '$date_tag'"
    run_imagetools_create "$(docker_image "$production_tag")" \
                          "$(docker_image "$date_tag")"
    print_image_tags "Updated"
}

must_be_run_as_root_or_docker_group

if [ "$#" -lt 1 ]; then
    usage
fi

action=""
case "$1" in
    p|promote)
        action="promote"
        [ "$#" -eq 3 ] || usage
        ;;
    m|move)
        action="move"
        [ "$#" -eq 4 ] || usage
        ;;
    i|inspect)
        action="inspect"
        [ "$#" -eq 2 ] || usage
        ;;
    *)
        echo "ERROR: Invalid option '$1'!"
        usage
        ;;
esac
shift

do_docker_login

if [ "$action" = "inspect" ]; then
    parse_repository_name "$1"
    print_image_tags ""
    exit 0
fi

if [ "$action" = "move" ]; then
    move_repo="$1"
    parse_repository_name "$move_repo"
    move_production_tag="$move_repo:$2"
    move_date_tag="$move_repo:$3"
    parse_production_image_name "$move_production_tag"
    verify_image_name
    move_image_tag
    exit 0
fi

if [ "$action" = "promote" ]; then
    promote_repo="$1"
    parse_repository_name "$promote_repo"
    promote_image="$promote_repo:$2"
    parse_image_name "$promote_image"
else
    parse_image_name "$1"
fi

verify_image_name

case "$action" in
    promote)
        [ "$image_version" != "prod" ] ||
            { echo "ERROR: New image must have a unique date/time tag!"; usage; }
        promote_new_image
        ;;
esac
