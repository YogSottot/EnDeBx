#!/usr/bin/env bash

endebx_clone() {
    local branch="$1" destination="$2" path="$3" primary="$4"
    local repository previous=""
    for repository in "$primary" \
        "https://gitlab.com/YogSottot/EnDeBx.git" \
        "https://gitverse.ru/YogSottot/EnDeBx.git" \
        "https://gitflic.ru/project/yogsottot/endebx.git"; do
        [[ "$repository" == "$previous" ]] && continue
        previous="$repository"
        echo "Trying repository: $repository" >&2
        if GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote --exit-code "$repository" "refs/heads/$branch" >/dev/null; then
            rm -rf -- "${destination:?}"
            if GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=30 clone \
                --branch="$branch" --depth=1 --filter=blob:none --sparse \
                "$repository" "$destination" &&
                GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=30 \
                    -C "$destination" sparse-checkout set --no-cone "/$path"; then
                return 0
            fi
        fi
        echo "Repository unavailable: $repository" >&2
    done
    echo "Unable to download EnDeBx from any repository" >&2
    return 1
}

endebx_download() {
    local url="$1" branch="$2" path="$3" destination="$4"
    local temporary
    temporary=$(mktemp -d) || return 1
    if curl --fail --location --silent --show-error --connect-timeout 30 \
        --speed-limit 1 --speed-time 30 "$url" -o "$temporary/download"; then
        mv -f -- "$temporary/download" "$destination"
        local result=$?
        rm -rf -- "$temporary"
        return "$result"
    fi
    if endebx_clone "$branch" "$temporary/repository" "$path" \
        "https://gitlab.com/YogSottot/EnDeBx.git" &&
        cp -- "$temporary/repository/$path" "$destination"; then
        rm -rf -- "$temporary"
        return 0
    fi
    rm -rf -- "$temporary"
    return 1
}

