#!/usr/bin/env bash
set -euo pipefail

publish_github() {
    if gh release view versions >/dev/null; then
        gh release upload versions ./*.phar --clobber
        gh release edit versions --notes-file versions
        gh release upload versions ./versions --clobber
    else
        gh release create versions ./*.phar ./versions --title versions --notes-file versions
    fi
}

publish_s3() {
    # Use the classic client without optional streaming checksums on this S3-compatible origin.
    export AWS_CONFIG_FILE="$RUNNER_TEMP/composer-aws-config"
    export AWS_DEFAULT_REGION=us-east-1 AWS_REQUEST_CHECKSUM_CALCULATION=when_required
    aws configure set s3.preferred_transfer_client classic
    aws --endpoint-url "$AWS_S3_ENDPOINT" s3 cp . s3://composer/ \
        --recursive --exclude '*' --include '*.phar' --only-show-errors
    aws --endpoint-url "$AWS_S3_ENDPOINT" s3 cp versions s3://composer/versions --only-show-errors

    # Purge by path so previously cached files without a cache tag are evicted too.
    local prefix=artifacts.setup-php.com/composer/ delay
    curl -fsS --retry 3 "https://api.cloudflare.com/client/v4/zones/$CF_CACHE_ZONE/purge_cache" \
        -H "Authorization: Bearer $CF_CACHE_KEY" -H "Content-Type: application/json" \
        --data "$(jq -cn --arg prefix "$prefix" '{prefixes: [$prefix]}')" | jq -e '.success == true'

    for delay in 0 2 5 10; do
        sleep "$delay"
        if curl -fsSL --max-time 20 "https://${prefix}versions" | cmp -s - versions; then
            echo "Verified the public Composer manifest"
            return
        fi
    done
    echo "Public Composer manifest does not match the uploaded release" >&2
    return 1
}

publish_cloudsmith() {
    pipx install cloudsmith-cli
    printf '%s\0' ./*.phar | xargs -0 -n 1 -P 4 bash ../scripts/cds
    bash ../scripts/cds versions
}

cd dist
case "$1" in
    github) publish_github ;;
    s3) publish_s3 ;;
    cloudsmith) publish_cloudsmith ;;
    *) exit 1 ;;
esac
