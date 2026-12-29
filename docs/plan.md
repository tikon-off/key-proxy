# Key Proxy: build plan

**Short answer.** It works without a paid signature. macOS asks for the password in a window whose text is written by a root helper, which then makes exactly that change. One thing cannot be closed, with or without a signature: an agent can show a real macOS password window with lying text. A password typed there makes the agent administrator and gives it every key.

**[tested]**: on a one-time GitHub Mac (macOS 27.0.1), in a virtual Mac (macOS 27.3) with System Integrity Protection on, or with a local Caddy copy. **[Apple]**: Apple's documentation or source. The rest is design.

## Parts, all in `/Library/KeyProxy`, owned by root

| Part | Runs as | Does |
|---|---|---|
| Caddy | `_keyproxy`, as now | Adds keys, refuses, enforces time limits, writes the log |
| Helper (Swift) | root, on request | Alone changes keys, services and time limits |
| App (SwiftUI) | the owner | Icon and window; reads the public service list and log |

- **Stays from the script:** Caddy's configuration and protections, the account, the closed key folder, all addresses. **Replaced:** `key`, `add`, `remove`, `status`; `install` becomes a package installed with one Terminal command, `uninstall` a command of the helper.
- **Time limit:** a root-owned file per service holds the end time, and Caddy compares it with the clock on each request. Missing or damaged means off. **[tested]**
- **New configuration:** Caddy reloads on a signal and keeps the old one if the new one is bad **[tested]**, so a failed change no longer stops the service.

## The hard question

**1. The password.** The app sends the helper a structured request, never window text. The helper checks it, holds it in memory and asks macOS to show, for example, “Switch on “Firecrawl” for 15 minutes. Key •••• 9dRt will be sent to api.firecrawl.dev”. **[tested]** Then it does what it holds, once. If an agent altered the form a moment earlier, the window shows the altered address.
- Each change needs a new password, one request at a time.
- The helper tells macOS to discard the approval. Without that, the requesting program reused it to become administrator with no window; with it, it was refused. **[tested]**
- Any program may add a missing password rule to macOS **[Apple]**, so the helper writes ours again before each question.
- Switching off and “Start Again” need no password.

**2. Replacing the app or helper.** An agent cannot write to `/Library/KeyProxy`. It could swap an app in `/Applications`, so ours stays out of there and macOS starts it at login.
- Local signing with Apple's hardened runtime kept a foreign library out of a test program (tested on this Mac).
- The helper accepts only the installed app, by code fingerprint; another locally signed program was refused. **[tested]**
- The app calls the helper over the system-only channel; on the ordinary one, a fake helper answered. **[tested]**
- Apple's newer helper installation requires notarization **[Apple]**, so we use `/Library/LaunchDaemons`, as today.

**3. The key's path:** field → app memory → system channel → helper memory → new closed file, renamed over the old. Never in arguments, environment, temporary files or logs.

| Where | Can a program of the same user read it? |
|---|---|
| Clipboard | **Assume yes; the weakest point.** We clear it after saving, but it may already have been read |
| Field, screen, accessibility | Shows dots; macOS's password field closes the keyboard to other programs, and accessibility shows no key **[tested]** |
| App memory | No while System Integrity Protection is on, as here: a debugger read an unprotected program, not ours **[tested]**. With the protection off the key was readable |
| Channel, helper, file | No |

**4. What an agent can still do**
- Show a lying password window, or a copy of ours that takes a key. The owner should type the password only right after their own click and read the text; an agent can time its window to that click. Real separation needs agents under another macOS account.
- Use services that are on, within their allowed paths, and spend their money.
- Switch services off, close the app, read the history (services and paths, never keys or texts), flood it, take the port while the service is stopped.
- Get a key from a service with all paths open, if it repeats request headers in answers.
- Alter the source or package before installation; review is the only guard.

**5. Signature.** Without one, other people install by Terminal commands that check the package's checksum; one downloaded in a browser is blocked until “Open Anyway”. A paid one removes that block and shows a publisher name. I found nothing in section 4 that it closes.

## Moving this Mac over
Key files and added services stay, switched on until switched off, as now. The last 4 characters and date come from the key files. An old single Claude key is copied only if no newer one exists, and deleted only after the new service answers. If the new service fails, the old one starts again and the message says so.

## Decided within the brief
- A new key is also checked when adding. The helper checks it after the password and follows no redirects.
- “Request” in the history comes from method and path; an unknown path is shown without anything after `?`.
- Screen 6 says the old key is erased at once; the text will follow your replace rule.
- Apple silicon, macOS 26 or later; no automatic updates.

**Size:** estimated at 900 lines of Swift for the app and 450 for the helper. Built: about 990 for the app, 780 for the helper and 165 shared by both. The helper also holds Caddy's configuration (154 lines) and the installer (132), which the estimate did not count there. Version 0.2.0 adds the kinds, vendors and local models: about 1140 for the app, 820 for the helper and 260 shared.

## Steps
1. Helper, configuration, package. On a virtual Mac: the move from the old version, each change, each failure in the middle.
2. Window and icon; every screen rendered light and dark, next to the owner's.
3. Join them; repeat the attacks above and those from the three reviews.
4. Independent reviews and the attempt to break it; then the owner's install, two weeks of use, publication.

## Version 0.2.0
- **Kinds.** “Add Key” asks first for the kind (a model, a model on this Mac, search, other), then for the company. The open paths of a model and the words in the history follow from the kind. The catalogue is in `Sources/Shared/Service.swift`; addresses and paths are from the vendors' documents, read on 26 December 2026.
- **One form.** The sheet has one size and one set of fields for every company, so nothing moves while the owner reads. What is known is filled in and may be corrected. The helper no longer puts the known address back: it checks a corrected one like that of an own service.
- **An unusual address.** An agent can change a field a moment before the owner's click, so the password window begins with “Not the usual address of OpenAI: the key will be sent to …”. No trial request goes to such an address. Wider paths than usual are named too.
- **A second key of a company** is a second service with another name and local address, with the same checks and paths.
- **A model by its base URL.** The owner pastes the address from the vendor's documents, path included. Only asking a model, embeddings and the list of models open under it.
- **A model on this Mac.** The only place reached over plain http, and only at `127.0.0.1` with a port other than ours; the helper checks that. A key is optional.
- **A made-up key sent by a program** in `X-Api-Key` or `Authorization` is dropped for models, or the vendor might take it instead of ours.
- **Update.** The list of 0.1.0 is read as it is. An own service whose name the catalogue uses now keeps its address, key and paths.
- **Takeover of the script's list.** Each line passes the same checks as something typed; a line that gives a service of the script another address stops the installation.
- **The icon** closes the window unless a window of another program lies over a part of it; then it brings ours to the front. One beside ours or on another display does not count, nor does one that the click itself has raised: macOS goes back to the program used before, often before our action runs, so a window that had the keyboard until half a second ago counts as in front (since 0.2.1).
- **The frame of the keyboard** is drawn only after Tab or an arrow, and goes with the next click or when the window opens: one flag for the window and every form (since 0.2.2). The list of keys is one stop; there the arrows move the choice, and the blue row is the mark. While a form is open, Tab stays in it.
- **Checking a new key** costs nothing: a list of models, a balance or, for Exa, a search without a question. Google answers a wrong key with 400, not 401. Each was tried with a wrong key; only Brave and own services have no such request.

## Answers to the questions of the plan
1. An own service gets a Latin address made from its name, in small text on its page. If two names give the same address, the window asks for another name.
2. GitHub opens everything its key allows; the window says so and advises a key with few rights. OpenAI and Mistral open only model paths.
3. Switching off refuses new requests at once; an answer already arriving finishes.
4. The owner installs through Terminal, with one command.
5. The toolkit's script and guide are changed separately, at the time of installation.
6. The memory check on the owner's Mac waits for the installation. A virtual Mac with the same protection has answered it since.

## Version 0.3.0
- **English only.** The window, the password window, the installer and the history speak English; there is no Russian left and no choice of language.
- **Latin names.** An own service's name is Latin letters, digits, spaces, dots and hyphens. Its address is the name in small letters with hyphens. A letter of another alphabet that looks like a Latin one can no longer stand in the password window.
- **Kimi in China.** The two Chinese entries are at `/kimi-api-china` and `/kimi-code-china`, no longer `/kimi-api-kitay` and `/kimi-code-kitay`. Entries added before keep their old address and are still recognised as Kimi.

## Version 0.3.1
- **Install without deleting.** The install command unpacks into a new folder under `/Library/KeyProxy` and the helper takes it from there; nothing in the command deletes. The installed helper refuses to install itself. A folder left by a wrong sum goes with the next installation. Packages before 0.3.1 install with the command in their own README.
- **A silent helper is not "stopped".** When the helper does not answer but the address still does, the window says Key Proxy cannot check itself, and the services show as Unknown.
- **A key counts as accepted only on an answer that needs a good key.** Any other answer leaves the old key and says the check gave no clear answer.
- **A new service is saved before Caddy reloads,** and both go back if the key is refused.
- **Switching on warns as adding does:** about an unusual address and about a key that opens everything.
- **Removal says what it could not remove** instead of reporting success.
- Found by the first outside review (another model) and by an attack of a separate agent.

## Version 0.3.2
- **The window shows its version** under the line that says whether Key Proxy is running.

## Version 0.3.3
- **Copy an address with one click.** Each address on a service's page has a button that copies it, to paste into an agent's or an app's settings.
- **Install with a short command.** Each release carries install.sh; the README gives one command that runs the latest one.

## Version 0.4.0
- **Catch for every program.** A service can be caught: its name leads to this Mac, a certificate of an authority limited to that one name serves it, and its rules and key apply as at the local address. A page “Interception” lists what is caught, whether macOS trusts the certificate, and what Node and Python need.
- **Caddy starts through the helper,** which opens port 443 as root, hands the sockets over and becomes `_keyproxy`. A third service, under `nobody`, answers for the caught names.
- **Turning it off needs no password:** it only takes away. Trust is given by the owner in macOS's own window; a root service cannot ask for it.
- **After an attack of a separate agent:** port 80 is held too and refuses; subdomains are asked further instead of denied; launchd holds the name service's port; catching is refused while another program has 443 or 80; the authority excludes every IP address; trust is taken back by the window before the certificate is forgotten.
- **After a second attack, of those changes:** the name service asks further only for the subdomains of caught names and refuses any other, so a program held to this Mac cannot use it as a way out; it counts as ours only under `nobody`, since launchd holds every account's sockets; removal takes from the keychain only certificates named exactly “Key Proxy <host>”.
- **Python from Xcode's tools** does not read `SSL_CERT_FILE`; the README says to use `REQUESTS_CA_BUNDLE` there.
- **A new key of a caught host** is checked at the address the name servers give, or the check would reach Key Proxy and its old key.
- **Also:** “Start Again” no longer runs in the middle of a change; the log is readable by administrators only; a key file that cannot be removed is reported.

## Version 0.4.1
- **Claude Code on a subscription keeps working while api.anthropic.com is caught.** A request that carries the subscription's own token goes on as it came, on any path and while the service is off; the key goes only to programs without a sign-in of their own. History marks such a request. Key Proxy itself never signs in with a subscription: Anthropic permits subscription tokens only in its own apps.

## Version 0.5.0
- **A word per agent.** A page "Agents" gives each program a word to send in place of a key: a New Zealand bird, picked at random among the unused ones, which the owner may rename. History shows who asked, and a service with a key can be closed to one agent.
- **No password for agents.** An unknown program passes as "unnamed" with everything a service allows, so no setting of an agent grants more than that. The words are not secrets and not a boundary; `/Library/KeyProxy/agents.json` is readable by all and written only by the helper.
- **The word is the injection boundary.** It goes into Caddy's configuration, so only small Latin letters, digits and hyphens are accepted, checked by the helper and again when the configuration is written.
- **After an attack of a separate agent:** a word after `token` (as gh sends it) is known too; a damaged list of agents counts as none, in the helper and in the window, so it never stops turning off a catch. Left: a new agent may get the word of a deleted one.
- **No header value reaches the log.** Caddy takes a word from a header only if it is a word of the list; a caller of a caught host may carry a real key there.

## Version 0.6.0
- **One window without a sidebar.** Tabs on top: Keys, History, Interception, Programs, About. The keys are one list; a row opens to its address, latest requests and buttons. A stopped service is a red band on every tab instead of a page of its own. Status and version moved to About. The design was drawn in a separate design chat and approved by the owner.
- **"Agents" is now "Programs"** on screen only; `agents.json`, `closed_for_agent` and the log field `agent` keep their names. A program may be added with a word of its own and services closed from the start; the helper checks them as for a rename.
- **Longer terms.** 15 minutes, an hour, a day, a week, a month, through a chosen day up to a year ahead, or until switched off. The helper computes the end from the term or the day, in the Mac's time zone, and writes the password window from that same end; the window never sends a moment of time. A day that ended while the password window was open is refused.
- **History by key and by program**, over the whole kept log (up to three files of 5 MB), read once and then only what was added. A period longer than the kept log says "since" the first line instead of passing a part for the whole.
- **The window comes back** after macOS's password or trust window, and turning catching on asks macOS's trust right away.
- **After attacks of separate agents** (adding a program; the terms) and reviews of each part: an old request still reads, the list of closed services is bounded, the password window says "through" a day, a rotation of the log under a reading is not shown.

## Version 0.6.1
- **The tabs stay put.** Each tab keeps the width of its semibold title, so the bar no longer moves by a pixel when the chosen tab changes.

## Next
- **Prompt injection.** Everything an agent reads from a search service, and everything it sends to a model, passes here. First a study: which checks exist that run on this Mac without sending text anywhere, how often they are wrong, and what they cost in time; and whether checking what leaves (a key or a file in a search query) does more good than guessing what came in. Caddy cannot read bodies on its own, so a check means a new part in the path of requests.
