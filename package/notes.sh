#!/bin/sh
# The text of a release page: the sum, and one command that downloads this release, checks that sum and installs it.
# Usage: package/notes.sh <tag> <archive>
set -eu
sum=$(shasum -a 256 "$2" | cut -d' ' -f1)
url="https://github.com/${GITHUB_REPOSITORY:-tikon-off/key-proxy}/releases/download/$1/KeyProxy.archive"
cat <<EOF
SHA-256 $sum

Install or update: close your agents, then run this in Terminal. macOS asks for your password.

\`\`\`sh
/usr/bin/curl -fsSL --proto =https $url | /usr/bin/sudo /bin/sh -c 'PATH=/usr/bin:/bin; mkdir -p /Library/KeyProxy && D=\$(mktemp -d /Library/KeyProxy/next.XXXXXX) && chmod 755 \$D && cat > \$D/a && echo "$sum  \$D/a" | shasum -a 256 -c && tar -xf \$D/a -C \$D && \$D/helper install'; /usr/bin/sudo -k
\`\`\`

It downloads the package into a new folder only root can write, checks it against the sum above, and installs from it. Nothing downloaded is run before that check. Before you run it, compare the sum with one from someone who has read the code, or build the package yourself: see the README.
EOF
