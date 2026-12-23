#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

die() {
    echo "[ERROR] $*" >&2
    exit 1
}

version=$(sed -n 's/^BS_VERSION_MENU="\([^"]*\)"$/\1/p' vm_menu/bash_scripts/config.sh)
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
    die "Expected BS_VERSION_MENU in X.Y.Z format in vm_menu/bash_scripts/config.sh"

tag="v${version}-stable"
ref="refs/tags/$tag"
case ${1:-create} in
    create)
        status=$(git status --porcelain --untracked-files=normal)
        [[ -z "$status" ]] || die "Commit or stash all changes before creating a release"
        if git show-ref --verify --quiet "$ref"; then
            die "Tag $tag already exists"
        fi
        git tag -a "$tag" -m "Release $tag" HEAD
        printf 'Created %s at %s\nPublish with make public_release\n' "$tag" "$(git rev-parse --short HEAD)"
        ;;
    publish)
        [[ $(git symbolic-ref --quiet HEAD) == refs/heads/main ]] || die "Run make public_release from main"
        git show-ref --verify --quiet "$ref" || die "Missing $tag. Run make release first"
        [[ $(git cat-file -t "$ref") == tag ]] || die "$tag is not an annotated tag"
        head=$(git rev-parse HEAD)
        [[ $(git rev-parse "$ref^{commit}") == "$head" ]] || die "$tag does not point to HEAD"
        git push --atomic --no-follow-tags origin refs/heads/main:refs/heads/main "$ref:$ref"
        ;;
    *)
        die "Usage: make release or make public_release"
        ;;
esac
