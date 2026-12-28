#!/bin/sh
# The text of a release page: the sum, and the command that runs this release's install.sh.
# Usage: package/notes.sh <tag> <archive>
set -eu
sum=$(shasum -a 256 "$2" | cut -d' ' -f1)
base="https://github.com/${GITHUB_REPOSITORY:-tikon-off/key-proxy}/releases/download/$1"
cat <<EOF2
SHA-256 of KeyProxy.archive: $sum

Install or update: close your agents, then run this in Terminal. It asks for the password of this Mac.

\`\`\`sh
curl -fsSL $base/install.sh | sh
\`\`\`

[install.sh]($base/install.sh) downloads the package, checks it against the sum above, and only then installs it. Read it before you run it if you like; it is short. To check the sum yourself, compare it with one from someone who has read the code, or build the package yourself: see the README.
EOF2
