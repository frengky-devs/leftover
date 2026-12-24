# Sourced by the build scripts. Sets VERSION and BUILD_NUMBER.
# The version lives in git tags only: tag a commit "v1.2.0" to release version 1.2.0.

if [ -z "${VERSION:-}" ]; then
    tag="$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)"
    if [ -z "$tag" ]; then
        VERSION="0.0.0-dev"
    elif [ "$(git rev-list "$tag"..HEAD --count)" = 0 ]; then
        VERSION="${tag#v}"
    else
        VERSION="${tag#v}-dev"
    fi
fi
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
    echo "VERSION must look like 1.2.3 or 1.2.3-beta.1, got: $VERSION" >&2
    exit 1
fi
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
export VERSION BUILD_NUMBER
