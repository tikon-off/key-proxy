import Foundation
import Shared

/// Where the launcher hands Caddy the two sockets of port 443. Its presence tells that a configuration catches hosts.
let caughtBind = "bind fd/3 fd/4"
/// And the two of port 80, or a program that has no such right could listen there under a caught name.
private let plainBind = "bind fd/5 fd/6"

/// The whole configuration of Caddy. `services` are the added ones; known services without a key answer "no key".
func caddyfile(services: [Service], agents: [Agent] = [], dir: String = Place.dir, address: String = Place.address) -> String {
    // Checked once more here: whatever stands in the list, only a plain word gets into the text.
    let agents = agents.filter { Rules.isWord($0.word) }
    func shut(_ s: Service) -> [String] {    // only for added services: one that was deleted is nobody's to close
        services.contains { $0.id == s.id } ? agents.filter { $0.closed.contains(s.id) }.map(\.word) : []
    }
    let all = services + catalog.filter { known in !services.contains { $0.id == known.id } }
    let list = all.map { "\"\($0.id)\":\($0.isReady)" }.joined(separator: ",")
    let port = address.split(separator: ":")
    let caught = services.caught
    // HTTP/3 would need a UDP socket of its own, which the launcher does not hand over.
    let protocols = caught.isEmpty ? "" : "\tservers {\n\t\tprotocols h1 h2\n\t}\n"
    var text = """
    {
    	admin off
    	persist_config off
    	auto_https off
    \(protocols)\
    	# One log for everything. "request" holds the headers, so all of it is dropped.
    	log {
    		output file \(dir)/\(Place.log) {
    			mode 0640
    			roll_size 5MiB
    			roll_keep 2
    			roll_uncompressed
    		}
    		format filter {
    			wrap json {
    				time_format iso8601
    			}
    			request delete
    			resp_headers delete
    		}
    	}
    }

    # Take back what Caddy adds by itself. Its "Via" in the answer is added late, so there it is
    # replaced by the service's own, or deleted when the service sent none.
    (unchanged) {
    	header_up -Via
    	header_up -X-Forwarded-For
    	header_up -X-Forwarded-Proto
    	header_up -X-Forwarded-Host
    	transport http {
    		compression off
    		response_header_timeout 15m
    	}
    	@via header Via *
    	handle_response @via {
    		header >Via {rp.header.Via}
    		copy_response
    	}
    	handle_response {
    		header -Via
    		copy_response
    	}
    }

    \(who(agents.map(\.word)))

    http://:\(port[1]) {
    	bind \(port[0])
    	log
    	log_append <path {path}    # "<": before the request is handled, so a broken stream has it too
    	log_append <method {method}

    \(outsider(hosts: [address]))
    	route {
    \(refuseOutsider(url: "http://\(address)"))
    	import who
    	@_list vars {path} /
    	handle @_list {
    		respond `{"from":"key-proxy","revision":"REVISION","services":{\(list)}}` 200
    	}
    \(all.map { block($0, dir: dir, shut: shut($0)) }.joined(separator: "\n"))
    	handle {
    \(reply(404, "unknown_service", "there is no such service here.",
            "The address is http://\(address)/<service>/<path>. GET http://\(address)/ lists the services."))
    	}
    	}
    \(errors(dir: dir))
    }

    """
    text += caught.map { site($0, dir: dir, shut: shut($0)) + plainSite($0) }.joined()
    let marker = #""revision":"REVISION""#    // with its quotes, which no name, address or path may contain
    return text.replacingOccurrences(of: marker, with: #""revision":""# + revision(of: text) + "\"")
}

/// Names the agent by the word it sends where a key goes, for the log and for what is closed to it. Only a word
/// of the list is ever taken from a header, so no header value reaches the log: it may be somebody's real key.
/// The word after Bearer wins over one in another header. Underscores: no service can have such a name, and
/// log_append reads a variable of the name it is given.
private func who(_ words: [String]) -> String {
    let any = "(\(words.joined(separator: "|")))"
    let places = [("kp_token", "X-Subscription-Token", "^\(any)$"), ("kp_key", "X-Api-Key", "^\(any)$"),
                  ("kp_bearer", "Authorization", "^(?i:bearer|token)\\s+\(any)$")]    // "token": gh and GitHub's libraries
    let matchers = words.isEmpty ? "" : places.map { name, header, pattern in
        "\t@\(name) header_regexp \(name) \(header) \(pattern)\n\tvars @\(name) kp_agent {re.\(name).1}\n"
    }.joined()
    return """
    (who) {
    	vars kp_agent unnamed
    \(matchers)\
    	log_append <agent {vars.kp_agent}
    }
    """
}

/// The running Caddy names its revision at "/", so the helper sees when a new configuration is in force.
func revision(of text: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return String(hash, radix: 16)
}

/// An answer of key-proxy itself: status, type, why, what to do. The type is in the log too.
private func reply(_ status: Int, _ type: String, _ message: String, _ whatToDo: String) -> String {
    """
    		log_append refused \(type)
    		respond `{"error":{"from":"key-proxy","type":"\(type)","message":"key-proxy: \(message)","what_to_do":"\(whatToDo)"}}` \(status)
    """
}

/// Web pages are kept out: a browser sends Origin or Sec-Fetch-Site. TRACE would show the key.
private func outsider(hosts: [String]) -> String {    // any one of them
    """
    	# Web pages are kept out: a browser sends Origin or Sec-Fetch-Site. TRACE would show the key.
    	@_outsider not {
    		method GET HEAD POST PUT PATCH DELETE
    \(hosts.map { "\t\theader Host \($0)\n" }.joined())\
    		header !Origin
    		header !Sec-Fetch-Site
    	}
    """
}

private func refuseOutsider(url: String) -> String {
    """
    	handle @_outsider {
    \(reply(403, "caller_not_allowed", "only programs on this Mac may use it, not web pages.",
            "Send GET, HEAD, POST, PUT, PATCH or DELETE to \(url) without the headers Origin and Sec-Fetch-Site."))
    	}
    """
}

private func errors(dir: String) -> String {
    """
    	handle_errors 504 {
    		log_append cause {err.message}
    \(reply(504, "timeout", "the service did not answer in time. It may still have done the work.", "Try again later."))
    	}
    	handle_errors {
    		log_append cause {err.message}
    		@_local expression `{vars.local} != null`
    		handle @_local {
    \(reply(502, "local_not_running", "the program with the local model does not answer at {vars.local}.",
            "Ask the owner of this Mac to start it and its server."))
    		}
    \(reply(502, "unreachable", "the service could not be reached, or it broke off before answering.",
            "Check the internet connection and try again. The cause is in \(dir)/\(Place.log)"))
    	}
    """
}

/// The caught host of one service, as programs call it: the same rules, with the paths of the service itself.
private func site(_ s: Service, dir: String, shut: [String]) -> String {
    let url = "https://\(s.host)"
    return """

    \(url) {
    	\(caughtBind)
    	tls \(dir)/\(Place.certificates)/\(s.host).pem \(dir)/private/tls-\(s.host).key
    	log
    	log_append <path {path}
    	log_append <method {method}
    	log_append <intercepted true

    \(outsider(hosts: [s.host, "\(s.host):443"]))
    	route {
    \(refuseOutsider(url: url))
    	import who
    \(s.host == anthropicHost ? ownSignIn(s) : "")\
    \(block(s, dir: dir, caught: true, shut: shut))
    	}
    \(errors(dir: dir))
    }

    """
}

let anthropicHost = "api.anthropic.com"

/// Claude Code signed in with a subscription sends its own token: that request goes on as it came, with no key of
/// ours, on any path and also while the service is off. The key is lent only to programs without a sign-in of their own.
/// A token of another form gets the key, and the owner pays by it: a test with a made-up token cannot tell when
/// Anthropic changes the form, so the window and the README say what is recognised.
/// A key of the program's own is taken off: the way through is for the sign-in, not for any account.
private func ownSignIn(_ s: Service) -> String {
    """
    	@own_sign_in header_regexp Authorization (?i)^bearer\\s+sk-ant-oat[0-9]{2}-
    	handle @own_sign_in {
    		log_append <service \(s.id)
    		log_append <own_sign_in true
    		reverse_proxy https://\(s.host) {
    			header_up Host \(s.host)
    			header_up -X-Api-Key
    			import unchanged
    		}
    	}

    """
}

/// Plain http to a caught name: nothing is passed on, and no key is used.
private func plainSite(_ s: Service) -> String {
    """

    http://\(s.host) {
    	\(plainBind)
    	log
    	log_append <path {path}
    	log_append <method {method}
    	log_append <intercepted true
    	route {
    		import who
    		log_append <service \(s.id)
    \(reply(403, "use_https", "only https reaches \(s.host) through Key Proxy.", "Send the request to https://\(s.host)."))
    	}
    }

    """
}

/// One service: its allowed paths go to its own address with its own key, the rest is refused.
/// A program that calls a caught host asks for the service's own paths, so nothing stands before them.
private func block(_ s: Service, dir: String, caught: Bool = false, shut: [String]) -> String {
    let claude = s.id == "anthropic" && !caught    // also answers at the addresses from before there were several services
    let prefix = caught ? "" : "/\(s.id)"
    var match = "path \(prefix)/*"
    if !s.paths.isEmpty {    // vars compares the whole path exactly; "path" ignores case
        match = "vars {path} " + s.paths.map { prefix + $0 }.joined(separator: " ")
        if claude { match += " " + s.paths.joined(separator: " ") }
    }
    var text = "\t@\(s.id) \(match)\n\thandle @\(s.id) {\n\t\tlog_append <service \(s.id)\n"
    if !shut.isEmpty {    // first in the block: before the switch and the key
        text += """
        		@\(s.id)_closed vars {vars.kp_agent} \(shut.joined(separator: " "))
        		handle @\(s.id)_closed {
        \(reply(403, "closed_for_agent", "\(s.id) is closed for {vars.kp_agent}.", "Open it for {vars.kp_agent} on the Programs page of the Key Proxy app."))
        		}

        """
    }
    if !s.isReady {
        text += reply(401, "no_key", s.isLocal ? "\(s.id) has not been added." : "no key is set for \(s.id).", "The owner of this Mac adds it in the Key Proxy app.")
    } else {
        let header = s.header.components(separatedBy: ": ")
        let before = header.count > 1 ? header[1] + " " : ""
        let key = s.last4 == nil ? "-\(header[0])" : "\(header[0]) \"\(before){file.\(dir)/private/\(s.id).key}\""
        // A program may send a made-up key of its own in the other header; the service must not take that one.
        let other = s.sort == .model || s.isLocal ? (header[0].lowercased() == "authorization" ? "X-Api-Key" : "Authorization") : nil
        text += """
        \(s.isLocal ? "\t\tvars local \(s.host)\n" : "")\
        		vars until {file.\(dir)/\(Place.on)/\(s.id)}
        		@\(s.id)_on expression `{vars.until}.matches('^[0-9]{1,12}$') && int({vars.until}) > int({time.now.unix})`
        		handle @\(s.id)_on {
        \(caught ? "" : "\t\t\turi strip_prefix /\(s.id)\n")\
        			reverse_proxy \(s.scheme)\(s.host) {
        				header_up Host \(s.host)
        \(other.map { "\t\t\t\theader_up -\($0)\n" } ?? "")\
        				header_up \(key)
        				import unchanged
        			}
        		}
        		handle {
        \(reply(403, "switched_off", "\(s.id) is switched off.",
                "Ask the owner of this Mac to switch it on in the Key Proxy app."))
        		}
        """
    }
    text += "\n\t}\n"
    if s.paths.isEmpty { return text }
    let notAllowed = reply(403, "path_not_allowed", "this path of \(s.id) is not allowed.", "Use one of: \(s.paths.joined(separator: ", ")).")
    if caught { return text + "\thandle {\n\t\tlog_append <service \(s.id)\n\(notAllowed)\n\t}" }
    return text + """
    	@\(s.id)_rest path /\(s.id) /\(s.id)/*\(claude ? " /v1/*" : "")
    	handle @\(s.id)_rest {
    		log_append <service \(s.id)
    \(notAllowed)
    	}

    """
}
