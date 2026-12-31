# Key Proxy

**Credential isolation for AI agents.**

A Mac app that keeps API keys away from AI agents. Agents use a service through a local address; Key Proxy adds the key on the way, so an agent never sees it. You add, replace, delete and switch on keys in one window, and macOS asks for your password each time.

It needs macOS 26 or later and Apple silicon. It is free and open source.

![The keys, a key opened, a term until a date, the history, the programs, interception](design/tour.gif)

## Why

A coding agent such as Claude Code, Codex or opencode runs as you. It can read `.env` files, shell profiles and config files, and print its environment. A key it can read, it can also write into a log or a commit, or send wherever a prompt injection asks.

With Key Proxy:

- **The agent never holds the key.** It sends requests to `http://127.0.0.1:8091/<service>/...` without one. The keys are in a folder only root can read, and the proxy that adds them runs under its own macOS account, not yours.
- **Every change needs your macOS password**: adding, replacing, deleting or switching on a key. So an agent cannot quietly add a service of its own or send a key to another address. The password window says exactly what will change.
- **Only what an agent needs is open.** For a known service that is asking the model or searching, not managing keys or billing. A service can be switched on for 15 minutes, an hour, a day, a week, a month or until a date up to a year ahead, and switches off by itself.
- **You see what agents did.** The window lists every request, which agent sent it, who refused one and what to do about it. A service can be closed to one agent and open to the others.

It works with Anthropic, OpenAI, Gemini, DeepSeek, Kimi, Mistral, OpenRouter, models on this Mac (Ollama, LM Studio), search services (Tavily, Firecrawl, Brave, Exa), GitHub, and any other service with a key in a header. Claude Code, Codex and opencode need only its address; see [Start an agent](#start-an-agent).

How it compares:

- **A key in an environment variable or `.env`**: the agent reads it.
- **A password manager's command line**, such as `op run`: it puts the key into the environment of the command it starts, and that command can read it.
- **A key proxy that runs as your own user**: it keeps the keys where programs running as you can usually reach them, and an agent is such a program. Key Proxy keeps them under root and changes them only with your password.

The cost is an installer that runs as administrator, and the limits listed next.

## What it does not protect from

**No professional has audited this program.** It assumes that agents run under your own macOS account and can start programs, read your files and draw windows. Such an agent can still:

- **Show a lying password window.** Any program can make macOS show a real password window with any text, or draw a copy of the Key Proxy window. If you type your password there, the agent becomes administrator and can read every key. Type it only right after your own click, and read what the window says will change. An agent can time its window to that click, so this lowers the risk but does not remove it. Running agents under another macOS account does more.
- **Read the clipboard** while a key is on it. Key Proxy clears the clipboard after saving a key, but only if nothing else was copied since, and a program may have read it before that.
- **Use every service that is switched on**, within its open paths, and spend its money.
- **Pass for another agent.** The words of agents are not passwords: any program can read another agent's settings and use its word, or send none and pass as "unnamed". So closing a service to one agent keeps honest programs apart; it does not hold back a hostile one. Only switching the service off does.
- **Get a key from a service that repeats request headers in its answers**, if all its paths are open.
- **Call a caught service** by its own address, like any other program on this Mac.
- **Read the history** (an account that administers this Mac can; others cannot): which services were used, when, by which agent's word, on which paths and with what result. A path can say something itself, such as the name of a repository. Keys, questions and answers are not in it.
- **Switch services off, close the window, fill the history**, and answer in place of Key Proxy while its service is stopped.
- **Go around Key Proxy to a model on this Mac.** Ollama and LM Studio answer every program. Switching such a service off here closes only this route, unless the program itself demands a key and only Key Proxy has it. Such a key goes to whatever program holds that port at the time, so an agent that takes the port while yours is stopped can get it.
- **Change the source or the package before you install it.** Check the sum in install.sh, also on the release page, against one from someone who has read the code.

System Integrity Protection must be on, as it is on every Mac unless somebody switched it off. With it, a debugger of the same account could not read a key from the window's memory; without it, it could.

The package has no paid Apple signature, so macOS cannot tell you who made it.

## Install

Close your agents, then run this in Terminal. It asks for the password of this Mac.

```sh
curl -fsSL https://github.com/tikon-off/key-proxy/releases/latest/download/install.sh | sh
```

[install.sh](https://github.com/tikon-off/key-proxy/releases/latest/download/install.sh) is a short script made for each release; read it first if you like. It downloads the package into a new folder only root can write, checks it against the release's SHA-256 written in the script, and only then installs it. Nothing downloaded runs before that check, and with a wrong sum it stops. Nothing is deleted by it; the installer takes away the unpacked package, and any left by an earlier attempt.

To install a package you downloaded or built yourself, give the file to the script. It installs the file only if its sum is that of the release:

```sh
sh install.sh ~/Downloads/KeyProxy.archive
```

A key icon appears in the menu bar. The same command updates the program; keys, services and time limits stay. It also takes over the keys of the earlier `key-proxy` script. Packages before 0.3.1 need the command in their own README.

Remove it, keys included. At the end macOS may ask whether Terminal may administer the computer: that removes the empty service account, and you may refuse.

```sh
/usr/bin/sudo /Library/KeyProxy/helper uninstall
```

## Use a service

Send requests to `http://127.0.0.1:8091/<service>/<path>` instead of the service's own address, without a key. `http://127.0.0.1:8091/` lists the services. The window shows the address of each one.

The window offers these services, each with the address and the open paths from its vendor's own documents:

| Kind | Services | Open |
|---|---|---|
| Models | Anthropic, OpenAI, Gemini, DeepSeek, Kimi, Mistral, OpenRouter, OpenCode Go, any other by its base URL | Asking a model in the formats the vendor has, embeddings, the list of models |
| Models on this Mac | Ollama, LM Studio, any other by its port | The same, never downloading or deleting a model |
| Search | Tavily, Firecrawl, Brave, Exa, any other | Searching and reading pages |
| Other | GitHub, any other | Everything the key allows, unless you name the paths |

The window fills in what the vendor documents, and you can correct any of it. If you change the address of a known company, both the window and the password window say that the key will go to an unusual place. To add a second key of a company, give it another name; the local address follows from the name.

Gemini is open in OpenAI's format only. A Kimi key works only at the address it was made for, so there are four entries: the API and the Kimi Code subscription, each international and Chinese.

A refusal by Key Proxy itself says so and says what to do:

```json
{"error":{"from":"key-proxy","type":"switched_off","message":"key-proxy: github is switched off.","what_to_do":"…"}}
```

The types are `no_key`, `switched_off`, `path_not_allowed`, `caller_not_allowed`, `unknown_service`, `closed_for_agent`, `use_https`, `unreachable`, `local_not_running` and `timeout`. Any other answer comes from the service, unchanged.

### Start an agent

Each agent needs the local address and a word in place of the key. Key Proxy puts the real key in.

Get the word on the **Programs** page of the window: press **+** and pick the program. It is offered the name of a New Zealand bird, such as `kea`, which you may change before adding it or later; the window then shows the lines below with it filled in. History then says which agent asked, and each service with a key can be closed to one agent and left open to others. None of this asks for your password: a word only names an agent, and grants nothing a program has without one. Any other word, `none` included, still works; such requests show as "unnamed" and get whatever the service allows. The word is recognised as a Bearer token, in `X-Api-Key` or in `X-Subscription-Token`.

Claude Code:

```sh
ANTHROPIC_BASE_URL=http://127.0.0.1:8091/anthropic ANTHROPIC_AUTH_TOKEN=kea claude
```

Claude Code also works through the other services that speak Anthropic's format, such as DeepSeek and Kimi: use the address shown "for Claude Code" when you open the key.

Codex reads the address only from its settings, not from `OPENAI_BASE_URL`. Add this line to `~/.codex/config.toml`:

```toml
openai_base_url = "http://127.0.0.1:8091/openai/v1"
```

then start it with `OPENAI_API_KEY=kea codex`.

opencode: put this in `opencode.json` in the project, or in `~/.config/opencode/opencode.json`:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "anthropic": { "options": { "baseURL": "http://127.0.0.1:8091/anthropic/v1", "apiKey": "kea" } },
    "openai": { "options": { "baseURL": "http://127.0.0.1:8091/openai/v1", "apiKey": "kea" } }
  }
}
```

Any other tool built on an OpenAI or Anthropic library takes the same two things: the address and the word as the key.

## Catch for every program

Some programs let you type a key but not an address. For such a program, open **Interception** in the window and turn on "Catch for every program on this Mac" for a service. It asks for your password. From then on any program on this Mac that calls, say, `https://api.tavily.com/...` reaches Key Proxy instead, under the same rules as at the local address: the same open paths, the same switch and time limit, the same History. The program's own key is replaced, so type any word there, or the word of an agent to have it named in History.

It works like this: the name of that one host leads to this Mac (a file in `/etc/resolver` and a small name service of Key Proxy), Key Proxy answers on port 443 of this Mac, and it shows a certificate from an authority made for that host alone. That authority can vouch for the name and its subdomains, for no other name and no IP address. Questions about subdomains go on to your usual name server, so they work as before. A service can be caught if it has a key, is not a model on this Mac, has no port in its address, and no other service already catches that host.

**Trust the certificate once.** Right after you turn catching on, macOS asks in its own window; if you close it, press **Trust…** on the Interception page later. Apps that use macOS's own checks need nothing more. Programs on Node or Python keep certificate lists of their own; put these lines where they are started, for example in your shell profile:

```sh
export NODE_EXTRA_CA_CERTS=/Library/KeyProxy/certificates.pem
export SSL_CERT_FILE=/Library/KeyProxy/certificates-all.pem REQUESTS_CA_BUNDLE=/Library/KeyProxy/certificates-all.pem
```

For curl built on OpenSSL, `CURL_CA_BUNDLE` takes the same file as `SSL_CERT_FILE`. The `python3` that comes with macOS (from Xcode's tools) does not read `SSL_CERT_FILE`; `REQUESTS_CA_BUNDLE` still works there for programs that use requests, and a Python from Homebrew, python.org or uv reads both. Take these lines out before you remove Key Proxy: the files go with it, and a program pointed at a missing file trusts nothing.

Know before you turn it on:

- **Catching `api.anthropic.com` leaves Claude Code signed in with a subscription on its own sign-in.** A request that carries the subscription's token (recognised by its form, `sk-ant-oat…`; should Anthropic change it, such requests would get the key) goes on as it came, without the key; Claude Code must trust the certificate, through the Node line above. Key Proxy never signs in with a subscription itself: Anthropic permits subscription tokens only in its own apps.
- **The service's website at that address stops working in browsers.** Web pages are refused there too, or any page you open could use your key.
- **Every program on this Mac** uses the key while the service is on, also those that had a key of their own.
- **All ports of the name lead to this Mac, and only https is served.** Plain http on port 80 is refused. Anything else under that name, such as SSH on a caught host, no longer reaches the service.
- **Not every program is caught.** One with its own name lookup (DNS over HTTPS in a browser) or going through a web proxy still reaches the service directly.
- **A key a program puts elsewhere still goes.** Key Proxy replaces the key in the service's header; one a program writes into the body (Tavily's `api_key`) or into another header of a search service is sent as it is.
- If another program already listens on port 443 or 80, or already has a file for the host in `/etc/resolver`, Key Proxy says so and leaves it alone.
- **Before going back to a version before 0.4.0, turn catching off.** An older version knows nothing of it, and the caught names would stop resolving.

To turn it off, flip the switch on the same page. Key Proxy asks no password: the name leads to the real service again, and the keys of the certificates are destroyed. If you had trusted the certificate, macOS first asks in its own window to take that trust back; if you close it, catching stops all the same and the page offers to remove the certificate later.

## How it is made

| Part | Runs as | Does |
|---|---|---|
| [Caddy](https://caddyserver.com) | its own account, `_keyproxy` | Adds the keys, refuses, enforces the time limits, writes the log |
| `helper` | root, when the window calls | Alone changes keys, services, time limits and agents; writes the text of the password window |
| `helper serve` | root, then `_keyproxy` | Starts Caddy, and for catching opens port 443 before it gives up root |
| `helper dns` | `nobody` | Says that the caught hosts are this Mac |
| `Key Proxy.app` | you | The window and the icon |

All of it is in `/Library/KeyProxy` and belongs to root. [docs/plan.md](docs/plan.md) explains why it is made this way.

`package/build.sh` builds the package, `swift test` runs the tests, and `Tests/mac.sh` attacks an installed copy inside a virtual Mac that is thrown away afterwards. The same commit and the same Xcode (27.2, as in the workflow) give a package with the same sum. `swift run Render <folder>` draws every screen; the keys and requests in them and in `design/` are made up.

## License

[Apache 2.0](LICENSE). The package also carries [Caddy](https://caddyserver.com), under the same license. To report a security problem, see [SECURITY.md](SECURITY.md).
