#! /bin/bash

# SPDX-FileCopyrightText: 2026 Rubicon Communications, LLC (Netgate).
# SPDX-FileCopyrightText: 2022 Cisco and/or its affiliates.
# SPDX-License-Identifier: Apache-2.0

set -euo pipefail

log_dir="${LOG_DIR:-/tmp}"
mkdir -p -- "$log_dir"
logname="$log_dir/$(basename "$0").$(date -u +%Y_%m_%d_%H%M%S).log"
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
non_interactive=0
registry_tags_json=""
registry_tags_repo=""
restore_prev_tag=""
restore_prod_tag=""

usage() {
    local script
    script="$(basename "$0")"
    echo
    echo "Usage: $script [-y] i[nspect] <repo>"
    echo "       $script [-y] m[ove] <repo> prod-<arch> <date>-<arch>"
    echo "       $script [-y] p[romote] <repo> <date>"
    echo "       $script [-y] r[evert] <repo>"
    echo
    echo "  inspect: lists all registry tags and digests"
    echo "     move: moves one production tag (either 'prod-<arch>',"
    echo "           'prod-prev-<arch>' or 'revert-prev-<arch>') to a"
    echo "           '<date>-<arch>' tag"
    echo "  promote: finds the '<date>-<arch>' tags that match the specified date"
    echo "           in the repository and promotes each one to production"
    echo "   revert: restores production tags to the previous state for all arch's"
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
        revert-prev-*)
            image_arch="${tag#revert-prev-}"
            ;;
        prod-prev-*)
            image_arch="${tag#prod-prev-}"
            ;;
        prod-*)
            image_arch="${tag#prod-}"
            ;;
        *)
            echo "ERROR: Move target must use a 'prod', 'prod-prev' or 'revert-prev' tag!"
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

docker_image() {
    echo "docker.io/$1"
}

load_registry_tags() {
    local response
    local next
    local page
    local repository
    local previous_next

    repository="$image_user/$image_repo"
    if [ "$registry_tags_repo" = "$repository" ]; then
        return 0
    fi
    registry_tags_json="[]"
    # Use dockerhub http api to prevent utilizing features counted against 'docker use quota'
    next="https://hub.docker.com/v2/namespaces/$image_user/repositories/$image_repo/tags?page_size=100"
    previous_next=""
    while [ -n "$next" ]; do
        if [ "$next" = "$previous_next" ]; then
            echo "ERROR: Docker Hub returned a repeated pagination URL for '$repository'!" >&2
            return 1
        fi
        previous_next="$next"
        if ! response="$(curl --fail --silent --show-error --location \
            --connect-timeout 10 --max-time 60 "$next")"; then
            echo "ERROR: Unable to retrieve tags for '$repository'!" >&2
            return 1
        fi
        if ! page="$(printf '%s' "$response" | jq -c '.results')"; then
            echo "ERROR: Unable to parse tags for '$repository'!" >&2
            return 1
        fi
        registry_tags_json="$(jq -n -c --argjson existing "$registry_tags_json" \
            --argjson page "$page" '$existing + $page')"
        next="$(printf '%s' "$response" | jq -r '.next // empty')"
    done
    registry_tags_repo="$repository"
}

get_digest() {
    local image="$1"
    local digest
    local tag="${image##*:}"

    load_registry_tags || return 1
    digest="$(printf '%s' "$registry_tags_json" |
        jq -r --arg tag "$tag" '.[] | select(.name == $tag) | .digest' |
        head -n 1)"
    if [ -z "$digest" ] || [ "$digest" = "null" ]; then
        echo "ERROR: Unable to find digest for image '$image'!" >&2
        return 1
    fi
    printf '%s' "$digest"
}

get_registry_tags() {
    local tags

    load_registry_tags || return 1
    tags="$(printf '%s' "$registry_tags_json" | jq -r '.[].name')"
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

find_date_tag_for_digest() {
    local digest="$1"
    local date_tag
    local date_pattern="^[0-9]{4}_[0-9]{2}_[0-9]{2}_[0-9]{6}(_UTC)?-${image_arch}$"

    load_registry_tags || return 1
    date_tag="$(printf '%s' "$registry_tags_json" |
        jq -r --arg digest "$digest" --arg pattern "$date_pattern" \
        '.[] | select(.digest == $digest and (.name | test($pattern))) | .name' |
        sort -r | head -n 1)"
    if [ -z "$date_tag" ]; then
        echo "ERROR: Unable to find a date tag for digest '$digest'!" >&2
        return 1
    fi
    printf '%s' "$date_tag"
}

print_image_tags() {
    local requested_tag="$1"
    local tags
    local tag
    local digest
    local short_digest
    local id
    local -a all_tags=()
    local -A tag_ids=()
    local -A emitted_ids=()
    local -A ordered_tag_names=()
    local -A emitted_tags=()
    local -a ordered_tags=()
    local related_tag
    local related_id
    local primary_role
    local primary_tag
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

    for primary_role in sandbox prod prod-prev revert-prev; do
        for arch in $EXECUTOR_ARCHS; do
            primary_tag="$primary_role-$arch"
            if [ -n "${tag_ids[$primary_tag]+x}" ] &&
               [ -z "${ordered_tag_names[$primary_tag]+x}" ]; then
                ordered_tags+=("$primary_tag")
                ordered_tag_names["$primary_tag"]=1
            fi
        done
    done
    for tag in "${all_tags[@]}"; do
        if [ -z "${ordered_tag_names[$tag]+x}" ]; then
            ordered_tags+=("$tag")
            ordered_tag_names["$tag"]=1
        fi
    done

    for tag in "${ordered_tags[@]}"; do
        id="${tag_ids[$tag]}"
        if [ -n "${emitted_ids[$id]+x}" ]; then
            continue
        fi
        emitted_ids["$id"]=1

        for primary_role in sandbox prod prod-prev revert-prev; do
            for arch in $EXECUTOR_ARCHS; do
                related_tag="$primary_role-$arch"
                if [ "${tag_ids[$related_tag]-}" = "$id" ]; then
                    printf '%-12s %s\n' "$id" "$related_tag"
                    emitted_tags["$related_tag"]=1
                fi
            done
        done
        for related_tag in "${all_tags[@]}"; do
            related_id="${tag_ids[$related_tag]}"
            if [ "$related_id" = "$id" ] &&
               [ -z "${emitted_tags[$related_tag]+x}" ] &&
               ! [[ "$related_tag" =~ ^[0-9]{4}_[0-9]{2}_[0-9]{2}_[0-9]{6}(_UTC)?- ]]; then
                printf '%-12s %s\n' "$id" "$related_tag"
                emitted_tags["$related_tag"]=1
            fi
        done
        for related_tag in "${all_tags[@]}"; do
            related_id="${tag_ids[$related_tag]}"
            if [ "$related_id" = "$id" ] &&
               [[ "$related_tag" =~ ^[0-9]{4}_[0-9]{2}_[0-9]{2}_[0-9]{6}(_UTC)?- ]]; then
                printf '%-12s %s\n' "$id" "$related_tag"
            fi
        done
    done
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

    echo "Update registry tag: 'docker buildx imagetools create --prefer-index=false --tag $destination $source'"
    if ! docker buildx imagetools create --prefer-index=false \
        --tag "$destination" "$source"; then
        echo "ERROR: Unable to update registry tag '$destination'!"
        exit 1
    fi
    registry_tags_repo=""
}

delete_registry_tag() {
    local image="$1"
    local image_path="${image#*/}"
    local namespace="${image%%/*}"
    local repository="${image_path%%:*}"
    local tag="${image_path##*:}"
    local docker_config="${DOCKER_CONFIG:-$HOME/.docker}/config.json"
    local encoded_auth
    local credentials
    local credential_helper
    local credential_json
    local username
    local token

    if [ -n "${DOCKERHUB_USERNAME:-}" ] || [ -n "${DOCKERHUB_TOKEN:-}" ]; then
        if [ -z "${DOCKERHUB_USERNAME:-}" ] || [ -z "${DOCKERHUB_TOKEN:-}" ]; then
            echo "ERROR: DOCKERHUB_USERNAME and DOCKERHUB_TOKEN must be set together!"
            exit 1
        fi
        credentials="$DOCKERHUB_USERNAME:$DOCKERHUB_TOKEN"
    else
        credential_helper="$(jq -r '
            .credHelpers["https://index.docker.io/v1/"] //
            .credHelpers["docker.io"] //
            .credsStore // empty
        ' "$docker_config" 2>/dev/null)"
        if [ -n "$credential_helper" ] &&
           command -v "docker-credential-$credential_helper" >/dev/null 2>&1; then
            if ! credential_json="$(printf '%s' 'https://index.docker.io/v1/' |
                "docker-credential-$credential_helper" get)"; then
                echo "ERROR: Unable to retrieve Docker Hub credentials!"
                exit 1
            fi
            username="$(printf '%s' "$credential_json" | jq -r '.Username // empty')"
            token="$(printf '%s' "$credential_json" | jq -r '.Secret // empty')"
            credentials="$username:$token"
        else
            encoded_auth="$(jq -r '
                .auths // {} | to_entries[] |
                select(.key | test("docker\\.io")) |
                .value.auth // empty
            ' "$docker_config" 2>/dev/null | head -n 1)"
            if [ -z "$encoded_auth" ]; then
                echo "ERROR: Docker Hub credentials not found in '$docker_config'!"
                exit 1
            fi
            if ! credentials="$(printf '%s' "$encoded_auth" | base64 --decode)"; then
                echo "ERROR: Unable to decode Docker Hub credentials!"
                exit 1
            fi
        fi
    fi

    # Use dockerhub http api to prevent utilizing features counted against 'docker use quota'
    echo "Delete registry tag: '$image'"
    if ! curl --fail --silent --show-error --location --request DELETE \
        --user "$credentials" \
        "https://hub.docker.com/v2/namespaces/$namespace/repositories/$repository/tags/$tag/"; then
        echo "ERROR: Unable to delete registry tag '$image'!"
        exit 1
    fi
    registry_tags_repo=""
}

echo_restore_cmd() {
    echo -e "\n$long_bar\n"
    echo "To restore tags to their original state, issue the following command:"
    echo
    echo "sudo $0 revert $image_user/$image_repo"
    echo -e "\n$long_bar\n"
}

confirm() {
    local prompt="$1"
    local yn

    if [ "$non_interactive" -eq 1 ]; then
        return 0
    fi

    while true; do
        read -r -p "$prompt (yes/no)? " yn </dev/tty
        case "${yn:0:1}" in
            y|Y) return 0 ;;
            n|N) echo "Aborting..."; exit 1 ;;
            *) echo "Please answer yes or no." ;;
        esac
    done
}

login_to_dockerhub() {
    local username="${DOCKERHUB_USERNAME:-}"
    local token="${DOCKERHUB_TOKEN:-}"

    if [ -n "$username" ] || [ -n "$token" ]; then
        if [ -z "$username" ] || [ -z "$token" ]; then
            echo "ERROR: DOCKERHUB_USERNAME and DOCKERHUB_TOKEN must be set together!"
            exit 1
        fi
        if ! printf '%s' "$token" |
            docker login docker.io --username "$username" --password-stdin; then
            echo "ERROR: Docker Hub login failed!"
            exit 1
        fi
        unset token
        return 0
    fi

    do_docker_login
}

promote_new_image() {
    require_image "$image_name_new"
    require_image "$image_name_prod"
    require_image "$image_name_prev"
    restore_prod_tag="$(find_date_tag_for_digest "$(get_digest "$image_name_prod")")"
    restore_prev_tag="$(find_date_tag_for_digest "$(get_digest "$image_name_prev")")"
    print_image_tags "Current"
    confirm "Promote '$image_name_new' in '$image_user/$image_repo'"

    run_imagetools_create "$(docker_image "$image_name_prev")" \
                          "$(docker_image "$image_name_prod")"
    run_imagetools_create "$(docker_image "$image_name_prod")" \
                          "$(docker_image "$image_name_new")"
    run_imagetools_create \
        "$(docker_image "$image_user/$image_repo:revert-prev-$image_arch")" \
        "$(docker_image "$image_user/$image_repo:$restore_prev_tag")"
    print_image_tags "Updated"
    if [ "$non_interactive" -eq 0 ]; then
        read -r -p "Press <Enter> to continue..." </dev/tty
    fi
    echo_restore_cmd
}

promote_repository() {
    local repository="$1"
    local date="$2"
    local tags
    local tag
    local arch

    parse_repository_name "$repository"
    if ! [[ "$date" =~ ^[0-9]{4}_[0-9]{2}_[0-9]{2}_[0-9]{6}(_UTC)?$ ]]; then
        echo "ERROR: Invalid date '$date'!"
        usage
    fi
    image_arch=""
    load_registry_tags || exit 1
    tags="$(get_registry_tags | grep -F -- "$date-" || true)"
    if [ -z "$tags" ]; then
        echo "ERROR: Unable to find tags matching '$date' in '$repository'!"
        usage
    fi

    for arch in $EXECUTOR_ARCHS; do
        while IFS= read -r tag; do
            [ -z "$tag" ] && continue
            parse_image_name "$repository:$tag"
            verify_image_name
            promote_new_image
        done < <(printf '%s\n' "$tags" | grep -E -- "-$arch$" || true)
    done
}

revert_repository() {
    local repository="$1"
    local arch
    local revert_tag
    local prod_prev_digest
    local revert_digest
    local prod_date_tag
    local prev_date_tag
    local -a revert_arches=()
    local -A prod_date_tags=()
    local -A prev_date_tags=()

    parse_repository_name "$repository"
    load_registry_tags || exit 1
    for arch in $EXECUTOR_ARCHS; do
        image_arch="$arch"
        image_name_prod="$image_user/$image_repo:prod-$arch"
        image_name_prev="$image_user/$image_repo:prod-prev-$arch"
        revert_tag="$image_user/$image_repo:revert-prev-$arch"
        if ! revert_digest="$(get_digest "$revert_tag" 2>/dev/null)"; then
            continue
        fi
        if ! prod_prev_digest="$(get_digest "$image_name_prev")"; then
            echo "ERROR: Required tag '$image_name_prev' was not found!"
            usage
        fi
        prod_date_tag="$(find_date_tag_for_digest "$prod_prev_digest")"
        prev_date_tag="$(find_date_tag_for_digest "$revert_digest")"
        revert_arches+=("$arch")
        prod_date_tags["$arch"]="$prod_date_tag"
        prev_date_tags["$arch"]="$prev_date_tag"
    done

    if [ "${#revert_arches[@]}" -eq 0 ]; then
        return 0
    fi

    image_arch=""
    print_image_tags "Current"
    confirm "Revert '$repository'"

    for arch in "${revert_arches[@]}"; do
        run_imagetools_create \
            "$(docker_image "$image_user/$image_repo:prod-$arch")" \
            "$(docker_image "$image_user/$image_repo:${prod_date_tags[$arch]}")"
        run_imagetools_create \
            "$(docker_image "$image_user/$image_repo:prod-prev-$arch")" \
            "$(docker_image "$image_user/$image_repo:${prev_date_tags[$arch]}")"
        delete_registry_tag "$image_user/$image_repo:revert-prev-$arch"
    done

    print_image_tags "Updated"
}

move_image_tag() {
    local production_tag
    local production_digest
    local date_tag
    local date_repo
    local date_name
    local date_arch
    local date_digest
    local target_exists=0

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
    require_image "$date_tag"
    if [[ "$production_tag" == *:revert-prev-* ]]; then
        if ! production_digest="$(get_digest "$production_tag" 2>/dev/null)"; then
            target_exists=1
        fi
    else
        require_image "$production_tag"
        production_digest="$(get_digest "$production_tag")"
    fi
    print_image_tags "Current"
    date_digest="$(get_digest "$date_tag")"
    if [ "$target_exists" -eq 0 ] && [ "$production_digest" = "$date_digest" ]; then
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

if [ "${1:-}" = "-y" ]; then
    non_interactive=1
    shift
fi

if [ "$#" -lt 1 ]; then
    usage
fi

action=""
case "$1" in
    p|promote)
        action="promote"
        [ "$#" -eq 3 ] || usage
        ;;
    r|revert)
        action="revert"
        [ "$#" -eq 2 ] || usage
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

if [ "$action" != "inspect" ]; then
    login_to_dockerhub
fi

if [ "$action" = "inspect" ]; then
    parse_repository_name "$1"
    print_image_tags ""
    exit 0
fi

if [ "$action" = "revert" ]; then
    revert_repository "$1"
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
    promote_repository "$1" "$2"
    exit 0
else
    parse_image_name "$1"
fi

verify_image_name
