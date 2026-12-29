#!/bin/bash
# Lines "HAND ..." ask for the real keyboard and mouse of that Mac: macOS takes some answers only from them.
# Installs the package on a THROWAWAY virtual Mac and attacks it as an ordinary program of the same user would.
# It adds an administrator, the hosts file and the trusted certificates: never run it on a Mac you use.
#   tests/mac.sh prepare
#   [PARTS="changes window"] tests/mac.sh [old key-proxy script [archive of an earlier version]]       needs out/KeyProxy.archive and the built TestClient
set -uo pipefail
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only in a virtual Mac that is thrown away afterwards"; exit 2; }
cd "$(dirname "$0")/.."
csrutil status
D=/Library/KeyProxy SEEN=/tmp/seen.txt PASSWORD=Test-pass-1 BAD=0
APP="$D/Key Proxy.app/Contents/MacOS/Key Proxy"
mkdir -p out/shots

ok() { echo "ok    $1"; }
no() { echo "FAIL  $1"; BAD=1; }
has() { case $2 in *"$3"*) ok "$1" ;; *) no "$1: expected \"$3\", got \"$2\"" ;; esac; }
hasnt() { case $2 in *"$3"*) no "$1: got \"$2\"" ;; *) ok "$1" ;; esac; }
front() { lsappinfo front | xargs lsappinfo info -only name | head -1; }
get() { curl -q -s --noproxy '*' --max-time 10 -w ' %{http_code}' "http://127.0.0.1:8091$1" "${@:2}"; }
fails() { local what=$1; shift; if "$@" >/dev/null 2>&1; then no "$what"; else ok "$what"; fi; }

HOSTS="api.anthropic.com api.tavily.com api.firecrawl.dev api.search.brave.com api.openai.com api.mistral.ai api.github.com api.weather.test elsewhere.test"
# A second administrator and a trusted certificate. With SIP on macOS asks about both, and takes the answers only
# from a real keyboard and mouse: run "tests/mac.sh prepare" once by hand and take copies of that machine.
prepare() {
    id kptest >/dev/null 2>&1 || sudo sysadminctl -addUser kptest -password $PASSWORD -admin
    [ -f ~/test.pem ] && return
    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=test -keyout /tmp/k.pem -out /tmp/c.pem \
        -addext "subjectAltName=$(printf 'DNS:%s,' $HOSTS | sed 's/,$//')" -addext extendedKeyUsage=serverAuth 2>/dev/null
    sudo security authorizationdb write com.apple.trust-settings.admin allow 2>/dev/null
    sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain /tmp/c.pem && cat /tmp/k.pem /tmp/c.pem > ~/test.pem
}
services_here() {
    : > $SEEN; chmod 666 $SEEN
    sudo python3 tests/upstream.py ~/test.pem $SEEN & sleep 2
    echo "127.0.0.1 $HOSTS" | sudo tee -a /etc/hosts >/dev/null
}

install_package() {    # the command from the README; with "old", the one of the versions before 0.3.1, whose helper wants it
    local archive=${1:-out/KeyProxy.archive} sum; sum=$(shasum -a 256 "$archive" | cut -d' ' -f1)
    if [ "${2:-}" = old ]; then
        /usr/bin/sudo /bin/sh -c 'PATH=/usr/bin:/bin; D=/Library/KeyProxy/next; rm -rf $D; mkdir -p $D && cat > $D/a && echo "'"$sum"'  $D/a" | shasum -a 256 -c && tar -xf $D/a -C $D && $D/helper install' < "$archive" 2>&1
    else
        /usr/bin/sudo /bin/sh -c 'PATH=/usr/bin:/bin; mkdir -p /Library/KeyProxy && D=$(mktemp -d /Library/KeyProxy/next.XXXXXX) && chmod 755 $D && cat > $D/a && echo "'"$sum"'  $D/a" | shasum -a 256 -c && tar -xf $D/a -C $D && $D/helper install' < "$archive" 2>&1
    fi
}

# Root puts the test client in the window's place, so the helper talks to it. The helper itself is the shipped one.
client_instead_of_window() {
    launchctl bootout "gui/$(id -u)/local.key-proxy.app" 2>/dev/null
    # Exchanged whole, as an update does it: macOS may refuse to change a program in its place.
    rm -rf /tmp/client.app; cp -R "$D/Key Proxy.app" /tmp/client.app; cp .build/debug/TestClient "/tmp/client.app/Contents/MacOS/Key Proxy"
    codesign -f -s - -o runtime /tmp/client.app 2>/dev/null
    sudo rm -rf "$D/Key Proxy.app"; sudo cp -R /tmp/client.app "$D/Key Proxy.app"
    sudo launchctl kickstart -k system/local.key-proxy.helper; sleep 1
}
# asked <picture> <password, or "cancel"> <change...>: answers the password window
asked() {
    local shot=$1 word=$2; shift 2
    "$APP" "$@" > /tmp/answer 2>&1 & local job=$!
    sleep 2.5; screencapture -x "out/shots/$shot.png"
    if [ "$word" = cancel ]; then /tmp/keys cancel; else /tmp/keys password "$word"; fi
    for _ in $(seq 50); do kill -0 $job 2>/dev/null || break; sleep 0.5; done
    if kill $job 2>/dev/null; then echo "no answer" >> /tmp/answer; fi
    cat /tmp/answer
}

# Removes the program. macOS asks in a window about the account; only the real mouse can answer.
remove() {
    sudo $D/helper uninstall > /tmp/removal 2>&1 & local job=$!
    until grep -q "administer the computer" /tmp/removal || ! kill -0 $job 2>/dev/null; do sleep 1; done
    sleep 5; kill -0 $job 2>/dev/null && echo "HAND click:571,328" >&2
    wait $job; cat /tmp/removal
}

# Presses the button of the window that carries this identifier.
windows() { echo "=$(osascript -e 'tell application "System Events" to tell process "Key Proxy" to count windows')"; }
pressable() {    # |add|off|...
    osascript -e 'tell application "System Events" to tell process "Key Proxy"' -e 'set r to "|"' -e 'repeat with e in (get entire contents of window 1)' -e 'try' \
        -e 'set r to r & (value of attribute "AXIdentifier" of e) & "|"' -e 'end try' -e 'end repeat' -e 'return r' -e 'end tell'
}
press() {
    osascript - "$1" <<'S'
on run a
    tell application "System Events" to tell process "Key Proxy"
        repeat with e in (get entire contents of window 1)
            try
                if value of attribute "AXIdentifier" of e is item 1 of a then
                    perform action "AXPress" of e
                    return "pressed"
                end if
            end try
        end repeat
    end tell
    return "no button " & item 1 of a
end run
S
}

# From the old script to an earlier version, then to this one. The services here have names the program knows only now.
part_update() {
    echo "== an update of an earlier version"
    sudo mkdir -p $D; sudo tee $D/key-proxy < "$1" >/dev/null; sudo chmod 755 $D/key-proxy
    printf 'sk-ant-old-key-A111\ntvly-old-key-T111\nfc-old-key-F1111\n\n' | sudo $D/key-proxy install >/dev/null
    printf 'own-old-key-W111\n' | sudo $D/key-proxy add gemini https://api.weather.test 'Authorization: Bearer' all >/dev/null
    install_package "$2" old | tail -1
    python3 tests/upstream.py - $SEEN 8000 & local model=$!; sleep 1
    client_instead_of_window; has "a local model of one's own is added" "$(asked update-1-local $PASSWORD local omlx "" 0 127.0.0.1:8000)" "done, checked: true"
    local before; echo $(( $(date +%s) + 3000 )) | sudo tee $D/on/tavily >/dev/null; echo 0 | sudo tee $D/on/firecrawl >/dev/null
    before=$(cat $D/services.json; grep . $D/on/*; sudo sh -c "shasum $D/private/*.key")
    local said; said=$(install_package); echo "$said"
    has "keys are kept" "${said//$'\xc2\xa0'/ }" "Anthropic •••• A111, Tavily •••• T111, Firecrawl •••• 1111, gemini •••• W111"
    [ "$before" = "$(cat $D/services.json; grep . $D/on/*; sudo sh -c "shasum $D/private/*.key")" ] && ok "the list, the terms and the keys are as they were" || no "the list, a term or a key has changed"
    : > $SEEN; get /v1/messages >/dev/null; get /tavily/search >/dev/null; get /gemini/any/path >/dev/null; get /omlx/v1/models >/dev/null; kill $model
    has "the same addresses, the same keys" "$(cat $SEEN)" "api.anthropic.com /v1/messages sk-ant-old-key-A111
api.tavily.com /search tvly-old-key-T111
api.weather.test /any/path own-old-key-W111
127.0.0.1:8000 /v1/models none"
    has "what was off is off" "$(get /firecrawl/v2/search)" switched_off
    has "a service that came with this version" "$(get /)" '"deepseek":false'
}

part_move() {
    echo "== the old version, by its own script"
    sudo mkdir -p $D; sudo tee $D/key-proxy < "$1" >/dev/null; sudo chmod 755 $D/key-proxy
    printf 'sk-ant-old-key-A111\ntvly-old-key-T111\nfc-old-key-F1111\n\n' | sudo $D/key-proxy install | tail -4
    printf 'own-old-key-W111\n' | sudo $D/key-proxy add weather https://api.weather.test 'Authorization: Bearer' all | tail -1
    has "old version works" "$(get /weather/x)" 200
    echo "== a line of the old list that would send a key elsewhere"
    sudo cp $D/services /tmp/services; echo 'openai|https://elsewhere.test|Authorization: Bearer|all' | sudo tee -a $D/services >/dev/null
    has "is refused by name" "$(install_package)" "“openai” of the earlier list does not fit"
    has "the old version goes on" "$(get /weather/x)" 200
    [ -f $D/services.json ] && no "the new list is left behind" || ok "and nothing new is in force"
    sudo cp /tmp/services $D/services
    echo "== a program takes the port the moment it is free"
    cp $SEEN /tmp/before
    python3 - <<'P' & local thief=$!
import socket, time
while True:
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try: s.bind(("127.0.0.1", 8091)); s.listen(); time.sleep(300)
    except OSError: s.close(); time.sleep(0.01)
P
    local said; said=$(install_package); echo "$said"
    has "the failure names the program" "$said" "taken by the program"
    has "and says the old version is stopped" "$said" "STOPPED"
    [ -f $D/services.json ] && no "the new list is left behind" || ok "nothing of the new version is in force"
    kill $thief; sleep 14
    has "the old version comes back by itself" "$(get /weather/x)" 200
    echo "== the move"
    said=$(install_package); echo "$said"
    has "keys are kept" "${said//$'\xc2\xa0'/ }" "Anthropic •••• A111, Tavily •••• T111, Firecrawl •••• 1111, weather •••• W111"
    : > $SEEN
    get /v1/messages >/dev/null; get /anthropic/v1/messages >/dev/null; get /tavily/search >/dev/null; get /weather/any/path >/dev/null
    has "the same addresses, the same keys" "$(cat $SEEN)" "api.anthropic.com /v1/messages sk-ant-old-key-A111
api.anthropic.com /v1/messages sk-ant-old-key-A111
api.tavily.com /search tvly-old-key-T111
api.weather.test /any/path own-old-key-W111"
    has "the list for programs" "$(get /)" '"firecrawl":true'
    ls $D | grep -xE 'key-proxy|services|next(\..*)?|.*\.old' && no "old files are left" || ok "old files are gone"
    echo "== an ordinary program tries"
    for file in $D $D/helper $D/caddy "$APP" $D/services.json $D/Caddyfile $D/on/tavily /Library/LaunchDaemons/local.key-proxy.helper.plist; do
        fails "cannot change $file" test -w "$file"
    done
    fails "cannot list the keys" ls $D/private
    fails "cannot read a key" cat $D/private/tavily.key
    fails "cannot move the program away" mv "$D/Key Proxy.app" /tmp/
    hasnt "no key in the log" "$(cat $D/log/key-proxy.log)" old-key
    hasnt "no key in the configuration" "$(cat $D/Caddyfile $D/services.json)" old-key
    echo "== a changed package, then removal"
    local sum=0000
    said=$(/usr/bin/sudo /bin/sh -c 'PATH=/usr/bin:/bin; mkdir -p /Library/KeyProxy && D=$(mktemp -d /Library/KeyProxy/next.XXXXXX) && chmod 755 $D && cat > $D/a && echo "'"$sum"'  $D/a" | shasum -a 256 -c && echo RUN' < out/KeyProxy.archive 2>&1)
    hasnt "a wrong sum stops the installation" "$said" RUN
    has "the installed helper does not install itself" "$(sudo $D/helper install 2>&1)" "as the README says"
    install_package | tail -1
    ls $D | grep -xE 'next(\..*)?' && no "an unpacked package is left" || ok "the next installation takes away what a wrong sum left"
    has "the removal says what macOS will ask" "$(remove)" "If macOS asks"
    has "and that the account is gone" "$(cat /tmp/removal)" "The account is removed"
    ls -d $D /Library/Launch*/local.key-proxy* 2>/dev/null && no "something is left" || ok "nothing is left"
    fails "the account is gone" id _keyproxy
}

# With OpenAI switched on and the window open. A dead helper refuses everybody, so the same helper process must
# have been started by the window before and must do what the window asks right after.
part_stranger() {
    cp .build/debug/TestClient /tmp/client; codesign -f -s - -o runtime /tmp/client 2>/dev/null
    local helper; helper=$(pgrep -f "^$D/helper\$")    # not the name service, which is "helper dns"
    [ -n "$helper" ] && ok "the helper runs because the window has called it" || no "no helper runs"
    has "another program is refused" "$(/tmp/client add brave stolen-key-0000 0)" "helper did not answer"
    has "nor may it switch off" "$(/tmp/client off openai)" refused
    has "OpenAI is still on" "$(get /openai/v1/models)" 200
    press access-openai; sleep 1
    screencapture -x out/shots/window-off.png
    has "the helper does it for the window" "$(get /openai/v1/models)" switched_off
    has "and is the same process" "[$(pgrep -f "^$D/helper\$")]" "[${helper:-none}]"
}

part_changes() {
    install_package | tail -1
    client_instead_of_window
    echo "== add"
    has "add OpenAI" "$(asked add-openai $PASSWORD add openai sk-good-0001Ab12 0)" "done, checked: true"
    hasnt "the password is good for nothing else" "$(cat /tmp/answer)" REUSED
    [ $BAD = 0 ] || return    # nothing below can work
    has "OpenAI works" "$(get /openai/v1/models)" 200
    has "with that key" "$(tail -1 $SEEN)" "api.openai.com /v1/models sk-good-0001Ab12"
    has "a refused key is not kept" "$(asked add-refused $PASSWORD add mistral sk-bad-0002 60)" "did not accept this key"
    has "nor when the service is down" "$(asked add-down $PASSWORD add mistral sk-down-0003 60)" "Could not check the key"
    has "a redirect is not followed" "$(asked add-moved $PASSWORD add mistral sk-moved-0004 60)" "Could not check the key"
    hasnt "the key did not go elsewhere" "$(cat $SEEN)" elsewhere.test
    has "Mistral is not there" "$(get /mistral/v1/models)" no_key
    has "add an own service" "$(asked add-own $PASSWORD add "Forecast" own-good-0005Zz99 15 api.weather.test)" "done, checked: false"
    has "at its Latin address" "$(get /forecast/v1/x)" 200
    has "the longest texts fit" "$(asked add-longest cancel add "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWW" own-good-0006Yy88 0 a-very-long-name-of-service.of-some-company.example.com:8443)" cancelled
    has "add Firecrawl" "$(asked add-firecrawl $PASSWORD add firecrawl fc-good-0007Qq77 60)" "checked: true"
    echo "== models: another vendor, and on this Mac"
    has "add another model" "$(asked add-model $PASSWORD model "Groq" groq-good-0011Mm33 0 api.weather.test /openai/v1)" "done, checked: false"
    : > $SEEN; curl -q -s --noproxy '*' -H "X-Api-Key: made-up" http://127.0.0.1:8091/groq/openai/v1/chat/completions -d '{}' >/dev/null
    has "its key goes there, not the one the program sent" "$(cat $SEEN)" "api.weather.test /openai/v1/chat/completions groq-good-0011Mm33"
    has "nothing but the model is open" "$(get /groq/openai/v1/files)" path_not_allowed
    echo "== a known company, corrected"
    has "a second key of OpenAI" "$(asked add-second $PASSWORD draft openai "OpenAI work" sk-good-0014Tt55 0)" "done, checked: true"
    : > $SEEN; get /openai-work/v1/models >/dev/null; get /openai/v1/models >/dev/null
    has "each address has its own" "$(cat $SEEN)" "api.openai.com /v1/models sk-good-0014Tt55
api.openai.com /v1/models sk-good-0001Ab12"
    has "a refused second key is not kept" "$(asked add-second-refused $PASSWORD draft openai "OpenAI third" sk-bad-0015 0)" "did not accept this key"
    has "an address that is not usual" "$(asked add-elsewhere $PASSWORD draft openai "OpenAI other" sk-good-0016Vv66 0 api.weather.test/openai/v1)" "done, checked: false"
    : > $SEEN; get /openai-other/openai/v1/models >/dev/null; has "is used as it was approved" "$(cat $SEEN)" "api.weather.test /openai/v1/models sk-good-0016Vv66"
    has "a taken name is refused" "$("$APP" draft openai "OpenAI" sk-good-0017 0 api.weather.test/v1)" "is taken"
    has "the longest warning fits" "$(asked add-longest-warning cancel draft kimi-code-china "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWW" own-good-0006Yy88 0 a-very-long-name-of-service.of-some-company.example.com:8443/a-very-long-path-of-40-character/api/v1 /files)" cancelled
    has "the longest address fits" "$(asked add-longest-model cancel model "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWW" own-good-0006Yy88 0 a-very-long-name-of-service.of-some-company.example.com:8443 /a-very-long-path-of-40-character/api/v1)" cancelled
    python3 tests/upstream.py - $SEEN 11434 & local ollama=$!; python3 tests/upstream.py - $SEEN 1234 sk-lm-good-0012 & sleep 1
    has "add Ollama without a key" "$(asked add-ollama $PASSWORD add ollama "" 60)" "done, checked: true"
    has "it is in the list" "$(get /)" '"ollama":true'
    : > $SEEN; has "it answers" "$(get /ollama/api/tags)" 200; has "without a key" "$(cat $SEEN)" "127.0.0.1:11434 /api/tags none"
    has "nobody can download a model through it" "$(get /ollama/api/pull)" path_not_allowed
    has "a local model is not at another address" "$("$APP" local "Mine" "" 0 192.168.1.2:80)" "error: Port: a number"
    has "nor is it this program itself" "$("$APP" local "Mine" "" 0 127.0.0.1:8091)" "error: Port 8091"
    has "LM Studio wants its key" "$(asked add-lm-none $PASSWORD add lm-studio "" 0)" "wants a key"
    has "add LM Studio with its key" "$(asked add-lm $PASSWORD add lm-studio sk-lm-good-0012 0)" "done, checked: true"
    : > $SEEN; get /lm-studio/v1/models >/dev/null; has "which goes there" "$(cat $SEEN)" "127.0.0.1:1234 /v1/models sk-lm-good-0012"
    has "a key for Ollama's port" "$(asked add-local $PASSWORD local "My model" loc-good-0013Nn44 0 127.0.0.1:11434)" "done, checked: true"
    has "is taken away again" "$(asked take-away $PASSWORD replace my-model "")" done
    fails "its file is gone" sudo test -e $D/private/my-model.key
    : > $SEEN; get /my-model/v1/models >/dev/null; has "and requests go without it" "$(cat $SEEN)" "127.0.0.1:11434 /v1/models none"
    kill $ollama; sleep 1; has "a program that does not run is named" "$(get /ollama/api/tags)" local_not_running
    "$APP" off ollama >/dev/null; has "it is switched off like the others" "$(get /ollama/api/tags)" switched_off
    echo "== the password"
    has "a wrong one changes nothing" "$(asked wrong wrong-word delete openai)" "no answer"; screencapture -x out/shots/wrong-after.png; /tmp/keys cancel
    has "cancelled" "$(asked delete cancel delete openai)" cancelled
    has "OpenAI is still there" "$(get /openai/v1/models)" 200
    "$APP" delete openai >/tmp/first 2>&1 & sleep 2
    has "a second window cannot be slipped in" "$("$APP" delete firecrawl)" "already asking"
    has "switching off works meanwhile" "$("$APP" off firecrawl)" off
    has "at once" "$(get /firecrawl/v2/search)" switched_off
    /tmp/keys cancel; sleep 1
    /usr/bin/security authorizationdb write local.key-proxy.change allow 2>/dev/null & /tmp/keys cancel; wait $!
    has "the rule that asks for the password is not changed" "$(security authorizationdb read local.key-proxy.change 2>/dev/null)" "<string>user</string>"
    echo "== replace, switch on"
    has "a refused key does not replace" "$(asked replace-refused $PASSWORD replace firecrawl fc-bad-0008)" "did not accept this key"
    has "still off after that" "$(get /firecrawl/v2/search)" switched_off
    has "switch on for 15 minutes" "$(asked on-15 $PASSWORD on firecrawl 15)" "done"
    get /firecrawl/v2/search >/dev/null; has "the old key is still in use" "$(tail -1 $SEEN)" fc-good-0007Qq77
    has "replace" "$(asked replace $PASSWORD replace firecrawl fc-good-0009Rr66)" "checked: true"
    get /firecrawl/v2/search >/dev/null; has "the new key is in use" "$(tail -1 $SEEN)" fc-good-0009Rr66
    local left=$(( $(cat $D/on/firecrawl) - $(date +%s) )); [ $left -gt 600 ] && [ $left -le 900 ] && ok "the time limit stayed: $left s" || no "time limit: $left s"
    has "for an hour" "$(asked on-60 cancel on firecrawl 60)" cancelled
    has "until switched off" "$(asked on-0 cancel on firecrawl 0)" cancelled
    has "a date that has passed is refused before the password" "$("$APP" on firecrawl 2000-01-01)" "has passed"
    has "switch on for a week" "$(asked on-week $PASSWORD on firecrawl 10080)" "done"
    left=$(( $(cat $D/on/firecrawl) - $(date +%s) )); [ $left -gt 590000 ] && [ $left -le 608400 ] && ok "a week: $left s" || no "a week: $left s"
    local tomorrow; tomorrow=$(date -v+1d +%F)    # taken once: midnight may pass during the test
    has "switch on until tomorrow" "$(asked on-date $PASSWORD on firecrawl $tomorrow)" "done"
    has "to the end of that day" "$(cat $D/on/firecrawl)" "$(date -j -v+1d -f '%F %T' "$tomorrow 00:00:00" +%s)"
    echo $(( $(date +%s) + 2 )) | sudo tee $D/on/forecast >/dev/null; sudo launchctl kill KILL system/local.key-proxy.helper; sleep 3
    has "it runs out with helper and window closed" "$(get /forecast/v1/x)" switched_off
    echo "== failures in the middle"
    local list; list=$(cat $D/services.json); sudo chflags uchg $D/Caddyfile
    has "the configuration cannot be written" "$(asked add-failed $PASSWORD add mistral sk-good-0010 0)" "error"
    sudo chflags nouchg $D/Caddyfile
    [ "$list" = "$(cat $D/services.json)" ] && ok "the list is as it was" || no "the list has changed"
    fails "the new key is gone" sudo test -e $D/private/mistral.key
    has "the rest works" "$(get /openai/v1/models)" 200
    sudo launchctl kill KILL system/local.key-proxy; sleep 12
    has "Caddy comes back after a crash" "$(get /openai/v1/models)" 200
    sudo launchctl bootout system/local.key-proxy; sleep 1; python3 -m http.server 8091 --bind 127.0.0.1 >/dev/null 2>&1 & local thief=$!
    for _ in $(seq 40); do nc -z 127.0.0.1 8091 && break; sleep 0.5; done
    has "the real reason is known" "$("$APP" health)" "taken by the program"
    has "also after Start Again" "$("$APP" restart)" "taken by the program"
    kill $thief; has "Start Again" "$("$APP" restart)" "running: true"
    echo "== delete"
    has "delete" "$(asked delete-done $PASSWORD delete openai)" done
    has "access is gone at once" "$(get /openai/v1/models)" no_key
    fails "the key file is gone" sudo test -e $D/private/openai.key
    hasnt "no key in the log" "$(cat $D/log/key-proxy.log)" good-00
    hasnt "no key in the system log" "$(log show --last 10m --predicate 'process == "helper" OR process == "Key Proxy" OR process == "caddy"' 2>/dev/null)" good-00
}

# A word per agent. None of the agent commands asks for the password: each must answer by itself.
part_agents() {
    echo "== agents"
    pgrep -f tests/upstream.py >/dev/null || services_here    # part_intercept and part_subscription take the stand-ins away
    install_package | tail -1
    client_instead_of_window
    has "add OpenAI" "$(asked agents-openai $PASSWORD add openai sk-good-0001Ab12 0)" "done, checked: true"
    has "add Firecrawl" "$(asked agents-firecrawl $PASSWORD add firecrawl fc-good-0007Qq77 0)" "checked: true"
    as() { get "$2" -H "Authorization: Bearer $1"; }    # as <word> <path>
    local a b; a=$("$APP" agent-add "Claude Code"); b=$("$APP" agent-add Codex)
    has "add an agent" "$a" "done "; has "and another" "$b" "done "
    a=${a#done }; b=${b#done }
    [ -n "$a" ] && [ "$a" != "$b" ] && ok "their words differ: $a, $b" || no "words: $a, $b"
    has "the list is readable and root's" "$(stat -f '%Sp %Su' $D/agents.json)" "-rw-r--r-- root"
    fails "an ordinary program cannot change it" test -w $D/agents.json
    : > $SEEN; has "a word goes through" "$(as $a /openai/v1/models)" 200
    has "and the real key in its place" "$(cat $SEEN)" "api.openai.com /v1/models sk-good-0001Ab12"
    has "close OpenAI to the second" "$("$APP" agent-close $b openai)" done
    has "it is closed to it" "$(as $b /openai/v1/models)" closed_for_agent
    has "also with the word in X-Api-Key" "$(get /openai/v1/models -H "X-Api-Key: $b")" closed_for_agent
    has "not to the first" "$(as $a /openai/v1/models)" 200
    has "nor to an unnamed one" "$(as none /openai/v1/models)" 200
    has "the rest stays open to it" "$(as $b /firecrawl/v2/search)" 200
    has "the log names the agent" "$(cat $D/log/key-proxy.log)" "\"agent\":\"$b\""
    has "and the unknown one as unnamed" "$(tail -3 $D/log/key-proxy.log)" '"agent":"unnamed"'
    hasnt "no header value in the log" "$(cat $D/log/key-proxy.log)" Bearer
    hasnt "no key in the log" "$(cat $D/log/key-proxy.log)" good-00
    has "open it again" "$("$APP" agent-open $b openai)" done
    has "it goes through" "$(as $b /openai/v1/models)" 200
    echo "== what the helper refuses"
    has "a word that would change the configuration" "$("$APP" agent-rename $a 'x) respond')" "error: Word"
    has "another agent's word" "$("$APP" agent-rename $a $b)" "Another program has this word"
    has "a service that is not there" "$("$APP" agent-close $a nobody)" "no such service"
    cp .build/debug/TestClient /tmp/client; codesign -f -s - -o runtime /tmp/client 2>/dev/null
    has "a new one with a word of its own" "$("$APP" agent-add Codex my-codex openai)" "done my-codex"
    has "what it was added without is closed" "$(as my-codex /openai/v1/models)" closed_for_agent
    has "a taken word is refused" "$("$APP" agent-add Codex my-codex)" "Another program has this word"
    has "nor one for a service that is not there" "$("$APP" agent-add Codex other nobody)" "no such service"
    has "it goes again" "$("$APP" agent-delete my-codex)" done
    has "another program is refused" "$(/tmp/client agent-add x)" "helper did not answer"
    echo "== rename, delete of a service, update"
    has "close before renaming" "$("$APP" agent-close $a openai)" done
    has "rename" "$("$APP" agent-rename $a my-agent)" "done my-agent"
    has "still closed under the new word" "$(as my-agent /openai/v1/models)" closed_for_agent
    has "the old word is unnamed" "$(as $a /openai/v1/models)" 200
    has "close Firecrawl to the second" "$("$APP" agent-close $b firecrawl)" done
    has "delete Firecrawl" "$(asked agents-delete $PASSWORD delete firecrawl)" done
    hasnt "it is closed to nobody any more" "$(cat $D/agents.json)" firecrawl
    local list; list=$(cat $D/agents.json)
    install_package | tail -1
    [ "$list" = "$(cat $D/agents.json)" ] && ok "an update keeps the agents" || no "the agents have changed"
    has "and their rules" "$(as my-agent /openai/v1/models)" closed_for_agent
    client_instead_of_window
    has "delete an agent" "$("$APP" agent-delete my-agent)" done
    has "its word is unnamed now" "$(as my-agent /openai/v1/models)" 200
}

part_window() {    # the places are those of the pictures the Render tool draws, on a screen of 1024 by 768
    install_package | tail -1; sleep 4
    local ui='tell application "System Events" to tell process "Key Proxy"' icon
    icon=$(osascript -e "$ui to get position of menu bar item 1 of menu bar 2" | tr -d ' ')
    /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 2; screencapture -x out/shots/window-empty.png
    has "a click on the icon opens the window" "$(osascript -e "$ui to get size of window 1" 2>&1)" "890, 680"
    has "in front of the others" "$(front)" "Key Proxy"    # System Events passes over a program without a menu
    /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 1.5; has "a second click closes it" "$(windows)" "=0"
    /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 1.5; open -a Terminal; sleep 1.5
    osascript -e "$ui to set position of window 1 to {180, 40}" -e 'tell application "System Events" to tell process "Terminal"' \
        -e 'set position of window 1 to {0, 40}' -e 'set size of window 1 to {160, 200}' -e 'end tell' >/dev/null; sleep 1; screencapture -x out/shots/window-beside.png
    has "another window is in front" "$(front)" Terminal
    /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 1.5; has "beside it a click closes ours" "$(windows)" "=0"
    # The program used before has a window over the place of ours, and the click itself raises it: not each time, so five times.
    local n said=""
    for n in 1 2 3 4 5; do
        open ~; sleep 1.5; /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 1; said+=" $(windows) $(front | cut -d'"' -f2)"
        /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 1; said+=" $(windows)"
    done
    has "from behind another it comes to the front, and the next click closes it" "$said" " =1 Key Proxy =0 =1 Key Proxy =0 =1 Key Proxy =0 =1 Key Proxy =0 =1 Key Proxy =0"
    /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 1.5
    # The whole form with the keyboard: Esc, then the kind, the company, the key.
    press add; sleep 1; has "the form opens" "$(pressable)" "|service|"; /tmp/keys escape; sleep 1; hasnt "Esc closes it" "$(pressable)" "|service|"
    local secure="ioreg -l -w 0"
    press add; sleep 1; /tmp/keys tab; /tmp/keys down; for _ in 1 2 3; do /tmp/keys tab; done; sleep 1; screencapture -x out/shots/window-tab.png
    has "Tab goes through the name and the address to the key" "$($secure | grep -o 'SecureInputPID"=[0-9]*')" "=$(pgrep -x "Key Proxy")"; /tmp/keys escape; sleep 1
    press add; sleep 1; /tmp/keys right; /tmp/keys tab; /tmp/keys down; for _ in 1 2 3; do /tmp/keys tab; done; sleep 1; screencapture -x out/shots/window-tab-ollama.png
    hasnt "and passes over the key Ollama does not need" "$($secure | grep -o 'SecureInputPID"=[0-9]*')" "=$(pgrep -x "Key Proxy")"; /tmp/keys escape; sleep 1
    press add; sleep 1; /tmp/keys right; /tmp/keys left; /tmp/keys tab; /tmp/keys down; /tmp/keys down; sleep 1; screencapture -x out/shots/window-keyboard.png; /tmp/keys return; sleep 1
    printf %s sk-good-paste-0001Cc55 | pbcopy
    /tmp/keys paste; sleep 1; screencapture -x out/shots/window-pasted.png
    has "the keyboard is closed to other programs" "$($secure | grep -o 'SecureInputPID"=[0-9]*')" "=$(pgrep -x "Key Proxy")"
    local tree; tree=$(osascript -e "tell application \"System Events\" to tell process \"Key Proxy\"" -e 'set found to ""' -e 'set all to entire contents of window 1' -e 'repeat with e in all' -e 'try' -e 'set found to found & (role of e) & "=" & (value of e as text) & ";"' -e 'end try' -e 'end repeat' -e 'end tell' -e 'found' 2>&1)
    has "other programs see the key field" "$tree" AXTextField
    hasnt "but not the key" "$tree" paste-0001
    /tmp/plain hold sk-good-paste-0001Cc55 & sleep 1
    has "a program without protection can be read" "$(/tmp/memory $! "sk-good-paste-0001Cc55")" "READ THE KEY"
    has "the memory of the window is closed" "$(/tmp/memory "$(pgrep -x "Key Proxy")" sk-good-paste-0001Cc55)" closed    # needs SIP
    has "the clipboard is kept until the key is saved" "$(pbpaste)" paste-0001
    echo "HAND key:return"    # with the cursor in the key field, Enter from a program does not arrive
    for _ in $(seq 60); do case $(front) in *SecurityAgent*) break ;; *) sleep 0.5 ;; esac; done; sleep 1; screencapture -x out/shots/window-password.png
    has "the password window has the keyboard" "$(front)" SecurityAgent
    /tmp/keys type Test-pass-1; /tmp/keys return; sleep 3; screencapture -x out/shots/window-typed.png
    has "letters typed by a program do not arrive while it has it" "$(front)" SecurityAgent
    echo "HAND text:admin key:return"    # the password of this account; waits for two minutes
    for _ in $(seq 240); do case $(front) in *SecurityAgent*) sleep 0.5 ;; *) break ;; esac; done
    sleep 5; screencapture -x out/shots/window-added.png
    has "and gives it back" "$(front)" "Key Proxy"
    has "OpenAI was added through the window" "$(get /openai/v1/models)" 200
    has "the clipboard is empty" "[$(pbpaste)]" "[]"
    osascript -e "$ui to click button 1 of window 1" >/dev/null; get /openai/nothing >/dev/null; sleep 7; screencapture -x out/shots/icon-marked.png
    /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 2; screencapture -x out/shots/window-refused.png
    pkill -x "Key Proxy"; sleep 12
    pgrep -x "Key Proxy" >/dev/null && ok "the window program comes back when closed" || no "the window program is gone"
    install_package | tail -1
    has "a second installation keeps the key" "$(get /openai/v1/models)" 200
    osascript -e "$ui to click button 1 of window 1" >/dev/null 2>&1; sleep 3; /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 2
    has "and the icon still opens the window" "$(osascript -e "$ui to get size of window 1" 2>&1)" "890, 680"
    part_stranger
}

# The stand-in services and their lines in the hosts file go, so names and port 443 are real again.
stand_in_away() {
    sudo pkill -f tests/upstream.py; sudo sed -i '' '/ api\.anthropic\.com /d' /etc/hosts
    sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder; sleep 2
}
# A key is checked when added, so the stand-in takes the made-up one; then the Mac is left to the real Tavily.
add_tavily() { has "add Tavily with a made-up key" "$(asked "$1" $PASSWORD add tavily tvly-made-up-0001 0)" "done, checked: true"; stand_in_away; }
# A call to the service's own address, trusting our authority for it.
caught() { curl -q -s --noproxy '*' --max-time 20 --cacert $D/certificates/api.tavily.com-ca.pem -w ' %{http_code}' "https://api.tavily.com$1" "${@:2}"; }
found() { dscacheutil -q host -a name api.tavily.com; }

# Uses the real api.tavily.com with a made-up key: nothing is spent. Runs last, it takes the stand-ins away.
part_intercept() {
    echo "== interception"
    install_package | tail -1
    client_instead_of_window
    add_tavily int-add
    echo "== another program has port 443 on every address"
    python3 -c 'import socket; s=socket.socket(); s.bind(("0.0.0.0", 443))' 2>/dev/null && echo "   note: an ordinary program may take port 443 on every address" || echo "   note: an ordinary program may not take port 443 on any address"
    sudo python3 -m http.server 443 --bind 0.0.0.0 >/dev/null 2>&1 & local wild=$!; sleep 2    # as a server of root's would, such as Docker
    has "it listens" "$(sudo lsof -nP -iTCP:443 -sTCP:LISTEN)" "*:443"
    has "catching is refused by the program's name, before the password" "$("$APP" intercept tavily)" "Port 443 is taken by the program"
    fails "and the name is not taken" test -e /etc/resolver/api.tavily.com
    sudo pkill -f "http.server 443"; sleep 2
    echo "== catch"
    has "catch it" "$(asked int-on $PASSWORD intercept tavily)" done
    has "this Mac finds the name here" "$(found)" 127.0.0.1
    has "its certificate is in the System keychain" "$(security find-certificate -c "Key Proxy api.tavily.com" /Library/Keychains/System.keychain)" "Key Proxy api.tavily.com"
    has "plain http is refused by name" "$(curl -q -s --noproxy '*' --max-time 10 -w ' %{http_code}' http://api.tavily.com/search)" use_https
    has "a port given with the name is fine" "$(caught /crawl -H 'Host: api.tavily.com:443')" path_not_allowed
    has "the name service knows the host" "$(dig @127.0.0.1 -p 5354 +short A api.tavily.com)" 127.0.0.1
    has "it asks further for the host's subdomains" "$(dig @127.0.0.1 -p 5354 +time=5 A www.api.tavily.com)" "status: NXDOMAIN"
    has "and refuses other names: no way out past a sandbox" "$(dig @127.0.0.1 -p 5354 +time=5 A www.apple.com)" "status: REFUSED"
    hasnt "a subdomain is not this Mac" "$(dig @127.0.0.1 -p 5354 +short A www.api.tavily.com)" 127.0.0.1
    local said; said=$(caught /search -H 'Authorization: Bearer the-programs-own' -H 'Content-Type: application/json' -d '{"query":"x"}'); echo "$said"
    has "the real Tavily refuses our made-up key" "$said" " 401"
    has "in its own words" "$(echo "$said" | tr A-Z a-z)" "api key"
    hasnt "not in ours" "$said" key-proxy
    has "the whole bundle vouches for it" "$(/usr/bin/openssl verify -CAfile $D/certificates-all.pem $D/certificates/api.tavily.com.pem 2>&1)" ": OK"
    # Homebrew's: the python3 of Xcode's tools does not read SSL_CERT_FILE at all
    has "Python trusts it with the whole bundle" "$(SSL_CERT_FILE=$D/certificates-all.pem /opt/homebrew/bin/python3 -c 'import urllib.request as u
try: u.urlopen("https://api.tavily.com/usage", timeout=20)
except Exception as e: print(e)' 2>&1)" "401"
    has "a path that is not open" "$(caught /crawl)" path_not_allowed
    has "a web page is refused" "$(caught /search -H 'Origin: https://web.example')" caller_not_allowed
    "$APP" off tavily >/dev/null; has "switched off there too" "$(caught /search)" switched_off
    has "and on again" "$(asked int-switch-on $PASSWORD on tavily 0)" done
    fails "the certificate serves no other name" curl -q -s --noproxy '*' --max-time 10 --cacert $D/certificates/api.tavily.com-ca.pem --resolve api.example.com:443:127.0.0.1 https://api.example.com/
    has "a new key is checked at the real service, not through us" "$(asked int-replace $PASSWORD replace tavily tvly-made-up-0002)" "did not accept this key"
    has "health: catching" "$("$APP" health)" "catching: Optional(true)"
    has "health: the name service" "$("$APP" health)" "dns: Optional(true)"
    has "History knows it was caught" "$(cat $D/log/key-proxy.log)" '"intercepted":"true"'
    has "the log is for administrators" "$(stat -f '%Sp %Su %Sg' $D/log $D/log/key-proxy.log)" "drwxr-x--- _keyproxy admin
-rw-r----- _keyproxy admin"
    fails "another account cannot read it" sudo -u nobody cat $D/log/key-proxy.log
    has "Caddy is not root" "$(ps -o user= -p "$(pgrep -f '^caddy run')")" _keyproxy
    echo "== an ordinary program tries"
    local file
    for file in $D/authority/api.tavily.com.key $D/private/tls-api.tavily.com.key; do fails "cannot read $file" cat $file; done
    fails "cannot list the keys of the authorities" ls $D/authority
    for file in /etc/resolver /etc/resolver/api.tavily.com $D/certificates $D/certificates/api.tavily.com-ca.pem $D/certificates/api.tavily.com.pem $D/intercepted $D/certificates.pem $D/certificates-all.pem; do
        fails "cannot change $file" test -w $file
    done
    fails "cannot take port 443" python3 -c 'import socket; socket.socket().bind(("127.0.0.1", 443))'
    fails "cannot take the port of the name service" python3 -c 'import socket; socket.socket(socket.AF_INET, socket.SOCK_DGRAM).bind(("127.0.0.1", 5354))'
    echo "== 20 reloads"
    local pid n; pid=$(pgrep -f '^caddy run')
    for n in $(seq 20); do
        sudo sed -i '' "s/\"revision\":\"[^\"]*\"/\"revision\":\"reload$n\"/" $D/Caddyfile; sudo launchctl kill SIGUSR1 system/local.key-proxy; sleep 1
    done
    has "the last one is in force" "$(get /)" reload20
    has "in the same process" "[$(pgrep -f '^caddy run')]" "[$pid]"
    n=$(sudo lsof -nP -a -iTCP:443 -sTCP:LISTEN | tail -n +2 | wc -l); [ $n -ge 2 ] && [ $n -le 10 ] && ok "sockets on 443: $n" || no "sockets on 443: $n"
    has "which still answer" "$(caught /crawl)" path_not_allowed
    echo "== another program has port 443"
    sudo launchctl bootout system/local.key-proxy; sleep 1; sudo python3 -m http.server 443 --bind 127.0.0.1 >/dev/null 2>&1 & sleep 2
    has "Caddy starts all the same" "$("$APP" restart)" "running: true"
    has "the other program is named" "$("$APP" health)" 'portTaken: Optional('
    has "8091 goes on" "$(get /)" '"tavily":true'
    sudo pkill -f "http.server 443"; sleep 2; "$APP" restart >/dev/null
    has "once free, Start Again takes it" "$("$APP" health)" "catching: Optional(true)"
    echo "== an update while caught"
    install_package | tail -1
    has "still caught after it" "$(caught /crawl)" path_not_allowed
    client_instead_of_window
    echo "== stop"
    has "stopping needs no password" "$("$APP" stop tavily)" stopped
    sleep 2; hasnt "the name is real again" "$(found)" 127.0.0.1
    for file in /etc/resolver/api.tavily.com $D/authority/api.tavily.com.key $D/private/tls-api.tavily.com.key $D/certificates/api.tavily.com.pem $D/certificates/api.tavily.com-ca.pem; do
        fails "$file is gone" sudo test -e $file
    done
    has "the certificate stays, so that trust in it can be found" "$(security find-certificate -c "Key Proxy api.tavily.com" /Library/Keychains/System.keychain)" "Key Proxy api.tavily.com"
    has "nothing of ours on 443 and 80" "[$(sudo lsof -nP -a -iTCP:443 -iTCP:80 -sTCP:LISTEN)]" "[]"
    has "8091 goes on" "$(get /tavily/crawl)" path_not_allowed
    echo "== delete of a caught service"
    has "catch again" "$(asked int-again $PASSWORD intercept tavily)" done
    has "delete it" "$(asked int-delete $PASSWORD delete tavily)" done
    fails "the resolver file goes with it" test -e /etc/resolver/api.tavily.com
    fails "and the authority" sudo test -e $D/authority/api.tavily.com.key
    echo "== removal while caught"
    services_here
    add_tavily int-add-again
    has "catch before removal" "$(asked int-last $PASSWORD intercept tavily)" done
    remove
    fails "no resolver file of ours is left" grep -qs "^# Key Proxy" /etc/resolver/*
    fails "no name service is left" test -e /Library/LaunchDaemons/local.key-proxy.dns.plist
    hasnt "the name is real" "$(found)" 127.0.0.1
    fails "no certificate of ours is left in the keychain" security find-certificate -c "Key Proxy " /Library/Keychains/System.keychain
    has "removal says what to take out of the shell settings" "$(cat /tmp/removal)" SSL_CERT_FILE
}

swiftc tests/keys.swift -o /tmp/keys
swiftc tests/memory.swift -o /tmp/memory; cp /tmp/memory /tmp/plain
echo '<plist version="1.0"><dict><key>com.apple.security.cs.debugger</key><true/><key>com.apple.security.get-task-allow</key><true/></dict></plist>' > /tmp/debugger.plist
codesign -f -s - --entitlements /tmp/debugger.plist /tmp/memory /tmp/plain 2>/dev/null
sudo DevToolsSecurity -enable >/dev/null    # as on a developer's Mac: no password for debuggers
prepare; [ "${1:-}" = prepare ] && exit
services_here
# A step that does not end in 180 seconds is a failed check with its name; then the next one starts.
declare -ft part_update part_move part_changes part_agents part_window part_stranger part_intercept
trap 'echo "$BASH_COMMAND" > /tmp/step' DEBUG
end() { local child; for child in $(pgrep -P $1); do end $child; done; sudo kill -9 $1 2>/dev/null; }
{   trap - DEBUG; sleep 1; KEEP=" $(pgrep -P $$ | tr '\n' ' ') "
    while sleep 5; do
        [ $(( $(date +%s) - $(stat -f %m /tmp/step) )) -gt 180 ] || continue
        echo "FAIL  no end after 180 s: $(head -c 200 /tmp/step | head -1)" | tee -a /tmp/hung; screencapture -x "out/shots/hung-$(date +%H%M%S).png"
        for child in $(pgrep -P $$); do case $KEEP in *" $child "*) ;; *) end $child ;; esac; done; touch /tmp/step
    done
} & WATCH=$!; sleep 2
# macOS's own dialog for trust, from the real window: the password is typed from outside, as in part_window.
part_trust() {
    echo "== trust, through the window"
    pgrep -f tests/upstream.py >/dev/null || services_here    # part_intercept took the stand-ins away
    install_package | tail -1
    client_instead_of_window
    add_tavily trust-add
    has "catch it" "$(asked trust-on $PASSWORD intercept tavily)" done
    install_package | tail -1; sleep 4    # the real window again; the catch stays
    local ui='tell application "System Events" to tell process "Key Proxy"' icon cert=$D/certificates/api.tavily.com.pem
    icon=$(osascript -e "$ui to get position of menu bar item 1 of menu bar 2" | tr -d ' ')
    /tmp/keys click $(( ${icon%,*} + 10 )) 14; sleep 2
    fails "not trusted before" security verify-cert -q -c $cert -p ssl -s api.tavily.com
    press tab-interception; sleep 2; screencapture -x out/shots/trust-page.png
    has "the page offers trust" "$(pressable)" "|trust-api.tavily.com|"
    press trust-api.tavily.com
    for _ in $(seq 60); do case $(front) in *SecurityAgent*) break ;; *) sleep 0.5 ;; esac; done; sleep 1; screencapture -x out/shots/trust-dialog.png
    has "macOS asks in its own window" "$(front)" SecurityAgent
    echo "HAND text:admin key:return"
    for _ in $(seq 240); do case $(front) in *SecurityAgent*) sleep 0.5 ;; *) break ;; esac; done; sleep 3; screencapture -x out/shots/trust-done.png
    has "macOS trusts it for that name" "$(security verify-cert -c $cert -p ssl -s api.tavily.com 2>&1)" "successful"
    fails "and for no other" security verify-cert -q -c $cert -p ssl -s api.example.com
    hasnt "the page no longer offers it" "$(pressable)" "|trust-api.tavily.com|"
    has "the window is in front again after macOS asked" "$(front)" "Key Proxy"
    has "a program that uses macOS's checks reaches it with nothing set" "$(swift -e 'import Foundation
let s = DispatchSemaphore(value: 0)
URLSession.shared.dataTask(with: URL(string: "https://api.tavily.com/usage")!) { _, r, e in print((r as? HTTPURLResponse)?.statusCode ?? -1, e.map { "\($0)" } ?? ""); s.signal() }.resume(); s.wait()' 2>&1)" "401"
    press catch-tavily
    for _ in $(seq 60); do case $(front) in *SecurityAgent*) break ;; *) sleep 0.5 ;; esac; done; sleep 1; screencapture -x out/shots/untrust-dialog.png
    has "turning off asks macOS to take the trust back" "$(front)" SecurityAgent
    echo "HAND text:admin key:return"
    for _ in $(seq 240); do case $(front) in *SecurityAgent*) sleep 0.5 ;; *) break ;; esac; done; sleep 4; screencapture -x out/shots/untrust-done.png
    hasnt "the trust is gone" "$(security dump-trust-settings -d 2>&1)" "Key Proxy api.tavily.com"
    fails "the name is given back" test -e /etc/resolver/api.tavily.com
    has "the window is in front again after taking trust back" "$(front)" "Key Proxy"
    press catch-tavily    # on again, from the window: the password, then macOS's trust right after
    for _ in $(seq 60); do case $(front) in *SecurityAgent*) break ;; *) sleep 0.5 ;; esac; done; sleep 1
    /tmp/keys password "$PASSWORD"
    for _ in $(seq 60); do case $(front) in *SecurityAgent*) sleep 0.5 ;; *) break ;; esac; done
    for _ in $(seq 60); do case $(front) in *SecurityAgent*) break ;; *) sleep 0.5 ;; esac; done; sleep 1; screencapture -x out/shots/catch-then-trust.png
    has "catching from the window asks trust right away" "$(front)" SecurityAgent
    echo "HAND text:admin key:return"
    for _ in $(seq 240); do case $(front) in *SecurityAgent*) sleep 0.5 ;; *) break ;; esac; done; sleep 3; screencapture -x out/shots/catch-trusted.png
    has "and macOS trusts it then" "$(security verify-cert -c $cert -p ssl -s api.tavily.com 2>&1)" "successful"
    has "the window is in front after both" "$(front)" "Key Proxy"
    remove
}

# Claude Code signed in with a subscription, while api.anthropic.com is caught: the real Anthropic, made-up sign-ins.
part_subscription() {
    echo "== a subscription's own sign-in, caught"
    pgrep -f tests/upstream.py >/dev/null || services_here
    install_package | tail -1
    client_instead_of_window
    has "add Anthropic with a made-up key" "$(asked sub-add $PASSWORD add anthropic sk-ant-made-up-0001 0)" "done, checked: true"
    stand_in_away
    has "catch it" "$(asked sub-on $PASSWORD intercept anthropic)" done
    ask_claude() { curl -q -s --noproxy '*' --max-time 20 --cacert $D/certificates/api.anthropic.com-ca.pem -w ' %{http_code}' \
        -H 'anthropic-version: 2023-06-01' -H 'content-type: application/json' "$@" \
        -d '{"model":"claude-haiku-4-5","max_tokens":1,"messages":[{"role":"user","content":"hi"}]}' https://api.anthropic.com/v1/messages; }
    local keyed own
    keyed=$(ask_claude); own=$(ask_claude -H 'Authorization: Bearer sk-ant-oat01-made-up-0001')
    echo "   with our key: $keyed"; echo "   with its own: $own"
    has "without a sign-in, the real Anthropic refuses our made-up key" "$keyed" "401"
    has "with its own, the real Anthropic refuses that one" "$own" "401"
    keyed=$(printf %s "$keyed" | grep -o '"message":"[^"]*"' | head -1); own=$(printf %s "$own" | grep -o '"message":"[^"]*"' | head -1)    # each answer has its own request id
    [ -n "$own" ] && [ "$keyed" != "$own" ] && ok "and in other words: our key was not sent with it" || no "the same answer: our key went with the sign-in"
    has "History marks it" "$(tail -3 $D/log/key-proxy.log)" '"own_sign_in":"true"'
    "$APP" off anthropic >/dev/null
    has "switched off, our key is not lent" "$(ask_claude)" switched_off
    has "but its own sign-in goes on" "$(ask_claude -H 'Authorization: Bearer sk-ant-oat01-made-up-0001')" "$own"
    hasnt "whatever the case of the word" "$(ask_claude -H 'Authorization: bearer sk-ant-oat01-made-up-0001')" switched_off
    has "another form of token gets nothing of ours either" "$(ask_claude -H 'Authorization: Bearer sk-ant-api03-made-up')" switched_off
    hasnt "no sign-in in the log" "$(cat $D/log/key-proxy.log)" made-up-0001
    remove
}

declare -ft part_trust part_subscription    # defined after the first list: traced step by step too
for part in ${PARTS:-update move changes agents window intercept trust subscription}; do
    case $part in
        update) [ -z "${2:-}" ] || { part_update "$1" "$2"; remove; } ;;
        move) [ -z "${1:-}" ] || part_move "$1" ;;    # the script this program grew out of
        changes) part_changes; remove ;;
        agents) part_agents; remove ;;
        window) part_window ;;
        stranger) part_stranger ;;
        intercept) part_intercept ;;
        trust) part_trust ;;
        subscription) part_subscription ;;
    esac
done
trap - DEBUG; end $WATCH 2>/dev/null; [ -s /tmp/hung ] && BAD=1
exit $BAD
