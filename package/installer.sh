#!/bin/sh
# Writes install.sh of a release: a script that downloads this release, checks its SHA-256 and only then installs it.
# Usage: package/installer.sh <tag> <archive> > install.sh
set -eu
sum=$(shasum -a 256 "$2" | cut -d' ' -f1)
url="https://github.com/${GITHUB_REPOSITORY:-tikon-off/key-proxy}/releases/download/$1/KeyProxy.archive"
cat <<EOF
#!/bin/sh
# Installs or updates Key Proxy ${1#v}. Close your agents first.
# It downloads the package into a new folder only root can write, checks it against the SHA-256 below,
# and installs from it. Nothing downloaded runs before that check. Nothing is deleted.
# With a file name, it installs that file instead of downloading, if its sum is the same:
#   sh install.sh ~/Downloads/KeyProxy.archive

url="$url"
sum="$sum"

# Everything is in one function, called on the last line, so a download cut short runs nothing.
install_key_proxy() {
    echo "Installing Key Proxy ${1#v}. Terminal asks for the password of this Mac."
    if [ -n "\${1:-}" ]; then /bin/cat -- "\$1"; else /usr/bin/curl -fsSL --proto =https "\$url"; fi | /usr/bin/sudo /bin/sh -c '
        PATH=/usr/bin:/bin
        mkdir -p /Library/KeyProxy &&
        D=\$(mktemp -d /Library/KeyProxy/next.XXXXXX) && chmod 755 "\$D" &&
        cat > "\$D/a" &&
        echo "\$0  \$D/a" | shasum -a 256 -c &&
        tar -xf "\$D/a" -C "\$D" &&
        "\$D/helper" install' "\$sum"
    status=\$?
    /usr/bin/sudo -k
    return \$status
}

install_key_proxy "\$@"
EOF
