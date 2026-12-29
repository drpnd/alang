#!/bin/bash
# The tests of pages in Chrome: lib/web.al on a page (web_page_check.js),
# the service worker of a site (web/service.js, web_service_check.js),
# a program in a worker of a page (lib/web_worker.al, web_worker_check.js)
# and a page without a script of its own (web/start.js, web/alang-web.sh,
# web/serve.py).  Builds the sites with web/alang-web.sh into a temp folder
# (the site of the worker twice: the same files.json) and runs the checks,
# which say why when there is no Chrome.
#
#   bash lib/tests/web_chrome.sh [page|service|worker]...     (all by default)
#
# ALANG_COMPILER and DFVM_AS name the self-hosting tools, as for the
# other tests; WEB_SPINS, WEB_KILLS and WEB_WAIT_MS: web_worker_check.js.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
. "$ROOT/selfhost/tests/common.sh"
use_compiler || exit 1
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || exit 1
command -v deno > /dev/null || { echo "lib/tests/web_chrome.sh needs deno"; exit 1; }
export ALANG_COMPILER DFVM_AS
[ $# -eq 0 ] && set -- page service worker
STATUS=0

for what in "$@"; do
    case "$what" in
    page)
        mkdir -p "$WORK/page-src"
        cp lib/tests/web_page_test.html "$WORK/page-src/index.html"
        cp lib/tests/pictures/photo.jpg lib/tests/pictures/huge.png lib/tests/pictures/clip.mov \
            lib/tests/pictures/sound.mp4 lib/tests/pictures/opus.mp4 lib/tests/pictures/sound.mov \
            lib/tests/pictures/late.mp4 \
            lib/tests/web_page_test.css "$WORK/page-src/"
        web/alang-web.sh lib/tests/web_page_test.al "$WORK/page" --site "$WORK/page-src" > /dev/null || exit 1
        deno run -A lib/tests/web_page_check.js "$WORK/page" || STATUS=1
        ;;
    service)
        mkdir -p "$WORK/service-src"
        cp lib/tests/web_service_test.html "$WORK/service-src/index.html"
        web/alang-web.sh lib/tests/web_page_test.al "$WORK/service" --service lib/tests/web_service_test.al \
            --site "$WORK/service-src" > /dev/null || exit 1
        deno run -A lib/tests/web_service_check.js "$WORK/service" || STATUS=1
        ;;
    worker)
        mkdir -p "$WORK/worker-src"
        cp lib/tests/web_worker_test.html "$WORK/worker-src/index.html"
        cp lib/tests/web_worker_failed.html "$WORK/worker-src/failed.html"
        for site in worker worker2; do
            web/alang-web.sh lib/tests/web_worker_page.al "$WORK/$site" --worker lib/tests/web_worker_test.al \
                --site "$WORK/worker-src" > /dev/null || exit 1
        done
        if ! cmp -s "$WORK/worker/files.json" "$WORK/worker2/files.json"; then
            echo "FAIL web worker: two builds give two lists of files"
            diff "$WORK/worker/files.json" "$WORK/worker2/files.json" | head
            STATUS=1
        fi
        deno run -A lib/tests/web_worker_check.js "$WORK/worker" || STATUS=1
        ;;
    *)
        echo "web_chrome.sh: page, service or worker" >&2
        exit 2
        ;;
    esac
done
exit $STATUS
