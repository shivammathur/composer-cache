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

    curl -fsS "https://api.cloudflare.com/client/v4/zones/$CF_CACHE_ZONE/purge_cache" \
        -H "Authorization: Bearer $CF_CACHE_KEY" -H "Content-Type: application/json" \
        --data '{"tags":["composer-rolling"]}' | jq -e '.success == true'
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
