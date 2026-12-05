#!/bin/sh
set -eu

shell=${1:-sh}
"$shell" bin/forge --help >/dev/null
"$shell" bin/forge --version
"$shell" bin/forge request view --help >/dev/null
