#!/usr/bin/env bash
set -euo pipefail

channels=(stable preview snapshot 1 2)
php_versions=(5.3 5.4 5.5 5.6 7.0 7.1 7.2 7.3 7.4 8.0 8.1 8.2 8.3 8.4 8.5 8.6 8.7)

prepare() {
    local status checksum versions version
    mkdir -p sources
    curl -fsSL --retry 3 https://getcomposer.org/versions -o sources/versions
    if [[ ${FORCE:-false} != true ]]; then
        status=$(curl -sSL --retry 3 -w '%{http_code}' -o published \
            "https://github.com/$GITHUB_REPOSITORY/releases/download/versions/versions")
        if [[ $status == 200 ]] && cmp -s sources/versions published; then
            echo "No new releases"
            return
        elif [[ $status != 200 && $status != 404 ]]; then
            echo "Could not check published manifest (HTTP $status)" >&2
            return 1
        fi
    fi

    checksum=$(curl -fsSL --retry 3 https://composer.github.io/installer.sig)
    curl -fsSL --retry 3 https://getcomposer.org/installer -o installer
    echo "$checksum  installer" | sha384sum -c -

    # Download each signed PHAR once, even when several channels share it.
    versions=$(jq -er --args '[.[$ARGS.positional[]][].version] | unique[]' "${channels[@]}" < sources/versions)
    while read -r version; do
        if [[ $version =~ ^[a-f0-9]{40}$ ]]; then
            php installer --snapshot --install-dir=sources --filename="$version.phar"
            # The snapshot URL can move between fetching the manifest and the PHAR.
            php "sources/$version.phar" --no-ansi -V | grep -F "$version"
        else
            php installer --version="$version" --install-dir=sources --filename="$version.phar"
        fi
        php -r "new Phar(\$argv[1]);" "sources/$version.phar"
    done <<< "$versions"

    echo "versions=$(jq -cn --args '$ARGS.positional' "${php_versions[@]}")" >> "$GITHUB_OUTPUT"
}

source_phar() {
    local channel=$1 php_version=$2 php_id
    # Match the installer's first compatible candidate for the whole PHP minor.
    php_id=$((${php_version%.*} * 10000 + ${php_version#*.} * 100 + 99))
    jq -er --arg channel "$channel" --argjson php "$php_id" \
        'first(.[$channel][] | select(.["min-php"] <= $php) | "sources/\(.version).phar")' sources/versions
}

build() {
    local php_version=$1 channel source phar
    if [[ $(php -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;') != "$php_version" ]]; then
        echo "Expected PHP $php_version" >&2
        return 1
    fi
    mkdir -p dist
    for channel in "${channels[@]}"; do
        source=$(source_phar "$channel" "$php_version")
        phar="dist/composer-$php_version-$channel.phar"
        cp "$source" "$phar"
        echo "Checking $phar"
        php "$phar" --no-ansi -V
    done
}

assemble() {
    local channel php_version version source
    cp sources/versions dist/versions
    for channel in "${channels[@]}"; do
        version=$(jq -er --arg channel "$channel" '.[$channel][0].version' sources/versions)
        cp "sources/$version.phar" "dist/composer-$channel.phar"
        for php_version in "${php_versions[@]}"; do
            source=$(source_phar "$channel" "$php_version")
            cmp "$source" "dist/composer-$php_version-$channel.phar"
        done
    done
    local phars=(dist/*.phar)
    if (( ${#phars[@]} != (${#php_versions[@]} + 1) * ${#channels[@]} )); then
        echo "Unexpected PHARs in release" >&2
        return 1
    fi
    sha256sum "${phars[@]}" dist/versions
}

case "$1" in
    prepare) prepare ;;
    build) build "$2" ;;
    assemble) assemble ;;
    *) exit 1 ;;
esac
